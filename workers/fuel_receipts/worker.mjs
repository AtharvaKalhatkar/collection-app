// Fuel evidence stays in a separate, private bucket. No public object route.
const MAX_PHOTO_BYTES = 4 * 1024 * 1024;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, DELETE, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, x-staff-auth',
  'Cache-Control': 'no-store, private',
  'X-Content-Type-Options': 'nosniff',
};
class ApiError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}
const json = (data, status = 200) => new Response(JSON.stringify(data), {
  status, headers: { ...cors, 'Content-Type': 'application/json' },
});
export const indiaDate = (date) => new Date(new Date(date).getTime() + 19800000).toISOString().slice(0, 10);
function validDate(value) {
  return /^\d{4}-\d{2}-\d{2}$/.test(value || '') &&
    Number.isFinite(Date.parse(value)) && new Date(value).toISOString().slice(0, 10) === value;
}
async function rows(env, id, fetcher) {
  const url = new URL('/rest/v1/app_users', env.SUPABASE_URL);
  url.search = new URLSearchParams({ id: `eq.${id}`, select: 'id,name,role,password,isActive', limit: '1' });
  const res = await fetcher(url, {
    headers: { apikey: env.SUPABASE_ANON_KEY, Authorization: `Bearer ${env.SUPABASE_ANON_KEY}` },
    signal: AbortSignal.timeout(10000),
  });
  if (!res.ok) throw new ApiError(503, 'Could not verify staff access. Please retry.');
  return res.json();
}
async function authenticate(request, env, fetcher) {
  let auth;
  try {
    const encoded = request.headers.get('x-staff-auth') || '';
    if (encoded.length > 4096) throw new Error();
    auth = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(encoded), c => c.charCodeAt(0))));
  } catch { throw new ApiError(401, 'Please log in again.'); }
  if (typeof auth.id !== 'string' || !/^[\w-]{1,150}$/.test(auth.id) ||
      typeof auth.password !== 'string' || !auth.password) {
    throw new ApiError(401, 'Please log in again.');
  }
  const [user] = await rows(env, auth.id, fetcher);
  if (!user || user.isActive !== true || typeof user.password !== 'string' ||
      user.password.split(':::')[0] !== auth.password) {
    throw new ApiError(401, 'Your login is no longer valid. Please log in again.');
  }
  const role = String(user.role).toLowerCase().replace('_', '');
  if (!['driver', 'superadmin'].includes(role)) throw new ApiError(403, 'This feature is only for drivers and Super Admin.');
  return { id: user.id, name: user.name, role };
}
async function vehicles(env, fetcher, user, now) {
  if (user.role !== 'driver') return [];
  const today = indiaDate(now);
  let latestDay = '', selected = new Set();
  // Dispatch records are the existing office vehicle assignments. Never fall
  // back to the fleet or match by display name (staff names can be duplicated).
  for (let offset = 0; ; offset += 500) {
    const url = new URL('/rest/v1/app_users', env.SUPABASE_URL);
    url.search = new URLSearchParams({ role: 'eq.delivery_dispatch',
      phone: `eq.${user.id}`, isActive: 'eq.true', select: 'password',
      order: 'id.asc', limit: '500', offset: String(offset) });
    const res = await fetcher(url, {
      headers: { apikey: env.SUPABASE_ANON_KEY, Authorization: `Bearer ${env.SUPABASE_ANON_KEY}` },
      signal: AbortSignal.timeout(10000),
    });
    if (!res.ok) throw new ApiError(503, 'Could not load your assigned vehicle. Please retry.');
    const page = await res.json();
    for (const row of page) {
      let d;
      try { d = JSON.parse(row.password); } catch { continue; }
      const day = String(d.dispatchDate || '').slice(0, 10);
      if (d.driverId !== user.id || !validDate(day) || day > today || day < latestDay) continue;
      if (day > latestDay) { latestDay = day; selected = new Set(); }
      // Keep today's vehicle available after delivery, including the return trip.
      if (['assigned', 'delivered', 'delivered_paid', 'delivered_pending'].includes(d.status) &&
          typeof d.vehicleNo === 'string' && d.vehicleNo.trim()) selected.add(d.vehicleNo.trim());
    }
    if (page.length < 500) break;
  }
  return [...selected].sort();
}
const decodeEntry = (obj) => JSON.parse(obj.customMetadata.entry);
function validateEntry(input, user, now) {
  if (!input || typeof input !== 'object') throw new ApiError(400, 'Invalid fuel entry.');
  const captured = new Date(input.capturedAt);
  const gpsAt = new Date(input.locationCapturedAt);
  if (!UUID.test(input.id || '') || !Number.isFinite(captured.getTime()) ||
      captured.getTime() > now.getTime() + 60000 || now.getTime() - captured.getTime() > 86400000) {
    throw new ApiError(400, 'Take a new photo before uploading.');
  }
  if (!['CNG', 'Petrol'].includes(input.fuelType) || !Number.isSafeInteger(input.amountPaise) ||
      input.amountPaise <= 0 || input.amountPaise > 100000000) {
    throw new ApiError(400, 'Select CNG or Petrol and enter a valid amount.');
  }
  if (![input.latitude, input.longitude, input.accuracy].every(Number.isFinite) ||
      Math.abs(input.latitude) > 90 || Math.abs(input.longitude) > 180 ||
      input.accuracy < 0 || input.accuracy > 150 || !Number.isFinite(gpsAt.getTime()) ||
      Math.abs(gpsAt.getTime() - captured.getTime()) > 120000) {
    throw new ApiError(400, 'A fresh, accurate GPS location is required. Please retake the photo outdoors.');
  }
  const pumpName = typeof input.pumpName === 'string' ? input.pumpName.trim() : '';
  // Optional legacy metadata; drivers no longer enter a station name.
  if (pumpName.length > 120) throw new ApiError(400, 'Pump name must be at most 120 characters.');
  return {
    id: input.id, date: indiaDate(captured), driverId: user.id, driverName: String(user.name).split(':::')[0].slice(0, 80),
    vehicleNumber: String(input.vehicleNumber || '').trim(), fuelType: input.fuelType,
    amountPaise: input.amountPaise, capturedAt: captured.toISOString(),
    locationCapturedAt: gpsAt.toISOString(), latitude: input.latitude, longitude: input.longitude,
    accuracy: input.accuracy, pumpName,
    address: String(input.address || '').trim().slice(0, 180), uploadedAt: now.toISOString(),
  };
}

