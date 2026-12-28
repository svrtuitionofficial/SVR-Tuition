type OfflineCacheEntry<T> = {
  key: string
  value: T
  updatedAt: number
  expiresAt: number | null
}

export type OfflineQueueMeta = {
  kind?: string
  clientId?: string
}

export type OfflineQueueEntry = {
  id: string
  url: string
  method: string
  headers: Record<string, string>
  body: string | null
  credentials: RequestCredentials | null
  createdAt: number
  retryCount: number
  ownerId?: string
  failed?: boolean
  lastError?: string | null
  meta?: OfflineQueueMeta
}

const DB_VERSION = 1
const CACHE_STORE = 'read-cache'
const QUEUE_STORE = 'write-queue'

export function getOfflineDbName(): string {
  const raw = (process.env.NEXT_PUBLIC_APP_ENV || '').trim().toLowerCase()
  return raw === 'staging' || raw === 'stage' || raw === 'preview'
    ? 'svr-offline-staging'
    : 'svr-offline'
}

function isBrowser() {
  return typeof window !== 'undefined' && typeof indexedDB !== 'undefined'
}

function requestToPromise<T>(request: IDBRequest<T>): Promise<T> {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })
}

function transactionDone(tx: IDBTransaction): Promise<void> {
  return new Promise((resolve, reject) => {
    tx.oncomplete = () => resolve()
    tx.onerror = () => reject(tx.error)
    tx.onabort = () => reject(tx.error)
  })
}

let cachedDbName: string | null = null
let cachedDbPromise: Promise<IDBDatabase | null> | null = null
let cachedIndexedDB: IDBFactory | null = null

async function openDatabase(): Promise<IDBDatabase | null> {
  if (!isBrowser()) {
    return null
  }

  const dbName = getOfflineDbName()
  if (cachedDbPromise && cachedDbName === dbName && cachedIndexedDB === indexedDB) {
    return cachedDbPromise
  }

  cachedDbName = dbName
  cachedIndexedDB = indexedDB
  const promise = new Promise<IDBDatabase | null>((resolve, reject) => {
    const request = indexedDB.open(dbName, DB_VERSION)

    request.onupgradeneeded = () => {
      const db = request.result

      if (!db.objectStoreNames.contains(CACHE_STORE)) {
        db.createObjectStore(CACHE_STORE, { keyPath: 'key' })
      }

      if (!db.objectStoreNames.contains(QUEUE_STORE)) {
        db.createObjectStore(QUEUE_STORE, { keyPath: 'id' })
      }
    }

    request.onsuccess = () => {
      const db = request.result
      const reset = () => {
        if (cachedDbPromise === promise) {
          cachedDbPromise = null
          cachedDbName = null
          cachedIndexedDB = null
        }
      }
      db.onversionchange = () => {
        reset()
        db.close?.()
      }
      db.onclose = reset
      resolve(db)
    }
    request.onerror = () => {
      if (cachedDbPromise === promise) {
        cachedDbPromise = null
        cachedDbName = null
        cachedIndexedDB = null
      }
      reject(request.error)
    }
  })

  cachedDbPromise = promise
  return promise
}

function createQueueId() {
  const cryptoObj = typeof globalThis !== 'undefined' ? globalThis.crypto : undefined
  if (cryptoObj && typeof cryptoObj.randomUUID === 'function') {
    return cryptoObj.randomUUID()
  }

  return `queue-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`
}

/**
 * Read cached data from IndexedDB.
 * By default, stale (expired TTL) data is still returned so pages
 * always render something when offline.  Pass `returnStale = false`
 * to get strict TTL enforcement.
 */
export async function readOfflineCache<T>(key: string, returnStale = true): Promise<T | null> {
  const db = await openDatabase()
  if (!db) return null

  const tx = db.transaction(CACHE_STORE, 'readonly')
  const store = tx.objectStore(CACHE_STORE)
  const entry = await requestToPromise(store.get(key)) as OfflineCacheEntry<T> | undefined

  if (!entry) {
    return null
  }

  if (entry.expiresAt && Date.now() > entry.expiresAt) {
    // Return stale data instead of deleting — critical for offline access
    if (returnStale) {
      return entry.value
    }
    return null
  }

  return entry.value
}

