// Exercise the direct-tool loading contract without waiting for a Flutter build.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const source = readFileSync(new URL('../flutter_app/web/upeg_tool_entry.js', import.meta.url), 'utf8');
function page(language = 'en') {
  const classes = new Set();
  const listeners = new Map();
  const timers = new Map();
  const frames = [];
  const introduction = { hidden: false };
  let message;
  let next = 0;
  const window = { addEventListener: (name, fn) => listeners.set(name, fn) };
  const document = {
    documentElement: { classList: { add: c => classes.add(c), remove: c => classes.delete(c) } },
    getElementById: id => id === 'app-introduction' ? introduction : null,
    createElement: () => ({ setAttribute() {}, remove() { message = undefined; } }),
    body: { appendChild: node => { message = node; } },
  };
  vm.runInNewContext(source, {
    window, document, navigator: { language },
    setTimeout: (fn, ms) => { const id = ++next; timers.set(id, { fn, ms }); return id; },
    clearTimeout: id => timers.delete(id),
    requestAnimationFrame: fn => frames.push(fn),
  });
  return {
    classes, introduction, timers, frames,
    get message() { return message; },
    fire: (name, event = {}) => listeners.get(name)(event),
    timer: ms => [...timers.values()].find(t => t.ms === ms).fn(),
  };
}
const ready = page('ko-KR');
assert(ready.classes.has('upeg-tool-loading'));
assert.equal(ready.message, undefined);
ready.timer(1000);
assert.match(ready.message.textContent, /도구/);
ready.fire('upeg-tool-ready');
assert(ready.classes.has('upeg-tool-loading'));
ready.frames.shift()();
ready.frames.shift()();
assert(!ready.classes.has('upeg-tool-loading'));
assert(ready.introduction.hidden);
assert.equal(ready.message, undefined);
assert.equal(ready.timers.size, 0);
const failure = page();
failure.timer(30000);
assert(!failure.classes.has('upeg-tool-loading'));
assert(failure.classes.has('upeg-tool-failed'));
assert(!failure.introduction.hidden);
failure.fire('upeg-tool-ready');
failure.frames.shift()();
failure.frames.shift()();
assert(failure.introduction.hidden);
assert(!failure.classes.has('upeg-tool-failed'));
const error = page();
error.fire('error', { target: { src: 'https://example.com/main.dart.js' } });
assert(error.classes.has('upeg-tool-failed'));
console.log('direct tool entry smoke passed');

// The root page installs its cover in the head, before the body can paint.
const homeHtml = readFileSync(new URL('../flutter_app/web/index.html', import.meta.url), 'utf8');
const homeScript = [...homeHtml.matchAll(/<script>([\s\S]*?)<\/script>/g)]
  .map(match => match[1]).find(script => script.includes('upeg-home-loading'));
assert(homeScript);
assert(homeHtml.indexOf(homeScript) < homeHtml.indexOf('<body>'));
assert.match(homeHtml, /<main id="app-introduction">[\s\S]*?<a href="\/tools\/">/);
assert.match(homeHtml, /#upeg-home-loader\s*\{\s*display:\s*none;/);
assert.match(homeHtml, /<div id="upeg-home-loader" role="status"[^>]*>/);
const bootstrap = readFileSync(new URL('../flutter_app/web/flutter_bootstrap.js', import.meta.url), 'utf8')
  .replace('{{flutter_js}}', '')
  .replace('{{flutter_build_config}}', '')
  .replace('{{flutter_service_worker_version}}', 'null');

function homePage() {
  const classes = new Set();
  const listeners = new Map();
  const timers = new Map();
  const frames = [];
  const introduction = { hidden: false };
  const loader = {};
  let next = 0;
  const window = {
    addEventListener(name, fn, options) {
      const entries = listeners.get(name) || [];
      entries.push({ fn, once: options?.once });
      listeners.set(name, entries);
    },
  };
  const document = {
    baseURI: 'https://example.com/',
    documentElement: { classList: { add: c => classes.add(c), remove: c => classes.delete(c) } },
    getElementById: id => id === 'app-introduction' ? introduction : id === 'upeg-home-loader' ? loader : null,
    querySelector: () => null,
  };
  const context = {
    window, document, navigator: {}, URL, console,
    _flutter: { loader: { load() {} } },
    setTimeout: (fn, ms) => { const id = ++next; timers.set(id, { fn, ms }); return id; },
    clearTimeout: id => timers.delete(id),
    requestAnimationFrame: fn => frames.push(fn),
  };
  vm.runInNewContext(homeScript, context);
  vm.runInNewContext(bootstrap, context);
  return {
    classes, introduction, frames,
    fire(name, event = {}) {
      for (const entry of [...(listeners.get(name) || [])]) {
        if (entry.once) listeners.set(name, listeners.get(name).filter(item => item !== entry));
        entry.fn(event);
      }
    },
    timeout() {
      const timer = [...timers.values()].find(item => item.ms === 30000);
      assert(timer);
      timer.fn();
    },
    paint() { assert(frames.length); frames.shift()(); },
  };
}
const home = homePage();
assert(home.classes.has('upeg-home-loading'));
assert(!home.introduction.hidden);
home.fire('flutter-first-frame');
assert(home.classes.has('upeg-home-loading'));
assert(!home.introduction.hidden);
home.fire('upeg-home-ready');
home.fire('upeg-home-ready');
assert.equal(home.frames.length, 1);
home.paint();
assert(home.classes.has('upeg-home-loading'));
home.paint();
assert(!home.classes.has('upeg-home-loading'));
assert(home.introduction.hidden);
home.fire('upeg-home-error');
assert(!home.classes.has('upeg-home-failed'));
for (const signal of ['upeg-home-error', 'timeout', 'resource-error', 'unhandledrejection']) {
  const failed = homePage();
  if (signal === 'timeout') failed.timeout();
  else if (signal === 'resource-error') failed.fire('error', { target: { src: 'https://example.com/main.dart.js' } });
  else failed.fire(signal);
  assert(!failed.classes.has('upeg-home-loading'), signal);
  assert(failed.classes.has('upeg-home-failed'), signal);
  assert(!failed.introduction.hidden, signal);
  failed.fire('flutter-first-frame');
  assert(!failed.introduction.hidden, signal);
  failed.fire('upeg-home-ready');
  failed.paint();
  failed.paint();
  assert(!failed.classes.has('upeg-home-failed'), signal);
  assert(failed.introduction.hidden, signal);
}
console.log('home entry smoke passed');
