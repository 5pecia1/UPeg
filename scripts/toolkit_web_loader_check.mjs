// Browser contract test for independently downloaded web toolkits.
//
// Runs only against a locally built bundle. It never contacts a release URL:
// the HTTP server below serves `flutter_app/build/web` and deliberately
// mutates responses to prove the loader verifies artifacts before execution.

import { createHash } from 'node:crypto';
import { createServer } from 'node:http';
import { mkdirSync, readFileSync, rmSync } from 'node:fs';
import { join, normalize, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { checkCachedPdfOffline, checkPdfCompression } from './lib/pdf_compression_browser_check.mjs';
import { checkImageConversion } from './lib/image_conversion_browser_check.mjs';
import {
  findFreePort,
  launchHeadlessChromium,
  openPageSession,
  waitFor,
} from './lib/cdp_client.mjs';

const root = process.env.UPEG_TOOLKIT_WEB_BUILD_DIR;
const chrome = process.env.UPEG_TOOLKIT_WEB_CHROME || 'chromium';
if (!root) throw new Error('UPEG_TOOLKIT_WEB_BUILD_DIR is required');

const sha256 = (text) => createHash('sha256').update(text).digest('hex');
const jcs = (value) => {
  if (value === null || ['boolean', 'number', 'string'].includes(typeof value)) {
    return JSON.stringify(value);
  }
  if (Array.isArray(value)) return `[${value.map(jcs).join(',')}]`;
  return `{${Object.keys(value).sort().map((key) => `${JSON.stringify(key)}:${jcs(value[key])}`).join(',')}}`;
};
const sleep = (ms) => new Promise((resolveDelay) => setTimeout(resolveDelay, ms));

const failureFixture = {
  js: '/toolkits/test-trap.js',
  wasm: '/toolkits/test-trap.wasm',
  // A valid module exporting trap(), whose first instruction is unreachable.
  wasmBytes: Buffer.from(
    '0061736d0100000001040160000003020100070801047472617000000a05010300000b',
    'hex',
  ),
};
const failureFixtureGlue = () => Buffer.from(`
  let instance;
  export default async function (bytes) {
    ({ instance } = await WebAssembly.instantiate(bytes));
    ${mode === 'initialization-fixture' ? 'instance.exports.trap();' : ''}
  }
  export function dispatch() { instance.exports.trap(); }
`);
const usingFailureFixture = () => mode.endsWith('-fixture');

const catalogPath = join(root, 'toolkits/catalog.json');
const catalog = JSON.parse(readFileSync(catalogPath, 'utf8'));
const num = catalog.toolkits.find((toolkit) => toolkit.id === 'num');
const media = catalog.toolkits.find((toolkit) => toolkit.id === 'media');
const offlineToolkit = catalog.toolkits.find(
  (toolkit) => toolkit.web && toolkit.id !== 'num',
);
if (!num?.web || !media?.web || !offlineToolkit?.web) {
  throw new Error('web catalog needs num, media, and another downloadable toolkit');
}

let mode = 'normal';
const requests = new Map();
const count = (path) => requests.get(path) || 0;
const increment = (path) => requests.set(path, count(path) + 1);
const local = (url) => resolve(root, `.${url}`);
const safeFile = (url) => {
  const path = normalize(local(url));
  if (!path.startsWith(resolve(root))) throw new Error('unsafe path');
  return path;
};
const catalogJson = () => {
  const copy = structuredClone(catalog);
  if (usingFailureFixture()) {
    const glue = failureFixtureGlue();
    const toolkit = copy.toolkits.find((entry) => entry.id === 'num');
    toolkit.web = {
      ...toolkit.web,
      js: failureFixture.js,
      js_sha256: sha256(glue),
      js_size: glue.length,
      wasm: failureFixture.wasm,
      sha256: sha256(failureFixture.wasmBytes),
      size: failureFixture.wasmBytes.length,
    };
    delete copy.catalog_digest;
    copy.catalog_digest = sha256(jcs(copy));
  }
  if (mode === 'same-version-catalog-update') {
    delete copy.catalog_digest;
    copy.catalog_digest = sha256(jcs(copy));
  }
  return JSON.stringify(copy);
};

const server = createServer((request, response) => {
  const path = new URL(request.url, 'http://localhost').pathname;
  if (path === '/') {
    response.writeHead(200, { 'content-type': 'text/html' });
    response.end('<script src="/upeg_toolkit_loader.js"></script>');
    return;
  }
  if (path === '/toolkits/catalog.json') {
    response.writeHead(200, { 'content-type': 'application/json', 'cache-control': 'no-store' });
    response.end(catalogJson());
    return;
  }
  if (path === failureFixture.js || path === failureFixture.wasm) {
    increment(path);
    if (mode === 'missing-fixture' && path === failureFixture.wasm) {
      response.writeHead(404).end();
    } else if (path === failureFixture.wasm) {
      response.writeHead(200, { 'content-type': 'application/wasm' });
      response.end(failureFixture.wasmBytes);
    } else {
      response.writeHead(200, { 'content-type': 'text/javascript' });
      response.end(failureFixtureGlue());
    }
    return;
  }
  try {
    // Serve directory documents at their canonical URLs.
    const filePath = path.endsWith('/') ? `${path}index.html` : path;
    const bytes = readFileSync(safeFile(filePath));
    if (path.startsWith('/toolkits/')) increment(path);
    if (mode === 'tamper' && path === num.web.wasm) {
      const tampered = Buffer.from(bytes);
      tampered[0] ^= 1;
      response.writeHead(200, { 'content-type': 'application/wasm' });
      response.end(tampered);
      return;
    }
    const contentType = filePath.endsWith('.html') ? 'text/html'
      : filePath.endsWith('.wasm') ? 'application/wasm' : 'text/javascript';
    response.writeHead(200, { 'content-type': contentType });
    response.end(bytes);
  } catch {
    response.writeHead(404).end();
  }
});

const freshLoader = `(async () => {
  UpegToolkitLoader.terminate();
  await new Promise((resolve) => {
    const script = document.createElement('script');
    script.src = '/upeg_toolkit_loader.js?fresh=' + Math.random();
    script.onload = resolve;
    document.head.append(script);
  });
})()`;
const syncAndDispatch = (toolkit, toolId, argsJson) => `
  (async () => {
    const fetched = await fetch('/toolkits/catalog.json');
    const raw = await fetched.json();
    const synced = await UpegToolkitLoader.sync({ abiDigest: raw.abi_digest });
    return UpegToolkitLoader.dispatch({
      catalogDigest: synced.catalog.catalog_digest,
      toolkitId: ${JSON.stringify(toolkit)},
      toolId: ${JSON.stringify(toolId)},
      argsJson: ${JSON.stringify(argsJson)},
    });
  })()
`;

async function checkTimeTools(session) {
  const dispatchTime = async (toolId, argsJson = '{}') => {
    const response = await session.evaluate(syncAndDispatch('time', toolId, argsJson));
    const result = JSON.parse(response.resultJson);
    if (!result.outputs?.length) {
      throw new Error(`${toolId} returned no outputs: ${response.resultJson}`);
    }
    return result.outputs;
  };
  const checkEpoch = (outputs) => {
    const values = Object.fromEntries(outputs.map(({ id, value }) => [id, value]));
    if (!Number.isSafeInteger(values.epoch) || Date.parse(values.iso) !== values.epoch * 1000) {
      throw new Error(`time.epoch fields disagree: ${JSON.stringify(values)}`);
    }
    return values.epoch;
  };
  const before = Math.floor(Date.now() / 1000);
  const first = checkEpoch(await dispatchTime('time.epoch'));
  const [epochNow] = await dispatchTime('time.epoch_now');
  const [isoNow] = await dispatchTime('time.iso_now');
  const after = Math.floor(Date.now() / 1000);
  for (const [id, seconds] of [
    ['time.epoch', first],
    ['time.epoch_now', Number(epochNow.value)],
    ['time.iso_now', Date.parse(isoNow.value) / 1000],
  ]) {
    if (!Number.isSafeInteger(seconds) || seconds < before || seconds > after) {
      throw new Error(`${id} did not return current epoch seconds: ${seconds}`);
    }
  }
  await sleep(1100);
  if (checkEpoch(await dispatchTime('time.epoch')) <= first) {
    throw new Error('time.epoch did not advance between ticks');
  }
  const [converted] = await dispatchTime('time.from_epoch', '{"input":"0"}');
  if (converted.value !== '1970-01-01T00:00:00Z') {
    throw new Error(`time.from_epoch changed: ${converted.value}`);
  }

  // Use the same compiled pack with a clock that advances across a second
  // boundary on its second read. Restore the page clock before returning.
  const pack = catalog.toolkits.find(({ id }) => id === 'time').web;
  const boundaryResult = await session.evaluate(`(async () => {
    const pack = await import(${JSON.stringify(pack.js)});
    await pack.default({ module_or_path: ${JSON.stringify(pack.wasm)} });
    const realNow = Date.now;
    const start = 1704067258999;
    let millis = start;
    Date.now = () => millis++;
    try {
      const result = JSON.parse(pack.dispatch('time.epoch', '{}'));
      return { outputs: result.outputs, reads: millis - start };
    } finally {
      Date.now = realNow;
    }
  })()`);
  const tick = checkEpoch(boundaryResult.outputs ?? []);
  if (tick !== 1704067258 || boundaryResult.reads !== 1) {
    throw new Error(`time.epoch used the wrong clock sample: ${tick} from ${boundaryResult.reads} reads`);
  }
}

const profile = join(tmpdir(), `upeg-toolkit-browser-${process.pid}`);
mkdirSync(profile, { recursive: true });
const port = await findFreePort(8190, 30);
const url = `http://127.0.0.1:${port}/`;
let browser;
let connection;
let session;
try {
  await new Promise((resolveListen) => server.listen(port, '127.0.0.1', resolveListen));
  browser = await launchHeadlessChromium({
    executable: chrome,
    userDataDir: profile,
    logPath: join(profile, 'chromium.log'),
    startupTimeoutMs: 30000,
  });
  ({ connection, session } = await openPageSession(browser.port));
  await session.send('Page.navigate', { url });
  await waitFor('toolkit loader', 10000, async () => ({
    ok: await session.evaluate('typeof UpegToolkitLoader === "object"'),
  }));
  await session.evaluate("navigator.serviceWorker.register('/upeg_service_worker.js?toolkit-check')");
  await waitFor('service-worker activation', 10000, async () => {
    const state = await session.evaluate(`navigator.serviceWorker.getRegistration().then(
      (registration) => registration?.active?.state ?? registration?.installing?.state ?? 'no worker',
    )`);
    return { ok: state === 'activated', detail: state };
  });
  await session.send('Page.reload');
  await waitFor('service-worker control', 10000, async () => ({
    ok: await session.evaluate('Boolean(navigator.serviceWorker.controller)'),
  }));
  await waitFor('toolkit loader after service-worker control', 10000, async () => ({
    ok: await session.evaluate('typeof UpegToolkitLoader === "object"'),
  }));

  const initialJs = count(num.web.js);
  const initialWasm = count(num.web.wasm);
  await session.evaluate(`UpegToolkitLoader.sync({ abiDigest: ${JSON.stringify(catalog.abi_digest)} })`);
  if (count(num.web.js) !== initialJs || count(num.web.wasm) !== initialWasm) {
    throw new Error('catalog sync eagerly downloaded a toolkit');
  }

  for (const [fixtureMode, expectedCode, expectedPhase] of [
    ['missing-fixture', 'download_failed', 'retrying'],
    ['initialization-fixture', 'toolkit_initialization_failed', 'initializing'],
    ['execution-fixture', 'toolkit_execution_failed', 'executing'],
  ]) {
    mode = fixtureMode;
    const result = await session.evaluate(`
      (async () => {
        const { catalog } = await UpegToolkitLoader.sync();
        const states = [];
        try {
          await UpegToolkitLoader.dispatch({
            catalogDigest: catalog.catalog_digest,
            toolkitId: 'num',
            toolId: 'num.hex_to_decimal',
            argsJson: '{}',
          }, (event) => states.push(event.state));
        } catch (error) {
          return { code: error.code, message: error.message, states };
        }
        return { states };
      })()
    `);
    if (result.code !== expectedCode || !result.states.includes(expectedPhase) || result.message.includes('unreachable')) {
      throw new Error(`unexpected outcome for ${fixtureMode}: ${JSON.stringify(result)}`);
    }
    if (fixtureMode !== 'execution-fixture' && result.states.includes('executing')) {
      throw new Error(`worker began execution in ${fixtureMode}`);
    }
  }
  mode = 'normal';

  const first = await session.evaluate(syncAndDispatch('num', 'num.hex_to_decimal', '{"input":"0xff"}'));
  if (JSON.parse(first.resultJson).outputs[0].value !== 255) throw new Error('num pack did not return 255');
  const guestFailure = await session.evaluate(syncAndDispatch('num', 'num.hex_to_decimal', '{'));
  const guestResult = JSON.parse(guestFailure.resultJson);
  if (guestResult.ok !== false || guestResult.error?.code !== 'invalid_args_json' ||
      typeof guestResult.error.message !== 'string' || guestResult.error.message.length === 0) {
    throw new Error('canonical guest error did not pass through the worker');
  }
  const downloadedJs = count(num.web.js);
  const downloadedWasm = count(num.web.wasm);

  mode = 'same-version-catalog-update';
  await session.evaluate(freshLoader);
  await session.evaluate(syncAndDispatch('num', 'num.hex_to_decimal', '{"input":"0xff"}'));
  if (count(num.web.js) !== downloadedJs || count(num.web.wasm) !== downloadedWasm) {
    throw new Error('unchanged pack was redownloaded after catalog update');
  }

  await session.evaluate('caches.delete("upeg-toolkit-packs-v1")');
  await session.evaluate(freshLoader);
  mode = 'tamper';
  const tampered = await session.evaluate(`
    ${syncAndDispatch('num', 'num.hex_to_decimal', '{"input":"0xff"}')}
      .then(() => 'accepted').catch((error) => String(error));
  `);
  if (!tampered.includes('integrity_failed')) throw new Error(`tampered pack was not rejected: ${tampered}`);

  mode = 'normal';
  const retry = await session.evaluate(syncAndDispatch('num', 'num.hex_to_decimal', '{"input":"0xff"}'));
  if (JSON.parse(retry.resultJson).outputs[0].value !== 255) throw new Error('retry after tamper failed');

  await checkTimeTools(session);

  const pdf = await checkPdfCompression({
    session, connection,
    fixtureRoot: fileURLToPath(new URL('../upeg-tools/tests/fixtures/pdf_compress/', import.meta.url)),
    downloadDir: join(profile, 'downloads'),
    dispatchExpression: syncAndDispatch,
  });
  await checkImageConversion({ session, dispatchExpression: syncAndDispatch });
  const mediaDownloads = [count(media.web.js), count(media.web.wasm)];
  await session.evaluate(freshLoader);
  await session.send('Network.emulateNetworkConditions', {
    offline: true,
    latency: 0,
    downloadThroughput: 0,
    uploadThroughput: 0,
  });
  // CDP's page network emulation need not cover a separate toolkit Worker.
  // Stop the origin too so cached toolkit execution cannot pass online.
  await new Promise((resolveClose) => server.close(resolveClose));
  const warmOffline = await session.evaluate(`
    (async () => {
      const synced = await UpegToolkitLoader.sync({ abiDigest: ${JSON.stringify(catalog.abi_digest)} });
      return UpegToolkitLoader.dispatch({
        catalogDigest: synced.catalog.catalog_digest,
        toolkitId: 'num', toolId: 'num.hex_to_decimal', argsJson: '{"input":"0xff"}',
      });
    })()
  `);
  if (JSON.parse(warmOffline.resultJson).outputs[0].value !== 255) {
    throw new Error('cached toolkit did not run after Worker restart while offline');
  }
  await checkCachedPdfOffline(session, catalog.abi_digest, pdf);
  if (count(media.web.js) !== mediaDownloads[0] || count(media.web.wasm) !== mediaDownloads[1]) {
    throw new Error('cached media pack was downloaded again while offline');
  }
  await new Promise((resolveListen) => server.listen(port, '127.0.0.1', resolveListen));
  await session.send('Network.emulateNetworkConditions', {
    offline: false,
    latency: 0,
    downloadThroughput: -1,
    uploadThroughput: -1,
  });

  await session.evaluate('caches.delete("upeg-toolkit-packs-v1")');
  await session.evaluate(freshLoader);
  const beforeConcurrent = [count(num.web.js), count(num.web.wasm)];
  await session.evaluate(`
    (async () => {
      const raw = await (await fetch('/toolkits/catalog.json')).json();
      const synced = await UpegToolkitLoader.sync({ abiDigest: raw.abi_digest });
      const request = { catalogDigest: synced.catalog.catalog_digest, toolkitId: 'num' };
      await Promise.all([UpegToolkitLoader.load(request), UpegToolkitLoader.load(request)]);
    })()
  `);
  if (count(num.web.js) !== beforeConcurrent[0] + 1 || count(num.web.wasm) !== beforeConcurrent[1] + 1) {
    throw new Error('concurrent toolkit loads did not share one download');
  }

  await session.evaluate(`caches.delete('upeg-toolkit-packs-v1')`);
  await session.evaluate(freshLoader);
  await session.send('Network.emulateNetworkConditions', {
    offline: true,
    latency: 0,
    downloadThroughput: 0,
    uploadThroughput: 0,
  });
  await new Promise((resolveClose) => server.close(resolveClose));
  await sleep(50);
  const offline = await session.evaluate(`
    (async () => {
      const synced = await UpegToolkitLoader.sync({ abiDigest: ${JSON.stringify(catalog.abi_digest)} });
      return UpegToolkitLoader.dispatch({
        catalogDigest: synced.catalog.catalog_digest,
        toolkitId: ${JSON.stringify(offlineToolkit.id)},
        toolId: ${JSON.stringify(offlineToolkit.tools[0].id)},
        argsJson: '{}',
      });
    })().then(() => 'accepted').catch((error) => String(error));
  `);
  if (!offline.includes('offline_download_required')) throw new Error(`offline uncached pack did not explain download need: ${offline}`);
  const shellCaches = await session.evaluate(`
    caches.keys().then(async (names) => {
      const entries = await Promise.all(names
        .filter((name) => name.startsWith('upeg-app-shell-'))
        .map(async (name) => ({ name, keys: await (await caches.open(name)).keys() })));
      return entries.flatMap((entry) => entry.keys.map((request) => request.url));
    })
  `);
  if (shellCaches.some((url) => new URL(url).pathname.startsWith('/toolkits/'))) {
    throw new Error('app-shell service-worker cache captured a toolkit artifact');
  }
  console.log('ok toolkit loader: lazy downloads, failure phases, canonical errors, integrity, concurrent loads, offline cache');
} finally {
  if (connection) connection.close();
  if (browser?.process?.exitCode === null) {
    browser.process.kill('SIGTERM');
    await new Promise((resolveExit) => browser.process.once('exit', resolveExit));
  }
  if (server.listening) server.close();
  rmSync(profile, { recursive: true, force: true, maxRetries: 3, retryDelay: 100 });
}
