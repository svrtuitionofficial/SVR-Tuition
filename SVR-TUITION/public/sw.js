/// <reference lib="webworker" />

const SW_VERSION = 'v5';
const SHELL_CACHE = `svr-shell-${SW_VERSION}`;
const RUNTIME_CACHE = `svr-runtime-${SW_VERSION}`;
const API_CACHE = `svr-api-${SW_VERSION}`;
const NAVIGATION_CACHE = `svr-pages-${SW_VERSION}`;
const ALL_CACHES = [SHELL_CACHE, RUNTIME_CACHE, API_CACHE, NAVIGATION_CACHE];

const OFFLINE_FALLBACK_URL = '/offline';
const LAST_NAVIGATION_URL = '/__svr-last-navigation';
const API_CACHE_OPT_IN_HEADER = 'x-sw-cache';
const API_CACHE_OPT_IN_VALUE = 'public-swr';

// Assets to cache on install
const STATIC_ASSETS = [
  '/',
  '/offline',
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
  if (!isCacheableNavigation(requestUrl) && !isCacheableNavigation(responseUrl)) {
    return;
  }

  await cache.put(request, response.clone());
  await cache.put(getNavigationCacheKey(requestUrl), response.clone());
  await cache.put(LAST_NAVIGATION_URL, new Response(getNavigationCacheKey(requestUrl), {
    headers: { 'Content-Type': 'text/plain' },
  }));
}

async function getLastCachedNavigation(cache) {
  const lastRouteResponse = await cache.match(LAST_NAVIGATION_URL);
  if (lastRouteResponse) {
    const lastRouteUrl = await lastRouteResponse.text().catch(() => '');
    if (lastRouteUrl) {
      const cached = await cache.match(lastRouteUrl);
      if (cached) {
        return cached;
      }
    }
  }

  const requests = await cache.keys();
  for (let index = requests.length - 1; index >= 0; index -= 1) {
    const cachedRequest = requests[index];
    const url = new URL(cachedRequest.url);
    if (isCacheableNavigation(url)) {
      const cached = await cache.match(cachedRequest);
      if (cached) {
        return cached;
      }
    }
  }

  return null;
}

async function getOfflineNavigationFallback(request) {
  const navigationCache = await caches.open(NAVIGATION_CACHE);
  const cachedResponse =
    await navigationCache.match(request, { ignoreSearch: true }) ||
    await navigationCache.match(getNavigationCacheKey(new URL(request.url)));

  if (cachedResponse) {
    return cachedResponse;
  }

  const lastCachedNavigation = await getLastCachedNavigation(navigationCache);
  if (lastCachedNavigation) {
    return lastCachedNavigation;
  }

  const shellFallback = await caches.match('/');
  if (shellFallback) {
    return shellFallback;
  }

  const offlineFallback = await caches.match(OFFLINE_FALLBACK_URL);
  if (offlineFallback) {
    return offlineFallback;
  }

  return new Response('Offline', { status: 503, statusText: 'Offline' });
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
  if (request.headers.get('authorization')) return false;

  // Never cache tokenized URLs even when they are GET.
  if (url.searchParams.has('token') || url.searchParams.has('code') || url.searchParams.has('key')) {
    return false;
  }

  return true;
}

function shouldCacheApiResponse(response) {
  if (!response.ok) return false;

  const explicitOptIn = (response.headers.get(API_CACHE_OPT_IN_HEADER) || '').toLowerCase();
  if (explicitOptIn === API_CACHE_OPT_IN_VALUE) return true;

  const cacheControl = (response.headers.get('cache-control') || '').toLowerCase();
  if (!cacheControl.includes('public')) return false;
  if (cacheControl.includes('private') || cacheControl.includes('no-store') || cacheControl.includes('no-cache')) {
    return false;
  }

  return true;
}

