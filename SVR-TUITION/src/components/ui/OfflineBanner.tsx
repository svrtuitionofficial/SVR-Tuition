'use client'

import { useState, useEffect } from 'react'
import { WifiOff } from 'lucide-react'

/**
 * A small banner that appears when the user is offline.
 * Auto-hides when connectivity resumes.
 */
export function OfflineBanner() {
  const [isOffline, setIsOffline] = useState(false)

  useEffect(() => {
    if (typeof window === 'undefined') return

    // Set initial state
    setIsOffline(!navigator.onLine)

    const goOffline = () => setIsOffline(true)
    const goOnline = () => setIsOffline(false)

    window.addEventListener('offline', goOffline)
    window.addEventListener('online', goOnline)

    return () => {
      window.removeEventListener('offline', goOffline)
      window.removeEventListener('online', goOnline)
    }
  }, [])

  if (!isOffline) return null

  return (
    <div className="flex items-center justify-center gap-2 bg-amber-500 text-white text-sm font-medium px-4 py-2">
      <WifiOff className="h-4 w-4 shrink-0" />
      <span>You&apos;re offline</span>
    </div>
  )
}
