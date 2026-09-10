'use client'

import { useEffect, useRef } from 'react'
import { flushOfflineQueue } from '@/lib/offline-queue'
import { toast } from 'sonner'

/**
 * Listens for the browser `online` event and:
 * 1. Flushes the offline write-queue.
 * 2. Dispatches a `svr:data-refresh` custom event so page components
 *    know to re-fetch their data.
 * 3. Shows a toast notification.
 *
 * Call `useOnlineSync(refreshCallback)` in any component that should
 * auto-refresh when connectivity resumes.
 */
export function useOnlineSync(onRefresh?: () => void) {
  const refreshRef = useRef(onRefresh)
  useEffect(() => {
    refreshRef.current = onRefresh
  }, [onRefresh])

  useEffect(() => {
    if (typeof window === 'undefined') return

    const handleOnline = async () => {
      toast.success('Back online — syncing your data...')

      // Flush queued writes
      try {
        await flushOfflineQueue()
      } catch (error) {
        console.warn('Failed to flush offline queue:', error)
      }

      // Notify all listeners to refresh their data
      window.dispatchEvent(new CustomEvent('svr:data-refresh'))

      // Call the local refresh callback
      refreshRef.current?.()
    }

    // Also listen for the custom event so components without
    // direct online listeners still get refreshed.
    const handleDataRefresh = () => {
      refreshRef.current?.()
    }

    window.addEventListener('online', handleOnline)
    window.addEventListener('svr:data-refresh', handleDataRefresh)

    return () => {
      window.removeEventListener('online', handleOnline)
      window.removeEventListener('svr:data-refresh', handleDataRefresh)
    }
  }, [])
}
