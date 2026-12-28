// PWA Service Worker for Daily Collection App
const CACHE_NAME = 'daily-collection-pwa-v13';
const ENGINE_CACHE_NAME = 'daily-collection-engine-a804b261645ef8c1';
const CDN_BASE = '';
const PRECACHE_ASSETS = [
  './manifest.json',
  './favicon.png',
  './icons/Icon-192.png',
  './icons/Icon-512.png',
  './icons/Icon-maskable-192.png',
  './icons/Icon-maskable-512.png'
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then((cache) => {
      return cache.addAll(PRECACHE_ASSETS).catch((err) => {
        console.warn('Pre-cache asset warning:', err);
      });
    }).then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((keys) => {
      return Promise.all(
        keys.map((key) => {
          // Keep persistent CanvasKit WASM / fonts / static asset cache across app deploys
          if (key !== CACHE_NAME && !key.startsWith('daily-collection-engine-')) {
            return caches.delete(key);
          }
        })
      );
    }).then(() => self.clients.claim())
  );
});

function isAppShellOrMetadataRequest(request, url) {
  if (request.mode === 'navigate') return true;
  const p = url.pathname.toLowerCase();
  if (p.includes('/canvaskit/')) return false;
  if (p.endsWith('main.dart.js') || /\.part\.js$/.test(p)) return false;
  return (
    p.endsWith('/') ||
    p.endsWith('.html') ||
    p.endsWith('flutter_bootstrap.js') ||
    p.endsWith('flutter.js') ||
    p.endsWith('version.json') ||
    p.endsWith('manifest.json')
  );
}

function isEngineOrStaticAsset(url) {
  const p = url.pathname.toLowerCase();
  return (
    p.includes('/canvaskit/') ||
    p.includes('/assets/') ||
    p.includes('/icons/') ||
    p.endsWith('/favicon.png')
  );
}

async function fetchWithCdnFallback(request, relPath) {
  if (CDN_BASE && relPath) {
    try {
      const cdnUrl = CDN_BASE + relPath;
      const cdnRes = await fetch(cdnUrl, { mode: 'cors', cache: 'force-cache' });
      if (cdnRes && cdnRes.ok) {
        return cdnRes;
      }
    } catch (_) {}
  }
  return fetch(request);
}

function cacheInBackground(event, cacheName, request, response) {
  try {
    const copy = response.clone();
    event.waitUntil(
      caches.open(cacheName)
        .then((cache) => cache.put(request, copy))
        .catch(() => {})
    );
  } catch (_) {}
}

async function cachedResponse(cacheName, request) {
  let timer;
  try {
    return await Promise.race([
      caches.open(cacheName).then(cache => cache.match(request)),
      new Promise(resolve => { timer = setTimeout(() => resolve(null), 1500); })
    ]);
  } catch (_) { return null; }
  finally { clearTimeout(timer); }
}

function withProgress(event, response, label) {
  if (!response || !response.ok || !response.body || !event.clientId) return response;
  let received = 0, lastSent = 0;
  const client = self.clients.get(event.clientId).catch(() => null);
  const body = response.body.pipeThrough(new TransformStream({
    transform(chunk, controller) {
      received += chunk.byteLength;
      if (Date.now() - lastSent > 400) {
        lastSent = Date.now();
        const bytes = received;
        client.then(c => { if (c) c.postMessage({ type: 'APP_DOWNLOAD_PROGRESS', bytes, label }); });
      }
      controller.enqueue(chunk);
    }
  }));
  const headers = new Headers(response.headers);
  headers.delete('content-length');
  headers.delete('content-encoding');
  return new Response(body, { status: response.status, statusText: response.statusText, headers });
}

async function shellResponse(event) {
  const cached = await cachedResponse(CACHE_NAME, event.request);
  const controller = new AbortController();
  let timer;
  try {
    const response = await Promise.race([
      (async () => {
        const response = await fetch(event.request, { cache: 'no-store', signal: controller.signal });
        // Fetch resolves on headers. Also bound a stalled HTML/bootstrap body.
        if (response.ok) await response.clone().arrayBuffer();
        return response;
      })(),
      new Promise((_, reject) => {
        timer = setTimeout(() => { controller.abort(); reject(new Error('Shell timeout')); }, 6000);
      })
    ]);
    if (response && response.ok) cacheInBackground(event, CACHE_NAME, event.request, response);
    return response && response.ok ? response : (cached || response);
  } catch (_) {
    if (cached) return cached;
    if (event.request.mode === 'navigate') {
      const index = await cachedResponse(CACHE_NAME, new URL('index.html', self.registration.scope).href);
      if (index) return index;
    }
    return Response.error();
  } finally { clearTimeout(timer); }
}

self.addEventListener('fetch', (event) => {
  if (event.request.method !== 'GET') return;

  const url = new URL(event.request.url);

  // Exclude Supabase API requests from local caching
  if (url.hostname.includes('supabase.co')) {
    return;
  }

  const scopePath = new URL(self.registration.scope).pathname.replace(/\/$/, '');
  const relPath = url.pathname.startsWith(scopePath)
    ? url.pathname.slice(scopePath.length)
    : url.pathname;

  // 1. Immutable CanvasKit WASM, fonts, icons & bundled assets:
  //    Serve strictly Cache-First from ENGINE_CACHE_NAME across deploys so 5.4 MB WASM never re-downloads.
  if (url.origin === self.location.origin && isEngineOrStaticAsset(url)) {
    event.respondWith((async () => {
      const cacheName = url.pathname.includes('/canvaskit/') ? ENGINE_CACHE_NAME : CACHE_NAME;
      const cached = await cachedResponse(cacheName, event.request);
      if (cached) return cached;
      const networkResponse = await fetchWithCdnFallback(event.request, relPath);
      const response = url.pathname.includes('/canvaskit/')
        ? withProgress(event, networkResponse, 'display engine') : networkResponse;
      if (response && response.ok) {
        cacheInBackground(event, cacheName, event.request, response);
      }
      return response;
    })());
    return;
  }

  // 2. Versioned Dart/JS bundles (main.dart.js, *.part.js):
  //    Cache-First within this release; never block return response on cache.put.
  if (url.origin === self.location.origin &&
      (/\.(?:js|mjs)$/.test(url.pathname)) &&
      !isAppShellOrMetadataRequest(event.request, url)) {
    event.respondWith((async () => {
      const cached = await cachedResponse(CACHE_NAME, event.request);
      if (cached) return cached;
      const response = withProgress(event, await fetchWithCdnFallback(event.request, relPath), 'app update');
      if (response && response.ok) {
        cacheInBackground(event, CACHE_NAME, event.request, response);
      }
      return response;
    })());
    return;
  }

  // 3. App shell HTML & release metadata: Network-First so new versions activate cleanly.
  if (url.origin === self.location.origin && isAppShellOrMetadataRequest(event.request, url)) {
    event.respondWith(shellResponse(event));
    return;
  }
});
