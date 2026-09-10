/**
 * Offline write queue (replaces IndexedDB write-queue + Background Sync).
 * Persisted in AsyncStorage; flushed when connectivity returns or on app start.
 * Used by attendance save, marks save, chat send, homework submit.
 */
import { api, ApiError, isNetworkError } from './api'
import { storage, KEYS } from './storage'
import { isOnlineNow } from '../hooks/useOnline'

/** `label` is the human description shown in the offline queue sheet, e.g. "Attendance · Grade 10 · 12 Mar". */
export type QueueMeta = { kind: string; clientId: string; label?: string }
export type QueueEntry = {
  id: string
  path: string
  method: 'POST' | 'PATCH' | 'PUT' | 'DELETE'
  body: unknown
  createdAt: number
  retryCount: number
  lastError?: string
  meta: QueueMeta
}

type Listener = (event: 'flushed' | 'failed' | 'dead-letter', entry: QueueEntry, result?: unknown) => void
const listeners = new Set<Listener>()
export function onQueueEvent(fn: Listener): () => void {
  listeners.add(fn)
  return () => listeners.delete(fn)
}
function emit(event: 'flushed' | 'failed' | 'dead-letter', entry: QueueEntry, result?: unknown) {
  listeners.forEach((l) => { try { l(event, entry, result) } catch {} })
}

const MAX_RETRIES = 8

// Change subscribers (queue contents changed) — used by the offline banner / queue sheet.
const changeListeners = new Set<(entries: QueueEntry[]) => void>()
export function onQueueChange(fn: (entries: QueueEntry[]) => void): () => void {
  changeListeners.add(fn)
  readQueue().then((q) => fn(q)).catch(() => {})
  return () => { changeListeners.delete(fn) }
}

async function readQueue(): Promise<QueueEntry[]> {
  return storage.getJSON<QueueEntry[]>(KEYS.offlineQueue, [])
}
async function writeQueue(q: QueueEntry[]): Promise<void> {
  await storage.setJSON(KEYS.offlineQueue, q)
  changeListeners.forEach((l) => { try { l(q) } catch {} })
}

export async function getQueuedEntries(kind?: string): Promise<QueueEntry[]> {
  const q = await readQueue()
  return kind ? q.filter((e) => e.meta.kind === kind) : q
}

/** Drop one queued write (user chose "Discard" in the queue sheet). Emits 'failed' so screens clear their pending state. */
export async function removeQueueEntry(id: string): Promise<void> {
  const q = await readQueue()
  const entry = q.find((e) => e.id === id)
  if (!entry) return
  await writeQueue(q.filter((e) => e.id !== id))
  emit('failed', { ...entry, lastError: 'Discarded by user' })
}

/** Human-readable fallback for entries queued without a `label`. */
export function describeQueueEntry(e: QueueEntry): string {
  if (e.meta.label) return e.meta.label
  const b = (e.body ?? {}) as Record<string, unknown>
  switch (e.meta.kind) {
    case 'attendance-save': return `Attendance sheet · ${Array.isArray(b.entries) ? `${b.entries.length} students` : ''}${b.date ? ` · ${b.date}` : ''}`.replace(/ · $/, '')
    case 'marks-save': return `Marks entry · ${Array.isArray(b.marks) ? `${b.marks.length} students` : 'results'}`
    case 'chat-message': return typeof b.text === 'string' && b.text ? `Message: “${b.text.slice(0, 40)}${b.text.length > 40 ? '…' : ''}”` : 'Chat attachment'
    case 'homework-submit': return 'Homework submission'
    default: return e.meta.kind.replace(/-/g, ' ')
  }
}

async function enqueue(entry: Omit<QueueEntry, 'id' | 'createdAt' | 'retryCount'>): Promise<QueueEntry> {
  const q = await readQueue()
  // One pending write per clientId (latest wins) — same as the web queue.
  const filtered = q.filter((e) => !(e.meta.kind === entry.meta.kind && e.meta.clientId === entry.meta.clientId))
  const full: QueueEntry = { ...entry, id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`, createdAt: Date.now(), retryCount: 0 }
  filtered.push(full)
  await writeQueue(filtered)
  return full
}

/**
 * Send now when online; otherwise persist and replay later.
 * Resolves `{queued:true}` when stored, `{queued:false, result}` when sent.
 * Throws on a definitive (non-network) server error.
 */
export async function sendOrQueue<T = unknown>(path: string, body: unknown, meta: QueueMeta, method: QueueEntry['method'] = 'POST'): Promise<{ queued: boolean; result?: T }> {
  const online = await isOnlineNow()
  if (!online) {
    await enqueue({ path, method, body, meta })
    return { queued: true }
  }
  try {
    const result = await api<T>(path, { method, body })
    return { queued: false, result }
  } catch (e) {
    if (isNetworkError(e)) {
      await enqueue({ path, method, body, meta })
      return { queued: true }
    }
    throw e
  }
}

let flushing = false
/** Replay queued writes in order. Safe to call repeatedly. */
export async function flushOfflineQueue(): Promise<{ sent: number; failed: number; remaining: number }> {
  if (flushing) return { sent: 0, failed: 0, remaining: (await readQueue()).length }
  flushing = true
  let sent = 0
  let failed = 0
  try {
    let q = await readQueue()
    for (const entry of [...q]) {
      try {
        const result = await api(entry.path, { method: entry.method, body: entry.body })
        q = q.filter((e) => e.id !== entry.id)
        await writeQueue(q)
        sent++
        emit('flushed', entry, result)
      } catch (e) {
        const status = e instanceof ApiError ? e.status : 0
        if (e instanceof ApiError && status >= 400 && status < 500 && status !== 429) {
          q = q.filter((x) => x.id !== entry.id)
          await writeQueue(q)
          failed++
          emit('failed', { ...entry, lastError: e.message }, e)
          continue
        }
        entry.retryCount += 1
        entry.lastError = e instanceof Error ? e.message : String(e)
        if (entry.retryCount >= MAX_RETRIES) {
          q = q.filter((x) => x.id !== entry.id)
          await writeQueue(q)
          failed++
          emit('dead-letter', entry, e)
        } else {
          q = q.map((x) => (x.id === entry.id ? entry : x))
          await writeQueue(q)
          if (isNetworkError(e)) break // still offline; stop the pass
        }
      }
    }
    return { sent, failed, remaining: q.length }
  } finally {
    flushing = false
  }
}
