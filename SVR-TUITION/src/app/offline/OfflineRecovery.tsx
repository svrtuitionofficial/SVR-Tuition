'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import { RefreshCw, Wifi, WifiOff } from 'lucide-react'

function getRecoveryTarget() {
  if (typeof window === 'undefined') return '/'

  const currentPath = `${window.location.pathname}${window.location.search}`
  if (window.location.pathname !== '/offline') {
    return currentPath
  }

  try {
    const lastRoute = localStorage.getItem('svr-last-route')
    if (lastRoute?.startsWith('/')) {
      return lastRoute
    }
  } catch {
    // Ignore storage errors and use home as the safest fallback.
  }

  return '/'
}

export function OfflineRecovery() {
  const [isOnline, setIsOnline] = useState(false)
  const [retrying, setRetrying] = useState(false)
  const [recoveryTarget, setRecoveryTarget] = useState('/')

  useEffect(() => {
    if (typeof navigator === 'undefined') return
    setRecoveryTarget(getRecoveryTarget())

    const goOnline = () => {
      setIsOnline(true)
      setRetrying(true)
      const target = getRecoveryTarget()
      setRecoveryTarget(target)
      window.setTimeout(() => {
        window.location.replace(target)
      }, 600)
    }

    setIsOnline(navigator.onLine)
    if (navigator.onLine) {
      goOnline()
      return
    }

    window.addEventListener('online', goOnline)
    return () => window.removeEventListener('online', goOnline)
  }, [])

  const retryNow = () => {
    setRetrying(true)
    window.location.replace(getRecoveryTarget())
  }

  return (
    <section className="w-full max-w-md rounded-2xl border border-border/70 bg-card/70 p-8 text-center shadow-sm backdrop-blur-sm">
      <div className="mx-auto flex h-12 w-12 items-center justify-center rounded-full bg-muted">
        {isOnline ? <Wifi className="h-5 w-5 text-emerald-600" /> : <WifiOff className="h-5 w-5 text-amber-600" />}
      </div>
      <h1 className="mt-4 text-2xl font-semibold tracking-tight">
        {isOnline ? 'Reconnecting' : 'Opening saved app data'}
      </h1>
      <p className="mt-3 text-sm text-muted-foreground">
        {isOnline
          ? 'Your connection is back. Loading the latest app screen now.'
          : 'You can keep using screens that were opened before. This page will retry automatically when the connection returns.'}
      </p>
      <div className="mt-6 flex flex-col gap-3">
        <button
          type="button"
          onClick={retryNow}
          disabled={retrying}
          className="inline-flex items-center justify-center gap-2 rounded-lg bg-primary px-4 py-2.5 text-sm font-medium text-primary-foreground transition-opacity hover:opacity-90 disabled:cursor-wait disabled:opacity-70"
        >
          <RefreshCw className={`h-4 w-4 ${retrying ? 'animate-spin' : ''}`} />
          {retrying ? 'Retrying' : 'Retry now'}
        </button>
        <Link
          href={recoveryTarget}
          className="inline-flex items-center justify-center rounded-lg border border-border px-4 py-2.5 text-sm font-medium text-foreground transition-colors hover:bg-muted"
        >
          Open saved screen
        </Link>
      </div>
    </section>
  )
}
