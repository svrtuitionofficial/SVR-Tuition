'use client'

import { useEffect, useState } from 'react'
import { RefreshCw, WifiOff } from 'lucide-react'
import { cn } from '@/lib/utils'
import { markClientMetric } from '@/lib/perf-metrics'

type OfflineStatusBannerProps = {
  className?: string
}

export function OfflineStatusBanner({ className }: OfflineStatusBannerProps) {
  const [isOffline, setIsOffline] = useState(false)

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

  if (!isOffline) return null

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
        <WifiOff className="h-4 w-4" />
        <span className="font-semibold">You are offline.</span>
        <span className="text-amber-700/80 dark:text-amber-100/70">Some data may be outdated.</span>
      </div>
      <button
        type="button"
        onClick={() => window.location.reload()}
        className="inline-flex items-center gap-2 rounded-full border border-amber-200/80 bg-white/70 px-3 py-1 text-xs font-semibold text-amber-900 transition-colors hover:bg-white dark:border-amber-200/30 dark:bg-amber-900/40 dark:text-amber-100"
      >
        <RefreshCw className="h-3.5 w-3.5" />
        Retry
      </button>
    </div>
  )
}
