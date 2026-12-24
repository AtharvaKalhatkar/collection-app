// PWA Service Worker for Daily Collection App
const CACHE_NAME = 'daily-collection-pwa-1798092551';
const ENGINE_CACHE_NAME = 'daily-collection-engine-a804b261645ef8c1';
const CDN_BASE = 'https://cdn.jsdelivr.net/gh/AtharvaKalhatkar/collection-app@22701e9ffd036d752bc9870f669c40df4ab583cc';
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
    caches.open(ENGINE_CACHE_NAME).then((cache) => {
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
      const cache = await caches.open(ENGINE_CACHE_NAME);
      const cached = await cache.match(event.request);
      if (cached) return cached;
      const response = await fetchWithCdnFallback(event.request, relPath);
      if (response && response.ok) {
        cacheInBackground(event, ENGINE_CACHE_NAME, event.request, response);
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
      const cache = await caches.open(CACHE_NAME);
      const cached = await cache.match(event.request);
      if (cached) return cached;
      const response = await fetchWithCdnFallback(event.request, relPath);
      if (response && response.ok) {
        cacheInBackground(event, CACHE_NAME, event.request, response);
      }
      return response;
    })());
    return;
  }

  // 3. App shell HTML & release metadata: Network-First so new versions activate cleanly.
  if (url.origin === self.location.origin && isAppShellOrMetadataRequest(event.request, url)) {
    event.respondWith(
      fetch(event.request, { cache: 'no-store' })
        .then((networkResponse) => {
          if (networkResponse && networkResponse.status === 200 && networkResponse.type === 'basic') {
            cacheInBackground(event, CACHE_NAME, event.request, networkResponse);
          }
          return networkResponse;
        })
        .catch(() =>
          caches.match(event.request).then((cached) => {
            if (cached) return cached;
            if (event.request.mode === 'navigate') return caches.match('./index.html');
            return Response.error();
          })
        )
    );
    return;
  }
});
