'use strict';

// BagsakAni offline service worker (Flutter Web / PWA).
//
// What it does: keeps a copy of the app's own files (the "app shell":
// index.html, main.dart.js, the CanvasKit engine, fonts, icons and bundled
// images, plus the public versioned Firebase JS SDK and fallback fonts it
// loads from gstatic.com) so the app can still open without a connection.
//
// What it never does:
//   * touch API traffic. The Django API is on another origin
//     (bagsakani-backend.onrender.com) and is passed straight through, as are
//     Supabase Storage files, so login responses, tokens, profiles, orders,
//     chat, AI scanner results and Anita AI conversations are never stored
//     here. Same-origin /api/, /media/, /admin/ and /ws/ paths are excluded
//     too, in case the frontend and the API ever share a domain.
//   * cache anything that is not a GET, carries an Authorization header, or
//     is marked no-store / private.
//   * sync or send anything in the background, or handle push.
//
// Updates: app files are fetched network-first, so whenever the device is
// online it gets the newly deployed version and the copy is refreshed. The
// copy is only used when the network fails. Bump CACHE_VERSION when this
// file's caching rules change: old caches are deleted on activation.

const CACHE_VERSION = 'v2';
const CACHE_PREFIX = 'bagsakani-';
const SHELL_CACHE = `${CACHE_PREFIX}shell-${CACHE_VERSION}`;
const LIBRARY_CACHE = `${CACHE_PREFIX}libraries-${CACHE_VERSION}`;

// Fetched when the worker installs, so the shell is there even for files the
// first visit loaded before this worker was in control.
const CORE_FILES = [
  './',
  'index.html',
  'offline.html',
  'flutter_bootstrap.js',
  'main.dart.js',
  'manifest.json',
  'favicon.png',
  'icons/Icon-192.png',
  'icons/Icon-512.png',
  'assets/AssetManifest.bin',
  'assets/AssetManifest.bin.json',
  'assets/FontManifest.json',
  'assets/fonts/MaterialIcons-Regular.otf',
];

// Paths on this origin that are data, not app files.
const EXCLUDED_PREFIXES = ['/api/', '/media/', '/admin/', '/ws/', '/static/'];

// App file types worth keeping.
const SHELL_FILE = /\.(?:html|js|mjs|wasm|json|bin|frag|otf|ttf|woff2?|png|jpe?g|webp|gif|svg|ico)$/i;

// Public, versioned library files the web app loads from Google's CDN:
// Flutter's fallback fonts (characters the bundled fonts lack) and the
// Firebase JS SDK that firebase_core needs before the app can start. Their
// URLs contain a version, so a saved copy never goes stale.
const PUBLIC_LIBRARIES = [
  { origin: 'https://fonts.gstatic.com', path: '/s/' },
  { origin: 'https://www.gstatic.com', path: '/firebasejs/' },
];

function scopePath() {
  return new URL(self.registration.scope).pathname;
}

function isShellRequest(url) {
  if (url.origin !== self.location.origin) return false;
  const path = url.pathname;
  const scope = scopePath();
  if (!path.startsWith(scope)) return false;
  const relative = '/' + path.slice(scope.length);
  if (EXCLUDED_PREFIXES.some((prefix) => relative.startsWith(prefix))) return false;
  if (path.endsWith('/bagsakani_sw.js') || path.endsWith('/flutter_service_worker.js')) return false;
  return path === scope || SHELL_FILE.test(path);
}

function isLibraryRequest(url) {
  return PUBLIC_LIBRARIES.some((lib) => url.origin === lib.origin && url.pathname.startsWith(lib.path));
}

function cacheable(request, response) {
  if (!response) return false;
  if (request.headers.has('Authorization')) return false;
  const cacheControl = response.headers.get('Cache-Control') || '';
  if (/no-store|private/i.test(cacheControl)) return false;
  // Opaque (no-cors) copies could not answer the CORS requests that load
  // these files, and their contents cannot be checked.
  if (response.type === 'opaque') return false;
  return response.ok && response.status === 200;
}

