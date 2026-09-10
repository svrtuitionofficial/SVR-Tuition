'use client'

import { useEffect } from 'react'
import { startClientMetrics } from '@/lib/perf-metrics'
import { initializeBackgroundSync, listenForNetworkRecovery } from '@/lib/background-sync'

export function ClientMetrics() {
  useEffect(() => {
    startClientMetrics()
    initializeBackgroundSync()
    
    // Listen for network recovery and trigger sync
    const cleanup = listenForNetworkRecovery()
    
    return cleanup
  }, [])

  return null
}
