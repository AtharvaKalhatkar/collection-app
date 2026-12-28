// Private recovery copies. Never expose backup data through public object URLs.
const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'Content-Type,x-staff-auth', 'Access-Control-Allow-Methods': 'GET,POST,OPTIONS', 'Cache-Control': 'no-store' };
const tables = ['routes', 'shops', 'pending_bills', 'collections', 'app_users'];
const reply = (data, status = 200) => Response.json(data, { status, headers: cors });
const hash = async bytes => [...new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))].map(v => v.toString(16).padStart(2, '0')).join('');
function headers(env) { return { apikey: env.SUPABASE_ANON_KEY, Authorization: `Bearer ${env.SUPABASE_ANON_KEY}` }; }
async function getJson(url, env, fetcher, options = {}) {
  const r = await fetcher(url, { ...options, headers: { ...headers(env), ...options.headers } });
  if (!r.ok) throw new Error(`Cloud database unavailable (${r.status}).`);
  return r.json();
}
async function admin(request, env, fetcher) {
  let a;
  try {
    const raw = request.headers.get('x-staff-auth') || '';
    if (raw.length > 4096) throw Error();
    a = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(raw), c => c.charCodeAt(0))));
  } catch { throw Object.assign(Error('Please log in again.'), { status: 401 }); }
  if (!/^[\w-]{1,150}$/.test(a?.id || '') || typeof a.password !== 'string' || !a.password) throw Object.assign(Error('Invalid login.'), { status: 401 });
  const u = new URL('/rest/v1/app_users', env.SUPABASE_URL);
  u.searchParams.set('id', `eq.${a.id}`); u.searchParams.set('select', 'id,role,password,isActive');
  const [user] = await getJson(u, env, fetcher);
  if (!user || user.isActive !== true || user.password?.split(':::')[0] !== a.password) throw Object.assign(Error('Please log in again.'), { status: 401 });
  if (String(user.role).toLowerCase().replaceAll('_', '') !== 'superadmin') throw Object.assign(Error('Only Super Admin can access full backups.'), { status: 403 });
  return user.id;
}
async function listAll(bucket, prefix = '') {
  const all = []; let cursor;
  do {
    const page = await bucket.list({ prefix, cursor, include: ['customMetadata', 'httpMetadata'] });
    all.push(...page.objects); cursor = page.truncated ? page.cursor : undefined;
  } while (cursor);
  return all;
}
export async function mediaManifest(env, fetcher = fetch) {
  const assets = [];
  for (const [store, bucket] of [['photos', env.PHOTOS], ['fuel', env.FUEL]]) {
    for (const o of await listAll(bucket)) {
      assets.push({ store, key: o.key, size: o.size, etag: o.etag, customMetadata: o.customMetadata || {}, contentType: o.httpMetadata?.contentType || 'application/octet-stream' });
    }
  }
  // Legacy photos may still be in Supabase rather than R2.
  const dirs = [''];
  while (dirs.length) {
    const prefix = dirs.shift(); let offset = 0;
    while (true) {
      const page = await getJson(`${env.SUPABASE_URL}/storage/v1/object/list/product-images`, env, fetcher, {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ prefix, limit: 100, offset, sortBy: { column: 'name', order: 'asc' } }),
      });
      if (!Array.isArray(page)) throw Error('Could not enumerate legacy photos.');
      for (const o of page) {
        const key = prefix ? `${prefix}/${o.name}` : o.name;
        if (o.id == null) dirs.push(key);
        else assets.push({ store: 'legacy', key, size: o.metadata?.size || 0, etag: `${o.id}-${o.updated_at}`, contentType: o.metadata?.mimetype || 'application/octet-stream', customMetadata: {} });
      }
      if (page.length < 100) break;
      offset += page.length;
    }
  }
  return assets;
}
function validAsset(a) {
  return a && ['photos', 'fuel', 'legacy'].includes(a.store) && typeof a.key === 'string' && a.key.length > 0 && a.key.length < 1024 && !a.key.split('/').includes('..');
}
async function assetBody(a, env, fetcher) {
  if (!validAsset(a)) throw Error('Invalid photo reference.');
  if (a.store === 'legacy') {
    const r = await fetcher(`${env.SUPABASE_URL}/storage/v1/object/product-images/${a.key.split('/').map(encodeURIComponent).join('/')}`, { headers: headers(env) });
    if (!r.ok) throw Error('Could not read a legacy photo.');
    return r.body;
  }
  const object = await (a.store === 'fuel' ? env.FUEL : env.PHOTOS).get(a.key);
  if (!object) throw Error('A photo changed during backup. Please retry.');
  if (a.etag && object.etag !== a.etag) throw Error('A photo changed during backup. Please retry.');
  return object.body;
}
export async function serverSnapshot(env, fetcher = fetch, now = new Date()) {
  const data = {};
  for (const table of tables) {
    data[table] = []; let offset = 0;
    while (true) {
      const u = new URL(`/rest/v1/${table}`, env.SUPABASE_URL);
      u.searchParams.set('select', '*'); u.searchParams.set('order', 'id.asc'); u.searchParams.set('offset', offset); u.searchParams.set('limit', '500');
      const page = await getJson(u, env, fetcher);
      if (!Array.isArray(page)) throw Error(`Invalid ${table} response.`);
      data[table].push(...page);
      if (page.length < 500) break;
      offset += page.length;
    }
  }
  const assets = await mediaManifest(env, fetcher);
  const existing = new Set((await listAll(env.BACKUPS, 'media/')).map(o => o.key));
  for (const a of assets) {
    a.backupKey = `media/${await hash(new TextEncoder().encode(`${a.store}:${a.key}:${a.etag}`))}`;
    if (!existing.has(a.backupKey)) {
      await env.BACKUPS.put(a.backupKey, await assetBody(a, env, fetcher), { httpMetadata: { contentType: a.contentType } });
    }
  }
  const snapshot = { format: 'purva_server_snapshot_v1', createdAt: now.toISOString(), tables: data, assets };
  const key = `server/${now.toISOString().replaceAll(':', '-')}.json`;
  await env.BACKUPS.put(key, JSON.stringify(snapshot), { httpMetadata: { contentType: 'application/json' } });
  // Publish only after every table and photo succeeded. A failed run preserves last good snapshot.
  // An older, slower run must not overwrite the pointer from a newer run.
  for (let attempt = 0; attempt < 5; attempt++) {
    const current = await env.BACKUPS.get('server-latest.json');
    if (current && (await current.json()).createdAt >= snapshot.createdAt) break;
    const published = await env.BACKUPS.put('server-latest.json', JSON.stringify({ key, createdAt: snapshot.createdAt, assets: assets.length }), {
      onlyIf: current ? { etagMatches: current.etag } : { etagDoesNotMatch: '*' },
    });
    if (published) break;
  }
  // Keep every recovery snapshot. No automatic deletion or retention cleanup.
  return { key, createdAt: snapshot.createdAt, assets: assets.length };
}
export async function handle(request, env, fetcher = fetch) {
  if (request.method === 'OPTIONS') return new Response(null, { headers: cors });
  const u = new URL(request.url);
  if (u.pathname === '/health') return reply({ ok: Boolean(env.BACKUPS && env.PHOTOS && env.FUEL), automaticInterval: 'hourly' });
  try {
    const userId = await admin(request, env, fetcher);
    if (u.pathname === '/snapshots' && request.method === 'POST') {
      const raw = await request.text();
      if (raw.length > 25 * 1024 * 1024) return reply({ error: 'Backup is too large.' }, 413);
      const parsed = JSON.parse(raw);
      if (parsed.format !== 'purva_erp_offline_vault_v1' || !parsed.entries || !Object.keys(parsed.entries).length) return reply({ error: 'Invalid backup format.' }, 400);
      const createdAt = new Date().toISOString();
      const key = `devices/${createdAt.replaceAll(':', '-')}_${crypto.randomUUID()}.json`;
      const checksum = await hash(new TextEncoder().encode(raw));
      await env.BACKUPS.put(key, raw, { customMetadata: { createdAt, userId, checksum }, httpMetadata: { contentType: 'application/json' } });
      return reply({ key, createdAt, checksum });
    }
    if (u.pathname === '/snapshots' && request.method === 'GET') {
      const snapshots = (await listAll(env.BACKUPS, 'devices/')).sort((a,b) => b.key.localeCompare(a.key)).slice(0, 50).map(o => ({ key: o.key, size: o.size, ...o.customMetadata }));
      const latest = await env.BACKUPS.get('server-latest.json');
      return reply({ snapshots, server: latest ? await latest.json() : null });
    }
    if (u.pathname === '/snapshot' && request.method === 'GET') {
      const key = u.searchParams.get('key') || '';
      if (!/^devices\/[\w.:-]+\.json$/.test(key)) return reply({ error: 'Invalid backup.' }, 400);
      const o = await env.BACKUPS.get(key);
      return o ? new Response(o.body, { headers: { ...cors, 'Content-Type': 'application/json' } }) : reply({ error: 'Backup not found.' }, 404);
    }
    if (u.pathname === '/server-backup' && request.method === 'POST') return reply(await serverSnapshot(env, fetcher));
    if (u.pathname === '/media' && request.method === 'GET') return reply({ assets: await mediaManifest(env, fetcher) });
    if (u.pathname === '/media/read' && request.method === 'POST') {
      const a = await request.json();
      return new Response(await assetBody(a, env, fetcher), { headers: { ...cors, 'Content-Type': 'application/octet-stream' } });
    }
    // Restoring cleared software must never overwrite newer cloud photos or fuel tombstones.
    if (u.pathname === '/media/restore' && request.method === 'POST') {
      const form = await request.formData();
      const a = JSON.parse(form.get('asset'));
      const file = form.get('file');
      if (!validAsset(a) || !file || file.size > 25 * 1024 * 1024) return reply({ error: 'Invalid photo.' }, 400);
      const bytes = await file.arrayBuffer();
      if (await hash(bytes) !== a.sha256) return reply({ error: 'Photo checksum failed.' }, 400);
      if (a.store === 'legacy') {
        const url = `${env.SUPABASE_URL}/storage/v1/object/product-images/${a.key.split('/').map(encodeURIComponent).join('/')}`;
        const exists = await fetcher(url, { method: 'HEAD', headers: headers(env) });
        if (exists.status === 404 || exists.status === 400) {
          const r = await fetcher(url, { method: 'POST', headers: { ...headers(env), 'Content-Type': a.contentType }, body: bytes });
          if (!r.ok && r.status !== 409) throw Error('Could not restore legacy photo.');
        } else if (!exists.ok) throw Error('Could not check legacy photo.');
      } else {
        const bucket = a.store === 'fuel' ? env.FUEL : env.PHOTOS;
        if (a.store === 'fuel' && a.key.startsWith('entries/') && await bucket.head(a.key.replace('entries/', 'deleted/').replace(/\.jpg$/, ''))) return reply({ ok: true, skipped: 'deleted' });
        if (!await bucket.head(a.key)) await bucket.put(a.key, bytes, { onlyIf: { etagDoesNotMatch: '*' }, customMetadata: a.customMetadata || {}, httpMetadata: { contentType: a.contentType } });
      }
      return reply({ ok: true });
    }
    return reply({ error: 'Not found.' }, 404);
  } catch (e) { return reply({ error: e.status ? e.message : 'Backup could not complete. Nothing was marked successful; please retry.' }, e.status || 500); }
}
export default {
  fetch: (request, env) => handle(request, env),
  scheduled: (_controller, env, ctx) => ctx.waitUntil(serverSnapshot(env)),
};
