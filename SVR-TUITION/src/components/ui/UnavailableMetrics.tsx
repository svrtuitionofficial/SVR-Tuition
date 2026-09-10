'use client'

import { useEffect } from 'react'
import { markClientMetric } from '@/lib/perf-metrics'

type UnavailableMetricsProps = {
  nextPath?: string | null
}

export function UnavailableMetrics({ nextPath }: UnavailableMetricsProps) {
  useEffect(() => {
    markClientMetric('unavailable_page_view', nextPath ? { nextPath } : undefined)
  }, [nextPath])

  return null
}
