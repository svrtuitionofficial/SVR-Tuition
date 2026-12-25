import { beforeEach, expect, it, vi } from 'vitest'

const auth = vi.hoisted(() => ({ userId: 'student-a' as string | null }))
const store = vi.hoisted(() => ({ entries: [] as Record<string, unknown>[] }))
vi.mock('@/lib/supabase/client', () => ({
  createClient: () => ({
    auth: {
      getSession: async () => ({
        data: { session: auth.userId ? { user: { id: auth.userId } } : null },
      }),
    },
  }),
}))
vi.mock('@/lib/offline-store', () => ({
  listOfflineQueue: async () => structuredClone(store.entries),
  enqueueOfflineRequest: vi.fn(async (entry: Record<string, unknown>) => {
    const saved = { id: 'new-1', createdAt: Date.now(), retryCount: 0, ...entry }
    store.entries.push(saved)
    return saved
  }),
  removeOfflineQueueEntry: async (id: string) => { store.entries = store.entries.filter(entry => entry.id !== id) },
  updateOfflineQueueEntry: async (entry: Record<string, unknown>) => {
    store.entries = store.entries.map(old => old.id === entry.id ? structuredClone(entry) : old)
  },
}))
import { flushOfflineQueue, listMyOfflineChanges, recoverOfflineChange, sendOrQueueRequest } from './offline-queue'

beforeEach(() => {
  auth.userId = 'student-a'
  store.entries = [
    { id: 'other', ownerId: 'student-b', url: '/other', retryCount: 0 },
    { id: 'mine', ownerId: 'student-a', url: '/my-work', retryCount: 0 },
  ]
})

it('keeps a rejected write and only replays it when the owner explicitly retries', async () => {
  const request = vi.fn().mockResolvedValueOnce(new Response(null, { status: 409 }))
    .mockResolvedValueOnce(new Response(null, { status: 200 }))
  vi.stubGlobal('window', { dispatchEvent: vi.fn() })
  vi.stubGlobal('navigator', { onLine: true })
  vi.stubGlobal('fetch', request)
  try {
    await flushOfflineQueue()
    expect(await listMyOfflineChanges()).toMatchObject([{ id: 'mine', failed: true }])
    await flushOfflineQueue()
    expect(request).toHaveBeenCalledTimes(1)
    await recoverOfflineChange('other', 'discard')
    await recoverOfflineChange('mine', 'retry')
    expect(request.mock.calls.map(args => args[0])).toEqual(['/my-work', '/my-work'])
    expect(await listMyOfflineChanges()).toEqual([])
    expect(store.entries).toMatchObject([{ id: 'other' }])
  } finally {
    vi.unstubAllGlobals()
  }
})

it('preserves pending work on expired authentication', async () => {
  vi.stubGlobal('window', { dispatchEvent: vi.fn() })
  vi.stubGlobal('navigator', { onLine: true })
  vi.stubGlobal('fetch', vi.fn().mockResolvedValue(new Response(null, { status: 401 })))
  try {
    expect(await flushOfflineQueue()).toEqual({ processed: 1, success: 0 })
    expect(await listMyOfflineChanges()).toEqual([
      { id: 'mine', ownerId: 'student-a', url: '/my-work', retryCount: 0 },
    ])
  } finally {
    vi.unstubAllGlobals()
  }
})

it('retries HTTP 429 and marks failed after MAX_RETRIES = 8', async () => {
  const dispatchEvent = vi.fn()
  store.entries = [{ id: 'rl', ownerId: 'student-a', url: '/save', retryCount: 0, createdAt: Date.now() - 60_000 }]
  vi.stubGlobal('window', { dispatchEvent })
  vi.stubGlobal('navigator', { onLine: true })
  vi.stubGlobal('fetch', vi.fn().mockResolvedValue(new Response(null, { status: 429 })))
  try {
    await flushOfflineQueue()
    expect(store.entries[0]).toMatchObject({ id: 'rl', retryCount: 1, lastError: 'HTTP 429' })
    expect(store.entries[0].failed).toBeUndefined()

    store.entries = [{ id: 'rl', ownerId: 'student-a', url: '/save', retryCount: 7, createdAt: Date.now() - 3_600_000 }]
    await flushOfflineQueue()
    expect(store.entries[0]).toMatchObject({ id: 'rl', retryCount: 8, failed: true, lastError: 'HTTP 429' })
    expect(dispatchEvent.mock.calls.some(([ev]) => ev?.type === 'offline-queue:dead-letter')).toBe(true)
  } finally {
    vi.unstubAllGlobals()
  }
})

it('halts replay if session user switches mid-flush and uses navigator.locks', async () => {
  store.entries = [
    { id: 'e1', ownerId: 'student-a', url: '/1', retryCount: 0 },
    { id: 'e2', ownerId: 'student-a', url: '/2', retryCount: 0 },
  ]
  const lockRequest = vi.fn(async (_name: string, fn: () => Promise<unknown>) => fn())
  const request = vi.fn().mockImplementationOnce(async () => {
    auth.userId = 'student-b'
    return new Response(null, { status: 200 })
  })
  vi.stubGlobal('window', { dispatchEvent: vi.fn() })
  vi.stubGlobal('navigator', { onLine: true, locks: { request: lockRequest } })
  vi.stubGlobal('fetch', request)
  try {
    const res = await flushOfflineQueue()
    expect(lockRequest).toHaveBeenCalledWith('svr-offline-queue', expect.any(Function))
    expect(request).toHaveBeenCalledTimes(1)
    expect(res).toEqual({ processed: 1, success: 1 })
    expect(store.entries).toMatchObject([{ id: 'e2', ownerId: 'student-a' }])
  } finally {
    vi.unstubAllGlobals()
  }
})

it('rejects non-serializable FormData and Blob bodies when offline', async () => {
  vi.stubGlobal('window', { dispatchEvent: vi.fn() })
  vi.stubGlobal('navigator', { onLine: false })
  try {
    await expect(
      sendOrQueueRequest('/upload', { method: 'POST', body: new FormData() })
    ).rejects.toThrow(/requires a connection/i)
    await expect(
      sendOrQueueRequest('/upload', { method: 'POST', body: new Blob(['x']) })
    ).rejects.toThrow(/requires a connection/i)
  } finally {
    vi.unstubAllGlobals()
  }
})
