# Offline-First Architecture & Service Worker

Canonical source of truth:
* Foreground store & queue: `SVR-TUITION/src/lib/offline-store.ts`, `SVR-TUITION/src/lib/offline-queue.ts`, `SVR-TUITION/src/lib/background-sync.ts`
* Service Worker: `SVR-TUITION/public/sw.js` (`SW_VERSION = 'v12'`)

## 1. Single Canonical Offline Store

All page-side offline caching and mutation queuing uses **one** IndexedDB database via `src/lib/offline-store.ts`:

* **Database name (`getOfflineDbName()`):** `svr-offline` (production) or `svr-offline-staging` (`NEXT_PUBLIC_APP_ENV` = `staging` / `stage` / `preview`).
* **Object stores (version 1):**
  * `read-cache` (`keyPath: 'key'`): `{ key, value, updatedAt, expiresAt }`. Returns stale data by default when offline (`returnStale = true`).
  * `write-queue` (`keyPath: 'id'`): `OfflineQueueEntry` including `ownerId?: string`, `failed?: boolean`, `retryCount`, `lastError`, `method: string`, and `meta?: { kind?: string; clientId?: string }`.

The older SW-side IndexedDB replay path (`SVRTuitionOffline*`) was retired non-destructively in `SW_VERSION = 'v12'` because it had no writers, bypassed `ownerId` checks and Web Locks, deleted non-401 `4xx` (including `429`), and looped on dead-lettered rows. Pre-existing browser databases are not automatically deleted.

## 2. Queue Replay & Safety Guarantees (`src/lib/offline-queue.ts`)

* **Entry points:** `sendOrQueueRequest()`, `listMyOfflineChanges()`, `recoverOfflineChange(id, 'retry' | 'discard')`, `flushOfflineQueue()`.
* **Account isolation:** Every queued mutation stores `ownerId` from the active Supabase session; replay checks `entry.ownerId === session.user.id` before and during flushing.
* **Serialization:** `flushOfflineQueue()` acquires `navigator.locks.request('svr-offline-queue', ...)`.
* **HTTP error policy:**
  * `2xx`: removed from `write-queue`, emits `offline-queue:flushed`.
  * `401`: halts immediately without deleting pending mutations.
  * `429` and `5xx` / network errors: retries with exponential backoff (`MAX_RETRIES = 8`, `MAX_BACKOFF_MS = 300000`). Marks `failed: true` and emits `offline-queue:dead-letter` when exhausted.
  * Other `4xx`: held locally with `failed: true` and emits `offline-queue:failed` for explicit owner retry/discard via `OfflineStatusBanner.tsx`.
* **Binary bodies:** `Blob` and `FormData` cannot be serialized offline and fail fast with an explicit error message.
* **Dead-letter storage:** Failed mutations remain local in IndexedDB (`failed: true`) for owner recovery. Neither `offline-queue.ts` nor `sw.js` writes to `public.offline_queue_sync_logs`.

## 3. Service Worker (`public/sw.js`, `v12`)

* **Cache partitions (environment-tagged):** `svr-shell[-staging]-v12`, `svr-runtime[-staging]-v12`, `svr-api[-staging]-v12`, `svr-pages[-staging]-v12`.
* **Environment-safe cleanup:** On `activate`, production SW deletes only non-staging `svr-*-v*` caches; staging SW deletes only `svr-*-staging-v*` caches (preventing cross-wipe on shared origins like `localhost`).
* **Shell precache (`STATIC_ASSETS`):** `['/','/manifest.json','/icon-192.png','/icon-512.png']`.
* **Navigation strategy:** **Network-first** (`networkFirstNavigation` with Navigation Preload). Failed uncached navigations return an inline `503 Offline` HTML response (`Cache-Control: no-store`). Redirected responses and `private`/`no-store`/`no-cache` responses are never cached.
* **Navigation cache prefixes:** `['/student', '/tutor', '/admin']` (`/parent` removed in `v12`).
* **Runtime assets:** Cache-first for `/_next/static/*`; stale-while-revalidate for other static extensions. No custom byte-size cap is enforced in `sw.js`.
* **API caching:** Only GET requests matching `SAFE_API_READ_PREFIXES` (`/api/student/question-papers`) with `x-sw-cache: public-swr` or `Cache-Control: public` (and never `private`/`no-store`/`no-cache`).
* **Hard bypass rules:** Skips non-GET, cross-origin, `/auth/`, `/_vercel/` (Analytics & Speed Insights), `Authorization` headers, `?token`/`?key`/`?code` query params, and `/_next/image` URLs targeting `/api/` or carrying `?token`.
* **Background Sync delegation:** `sync` events post `{ type: 'FLUSH_OFFLINE_QUEUE' }` to open window clients; `initializeBackgroundSync()` listens and invokes the canonical foreground `flushOfflineQueue()`. It does **not** request `Notification` permission without a user gesture.
* **SW registration:** Always runs in `src/components/ui/pwa-install-prompt.tsx` (even when the install banner is dismissed or running standalone/TWA).

## 4. Verification Tests

Covered by Vitest:
* `src/lib/offline-store.test.ts` (cache TTL/stale mode, queue CRUD, staging DB-name isolation)
* `src/lib/offline-queue.test.ts` (`409` owner recovery, `401` halt, `429` retry + `MAX_RETRIES`, mid-flush user switch, `navigator.locks`, `FormData`/`Blob` rejection)
* `src/lib/service-worker.test.ts` (storage failure, quota error, `/_vercel/` & `/auth/` bypass, `503` fallback, redirect skip, staging/prod cache cleanup isolation, `FLUSH_OFFLINE_QUEUE` delegation)
