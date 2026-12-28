'use strict';

const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const test = require('node:test');
const vm = require('node:vm');
const { createHash, webcrypto } = require('node:crypto');

const WORKER_PATH = join(__dirname, '..', '..', 'web', 'upeg_toolkit_loader_worker.js');
const WORKER_SOURCE = readFileSync(WORKER_PATH, 'utf8');
const sha256 = (value) => createHash('sha256').update(value).digest('hex');

function makeContext({ fetchImpl, messages = [] }) {
  const cache = {
    match: async () => null,
    put: async () => {},
    delete: async () => {},
  };
  const context = {
    URL,
    Request,
    Response,
    Uint8Array,
    TextEncoder,
    crypto: webcrypto,
    setTimeout,
    clearTimeout,
    fetch: fetchImpl,
    caches: { open: async () => cache },
    self: {
      location: { origin: 'http://localhost' },
      navigator: { onLine: true },
      postMessage: (message) => messages.push(message),
      addEventListener: () => {},
    },
  };
  vm.createContext(context);
  vm.runInContext(`${WORKER_SOURCE}\nthis.__test = { fetchVerifiedArtifact, createProgressRelay };`, context, {
    filename: WORKER_PATH,
  });
  return context;
}

function streamResponse(chunks) {
  let index = 0;
  return {
    ok: true,
    body: {
      getReader: () => ({
        read: async () => index < chunks.length
          ? { done: false, value: chunks[index++] }
          : { done: true },
        cancel: async () => {},
      }),
    },
  };
}

test('verified_download_preallocates_and_rejects_wrong_lengths_or_hashes', async () => {
  for (const [label, payload, digest, succeeds] of [
    ['correct', 'abcd', sha256('abcd'), true],
    ['short', 'abc', sha256('abcd'), false],
    ['long', 'abcde', sha256('abcd'), false],
    ['bad_hash', 'abce', sha256('abcd'), false],
  ]) {
    let fetches = 0;
    let cacheWrites = 0;
    const bytes = new TextEncoder().encode(payload);
    const context = makeContext({ fetchImpl: async () => { fetches += 1; return streamResponse([bytes]); } });
    const cache = await context.caches.open('unused');
    cache.put = async () => { cacheWrites += 1; };
    const artifact = { url: 'http://localhost/toolkits/test.wasm', size: 4, sha256: digest };
    if (succeeds) {
      const result = await context.__test.fetchVerifiedArtifact(artifact, () => {});
      assert.equal(Buffer.from(result).toString(), 'abcd', label);
      assert.equal(fetches, 1, label);
      assert.equal(cacheWrites, 1, label);
    } else {
      await assert.rejects(
        context.__test.fetchVerifiedArtifact(artifact, () => {}),
        (error) => error.code === 'integrity_failed',
        label,
      );
      assert.equal(fetches, 3, label);
      assert.equal(cacheWrites, 0, label);
    }
  }
});

test('download_progress_is_coalesced_but_transitions_are_immediate', async () => {
  const messages = [];
  const context = makeContext({ fetchImpl: async () => { throw new Error('unused'); }, messages });
  const load = { requestIds: new Set([7]), progress: null };
  const relay = context.__test.createProgressRelay(load);

  relay.report({ state: 'downloading', loaded: 0, total: 100 });
  relay.report({ state: 'downloading', loaded: 10, total: 100 });
  relay.report({ state: 'downloading', loaded: 20, total: 100 });
  relay.report({ state: 'downloading', loaded: 30, total: 100 });
  assert.equal(messages.length, 1, 'initial download status is immediate');
  await new Promise((resolve) => setTimeout(resolve, 120));
  assert.equal(messages.length, 2, 'intermediate progress is emitted once');
  assert.equal(messages[1].loaded, 30, 'the coalesced event carries the latest value');

  relay.report({ state: 'retrying', loaded: 0, total: 100 });
  relay.report({ state: 'initializing' });
  relay.report({ state: 'ready', loaded: 100, total: 100 });
  relay.flush();
  assert.deepEqual(messages.slice(2).map(({ state }) => state), ['retrying', 'initializing', 'ready']);

  relay.report({ state: 'downloading', loaded: 40, total: 100 });
  relay.flush();
  const settledCount = messages.length;
  await new Promise((resolve) => setTimeout(resolve, 120));
  assert.equal(messages.length, settledCount, 'settled loads leave no delayed progress event');
});
