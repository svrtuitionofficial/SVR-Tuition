'use client'

import { Analytics } from '@vercel/analytics/next'
import { sanitizeAnalyticsEvent } from '@/lib/vercel-analytics'

export function VercelAnalytics() {
  return <Analytics beforeSend={sanitizeAnalyticsEvent} />
}
