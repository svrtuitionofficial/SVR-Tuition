'use client'

import { useEffect, useState } from 'react'
import { RefreshCw, WifiOff } from 'lucide-react'
import { cn } from '@/lib/utils'
import { markClientMetric } from '@/lib/perf-metrics'
import { flushOfflineQueue, listMyOfflineChanges, recoverOfflineChange } from '@/lib/offline-queue'
import type { OfflineQueueEntry } from '@/lib/offline-store'

type OfflineStatusBannerProps = {
  className?: string
}

export function OfflineStatusBanner({ className }: OfflineStatusBannerProps) {
  const [isOffline, setIsOffline] = useState(false)
  const [open, setOpen] = useState(false)
  const [entries, setEntries] = useState<OfflineQueueEntry[]>([])
  const [syncing, setSyncing] = useState(false)
  const [feedback, setFeedback] = useState('')

  useEffect(() => {
    let mounted = true
    const refresh = () => void listMyOfflineChanges()
      .then(items => { if (mounted) setEntries(items) })
      .catch(() => { if (mounted) setFeedback('Saved changes could not be checked.') })
    const events = ['online', 'offline-queue:added', 'offline-queue:flushed', 'offline-queue:failed', 'offline-queue:dead-letter']
    for (const event of events) window.addEventListener(event, refresh)
    refresh()
    return () => {
      mounted = false
      for (const event of events) window.removeEventListener(event, refresh)
    }
  }, [])


  useEffect(() => {
    if (typeof navigator === 'undefined') return

    setIsOffline(!navigator.onLine)

    const handleOnline = () => setIsOffline(false)
    const handleOffline = () => setIsOffline(true)

    window.addEventListener('online', handleOnline)
    window.addEventListener('offline', handleOffline)

    return () => {
      window.removeEventListener('online', handleOnline)
      window.removeEventListener('offline', handleOffline)
    }
  }, [])

  useEffect(() => {
    if (isOffline) {
      markClientMetric('offline_banner_shown')
    }
  }, [isOffline])

  async function retry() {
    setSyncing(true)
    try {
      const result = await flushOfflineQueue()
      setEntries(await listMyOfflineChanges())
      setFeedback(result.success ? `${result.success} synced.` : 'No changes synced. Check your connection and sign-in.')
    } catch {
      setFeedback('Sync could not be completed. Try again shortly.')
    } finally {
      setSyncing(false)
    }
  }

  async function recover(id: string, action: 'retry' | 'discard') {
    if (action === 'discard' && !window.confirm('Discard this saved change?')) return
    setSyncing(true)
    try {
      await recoverOfflineChange(id, action)
      setEntries(await listMyOfflineChanges())
    } catch {
      setFeedback('Could not update the saved change.')
    } finally {
      setSyncing(false)
    }
  }

  if (!isOffline && !entries.length && !open) return null

  return (
    <div
      role="status"
      aria-live="polite"
      className={cn(
        'sticky top-0 z-30 flex flex-wrap items-center justify-between gap-2 rounded-2xl border border-amber-200/60 bg-amber-50/90 px-4 py-3 text-sm text-amber-900 shadow-sm backdrop-blur dark:border-amber-400/20 dark:bg-amber-900/20 dark:text-amber-100',
        className
      )}
    >
      <div className="flex items-center gap-2">
        {isOffline && <WifiOff className="h-4 w-4" />}
        <span className="font-semibold">{isOffline ? 'You are offline' : `${entries.length} saved change${entries.length === 1 ? '' : 's'}`}</span>
      </div>
      <button type="button" aria-expanded={open} className="rounded-full border px-3 py-1 text-xs font-semibold" onClick={() => setOpen(!open)}>
        Sync Center
      </button>
      {open && (
        <section aria-label="Sync Center" className="w-full space-y-2">
          {entries.length ? (
            <ul className="max-h-48 space-y-1 overflow-auto">
              {entries.map(entry => (
                <li key={entry.id}>
                  {entry.meta?.kind?.replaceAll('-', ' ') || 'Saved change'} · {new Date(entry.createdAt).toLocaleString()}
                  {entry.failed && (
                    <span className="flex flex-wrap items-center gap-2">
                      <span>Action needed</span>
                      <button type="button" className="underline" disabled={syncing || isOffline} onClick={() => void recover(entry.id, 'retry')}>Retry</button>
                      <button type="button" className="underline" disabled={syncing} onClick={() => void recover(entry.id, 'discard')}>Discard</button>
                    </span>
                  )}
                </li>
              ))}
            </ul>
          ) : <p>No pending changes for this account.</p>}
          <button
            type="button"
            disabled={syncing || isOffline || !entries.length}
            onClick={() => void retry()}
            className="inline-flex items-center gap-2 rounded-full border px-3 py-1 text-xs font-semibold disabled:opacity-50"
          >
            <RefreshCw className="h-3.5 w-3.5" />
            {syncing ? 'Syncing…' : 'Retry sync'}
          </button>
          {feedback && <p role="status">{feedback}</p>}
        </section>
      )}
    </div>
  )
}
