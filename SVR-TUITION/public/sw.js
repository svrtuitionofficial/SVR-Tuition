/// <reference lib="webworker" />

const SW_ENV_TAG = (() => {
  try {
    return new URL(self.location.href).searchParams.get('env') === 'staging' ? '-staging' : '';
  } catch {
    return '';
  }
})();
const SW_VERSION = 'v12';
const SHELL_CACHE = `svr-shell${SW_ENV_TAG}-${SW_VERSION}`;
const RUNTIME_CACHE = `svr-runtime${SW_ENV_TAG}-${SW_VERSION}`;
const API_CACHE = `svr-api${SW_ENV_TAG}-${SW_VERSION}`;
const NAVIGATION_CACHE = `svr-pages${SW_ENV_TAG}-${SW_VERSION}`;
const ALL_CACHES = [SHELL_CACHE, RUNTIME_CACHE, API_CACHE, NAVIGATION_CACHE];

const API_CACHE_OPT_IN_HEADER = 'x-sw-cache';
const API_CACHE_OPT_IN_VALUE = 'public-swr';

// Assets to cache on install
const STATIC_ASSETS = [
  '/',
  '/manifest.json',
  '/icon-192.png',
  '/icon-512.png',
];

const RUNTIME_ASSET_EXTENSIONS = new Set([
  'js',
  'css',
  'woff',
  'woff2',
  'ttf',
  'svg',
  'png',
  'jpg',
  'jpeg',
  'webp',
  'gif',
  'ico',
]);

const NAVIGATION_CACHE_PREFIXES = ['/student', '/tutor', '/admin'];

const SAFE_API_READ_PREFIXES = [
  '/api/student/question-papers',
];

const SENSITIVE_API_PREFIXES = [
  '/api/auth',
  '/api/admin',
  '/api/payments',
  '/api/push',
  '/api/notifications',
  '/api/chat',
  '/api/files',
  '/api/drive',
  '/api/student',
  '/api/tutor',
  '/api/test-submissions',
];

function isSameOrigin(url) {
  return url.origin === self.location.origin;
}

function isRuntimeAssetRequest(url) {
  if (url.pathname.startsWith('/_next/static/')) return true;
  if (url.pathname.startsWith('/_next/image')) return true;

  const lastDot = url.pathname.lastIndexOf('.');
  if (lastDot === -1) return false;

  const extension = url.pathname.slice(lastDot + 1).toLowerCase();
  return RUNTIME_ASSET_EXTENSIONS.has(extension);
}

function isCacheableNavigation(url) {
  if (url.pathname.startsWith('/auth/')) return false;
  if (url.pathname === '/login' || url.pathname === '/signup') return false;

  return NAVIGATION_CACHE_PREFIXES.some((prefix) => (
    url.pathname === prefix || url.pathname.startsWith(`${prefix}/`)
  ));
}

function getNavigationCacheKey(url) {
  return `${url.origin}${url.pathname}`;
}

function isHtmlNavigationResponse(response) {
  const contentType = response.headers.get('content-type') || '';
  return contentType.includes('text/html');
}

async function rememberNavigation(cache, request, response) {
  if (!response || !response.ok || !isHtmlNavigationResponse(response)) {
    return;
  }

  const requestUrl = new URL(request.url);
  const responseUrl = new URL(response.url || request.url);
  if (!isCacheableNavigation(requestUrl) || response.redirected || responseUrl.href !== requestUrl.href) {
    return;
  }

  if (forbidsStorage(response)) {
    await cache.delete(request);
    if (requestUrl.search) await cache.delete(getNavigationCacheKey(requestUrl));
    return;
  }
  if (requestUrl.search) await cache.put(getNavigationCacheKey(requestUrl), response.clone());
  await cache.put(request, response);
}

async function getOfflineNavigationFallback(request) {
  const url = new URL(request.url);
  if (isCacheableNavigation(url)) {
    const navigationCache = await caches.open(NAVIGATION_CACHE).catch(() => null);
    const cachedResponse = await navigationCache?.match(request).catch(() => null) ||
      await navigationCache?.match(getNavigationCacheKey(url)).catch(() => null);
    if (cachedResponse) return cachedResponse;
  }

  return new Response(`<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Connection unavailable | SVR Tuition</title>
<style>
  :root { color-scheme: light dark; font: 1rem/1.5 system-ui, sans-serif; }
  body { margin: 0; min-height: 100svh; display: grid; place-items: center; padding: 1.5rem; box-sizing: border-box; }
  main { max-width: 28rem; }
  a { display: inline-block; padding: .6rem 1rem; border: 1px solid; border-radius: .5rem; }
</style>
<main>
  <h1>Connection unavailable</h1>
  <p>This page needs a connection. Reconnect to the internet and try again.</p>
  <a href="">Try again</a>
</main>
</html>`, {
    status: 503,
    statusText: 'Offline',
    headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' },
  });
}

