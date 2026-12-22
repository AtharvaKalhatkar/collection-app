const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const source = fs.readFileSync('web/sw.js', 'utf8');
function worker({ cached, network, failWrite = false } = {}) {
  const handlers = {}, requests = [], writes = [], opened = [];
  const response = { status: 200, type: 'basic', clone() { return this; } };
  vm.runInNewContext(source, {
    self: { location: { origin: 'https://example.test' }, addEventListener: (n, f) => handlers[n] = f },
    URL, Response, console,
    caches: {
      open: async name => { opened.push(name); return {
        match: async () => cached,
        put: async (...args) => { if (failWrite) throw Error('quota'); writes.push(args); }
      }; },
      match: async () => { throw Error('Must not read an older deployment cache'); }
    },
    fetch: async (...args) => { requests.push(args); return network ? network() : response; }
  });
  return { requests, writes, opened, response, request(path, mode = 'cors') {
    let result;
    handlers.fetch({ request: { method: 'GET', url: 'https://example.test/collection-app/' + path, mode }, respondWith: p => result = p });
    return result;
  }};
}
test('cached application code opens without waiting for a stalled host', async () => {
  for (const path of ['main.dart.js', 'flutter_bootstrap.js']) {
    const cached = { body: 'current release' };
    const w = worker({ cached, network: () => new Promise(() => {}) });
    assert.equal(await w.request(path), cached);
    assert.equal(w.requests.length, 0);
    assert.equal(w.opened[0], 'daily-collection-pwa-v12');
  }
});
test('empty release cache downloads and stores its own code', async () => {
  const w = worker();
  assert.equal(await w.request('main.dart.js'), w.response);
  assert.equal(w.requests.length, 1);
  assert.equal(w.writes.length, 1);
});
test('storage quota failure does not block startup', async () => {
  const w = worker({ failWrite: true });
  assert.equal(await w.request('main.dart.js'), w.response);
});
test('HTML and deployment metadata still check the network', async () => {
  for (const path of ['index.html', 'version.json?ts=123']) {
    const w = worker({ cached: { body: 'old' } });
    assert.equal(await w.request(path), w.response);
    assert.equal(w.requests[0][1].cache, 'no-store');
  }
});
test('retry message does not diagnose network speed', () => {
  const html = fs.readFileSync('web/index.html', 'utf8');
  assert.ok(html.includes('Retry opening app'));
  assert.ok(!html.includes('Slow network?'));
});
test('service worker updates do not wait for the stalled application load', () => {
  const html = fs.readFileSync('web/index.html', 'utf8');
  assert.ok(!html.includes("window.addEventListener('load'"));
  const start = html.indexOf("if ('serviceWorker' in navigator)");
  assert.ok(start >= 0);
  assert.ok(html.indexOf("navigator.serviceWorker.register('sw.js'", start) > start);
});