export async function handle(request, env, fetcher = fetch, now = new Date()) {
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  const url = new URL(request.url);
  if (url.pathname === '/health' && request.method === 'GET') {
    return json({ ok: Boolean(env.FUEL_BUCKET && env.SUPABASE_URL && env.SUPABASE_ANON_KEY) });
  }
  try {
    if (!env.FUEL_BUCKET || !env.SUPABASE_URL || !env.SUPABASE_ANON_KEY) {
      throw new ApiError(503, 'Fuel uploads are not configured yet.');
    }
    const user = await authenticate(request, env, fetcher);
    if (url.pathname === '/vehicles' && request.method === 'GET') return json({ vehicles: await vehicles(env, fetcher, user, now) });
    if (url.pathname === '/entries' && request.method === 'POST') {
      if (user.role !== 'driver') throw new ApiError(403, 'Only a driver can submit a fuel entry.');
      if (Number(request.headers.get('content-length') || 0) > MAX_PHOTO_BYTES + 16000) {
        throw new ApiError(413, 'Photo is too large. Please retake it.');
      }
      const form = await request.formData();
      const metadata = form.get('entry');
      if (typeof metadata !== 'string' || metadata.length > 8000) throw new ApiError(400, 'Invalid fuel entry.');
      let input;
      try { input = JSON.parse(metadata); } catch { throw new ApiError(400, 'Invalid fuel entry.'); }
      const entry = validateEntry(input, user, now);
      const photo = form.get('photo');
      if (!photo || typeof photo.arrayBuffer !== 'function' || photo.size < 4 || photo.size > MAX_PHOTO_BYTES) {
        throw new ApiError(400, 'A camera photo is required (maximum 4 MB).');
      }
      const bytes = new Uint8Array(await photo.arrayBuffer());
      if (bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff) throw new ApiError(400, 'Upload a valid JPEG photo.');
      const key = `entries/${entry.date}/${entry.id}.jpg`;
      if (await env.FUEL_BUCKET.head(`deleted/${entry.date}/${entry.id}`)) {
        throw new ApiError(409, 'This entry was removed by Super Admin.');
      }
      const fingerprint = Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256', bytes)))
        .map(x => x.toString(16).padStart(2, '0')).join('');
      const sameSubmission = (old) => {
        const previous = decodeEntry(old);
        const { uploadedAt: _a, ...before } = previous;
        const { uploadedAt: _b, ...next } = entry;
        return JSON.stringify(before) === JSON.stringify(next) && old.customMetadata.photoHash === fingerprint;
      };
      let existing = await env.FUEL_BUCKET.head(key);
      if (existing) {
        if (!sameSubmission(existing)) throw new ApiError(409, 'This submission is already saved. Open a new entry to record another refill.');
        return json({ ok: true, id: entry.id, date: entry.date });
      }
      if (!(await vehicles(env, fetcher, user, now)).includes(entry.vehicleNumber)) throw new ApiError(400, 'This vehicle is not assigned to you. Refresh your assigned vehicle and retry.');
      const saved = await env.FUEL_BUCKET.put(key, bytes, {
        onlyIf: { etagDoesNotMatch: '*' },
        httpMetadata: { contentType: 'image/jpeg', cacheControl: 'no-store, private' },
        customMetadata: { entry: JSON.stringify(entry), photoHash: fingerprint },
      });
      if (!saved) {
        existing = await env.FUEL_BUCKET.head(key);
        if (!existing || !sameSubmission(existing)) throw new ApiError(409, 'Submission conflict. Please retry.');
      }
      // A delete that raced this upload still takes precedence.
      if (await env.FUEL_BUCKET.head(`deleted/${entry.date}/${entry.id}`)) {
        await env.FUEL_BUCKET.delete(key);
        throw new ApiError(409, 'This entry was removed by Super Admin.');
      }
      return json({ ok: true, id: entry.id, date: entry.date }, 201);
    }
    // These checks apply to every read/delete, including direct photo URLs.
    if (user.role !== 'superadmin') throw new ApiError(403, 'Only Super Admin can view or delete fuel entries.');
    if (url.pathname === '/entries' && request.method === 'GET') {
      const date = url.searchParams.get('date') || indiaDate(now);
      if (!validDate(date)) throw new ApiError(400, 'Select a valid date.');
      const page = await env.FUEL_BUCKET.list({
        prefix: `entries/${date}/`, include: ['customMetadata'], limit: 200,
        ...(url.searchParams.get('cursor') ? { cursor: url.searchParams.get('cursor') } : {}),
      });
      return json({ entries: page.objects.map(decodeEntry), cursor: page.truncated ? page.cursor : null });
    }
    const match = url.pathname.match(/^\/entries\/(\d{4}-\d{2}-\d{2})\/([^/]+)(\/photo)?$/);
    if (!match || !validDate(match[1]) || !UUID.test(match[2])) throw new ApiError(404, 'Entry not found.');
    const key = `entries/${match[1]}/${match[2]}.jpg`;
    if (request.method === 'DELETE' && !match[3]) {
      await env.FUEL_BUCKET.put(`deleted/${match[1]}/${match[2]}`, JSON.stringify({ deletedBy: user.id, deletedAt: now.toISOString() }));
      await env.FUEL_BUCKET.delete(key);
      return json({ ok: true });
    }
    if (request.method === 'GET' && match[3]) {
      if (await env.FUEL_BUCKET.head(`deleted/${match[1]}/${match[2]}`)) throw new ApiError(404, 'Entry not found.');
      const object = await env.FUEL_BUCKET.get(key);
      if (!object) throw new ApiError(404, 'Entry not found.');
      return new Response(object.body, { headers: { ...cors, 'Content-Type': 'image/jpeg' } });
    }
    throw new ApiError(405, 'Method not allowed.');
  } catch (error) {
    return json({ error: error instanceof ApiError ? error.message : 'Fuel service is unavailable. Your upload can be retried.' }, error.status || 503);
  }
}
export default { fetch: (request, env) => handle(request, env) };