function isExplicitSafeApiReadPath(pathname) {
  return SAFE_API_READ_PREFIXES.some((prefix) => (
    pathname === prefix || pathname.startsWith(`${prefix}/`)
  ));
}

function isSafeApiReadRequest(request, url) {
  if (!url.pathname.startsWith('/api/')) return false;
  if (request.method !== 'GET') return false;
  if (url.pathname.startsWith('/api/cron/')) return false;
  if (
    SENSITIVE_API_PREFIXES.some((prefix) => url.pathname.startsWith(prefix)) &&
    !isExplicitSafeApiReadPath(url.pathname)
  ) {
    return false;
  }
  return true;
}

function forbidsStorage(response) {
  const control = response.headers.get('cache-control') || '';
  return /(?:^|,)\s*(?:private|no-store|no-cache)\b/i.test(control);
}

function shouldCacheApiResponse(response) {
  if (!response.ok || forbidsStorage(response)) return false;
  const optIn = (response.headers.get(API_CACHE_OPT_IN_HEADER) || '').toLowerCase();
  return optIn === API_CACHE_OPT_IN_VALUE || /(?:^|,)\s*public\b/i.test(response.headers.get('cache-control') || '');
}

// Keep the worker alive for refreshes and writes without blocking response delivery.
// Cache Storage is optional (quota, private browsing, eviction).
async function cachedRead(event, request, cacheName, immutable = false) {
  const api = cacheName === API_CACHE;
  const cache = await caches.open(cacheName).catch(() => null);
  const hit = cache && await cache.match(request).catch(() => null);
  if (immutable && hit) return hit;

  const network = fetch(request).then(response => {
    if (cache) {
      // Clone BEFORE returning the response to the browser so body consumption cannot race with cache.put().
      const copy = response.ok && !(api ? !shouldCacheApiResponse(response) : forbidsStorage(response))
        ? response.clone()
        : null;
      const write = copy
        ? cache.put(request, copy)
        : cache.delete(request);
      event.waitUntil(write.catch(() => {}));
    }
    return response;
  });
  if (hit) {
    event.waitUntil(network.catch(() => {}));
    return hit;
  }
  try {
    return await network;
  } catch {
    return api
      ? new Response(JSON.stringify({ error: 'Offline' }), {
          status: 503, headers: { 'Content-Type': 'application/json' },
        })
      : new Response('Offline', { status: 503, statusText: 'Offline' });
  }
}

async function networkFirstNavigation(event, request) {
  let response;
  try {
    const preloadResponse = await event.preloadResponse?.catch(() => null);
    response = preloadResponse || await fetch(request);
  } catch (error) {
    return getOfflineNavigationFallback(request);
  }

  if (isCacheableNavigation(new URL(request.url))) {
    // Clone before handing the body to the browser.
    const copy = response.clone();
    event.waitUntil(caches.open(NAVIGATION_CACHE)
      .then(cache => rememberNavigation(cache, request, copy)).catch(() => {}));
  }
  return response;
}

// Install event - cache static assets
self.addEventListener('install', (event) => {
  event.waitUntil(
    (async () => {
      const shellCache = await caches.open(SHELL_CACHE);
      // Cache static assets without failing install when an optional asset is unavailable.
      await Promise.all(
        STATIC_ASSETS.map(async (asset) => {
          try {
            await shellCache.add(asset);
          } catch (error) {
            console.warn('SW: failed to precache asset', asset, error);
          }
        })
      );
      // Activate updates immediately so installed PWAs do not stay on stale offline logic.
      await self.skipWaiting();
    })()
  );
});

// Activate event - clean up old caches
self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      // Delete only stale caches belonging to this environment tag (prevents staging/prod cross-wipe on shared origins).
      const cacheNames = await caches.keys();
      const envCachePattern = SW_ENV_TAG
        ? /^svr-(shell|runtime|api|pages)-staging-v\d+$/
        : /^svr-(shell|runtime|api|pages)-v\d+$/;
      await Promise.all(
        cacheNames
          .filter((name) => envCachePattern.test(name) && !ALL_CACHES.includes(name))
          .map((name) => caches.delete(name))
      );
      if (self.registration.navigationPreload) {
        try {
          await self.registration.navigationPreload.enable();
        } catch (error) {
          console.warn('SW: navigation preload failed to enable', error);
        }
      }
      // Take control of all pages
      await self.clients.claim();
    })()
  );
});

