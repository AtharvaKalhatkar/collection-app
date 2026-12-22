// PWA Service Worker for Daily Collection App
const CACHE_NAME = 'daily-collection-pwa-1797879815';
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
          if (key !== CACHE_NAME) {
            return caches.delete(key);
          }
        })
      );
    }).then(() => self.clients.claim())
  );
});

function isAppShellOrCodeRequest(request, url) {
  if (request.mode === 'navigate') return true;
  const p = url.pathname.toLowerCase();
  if (p.includes('/canvaskit/')) return false;
  return (
    p.endsWith('/') ||
    p.endsWith('.html') ||
    p.endsWith('.js') ||
    p.endsWith('.mjs') ||
    p.endsWith('.json')
  );
}

self.addEventListener('fetch', (event) => {
  // Pass non-GET requests directly to network
  if (event.request.method !== 'GET') return;

  const url = new URL(event.request.url);

  // Exclude Supabase API requests from local caching
  if (url.hostname.includes('supabase.co')) {
    return;
  }

  // deploy.sh assigns a fresh cache name to every release. Reuse code only
  // from this release, so a slow host cannot block every repeat visit.
  if (url.origin === self.location.origin &&
      /\.(?:js|mjs)$/.test(url.pathname) &&
      !url.pathname.includes('/canvaskit/')) {
    event.respondWith((async () => {
      const cache = await caches.open(CACHE_NAME);
      const cached = await cache.match(event.request);
      if (cached) return cached;
      const response = await fetch(event.request, { cache: 'no-cache' });
      if (response.status === 200 && response.type === 'basic') {
        // Finish storing the bundle before handing it to the application.
        // Cache failure must not prevent a successful download from opening.
        try { await cache.put(event.request, response.clone()); } catch (_) {}
      }
      return response;
    })());
    return;
  }

  // Always prefer fresh network copy for app HTML and deployment metadata
  // so deployments appear immediately without stale UI caches.
  if (url.origin === self.location.origin && isAppShellOrCodeRequest(event.request, url)) {
    event.respondWith(
      fetch(event.request, { cache: 'no-store' })
        .then((networkResponse) => {
          if (networkResponse && networkResponse.status === 200 && networkResponse.type === 'basic') {
            const copy = networkResponse.clone();
            caches.open(CACHE_NAME).then((cache) => cache.put(event.request, copy));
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

  event.respondWith(
    caches.match(event.request).then((cachedResponse) => {
      if (cachedResponse) {
        // Return cached static media/icons and refresh in background
        fetch(event.request).then((networkResponse) => {
          if (networkResponse && networkResponse.status === 200 && networkResponse.type === 'basic') {
            caches.open(CACHE_NAME).then((cache) => {
              cache.put(event.request, networkResponse);
            });
          }
        }).catch(() => {});
        return cachedResponse;
      }

      return fetch(event.request).then((response) => {
        if (!response || response.status !== 200 || response.type !== 'basic') {
          return response;
        }

        const responseToCache = response.clone();
        caches.open(CACHE_NAME).then((cache) => {
          cache.put(event.request, responseToCache);
        });

        return response;
      }).catch(() => {
        if (event.request.mode === 'navigate') {
          return caches.match('./index.html');
        }
      });
    })
  );
});
