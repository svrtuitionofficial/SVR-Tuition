type MetricPayload = {
  name: string
  value: number
  delta?: number
  id?: string
  rating?: string
  timestamp?: number
  path?: string
  unit?: string
  extra?: Record<string, unknown>
}

type LayoutShiftEntry = PerformanceEntry & {
  hadRecentInput: boolean
  value: number
}

type EventTimingEntry = PerformanceEventTiming & { interactionId?: number }

const METRICS_ENDPOINT = '/api/metrics'
let metricsStarted = false

function sendMetric(payload: MetricPayload) {
  if (typeof window === 'undefined') return

  const body = JSON.stringify({
    ...payload,
    timestamp: payload.timestamp ?? Date.now(),
    path: payload.path ?? window.location.pathname,
  })

  if (navigator.sendBeacon) {
    const blob = new Blob([body], { type: 'application/json' })
    navigator.sendBeacon(METRICS_ENDPOINT, blob)
    return
  }

  void fetch(METRICS_ENDPOINT, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body,
    keepalive: true,
  })
}

export function markClientMetric(name: string, extra?: Record<string, unknown>) {
  if (typeof window === 'undefined' || typeof performance === 'undefined') return

  performance.mark(name)
  sendMetric({
    name: `mark:${name}`,
    value: performance.now(),
    unit: 'ms',
    extra,
  })
}

export function logAuthRefreshFailure(
  error: unknown,
  context?: { reason?: string; attempts?: number }
) {
  const reason = context?.reason
    || (error instanceof Error ? error.message : String(error))

  sendMetric({
    name: 'auth_refresh_failure',
    value: 1,
    extra: {
      reason,
      attempts: context?.attempts ?? null,
      online: typeof navigator !== 'undefined' ? navigator.onLine : null,
    },
  })
}

export function startClientMetrics() {
  if (metricsStarted || typeof window === 'undefined' || typeof PerformanceObserver === 'undefined') {
    return
  }

  metricsStarted = true

  const navigationEntries = performance.getEntriesByType('navigation')
  const navigationEntry = navigationEntries[0] as PerformanceNavigationTiming | undefined
  if (navigationEntry) {
    const ttfb = Math.max(0, navigationEntry.responseStart - navigationEntry.requestStart)
    sendMetric({ name: 'ttfb', value: ttfb, unit: 'ms' })
  }

  let lcpValue = 0
  let clsValue = 0
  let inpValue = 0
  let fcpValue = 0
  let finalized = false

  let lcpObserver: PerformanceObserver | null = null
  let clsObserver: PerformanceObserver | null = null
  let inpObserver: PerformanceObserver | null = null
  let paintObserver: PerformanceObserver | null = null

  try {
    lcpObserver = new PerformanceObserver((list) => {
      const entries = list.getEntries()
      const lastEntry = entries[entries.length - 1] as PerformanceEntry | undefined
      if (lastEntry) {
        lcpValue = lastEntry.startTime
      }
    })
    lcpObserver.observe({ type: 'largest-contentful-paint', buffered: true })
  } catch {
    lcpObserver = null
  }

  try {
    clsObserver = new PerformanceObserver((list) => {
      for (const entry of list.getEntries() as LayoutShiftEntry[]) {
        if (!entry.hadRecentInput) {
          clsValue += entry.value
        }
      }
    })
    clsObserver.observe({ type: 'layout-shift', buffered: true })
  } catch {
    clsObserver = null
  }

  try {
    inpObserver = new PerformanceObserver((list) => {
      for (const entry of list.getEntries() as EventTimingEntry[]) {
        if (entry.interactionId && entry.duration > inpValue) {
          inpValue = entry.duration
        }
      }
    })
    ;(inpObserver as PerformanceObserver & { observe: (options: PerformanceObserverInit & { durationThreshold?: number }) => void })
      .observe({ type: 'event', buffered: true, durationThreshold: 40 })
  } catch {
    inpObserver = null
  }

  try {
    paintObserver = new PerformanceObserver((list) => {
      for (const entry of list.getEntries()) {
        if (entry.name === 'first-contentful-paint') {
          fcpValue = entry.startTime
        }
      }
    })
    paintObserver.observe({ type: 'paint', buffered: true })
  } catch {
    paintObserver = null
  }

  const finalize = () => {
    if (finalized) return
    finalized = true

    lcpObserver?.disconnect()
    clsObserver?.disconnect()
    inpObserver?.disconnect()
    paintObserver?.disconnect()

    if (lcpValue > 0) sendMetric({ name: 'lcp', value: lcpValue, unit: 'ms' })
    sendMetric({ name: 'cls', value: clsValue })
    if (inpValue > 0) sendMetric({ name: 'inp', value: inpValue, unit: 'ms' })
    if (fcpValue > 0) sendMetric({ name: 'fcp', value: fcpValue, unit: 'ms' })
  }

  const finalizeOnHidden = () => {
    if (document.visibilityState === 'hidden') {
      finalize()
    }
  }

  window.addEventListener('pagehide', finalize, { once: true })
  document.addEventListener('visibilitychange', finalizeOnHidden, { once: true })
}
