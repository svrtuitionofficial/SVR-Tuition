import { timingSafeEqual } from 'node:crypto'
import type { NextRequest } from 'next/server'
import { assertStagingServerConfig, isStaging, shouldEnforceFailClosedConfig } from '@/lib/staging-guard'

function secretMatches(provided: string | null, expected: string): boolean {
  if (!provided) return false
  const a = Buffer.from(provided)
  const b = Buffer.from(expected)
  if (a.length !== b.length) return false
  return timingSafeEqual(a, b)
}

/** Vercel cron (Bearer CRON_SECRET) or a manual call with x-cron-secret; fails closed on misconfigured/staging/prod envs. */
export function isAuthorizedCronRequest(request: NextRequest): boolean {
  if (shouldEnforceFailClosedConfig() && !assertStagingServerConfig().ok) {
    return false
  }
  if (isStaging() && process.env.STAGING_DISABLE_CRONS?.trim().toLowerCase() === 'true') {
    return false
  }
  const secret = process.env.CRON_SECRET?.trim()
  if (!secret) {
    if (isStaging()) return false
    return process.env.NODE_ENV !== 'production'
  }
  const authorizationHeader = request.headers.get('authorization')
  const bearerToken = authorizationHeader?.startsWith('Bearer ') ? authorizationHeader.slice('Bearer '.length) : null
  return secretMatches(bearerToken, secret) || secretMatches(request.headers.get('x-cron-secret'), secret)
}
