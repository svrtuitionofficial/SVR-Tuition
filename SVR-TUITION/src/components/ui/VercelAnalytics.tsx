'use client'

import { Analytics } from '@vercel/analytics/next'
import { SpeedInsights } from '@vercel/speed-insights/next'
import { sanitizeAnalyticsEvent, sanitizeSpeedInsightsEvent } from '@/lib/vercel-analytics'

export function VercelAnalytics() {
  return (
    <>
      <Analytics beforeSend={sanitizeAnalyticsEvent} />
      <SpeedInsights beforeSend={sanitizeSpeedInsightsEvent} />
    </>
  )
}