// Allow the page to trigger a waiting service worker to activate.
self.addEventListener('message', (event) => {
  if (event.data && event.data.type === 'SKIP_WAITING') {
    event.waitUntil(self.skipWaiting());
  }

  if (event.data && event.data.type === 'CACHE_CURRENT_ROUTE' && event.data.url) {
    event.waitUntil(
      (async () => {
        const routeUrl = new URL(event.data.url, self.location.origin);
        if (!isSameOrigin(routeUrl) || !isCacheableNavigation(routeUrl)) return;

        try {
          const request = new Request(routeUrl.href, {
            credentials: 'include',
            headers: { Accept: 'text/html' },
          });
          const cache = await caches.open(NAVIGATION_CACHE);
          const response = await fetch(request);
          await rememberNavigation(cache, request, response);
        } catch (error) {
          console.warn('SW: failed to cache current route', routeUrl.pathname, error);
        }
      })()
    );
  }
});

// Fetch event - runtime assets/API use stale-while-revalidate; navigations stay network-first.
self.addEventListener('fetch', (event) => {
  const { request } = event;

  // Skip non-GET requests
  if (request.method !== 'GET') return;

  const url = new URL(request.url);

  // Skip cross-origin requests
  if (!isSameOrigin(url)) return;

  // Skip auth routes and Vercel telemetry/insights requests
  if (url.pathname.startsWith('/auth/') || url.pathname.startsWith('/_vercel/')) return;

  if (request.headers.get('authorization') || ['token', 'key', 'code'].some(k => url.searchParams.has(k))) return;

  if (url.pathname === '/_next/image') {
    const raw = url.searchParams.get('url') || '/';
    if (!URL.canParse(raw, url.origin)) return;
    const source = new URL(raw, url.origin);
    if (source.searchParams.has('token') || source.pathname.startsWith('/api/')) return;
  }

  // Classify API URLs before extensions: a protected attachment may end in .png.
  if (url.pathname.startsWith('/api/')) {
    if (isSafeApiReadRequest(request, url)) event.respondWith(cachedRead(event, request, API_CACHE));
    return;
  }

  if (isRuntimeAssetRequest(url)) {
    event.respondWith(cachedRead(event, request, RUNTIME_CACHE, url.pathname.startsWith('/_next/static/')));
    return;
  }

  if (request.mode !== 'navigate') {
    return;
  }

  event.respondWith(networkFirstNavigation(event, request));
});

// Push notification event
self.addEventListener('push', (event) => {
  if (!event.data) return;

  let data = {};

  try {
    data = event.data.json();
  } catch {
    data = {
      title: 'SVR Tuition',
      body: event.data.text() || 'You have a new notification',
    };
  }

  const targetUrl = data.url || data.data?.url || '/';

  const options = {
    body: data.body || 'You have a new notification',
    icon: '/icon-192.png',
    badge: '/badge-72.png',
    vibrate: [100, 50, 100],
    data: {
      ...(data.data || {}),
      url: targetUrl,
      timestamp: Date.now(),
    },
    actions: data.actions || [
      { action: 'open', title: 'Open' },
      { action: 'dismiss', title: 'Dismiss' },
    ],
    tag: data.tag || 'svr-tuition',
    renotify: data.renotify || false,
    requireInteraction: data.requireInteraction || false,
  };

  event.waitUntil(
    self.registration.showNotification(data.title || 'SVR Tuition', options)
  );
});

// Notification click event
self.addEventListener('notificationclick', (event) => {
  event.notification.close();

  if (event.action === 'dismiss') {
    return;
  }

  const rawUrl = event.notification.data?.url || '/';
  const targetUrl = new URL(rawUrl, self.location.origin).href;

  event.waitUntil(
    (async () => {
      // Check if a window is already open
      const windowClients = await self.clients.matchAll({
        type: 'window',
        includeUncontrolled: true,
      });

      // Focus existing window or open new one
      for (const client of windowClients) {
        if (client.url.startsWith(self.location.origin) && 'focus' in client) {
          await client.focus();
          if ('navigate' in client) {
            return client.navigate(targetUrl).catch(() => self.clients.openWindow?.(targetUrl));
          }
          return client;
        }
      }

      // Open new window
      if (self.clients.openWindow) {
        return self.clients.openWindow(targetUrl);
      }
    })()
  );
});

// Delegate Background Sync replay to the canonical foreground queue (`svr-offline` + `src/lib/offline-queue.ts`)
// so ownerId scoping, navigator.locks serialization, 401 halt, and 429 retry semantics are never bypassed.
// Existing legacy SVRTuitionOffline browser DB data is left untouched (non-destructive).
self.addEventListener('sync', (event) => {
  if (
    event.tag === 'sync-offline-queue' ||
    event.tag.startsWith('sync-attendance-') ||
    event.tag.startsWith('sync-messages-') ||
    event.tag.startsWith('sync-homework-') ||
    event.tag.startsWith('sync-payment-')
  ) {
    event.waitUntil(notifyClientsToFlushOfflineQueue());
  }
});

async function notifyClientsToFlushOfflineQueue() {
  const clients = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  for (const client of clients) {
    client.postMessage({ type: 'FLUSH_OFFLINE_QUEUE' });
  }
}
