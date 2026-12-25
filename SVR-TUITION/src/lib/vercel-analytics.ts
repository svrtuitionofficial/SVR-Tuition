import type { BeforeSendEvent } from '@vercel/analytics/next'

const BLOCKED_PATH_PREFIXES = ['/auth/', '/api/']
const BLOCKED_PATHS = new Set(['/auth', '/reset-password', '/forgot-password'])
const PUBLIC_UTM_PATHS = new Set(['/', '/enquire', '/toppers', '/contact'])
const ALLOWED_UTM_KEYS = new Set([
  'utm_source',
  'utm_medium',
  'utm_campaign',
  'utm_content',
  'utm_term',
])

/**
 * Scrubs sensitive paths, tokens, and arbitrary query parameters before any
 * Vercel Web Analytics or Speed Insights payload leaves the browser.
 */
export function sanitizeTelemetryUrl(rawUrl: string): string | null {
  let parsed: URL
  try {
    parsed = new URL(rawUrl)
  } catch {
    return null
  }

  const { pathname } = parsed
  if (
    BLOCKED_PATHS.has(pathname) ||
    BLOCKED_PATH_PREFIXES.some((prefix) => pathname.startsWith(prefix))
  ) {
    return null
  }

  const keepUtm = PUBLIC_UTM_PATHS.has(pathname)
  const kept = new URLSearchParams()
  if (keepUtm) {
    for (const [key, value] of parsed.searchParams.entries()) {
      if (ALLOWED_UTM_KEYS.has(key.toLowerCase()) && value) {
        kept.set(key.toLowerCase(), value)
      }
    }
  }

  parsed.search = kept.toString()
  parsed.hash = ''

  return parsed.toString()
}

export function sanitizeAnalyticsEvent(event: BeforeSendEvent): BeforeSendEvent | null {
  const url = sanitizeTelemetryUrl(event.url)
  if (!url) return null
  return { ...event, url }
}

export function sanitizeSpeedInsightsEvent<T extends { url: string }>(event: T): T | null {
  const url = sanitizeTelemetryUrl(event.url)
  if (!url) return null
  return { ...event, url }
}
