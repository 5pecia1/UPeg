'use strict';

// Small main-thread facade for Dart.  The worker owns every potentially heavy
// action; this file only correlates requests and releases callers when a
// Worker is terminated or fails.
(function installUpegToolkitLoader() {
  const worker = new Worker('upeg_toolkit_loader_worker.js');
  let nextRequestId = 0;
  const pending = new Map();

  function requestError(code, message) {
    return Object.assign(new Error(`${code}: ${message}`), { code });
  }

  function failAll(message) {
    for (const { reject, failureCode } of pending.values()) {
      reject(requestError(failureCode, message));
    }
    pending.clear();
  }

  worker.addEventListener('message', (event) => {
    const message = event.data;
    const request = pending.get(message.requestId);
    if (!request) return;
    if (message.event === 'progress') {
      if (message.state === 'initializing') request.failureCode = 'toolkit_initialization_failed';
      if (message.state === 'executing') request.failureCode = 'toolkit_execution_failed';
      if (message.state === 'downloading' || message.state === 'retrying') {
        request.failureCode = 'toolkit_load_failed';
      }
      request.onProgress && request.onProgress(message);
      return;
    }
    pending.delete(message.requestId);
    if (message.event === 'done') request.resolve(message);
    else request.reject(requestError(message.code, message.message));
  });
  worker.addEventListener('error', () => failAll('Toolkit worker stopped.'));
  worker.addEventListener('messageerror', () => failAll('Toolkit worker communication failed.'));

  function request(action, payload, onProgress, timeoutMs = 60000) {
    return new Promise((resolve, reject) => {
      const requestId = ++nextRequestId;
      const timer = setTimeout(() => {
        const entry = pending.get(requestId);
        if (!pending.delete(requestId)) return;
        reject(requestError(entry.failureCode, 'Toolkit request timed out.'));
      }, timeoutMs);
      pending.set(requestId, {
        failureCode: action === 'sync' ? 'catalog_failed' : 'toolkit_unavailable',
        resolve: (value) => {
          clearTimeout(timer);
          resolve(value);
        },
        reject: (error) => {
          clearTimeout(timer);
          reject(error);
        },
        onProgress,
      });
      worker.postMessage({ requestId, action, ...payload });
    });
  }

  window.UpegToolkitLoader = Object.freeze({
    sync: ({ catalogUrl = '/toolkits/catalog.json', abiDigest = '' } = {}) =>
      request('sync', { catalogUrl, abiDigest }),
    load: ({ catalogDigest, toolkitId }, onProgress) =>
      request('load', { catalogDigest, toolkitId }, onProgress),
    dispatch: ({ catalogDigest, toolkitId, toolId, argsJson }, onProgress) =>
      request('dispatch', { catalogDigest, toolkitId, toolId, argsJson }, onProgress),
    terminate: () => {
      worker.terminate();
      failAll('Toolkit worker stopped.');
    },
  });
})();
