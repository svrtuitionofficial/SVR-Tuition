/**
 * Download manager.
 * - Persistent cache: Documents/downloads/<urlHash>/<name> (survives restarts, visible in the iOS Files app).
 * - Cache-first: a file already on disk is reused, so re-opening is instant and works offline.
 * - Parallel batches sized by device tier, abortable, per-file failure isolation.
 * - "Save to device": Android asks once for a folder (Storage Access Framework, remembered), iOS is already in Files.
 */
import { Directory, File, Paths } from 'expo-file-system'
import { Platform } from 'react-native'
import { absoluteApiUrl, isApiOrigin, resolveFileUrl } from './api'
import { getAccessToken } from './supabase'
import { ENV } from './env'
import { storage } from './storage'
import { downloadConcurrency } from './device-tier'
import { runPool } from './pool'

export const downloadsDir = new Directory(Paths.document, 'downloads')
const K_SAVE_DIR = 'svr:save-dir'
const MIN_FREE_BYTES = 50 * 1024 * 1024

export type DownloadItem = { url: string; name: string; resolveRedirect?: boolean }
export type DownloadOpts = { onProgress?: (bytesWritten: number, totalBytes: number) => void; signal?: AbortSignal; force?: boolean }
export type BatchProgress = { done: number; failed: number; total: number }

export function safeName(name: string): string {
  return name.replace(/[/\\:*?"<>|]/g, '_').replace(/\s+/g, '_').slice(0, 100) || `file-${Date.now()}`
}

// djb2 — short, stable folder key per URL (query string included, so Drive fileIds stay distinct).
function hash(s: string): string {
  let h = 5381
  for (let i = 0; i < s.length; i++) h = ((h * 33) ^ s.charCodeAt(i)) >>> 0
  return h.toString(36)
}

const cacheDir = (url: string) => new Directory(downloadsDir, hash(absoluteApiUrl(url)))

/** Local copy of a previously downloaded URL, or null. */
export function cachedFile(url: string): File | null {
  try {
    const dir = cacheDir(url)
    if (!dir.exists) return null
    const f = dir.list().find((e): e is File => e instanceof File)
    return f && f.size > 0 ? f : null
  } catch {
    return null
  }
}

/** Download into the persistent cache (Bearer auth on our backend). Reuses an existing copy unless `force`. */
export async function downloadToCache(item: DownloadItem, opts: DownloadOpts = {}): Promise<File> {
  const abs = absoluteApiUrl(item.url)
  const dir = cacheDir(abs)
  const target = new File(dir, safeName(item.name))
  if (!opts.force && target.exists && target.size > 0) return target
  if (!dir.exists) dir.create({ intermediates: true, idempotent: true })
  const url = item.resolveRedirect === false ? abs : await resolveFileUrl(abs)
  const token = await getAccessToken()
  const headers: Record<string, string> = {}
  if (isApiOrigin(url) && token) headers.Authorization = `Bearer ${token}`
  try {
    return await File.downloadFileAsync(url, target, {
      headers,
      idempotent: true,
      signal: opts.signal,
      onProgress: opts.onProgress ? (p) => opts.onProgress!(p.bytesWritten, p.totalBytes) : undefined,
    })
  } catch (e) {
    // Android streams straight into the target; drop a partial file so it is never treated as a cache hit.
    try { if (target.exists) target.delete() } catch {}
    throw e
  }
}

/** Download many files in parallel (concurrency from device tier). Never throws for a single file. */
export async function downloadMany(
  items: DownloadItem[],
  opts: { signal?: AbortSignal; onProgress?: (p: BatchProgress) => void; concurrency?: number } = {},
): Promise<{ files: File[]; failed: number; cancelled: boolean }> {
  let free = Infinity
  try { free = Paths.availableDiskSpace } catch {}
  if (free < MIN_FREE_BYTES) throw new Error('Not enough free storage on this device.')
  const p: BatchProgress = { done: 0, failed: 0, total: items.length }
  const results = await runPool(items, opts.concurrency ?? downloadConcurrency, async (item) => {
    try {
      const f = await downloadToCache(item, { signal: opts.signal })
      p.done++
      return f
    } catch (e) {
      p.failed++
      throw e
    } finally {
      opts.onProgress?.({ ...p })
    }
  }, opts.signal)
  const files = results.flatMap((r) => (r.status === 'fulfilled' ? [r.value] : []))
  return { files, failed: items.length - files.length, cancelled: !!opts.signal?.aborted }
}

/**
 * Android: user-picked folder via the native picker (one prompt, remembered until revoked).
 * iOS / cancelled picker: null — Documents/downloads is already visible in the Files app.
 */
export async function getSaveDirectory(forcePick = false): Promise<Directory | null> {
  if (Platform.OS !== 'android') return null
  if (!forcePick) {
    const uri = await storage.getJSON<string | null>(K_SAVE_DIR, null)
    if (uri) {
      try {
        const d = new Directory(uri)
        if (d.exists) return d
      } catch {}
    }
  }
  try {
    const d = await Directory.pickDirectoryAsync()
    await storage.setJSON(K_SAVE_DIR, d.uri)
    return d
  } catch {
    return null
  }
}

/** Copy cached files into the device folder. Returns how many landed. */
export async function saveToDevice(files: File[], dir: Directory | null): Promise<number> {
  if (!dir) return 0
  let n = 0
  for (const f of files) {
    try {
      await f.copy(dir, { overwrite: true })
      n++
    } catch {
      try { await f.copy(dir); n++ } catch {}
    }
  }
  return n
}
