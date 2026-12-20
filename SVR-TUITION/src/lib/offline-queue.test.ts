import { beforeEach, expect, it, vi } from 'vitest'

const store = vi.hoisted(() => ({ entries: [] as Record<string, unknown>[] }))
vi.mock('@/lib/supabase/client', () => ({
  createClient: () => ({ auth: { getSession: async () => ({ data: { session: { user: { id: 'student-a' } } } }) } }),
}))
vi.mock('@/lib/offline-store', () => ({
  listOfflineQueue: async () => structuredClone(store.entries),
  enqueueOfflineRequest: vi.fn(),
  removeOfflineQueueEntry: async (id: string) => { store.entries = store.entries.filter(entry => entry.id !== id) },
  updateOfflineQueueEntry: async (entry: Record<string, unknown>) => {
    store.entries = store.entries.map(old => old.id === entry.id ? structuredClone(entry) : old)
  },
}))
import { flushOfflineQueue, listMyOfflineChanges, recoverOfflineChange } from './offline-queue'

beforeEach(() => {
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
