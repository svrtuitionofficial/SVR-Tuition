import { createClient } from '@/lib/supabase/client'
import {
  enqueueOfflineRequest,
  listOfflineQueue,
  removeOfflineQueueEntry,
  updateOfflineQueueEntry,
  type OfflineQueueEntry,
  type OfflineQueueMeta,
} from '@/lib/offline-store'

type SendOrQueueOptions = {
  meta?: OfflineQueueMeta
}

function serializeHeaders(headers?: HeadersInit): Record<string, string> {
  if (!headers) return {}

  if (headers instanceof Headers) {
    const result: Record<string, string> = {}
    headers.forEach((value, key) => {
      result[key] = value
    })
    return result
  }

  if (Array.isArray(headers)) {
    return headers.reduce<Record<string, string>>((acc, [key, value]) => {
      acc[key] = value
      return acc
    }, {})
  }

  return { ...headers }
}

function serializeBody(body: BodyInit | null | undefined): string | null {
  if (!body) return null

  if (typeof body === 'string') return body

  if (body instanceof Blob) return null
  if (body instanceof FormData) return null
  if (body instanceof URLSearchParams) return body.toString()

  return null
}

/**
 * Trigger Background Sync API when a request is queued
 */
async function triggerBackgroundSync() {
  if (typeof navigator === 'undefined') return
  if (!('serviceWorker' in navigator)) return

  try {
    const registration = await navigator.serviceWorker.ready;
    // Background Sync API is still experimental in some browsers
    const syncAPI = (registration as any).sync;
    if (syncAPI && typeof syncAPI.register === 'function') {
      await syncAPI.register('sync-offline-queue');
    }
  } catch (error) {
    console.warn('Failed to trigger background sync:', error);
  }
}

export async function sendOrQueueRequest(
  url: string,
  init: RequestInit,
  options: SendOrQueueOptions = {}
): Promise<{ queued: boolean; response?: Response }> {
  if (typeof window === 'undefined') {
    return { queued: false, response: await fetch(url, init) }
  }

  const isOffline = typeof navigator !== 'undefined' && !navigator.onLine
  const body = serializeBody(init.body)

  const { data: { session } } = await createClient().auth.getSession()
  const ownerId = session?.user.id
  if (init.body != null && body == null && isOffline) {
    throw new Error('This request requires a connection. It was not saved.')
  }

  if (isOffline) {
    if (!ownerId) throw new Error('Sign in to save offline changes.')
    const saved = await enqueueOfflineRequest({
      ownerId,
      url,
      method: init.method || 'POST',
      headers: serializeHeaders(init.headers),
      body,
      credentials: init.credentials ?? 'include',
      meta: options.meta,
    })
    
    if (!saved) throw new Error('Offline storage is unavailable. Your change was not saved.')
    dispatchQueueEvent('offline-queue:added', saved)

    // Trigger Background Sync API
    await triggerBackgroundSync()
    return { queued: true }
  }

  try {
    const response = await fetch(url, init)
    return { queued: false, response }
  } catch (error) {
    if (!ownerId || (init.body != null && body == null) || init.signal?.aborted) throw error
    const saved = await enqueueOfflineRequest({
      ownerId,
      url,
      method: init.method || 'POST',
      headers: serializeHeaders(init.headers),
      body,
      credentials: init.credentials ?? 'include',
      lastError: error instanceof Error ? error.message : String(error),
      meta: options.meta,
    })
    
    if (!saved) throw new Error('Offline storage is unavailable. Your change was not saved.')
    dispatchQueueEvent('offline-queue:added', saved)

    // Trigger Background Sync API for retry
    await triggerBackgroundSync()
    return { queued: true }
  }
}

function dispatchQueueEvent(name: string, entry: OfflineQueueEntry) {
  if (typeof window === 'undefined') return

  window.dispatchEvent(new CustomEvent(name, { detail: entry }))
}

/**
 * Maximum number of retry attempts before an entry is dead-lettered.
 * After this many failures the entry is held for the account owner and
 * a `offline-queue:dead-letter` event is dispatched.
 */
const MAX_RETRIES = 8

/**
 * Maximum backoff delay in milliseconds (5 minutes).
 * Even at retry 8 the delay won't exceed this cap.
 */
const MAX_BACKOFF_MS = 5 * 60 * 1000

/**
 * Returns the number of milliseconds to wait before the next retry
 * using an exponential backoff formula: min(2^retryCount × 1000, MAX_BACKOFF_MS)
 *
 * retryCount 0 → 1 s, 1 → 2 s, 2 → 4 s, 3 → 8 s, … 8 → capped at 5 min
 */
