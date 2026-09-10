import { useEffect, useState } from 'react'

/**
 * Tiny module-level store for in-flight uploads so a single global banner can show
 * "Uploading homework.pdf… 65%" without every call site wiring progress props.
 */
export type UploadJob = { id: string; name: string; bytesSent: number; totalBytes: number; startedAt: number; cancel?: () => void }

const jobs = new Map<string, UploadJob>()
const listeners = new Set<(jobs: UploadJob[]) => void>()
let counter = 0

function emit() {
  const list = Array.from(jobs.values())
  listeners.forEach((l) => { try { l(list) } catch {} })
}

export function startUploadJob(name: string, totalBytes: number, cancel?: () => void): string {
  const id = `u${++counter}`
  jobs.set(id, { id, name, bytesSent: 0, totalBytes, startedAt: Date.now(), cancel })
  emit()
  return id
}

export function updateUploadJob(id: string, bytesSent: number, totalBytes: number) {
  const j = jobs.get(id)
  if (!j) return
  j.bytesSent = bytesSent
  j.totalBytes = totalBytes || j.totalBytes
  emit()
}

export function finishUploadJob(id: string) {
  if (jobs.delete(id)) emit()
}

export function subscribeUploads(fn: (jobs: UploadJob[]) => void): () => void {
  listeners.add(fn)
  fn(Array.from(jobs.values()))
  return () => { listeners.delete(fn) }
}

/** React hook: current upload jobs (empty when idle). */
export function useUploadJobs(): UploadJob[] {
  const [list, setList] = useState<UploadJob[]>([])
  useEffect(() => subscribeUploads(setList), [])
  return list
}

export function uploadPercent(j: UploadJob): number {
  if (!j.totalBytes) return 0
  return Math.max(0, Math.min(100, Math.round((j.bytesSent / j.totalBytes) * 100)))
}