export type OfflineCacheMeta<T> = {
  data: T
  isStale: boolean
  updatedAt: number
}

/**
 * Read cached data with freshness metadata so callers can show
 * "last updated X ago" indicators.
 */
export async function readOfflineCacheWithMeta<T>(key: string): Promise<OfflineCacheMeta<T> | null> {
  const db = await openDatabase()
  if (!db) return null

  const tx = db.transaction(CACHE_STORE, 'readonly')
  const store = tx.objectStore(CACHE_STORE)
  const entry = await requestToPromise(store.get(key)) as OfflineCacheEntry<T> | undefined

  if (!entry) {
    return null
  }

  const isStale = entry.expiresAt ? Date.now() > entry.expiresAt : false

  return {
    data: entry.value,
    isStale,
    updatedAt: entry.updatedAt,
  }
}

export async function writeOfflineCache<T>(key: string, value: T, ttlMs?: number): Promise<void> {
  const db = await openDatabase()
  if (!db) return

  const updatedAt = Date.now()
  const expiresAt = typeof ttlMs === 'number' ? updatedAt + ttlMs : null

  const tx = db.transaction(CACHE_STORE, 'readwrite')
  tx.objectStore(CACHE_STORE).put({
    key,
    value,
    updatedAt,
    expiresAt,
  } satisfies OfflineCacheEntry<T>)
  await transactionDone(tx)
}

export async function deleteOfflineCache(key: string): Promise<void> {
  const db = await openDatabase()
  if (!db) return

  const tx = db.transaction(CACHE_STORE, 'readwrite')
  tx.objectStore(CACHE_STORE).delete(key)
  await transactionDone(tx)
}

export async function enqueueOfflineRequest(entry: Omit<OfflineQueueEntry, 'id' | 'createdAt' | 'retryCount'> & {
  id?: string
  createdAt?: number
  retryCount?: number
}): Promise<OfflineQueueEntry | null> {
  const db = await openDatabase()
  if (!db) return null

  const queuedEntry: OfflineQueueEntry = {
    id: entry.id ?? createQueueId(),
    url: entry.url,
    method: entry.method,
    headers: entry.headers ?? {},
    body: entry.body ?? null,
    credentials: entry.credentials ?? null,
    createdAt: entry.createdAt ?? Date.now(),
    retryCount: entry.retryCount ?? 0,
    lastError: entry.lastError ?? null,
    meta: entry.meta,
    ownerId: entry.ownerId,
  }

  const tx = db.transaction(QUEUE_STORE, 'readwrite')
  tx.objectStore(QUEUE_STORE).put(queuedEntry)
  await transactionDone(tx)

  return queuedEntry
}

export async function listOfflineQueue(): Promise<OfflineQueueEntry[]> {
  const db = await openDatabase()
  if (!db) return []

  const tx = db.transaction(QUEUE_STORE, 'readonly')
  const store = tx.objectStore(QUEUE_STORE)
  const entries = await requestToPromise(store.getAll()) as OfflineQueueEntry[]
  return entries.sort((a, b) => a.createdAt - b.createdAt)
}

export async function updateOfflineQueueEntry(entry: OfflineQueueEntry): Promise<void> {
  const db = await openDatabase()
  if (!db) return

  const tx = db.transaction(QUEUE_STORE, 'readwrite')
  tx.objectStore(QUEUE_STORE).put(entry)
  await transactionDone(tx)
}

export async function removeOfflineQueueEntry(id: string): Promise<void> {
  const db = await openDatabase()
  if (!db) return

  const tx = db.transaction(QUEUE_STORE, 'readwrite')
  tx.objectStore(QUEUE_STORE).delete(id)
  await transactionDone(tx)
}