function getBackoffMs(retryCount: number): number {
  return Math.min(Math.pow(2, retryCount) * 1000, MAX_BACKOFF_MS)
}

export async function listMyOfflineChanges() {
  const { data: { session } } = await createClient().auth.getSession()
  if (!session) return []
  return (await listOfflineQueue()).filter(entry => entry.ownerId === session.user.id)
}

export async function recoverOfflineChange(id: string, action: 'retry' | 'discard') {
  if (activeFlush) await activeFlush
  const entry = (await listMyOfflineChanges()).find(item => item.id === id && item.failed)
  if (!entry) return
  if (action === 'discard') {
    await removeOfflineQueueEntry(id)
    return
  }
  await updateOfflineQueueEntry({ ...entry, failed: false, retryCount: 0, lastError: null })
  await flushOfflineQueue()
}

let activeFlush: Promise<{ processed: number; success: number }> | undefined

export function flushOfflineQueue() {
  if (!activeFlush) {
    const locks = typeof navigator !== 'undefined' ? navigator.locks : undefined
    const replay = async () => locks ? await locks.request('svr-offline-queue', replayOfflineQueue) : await replayOfflineQueue()
    activeFlush = replay()
      .finally(() => { activeFlush = undefined })
  }
  return activeFlush
}

async function replayOfflineQueue() {
  if (typeof window === 'undefined') {
    return { processed: 0, success: 0 }
  }

  if (!navigator.onLine) {
    return { processed: 0, success: 0 }
  }

  const { data: { session } } = await createClient().auth.getSession()
  if (!session) return { processed: 0, success: 0 }
  const queued = (await listOfflineQueue()).filter(entry => entry.ownerId === session.user.id)
  let processed = 0
  let success = 0
  const now = Date.now()

  for (const entry of queued) {
    if (entry.failed) continue
    // --- Dead-letter: keep exhausted entries for manual recovery ---
    if (entry.retryCount >= MAX_RETRIES) {
      entry.failed = true
      await updateOfflineQueueEntry(entry)
      dispatchQueueEvent('offline-queue:dead-letter', entry)
      continue
    }

    // --- Exponential backoff: skip if the cooldown hasn't elapsed ---
    if (entry.retryCount > 0) {
      // Sum of all backoff intervals so far: 1s + 2s + 4s + … + 2^(n-1)s
      // This gives the minimum elapsed time since creation before the next retry.
      const cumulativeBackoff = Array.from({ length: entry.retryCount }, (_, i) =>
        getBackoffMs(i)
      ).reduce((sum, ms) => sum + ms, 0)

      if (now - entry.createdAt < cumulativeBackoff) {
        continue
      }
    }

    const { data: { session: currentSession } } = await createClient().auth.getSession()
    if (currentSession?.user.id !== entry.ownerId) break
    processed += 1

    try {
      const response = await fetch(entry.url, {
        method: entry.method,
        headers: entry.headers,
        body: entry.body ?? undefined,
        credentials: entry.credentials ?? 'include',
      })

      if (response.ok) {
        await removeOfflineQueueEntry(entry.id)
        success += 1
        dispatchQueueEvent('offline-queue:flushed', entry)
        continue
      }

      if (response.status === 401) break

      // 4xx errors (except 429 Too Many Requests) are held for the account owner
      if (response.status >= 400 && response.status < 500 && response.status !== 429) {
        entry.failed = true
        entry.lastError = `HTTP ${response.status}`
        await updateOfflineQueueEntry(entry)
        dispatchQueueEvent('offline-queue:failed', entry)
        continue
      }

      // 5xx or 429 — bump retryCount and wait for next flush cycle
      entry.retryCount += 1
      entry.lastError = `HTTP ${response.status}`
      if (entry.retryCount >= MAX_RETRIES) entry.failed = true
      await updateOfflineQueueEntry(entry)
      if (entry.failed) dispatchQueueEvent('offline-queue:dead-letter', entry)
    } catch (error) {
      // Network error — bump retryCount for exponential backoff
      entry.retryCount += 1
      entry.lastError = error instanceof Error ? error.message : String(error)
      if (entry.retryCount >= MAX_RETRIES) entry.failed = true
      await updateOfflineQueueEntry(entry)
      if (entry.failed) dispatchQueueEvent('offline-queue:dead-letter', entry)
    }
  }

  return { processed, success }
}

