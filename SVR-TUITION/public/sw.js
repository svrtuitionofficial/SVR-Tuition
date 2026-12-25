/// <reference lib="webworker" />

const SW_ENV_TAG = (() => {
  try {
    return new URL(self.location.href).searchParams.get('env') === 'staging' ? '-staging' : '';
  } catch {
    return '';
  }
})();
const SW_VERSION = 'v11';
const SHELL_CACHE = `svr-shell${SW_ENV_TAG}-${SW_VERSION}`;
const RUNTIME_CACHE = `svr-runtime${SW_ENV_TAG}-${SW_VERSION}`;
const API_CACHE = `svr-api${SW_ENV_TAG}-${SW_VERSION}`;
const NAVIGATION_CACHE = `svr-pages${SW_ENV_TAG}-${SW_VERSION}`;
const IDB_NAME = `SVRTuitionOffline${SW_ENV_TAG}`;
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

const NAVIGATION_CACHE_PREFIXES = ['/student', '/tutor', '/parent', '/admin'];

const SAFE_API_READ_PREFIXES = [
  '/api/notifications/unread',
  '/api/student/chat/tutors',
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

  const network = fetch(request);
  if (cache) {
    event.waitUntil(network.then(response => {
      if (api ? !shouldCacheApiResponse(response) : forbidsStorage(response)) return cache.delete(request);
      if (response.ok) return cache.put(request, response.clone());
    }).catch(() => {}));
  }
  if (hit) return hit;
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
      // Delete old caches
      const cacheNames = await caches.keys();
      await Promise.all(
        cacheNames
          .filter((name) => /^svr-(shell|runtime|api|pages)-(staging-)?v\d+$/.test(name) && !ALL_CACHES.includes(name))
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

// Background sync for offline actions with retries
self.addEventListener('sync', (event) => {
  console.log('SW: sync event triggered with tag:', event.tag);

  if (event.tag === 'sync-offline-queue') {
    event.waitUntil(syncOfflineQueue());
  } else if (event.tag.startsWith('sync-attendance-')) {
    event.waitUntil(syncOfflineQueue());
  } else if (event.tag.startsWith('sync-messages-')) {
    event.waitUntil(syncOfflineQueue());
  } else if (event.tag.startsWith('sync-homework-')) {
    event.waitUntil(syncOfflineQueue());
  } else if (event.tag.startsWith('sync-payment-')) {
    event.waitUntil(syncOfflineQueue());
  }
});

// Periodic background sync for notifications and messages
self.addEventListener('periodicsync', (event) => {
  console.log('SW: periodic sync event triggered with tag:', event.tag);

  if (event.tag === 'fetch-notifications') {
    event.waitUntil(fetchNotifications());
  } else if (event.tag === 'fetch-messages') {
    event.waitUntil(fetchMessages());
  }
});

// Main sync handler that processes offline queue
async function syncOfflineQueue() {
  try {
    const db = await openIndexedDB();
    const queue = await getAllPendingData(db, 'offlineQueue') || [];

    if (queue.length === 0) {
      console.log('SW: offline queue is empty');
      return;
    }

    console.log(`SW: processing ${queue.length} queued requests`);

    for (const entry of queue) {
      await retryQueuedRequest(db, entry);
    }
  } catch (error) {
    console.error('SW: failed to sync offline queue:', error);
    throw error;
  }
}

// Retry a single queued request with exponential backoff
async function retryQueuedRequest(db, entry) {
  const maxRetries = 5;
  const baseDelay = 1000; // 1 second

  try {
    const fetchOptions = {
      method: entry.method || 'POST',
      headers: entry.headers || { 'Content-Type': 'application/json' },
      credentials: entry.credentials || 'include',
    };

    if (entry.body) {
      fetchOptions.body = entry.body;
    }

    const response = await fetch(entry.url, fetchOptions);

    if (response.ok) {
      console.log(`SW: successfully synced request ${entry.id}`);
      await deletePendingData(db, 'offlineQueue', entry.id);
    } else if (response.status === 401) {
      return;
    } else if (response.status >= 400 && response.status < 500) {
      // Don't retry client errors
      console.warn(`SW: client error for ${entry.id}, removing from queue:`, response.status);
      await deletePendingData(db, 'offlineQueue', entry.id);
    } else {
      // Server error or other retriable status
      throw new Error(`HTTP ${response.status}`);
    }
  } catch (error) {
    const retryCount = entry.retryCount || 0;

    if (retryCount < maxRetries) {
      const delay = baseDelay * Math.pow(2, retryCount); // Exponential backoff
      const newEntry = {
        ...entry,
        retryCount: retryCount + 1,
        lastError: error instanceof Error ? error.message : String(error),
        lastRetry: Date.now(),
      };

      console.log(`SW: queued request ${entry.id} will retry (attempt ${retryCount + 1}/${maxRetries}) after ${delay}ms`);
      await updatePendingData(db, 'offlineQueue', newEntry);

      // Schedule retry
      if (self.registration.sync) {
        try {
          await self.registration.sync.register(`sync-retry-${Date.now()}`);
        } catch (syncError) {
          console.warn('SW: failed to schedule sync retry:', syncError);
        }
      }
    } else {
      // Dead letter the request
      console.error(`SW: request ${entry.id} exceeded max retries, removing from queue`);
      const deadLetter = {
        ...entry,
        status: 'dead-lettered',
        deadLetteredAt: Date.now(),
      };
      await updatePendingData(db, 'offlineQueue', deadLetter);
    }
  }
}

// Fetch new notifications and store in cache
async function fetchNotifications() {
  try {
    const response = await fetch('/api/notifications/unread', {
      method: 'GET',
      credentials: 'include',
      headers: { 'Accept': 'application/json' },
    });

    if (response.ok) {
      const notifications = await response.json();
      console.log(`SW: fetched ${notifications.length || 0} new notifications`);

      // Store in IndexedDB for later display
      const db = await openIndexedDB();
      if (db && notifications && Array.isArray(notifications)) {
        for (const notif of notifications) {
          await savePendingData(db, 'cachedNotifications', notif);
        }
      }

      // Show notification to user if available
      if (notifications && notifications.length > 0) {
        await showNotificationBatch(notifications);
      }
    } else {
      console.warn('SW: failed to fetch notifications:', response.status);
    }
  } catch (error) {
    console.error('SW: periodic notification fetch failed:', error);
  }
}

// Fetch new messages and store in cache
async function fetchMessages() {
  try {
    const response = await fetch('/api/student/chat/tutors', {
      method: 'GET',
      credentials: 'include',
      headers: { 'Accept': 'application/json' },
    });

    if (response.ok) {
      const messages = await response.json();
      console.log(`SW: fetched new messages`);

      // Store in IndexedDB for later display
      const db = await openIndexedDB();
      if (db && messages) {
        await savePendingData(db, 'cachedMessages', messages);
      }
    } else {
      console.warn('SW: failed to fetch messages:', response.status);
    }
  } catch (error) {
    console.error('SW: periodic message fetch failed:', error);
  }
}

// Show batch notification
async function showNotificationBatch(notifications) {
  if (notifications.length === 0) return;

  const title = 'New Notifications';
  const body = notifications.length === 1
    ? notifications[0].title || 'You have 1 new notification'
    : `You have ${notifications.length} new notifications`;

  try {
    await self.registration.showNotification(title, {
      body,
      icon: '/icon-192.png',
      badge: '/badge-72.png',
      tag: 'svr-batch-notifications',
      data: { notifications },
    });
  } catch (error) {
    console.warn('SW: failed to show notification batch:', error);
  }
}

// IndexedDB helpers
function openIndexedDB() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(IDB_NAME, 1);

    request.onerror = () => reject(request.error);
    request.onsuccess = () => resolve(request.result);

    request.onupgradeneeded = () => {
      const db = request.result;
      if (!db.objectStoreNames.contains('offlineQueue')) {
        db.createObjectStore('offlineQueue', { keyPath: 'id' });
      }
      if (!db.objectStoreNames.contains('pendingAttendance')) {
        db.createObjectStore('pendingAttendance', { keyPath: 'id', autoIncrement: true });
      }
      if (!db.objectStoreNames.contains('pendingMessages')) {
        db.createObjectStore('pendingMessages', { keyPath: 'id', autoIncrement: true });
      }
      if (!db.objectStoreNames.contains('cachedNotifications')) {
        db.createObjectStore('cachedNotifications', { keyPath: 'id' });
      }
      if (!db.objectStoreNames.contains('cachedMessages')) {
        db.createObjectStore('cachedMessages', { keyPath: 'id' });
      }
    };
  });
}

function getAllPendingData(db, storeName) {
  return new Promise((resolve, reject) => {
    const transaction = db.transaction(storeName, 'readonly');
    const store = transaction.objectStore(storeName);
    const request = store.getAll();

    request.onerror = () => reject(request.error);
    request.onsuccess = () => resolve(request.result);
  });
}

function savePendingData(db, storeName, data) {
  return new Promise((resolve, reject) => {
    const transaction = db.transaction(storeName, 'readwrite');
    const store = transaction.objectStore(storeName);
    const request = store.put(data);

    request.onerror = () => reject(request.error);
    request.onsuccess = () => resolve();
  });
}

function updatePendingData(db, storeName, data) {
  return new Promise((resolve, reject) => {
    const transaction = db.transaction(storeName, 'readwrite');
    const store = transaction.objectStore(storeName);
    const request = store.put(data);

    request.onerror = () => reject(request.error);
    request.onsuccess = () => resolve();
  });
}

function deletePendingData(db, storeName, id) {
  return new Promise((resolve, reject) => {
    const transaction = db.transaction(storeName, 'readwrite');
    const store = transaction.objectStore(storeName);
    const request = store.delete(id);

    request.onerror = () => reject(request.error);
    request.onsuccess = () => resolve();
  });
}