// Cache keys ignore the query string Flutter sometimes adds for cache busting.
function cacheKey(url) {
  const key = new URL(url);
  key.search = '';
  key.hash = '';
  return key.href;
}

self.addEventListener('install', (event) => {
  event.waitUntil(
    (async () => {
      const cache = await caches.open(SHELL_CACHE);
      // One missing file must not stop the worker from installing.
      await Promise.allSettled(
        CORE_FILES.map(async (file) => {
          const request = new Request(new URL(file, self.registration.scope), { cache: 'reload' });
          const response = await fetch(request);
          if (cacheable(request, response)) await cache.put(cacheKey(request.url), response);
        }),
      );
      // Network-first means a new version can take over at once safely.
      await self.skipWaiting();
    })(),
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      const names = await caches.keys();
      await Promise.all(
        names
          .filter((name) => name.startsWith(CACHE_PREFIX) && name !== SHELL_CACHE && name !== LIBRARY_CACHE)
          .map((name) => caches.delete(name)),
      );
      await self.clients.claim();
    })(),
  );
});

async function networkFirst(request) {
  const cache = await caches.open(SHELL_CACHE);
  try {
    const response = await fetch(new Request(request, { cache: 'no-cache' }));
    if (cacheable(request, response)) {
      cache.put(cacheKey(request.url), response.clone());
    }
    return response;
  } catch (error) {
    const cached = await cache.match(cacheKey(request.url));
    if (cached) return cached;
    throw error;
  }
}

// Page loads: the live index.html when online, the saved one when offline,
// and a plain offline page if the app was never saved on this device.
async function navigate(request) {
  try {
    return await networkFirst(request);
  } catch (_) {
    const cache = await caches.open(SHELL_CACHE);
    const scope = self.registration.scope;
    return (
      (await cache.match(cacheKey(new URL('index.html', scope).href))) ||
      (await cache.match(cacheKey(scope))) ||
      (await cache.match(cacheKey(new URL('offline.html', scope).href))) ||
      new Response('BagsakAni is offline.', {
        status: 503,
        headers: { 'Content-Type': 'text/plain; charset=utf-8' },
      })
    );
  }
}

async function cacheFirstLibrary(request) {
  const cache = await caches.open(LIBRARY_CACHE);
  const cached = await cache.match(request.url);
  if (cached) return cached;
  const response = await fetch(request);
  if (cacheable(request, response)) cache.put(request.url, response.clone());
  return response;
}

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);

  if (request.mode === 'navigate' && url.origin === self.location.origin) {
    event.respondWith(navigate(request));
    return;
  }
  if (isShellRequest(url)) {
    event.respondWith(networkFirst(request));
    return;
  }
  if (isLibraryRequest(url)) {
    event.respondWith(cacheFirstLibrary(request));
  }
  // Everything else (the API, Supabase Storage, maps, Firebase...) is left
  // to the browser untouched.
});

// The page sends the files it loaded before this worker took control (on the
// very first visit), so they are kept too. Only URLs that pass the same
// rules as above are fetched; anything else in the list is ignored.
self.addEventListener('message', (event) => {
  const data = event.data;
  if (!data || data.type !== 'BAGSAKANI_CACHE_URLS' || !Array.isArray(data.urls)) return;
  event.waitUntil(
    (async () => {
      const shell = await caches.open(SHELL_CACHE);
      const libraries = await caches.open(LIBRARY_CACHE);
      await Promise.allSettled(
        data.urls.slice(0, 300).map(async (raw) => {
          let url;
          try {
            url = new URL(raw, self.registration.scope);
          } catch (_) {
            return;
          }
          const isLibrary = isLibraryRequest(url);
          if (!isLibrary && !isShellRequest(url)) return;
          const cache = isLibrary ? libraries : shell;
          const key = isLibrary ? url.href : cacheKey(url.href);
          if (await cache.match(key)) return;
          const request = new Request(url.href);
          const response = await fetch(request);
          if (cacheable(request, response)) await cache.put(key, response);
        }),
      );
    })(),
  );
});
