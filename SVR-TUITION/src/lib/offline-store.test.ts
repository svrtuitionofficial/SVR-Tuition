import { afterEach, describe, expect, it, vi } from 'vitest'
import {
  deleteOfflineCache,
  enqueueOfflineRequest,
  getOfflineDbName,
  listOfflineQueue,
  readOfflineCache,
  readOfflineCacheWithMeta,
  removeOfflineQueueEntry,
  updateOfflineQueueEntry,
  writeOfflineCache,
} from './offline-store'

function createFakeIndexedDB() {
  const dbs = new Map<string, Map<string, Map<string, Record<string, unknown>>>>()
  return {
    open(name: string) {
      const req: Record<string, unknown> = { result: null, error: null, onupgradeneeded: null, onsuccess: null, onerror: null }
      queueMicrotask(() => {
        const isNew = !dbs.has(name)
        if (isNew) dbs.set(name, new Map())
        const stores = dbs.get(name)!
        const db = {
          objectStoreNames: { contains: (s: string) => stores.has(s) },
          createObjectStore: (s: string) => {
            if (!stores.has(s)) stores.set(s, new Map())
          },
          transaction: (storeName: string) => {
            const data = stores.get(storeName)!
            const tx: Record<string, unknown> = { oncomplete: null, onerror: null, onabort: null }
            const done = () => queueMicrotask(() => (tx.oncomplete as (() => void) | null)?.())
            tx.objectStore = () => ({
              get: (key: string) => {
                const r: Record<string, unknown> = { result: undefined, onsuccess: null, onerror: null }
                queueMicrotask(() => {
                  r.result = structuredClone(data.get(key))
                  ;(r.onsuccess as (() => void) | null)?.()
                  done()
                })
                return r
              },
              getAll: () => {
                const r: Record<string, unknown> = { result: [], onsuccess: null, onerror: null }
                queueMicrotask(() => {
                  r.result = [...data.values()].map((v) => structuredClone(v))
                  ;(r.onsuccess as (() => void) | null)?.()
                  done()
                })
                return r
              },
              put: (val: Record<string, unknown>) => {
                const k = String(val.key ?? val.id)
                data.set(k, structuredClone(val))
                done()
              },
              delete: (key: string) => {
                data.delete(key)
                done()
              },
            })
            return tx
          },
        }
        req.result = db
        if (isNew) (req.onupgradeneeded as (() => void) | null)?.()
        ;(req.onsuccess as (() => void) | null)?.()
      })
      return req
    },
    _dbs: dbs,
  }
}

describe('offline-store', () => {
  afterEach(() => {
    vi.unstubAllGlobals()
  })

  it('persists read-cache entries and returns stale data by default or null in strict mode', async () => {
    const fake = createFakeIndexedDB()
    vi.stubGlobal('window', {})
    vi.stubGlobal('indexedDB', fake)

    await writeOfflineCache('roster', ['A', 'B'], 1000)
    expect(await readOfflineCache<string[]>('roster')).toEqual(['A', 'B'])

    await writeOfflineCache('expired', ['old'], -10)
    expect(await readOfflineCache<string[]>('expired', true)).toEqual(['old'])
    expect(await readOfflineCache<string[]>('expired', false)).toBeNull()
    const meta = await readOfflineCacheWithMeta<string[]>('expired')
    expect(meta?.isStale).toBe(true)

    await deleteOfflineCache('expired')
    expect(await readOfflineCache('expired')).toBeNull()
  })

  it('queues, sorts by createdAt, updates, and removes write-queue entries', async () => {
    const fake = createFakeIndexedDB()
    vi.stubGlobal('window', {})
    vi.stubGlobal('indexedDB', fake)

    await enqueueOfflineRequest({ id: 'b', ownerId: 'u1', url: '/2', method: 'POST', headers: {}, body: null, credentials: 'include', createdAt: 200 })
    await enqueueOfflineRequest({ id: 'a', ownerId: 'u1', url: '/1', method: 'POST', headers: {}, body: null, credentials: 'include', createdAt: 100 })

    const list = await listOfflineQueue()
    expect(list.map((e) => e.id)).toEqual(['a', 'b'])

    await updateOfflineQueueEntry({ ...list[0], retryCount: 2, lastError: 'HTTP 429' })
    expect((await listOfflineQueue())[0].retryCount).toBe(2)

    await removeOfflineQueueEntry('a')
    expect((await listOfflineQueue()).map((e) => e.id)).toEqual(['b'])
  })

  it('reuses a single IndexedDB connection across operations', async () => {
    const fake = createFakeIndexedDB()
    const openSpy = vi.spyOn(fake, 'open')
    vi.stubGlobal('window', {})
    vi.stubGlobal('indexedDB', fake)

    await writeOfflineCache('k1', 'v1')
    await readOfflineCache('k1')
    await enqueueOfflineRequest({ id: 'q1', ownerId: 'u1', url: '/1', method: 'POST', headers: {}, body: null, credentials: 'include', createdAt: 100 })
    await listOfflineQueue()
    expect(openSpy).toHaveBeenCalledTimes(1)
  })

  it('isolates staging IndexedDB name from production', () => {
    const prev = process.env.NEXT_PUBLIC_APP_ENV
    try {
      delete process.env.NEXT_PUBLIC_APP_ENV
      expect(getOfflineDbName()).toBe('svr-offline')
      process.env.NEXT_PUBLIC_APP_ENV = 'staging'
      expect(getOfflineDbName()).toBe('svr-offline-staging')
    } finally {
      if (prev === undefined) delete process.env.NEXT_PUBLIC_APP_ENV
      else process.env.NEXT_PUBLIC_APP_ENV = prev
    }
  })
})