async function staleWhileRevalidate(event, request, cacheName) {
  const cache = await caches.open(cacheName);
  const cachedResponse = await cache.match(request);

  const networkPromise = fetch(request)
    .then(async (networkResponse) => {
      if (networkResponse.ok) {
        await cache.put(request, networkResponse.clone());
      }
      return networkResponse;
    })
    .catch(() => null);

  if (cachedResponse) {
    event.waitUntil(networkPromise);
    return cachedResponse;
  }

  const networkResponse = await networkPromise;
  if (networkResponse) {
    return networkResponse;
  }

  if (request.mode === 'navigate') {
    const offlineFallback = await caches.match(OFFLINE_FALLBACK_URL);
    if (offlineFallback) {
      return offlineFallback;
    }
  }

  return new Response('Offline', { status: 503, statusText: 'Offline' });
}

async function staleWhileRevalidateApi(event, request) {
  const cache = await caches.open(API_CACHE);
  const cachedResponse = await cache.match(request);

  const networkPromise = fetch(request)
    .then(async (networkResponse) => {
      if (shouldCacheApiResponse(networkResponse)) {
        await cache.put(request, networkResponse.clone());
      } else {
        await cache.delete(request);
      }

      return networkResponse;
    })
    .catch(() => null);

  if (cachedResponse) {
    event.waitUntil(networkPromise);
    return cachedResponse;
  }

  const networkResponse = await networkPromise;
  if (networkResponse) {
    return networkResponse;
  }

  return new Response(JSON.stringify({ error: 'Offline' }), {
    status: 503,
    headers: { 'Content-Type': 'application/json' },
  });
}

async function staleWhileRevalidateNavigation(event, request) {
  const cache = await caches.open(NAVIGATION_CACHE);
  const cachedResponse =
    await cache.match(request, { ignoreSearch: true }) ||
    await cache.match(getNavigationCacheKey(new URL(request.url)));

  const networkPromise = (async () => {
    let response = null;

    if (event.preloadResponse) {
      try {
        response = await event.preloadResponse;
      } catch (error) {
        console.warn('SW: navigation preload failed', error);
      }
    }

    if (!response) {
      response = await fetch(request);
    }

    await rememberNavigation(cache, request, response);

    return response;
  })().catch(() => null);

  if (cachedResponse) {
    event.waitUntil(networkPromise);
    return cachedResponse;
  }

  const networkResponse = await networkPromise;
  if (networkResponse) {
    return networkResponse;
  }

  return getOfflineNavigationFallback(request);
}

async function networkFirstNavigation(event, request) {
  try {
    if (event.preloadResponse) {
      const preloadResponse = await event.preloadResponse;
      if (preloadResponse) {
        if (isCacheableNavigation(new URL(request.url))) {
          const cache = await caches.open(NAVIGATION_CACHE);
          await rememberNavigation(cache, request, preloadResponse.clone());
        }
        return preloadResponse;
      }
    }

    const response = await fetch(request);
    if (isCacheableNavigation(new URL(request.url))) {
      const cache = await caches.open(NAVIGATION_CACHE);
      await rememberNavigation(cache, request, response.clone());
    }
    return response;
  } catch (error) {
    return getOfflineNavigationFallback(request);
  }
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
          .filter((name) => !ALL_CACHES.includes(name))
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
          const response = await fetch(request);
          const cache = await caches.open(NAVIGATION_CACHE);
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

  // Skip auth route requests
  if (url.pathname.startsWith('/auth/')) return;

  if (isRuntimeAssetRequest(url)) {
    event.respondWith(staleWhileRevalidate(event, request, RUNTIME_CACHE));
    return;
  }

  if (isSafeApiReadRequest(request, url)) {
    event.respondWith(staleWhileRevalidateApi(event, request));
    return;
  }

  if (request.mode !== 'navigate') {
    return;
  }

  if (isCacheableNavigation(url)) {
    event.respondWith(staleWhileRevalidateNavigation(event, request));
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

  const url = event.notification.data?.url || '/';

  event.waitUntil(
    (async () => {
      // Check if a window is already open
      const windowClients = await self.clients.matchAll({
        type: 'window',
        includeUncontrolled: true,
      });

      // Focus existing window or open new one
      for (const client of windowClients) {
        if (client.url.includes(self.location.origin) && 'focus' in client) {
          await client.focus();
          return client.navigate(url);
        }
      }

      // Open new window
      if (self.clients.openWindow) {
        return self.clients.openWindow(url);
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
    const request = indexedDB.open('SVRTuitionOffline', 1);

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
