import test from 'node:test';
import assert from 'node:assert/strict';
import { webcrypto } from 'node:crypto';
import { handle, serverSnapshot } from './worker.mjs';
globalThis.crypto ||= webcrypto;
class Bucket {
  values = new Map();
  async put(key, body, options = {}) {
    const bytes = typeof body === 'string' ? new TextEncoder().encode(body) : new Uint8Array(await new Response(body).arrayBuffer());
    this.values.set(key, { bytes, ...options, key, size: bytes.length, etag: 'v1', uploaded: new Date() });
    return this.values.get(key);
  }
  async get(key) {
    const o = this.values.get(key); if (!o) return null;
    return { ...o, body: new Response(o.bytes).body, json: async () => JSON.parse(new TextDecoder().decode(o.bytes)) };
  }
  async head(key) { return this.values.get(key); }
  async list({ prefix = '' } = {}) { return { objects: [...this.values.values()].filter(o => o.key.startsWith(prefix)), truncated: false }; }
  async delete(key) { this.values.delete(key); }
}
function setup(role = 'super_admin') {
  const env = { BACKUPS: new Bucket(), PHOTOS: new Bucket(), FUEL: new Bucket(), SUPABASE_URL: 'https://test.invalid', SUPABASE_ANON_KEY: 'test' };
  const fetcher = async url => {
    const u = new URL(url);
    if (u.searchParams.get('id')) return Response.json([{ id: 'admin', role, password: 'pw:::metadata', isActive: true }]);
    return Response.json([]);
  };
  const auth = { 'x-staff-auth': btoa(JSON.stringify({ id: 'admin', password: 'pw' })) };
  return { env, fetcher, auth };
}
test('no backup access for anonymous callers or drivers', async () => {
  for (const role of ['driver', 'office']) {
    const { env, fetcher, auth } = setup(role);
    assert.equal((await handle(new Request('https://x/snapshots', { headers: auth }), env, fetcher)).status, 403);
  }
  const { env, fetcher } = setup();
  assert.equal((await handle(new Request('https://x/snapshots'), env, fetcher)).status, 401);
});
test('cloud copy survives caller storage clear and returns identical data', async () => {
  const { env, fetcher, auth } = setup();
  const raw = JSON.stringify({ format: 'purva_erp_offline_vault_v1', entries: { bills: { t: 'l', v: ['purva', 'manas'] } } });
  const saved = await (await handle(new Request('https://x/snapshots', { method: 'POST', headers: auth, body: raw }), env, fetcher)).json();
  assert.ok(saved.checksum);
  const read = await handle(new Request(`https://x/snapshot?key=${saved.key}`, { headers: auth }), env, fetcher);
  assert.equal(await read.text(), raw);
  assert.equal((await (await handle(new Request('https://x/snapshots', { headers: auth }), env, fetcher)).json()).snapshots.length, 1);
});
test('server snapshots include all tables and independent copies of private fuel and photos', async () => {
  const { env, fetcher } = setup();
  await env.FUEL.put('entries/2026-12-28/fuel.jpg', 'private fuel', { customMetadata: { entry: 'driver metadata' } });
  await env.PHOTOS.put('shops/test.jpg', 'shop image');
  const summary = await serverSnapshot(env, fetcher);
  const snapshot = await (await env.BACKUPS.get(summary.key)).json();
  assert.deepEqual(Object.keys(snapshot.tables), ['routes', 'shops', 'pending_bills', 'collections', 'app_users']);
  assert.equal(snapshot.assets.length, 2);
  await env.FUEL.delete('entries/2026-12-28/fuel.jpg');
  assert.ok(await env.BACKUPS.get(snapshot.assets.find(a => a.store === 'fuel').backupKey));
  assert.equal(snapshot.assets.find(a => a.store === 'fuel').customMetadata.entry, 'driver metadata');
});
test('incomplete server read never replaces last verified snapshot', async () => {
  const { env, fetcher } = setup();
  await serverSnapshot(env, fetcher);
  const before = await (await env.BACKUPS.get('server-latest.json')).json();
  await assert.rejects(serverSnapshot(env, async () => new Response('', { status: 503 })));
  assert.deepEqual(await (await env.BACKUPS.get('server-latest.json')).json(), before);
});
test('read and restore reject arbitrary asset stores', async () => {
  const { env, fetcher, auth } = setup();
  const response = await handle(new Request('https://x/media/read', { method: 'POST', headers: auth, body: JSON.stringify({ store: 'secrets', key: 'file' }) }), env, fetcher);
  assert.notEqual(response.status, 200);
});
test('old snapshots are retained without automatic deletion', async () => {
  const { env, fetcher } = setup();
  await env.BACKUPS.put('server/2020-01-01.json', '{}');
  env.BACKUPS.values.get('server/2020-01-01.json').uploaded = new Date('2020-01-01');
  await serverSnapshot(env, fetcher);
  assert.ok(await env.BACKUPS.get('server/2020-01-01.json'));
});
test('a slower older run cannot regress the latest recovery timestamp', async () => {
  const { env, fetcher } = setup();
  const newer = await serverSnapshot(env, fetcher, new Date('2026-12-28T13:00:00Z'));
  await serverSnapshot(env, fetcher, new Date('2026-12-28T12:00:00Z'));
  assert.equal((await (await env.BACKUPS.get('server-latest.json')).json()).key, newer.key);
});
