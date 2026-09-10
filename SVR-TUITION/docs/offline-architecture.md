# Offline-First Architecture & Service Worker

[![Offline](https://img.shields.io/badge/Offline-Service_Worker_v5-orange?style=flat-square)](https://developer.mozilla.org)
[![Storage](https://img.shields.io/badge/Storage-IndexedDB_Queue-blue?style=flat-square)](https://developer.mozilla.org)
[![Sync](https://img.shields.io/badge/Sync-Background_Sync_API-green?style=flat-square)](https://developer.mozilla.org)

## 1. The Offline-First Philosophy

In coaching institute environments, classroom connectivity is frequently degraded by structural signal shielding, network congestion, or power interruptions. **SVR Tuition** treats network connectivity as an opportunistic enhancement rather than a hard prerequisite.

### Guiding Principles
1. **Critical Actions Must Never Block**: Faculty tutors must be able to record attendance and students must be able to review their timetables and homework without an active internet connection.
2. **Deterministic Mutation Queuing**: Any state-changing action performed offline is safely serialized to persistent device storage and reconciled automatically when connectivity returns.
3. **Transparent State Feedback**: The user interface clearly communicates whether the app is operating in cached mode, syncing in the background, or fully online.

---

## 2. Service Worker v5 Architecture (`public/sw.js`)

The platform deploys a custom 789-line Service Worker implementing four segregated cache partitions:

```mermaid
graph TD
    Request[HTTP Fetch Event] --> StrategyFilter{Request Type}

    StrategyFilter -->|Navigation Request| NavCache[Navigation Cache<br/>Stale-While-Revalidate]
    StrategyFilter -->|Static Asset / Shell| ShellCache[Shell & Runtime Cache<br/>Cache-First with Network Fallback]
    StrategyFilter -->|API with x-sw-cache: public-swr| APICache[API Cache<br/>Stale-While-Revalidate]
    StrategyFilter -->|Sensitive API / Mutation| NetworkOnly[Network Only<br/>Offline Error / Mutation Queue]

    NavCache -->|Offline & Not Cached| FallbackPage["Serve /offline Page"]
```

### 2.1 Cache Partition Specifications
| Cache Partition | Identifier | Targeted Assets | Invalidation Strategy |
| :--- | :--- | :--- | :--- |
| **Shell Cache** | `svr-shell-v5` | `/`, `/offline`, `/manifest.json`, PWA icons | Updated upon service worker install/activate. |
| **Runtime Cache** | `svr-runtime-v5` | `_next/static/*.js`, `*.css`, web fonts, images | Cached on first fetch with size caps. |
| **Navigation Cache** | `svr-pages-v5` | `/student/*`, `/tutor/*`, `/parent/*`, `/admin/*` | Stale-While-Revalidate: serves cached HTML instantly, updates in background. |
| **API Cache** | `svr-api-v5` | Safe GET routes (`/api/student/question-papers`) | Opt-in header `x-sw-cache: public-swr`. Sensitive auth and payment endpoints are excluded. |

---

## 3. Persistent Client Storage: IndexedDB (`src/lib/offline-store.ts`)

For structured offline persistence, the application initializes an IndexedDB database named `svr-offline` (Version 1) with two distinct stores:

### 3.1 `read-cache` Store
- **Key Path**: `key (string)`
- **Payload**: `{ key, value, updatedAt, expiresAt }`
- **Behavior**: Provides sub-millisecond local reads for student rosters, homework assignments, and timetable cards. If an entry's TTL has expired while offline, the system returns the stale data to prevent an empty screen while flagging it as stale.

### 3.2 `write-queue` Store
- **Key Path**: `id (UUID)`
- **Payload Structure**:
  ```typescript
  export type OfflineQueueEntry = {
    id: string
    url: string
    method: 'POST' | 'PATCH' | 'PUT' | 'DELETE'
    headers: Record<string, string>
    body: string | null
    credentials: RequestCredentials | null
    createdAt: number
    retryCount: number
    lastError?: string | null
    meta?: {
      kind?: 'attendance' | 'homework-submission' | 'profile-update'
      clientId?: string
    }
  }
  ```

---

## 4. Offline Attendance Workflow & Mutation Sync

The attendance system demonstrates the full offline lifecycle:

```mermaid
sequenceDiagram
    autonumber
    actor Tutor as Faculty Tutor
    participant UI as Attendance Grid Component
    participant Hook as useOfflineAttendance Hook
    participant IDB as IndexedDB (write-queue)
    participant Worker as Background Sync / Service Worker
    participant Server as /api/tutor/attendance/save-sheet
    participant DB as Postgres Database

    Note over Tutor, UI: Class is conducted offline (No Internet)
    Tutor->>UI: Marks 30 students Present/Absent
    UI->>Hook: markAttendanceBatch(records)
    Hook->>IDB: enqueueOfflineMutation(payload)
    Hook-->>UI: Optimistic UI confirmation (Green checkmarks)
    UI-->>Tutor: "30 records saved locally. Will sync when online."

    Note over Worker, Server: Connectivity Restored (Wi-Fi reconnected)
    Worker->>IDB: listOfflineQueue()
    Worker->>Server: POST /api/tutor/attendance/save-sheet (Batch)
    Server->>DB: Upsert attendance records
    Server-->>Worker: HTTP 200 OK
    Worker->>IDB: removeOfflineQueueEntry(id)
    Worker->>UI: Broadcast SYNC_COMPLETED
    UI-->>Tutor: Toast: "All offline records successfully synced!"
```

---

## 5. Background Sync API & Exponential Backoff

Implemented in [`src/lib/background-sync.ts`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/src/lib/background-sync.ts):

### 5.1 Registration
When a mutation is queued while offline, the client registers a one-shot sync event with the browser:
```typescript
if ('SyncManager' in window && registration.sync) {
  await registration.sync.register('sync-offline-queue');
}
```
Even if the tutor closes the browser tab or turns off their screen, the Android OS / browser wakes the Service Worker as soon as network connectivity is restored.

### 5.2 Conflict Resolution & Retry Limits
- **Retry Policy**: Failed sync requests are retried up to 5 times using exponential backoff:
  $$\text{Delay} = 1000\text{ ms} \times 2^{\text{retryCount}}$$
- **Dead-Letter Logging**: If an entry fails after 5 retries (e.g., due to an irrecoverable 400 validation error), it is removed from the client queue and recorded in the database table `public.offline_queue_sync_logs` with `dead_lettered = true` for administrative inspection.

---

## 6. UI Status Indicators & Connectivity Hooks

- **`OfflineStatusBanner.tsx`**: Renders an animated status bar when the device is disconnected, indicating the number of pending queued mutations.
- **`useOnlineSync.ts`**: React hook that monitors `navigator.onLine`, `window.addEventListener('online')`, and `window.addEventListener('offline')` to trigger queue flushes immediately upon reconnection.
