import { NextRequest, NextResponse } from 'next/server'
import { runFeeDunning, runWeeklyDigest } from '@/lib/engagement-jobs'
import { getTodayIST } from '@/lib/date-utils'
import { createAdminClient } from '@/lib/supabase/admin'
import { acquireCronLock, deadlineFor, logCronSummary } from '@/lib/cron'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * Daily 9:00 AM IST (03:30 UTC): fee dunning every day, weekly parent digest on Sundays.
 * Vercel cron schedule: "30 3 * * *"
 */
function isAuthorizedCronRequest(request: NextRequest): boolean {
  const secret = process.env.CRON_SECRET
  if (!secret) return process.env.NODE_ENV !== 'production'
  const authorizationHeader = request.headers.get('authorization')
  const bearerToken = authorizationHeader?.startsWith('Bearer ') ? authorizationHeader.slice('Bearer '.length) : null
  return bearerToken === secret || request.headers.get('x-cron-secret') === secret
}

const settle = <T,>(p: Promise<T>) => p.catch((error: unknown) => ({ success: false, error: error instanceof Error ? error.message : 'Unexpected error' }))

export async function GET(request: NextRequest) {
  const started = Date.now()
  if (!isAuthorizedCronRequest(request)) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  }
  const today = getTodayIST()
  const lock = await acquireCronLock(createAdminClient(), 'engagement', today, maxDuration + 10)
  if (!lock) return NextResponse.json(logCronSummary('engagement', started, { skipped: true, reason: 'Another run is in progress' }))
  // Both jobs share one budget; each stops cleanly and its claims make a retry skip what was delivered.
  const deadlineAt = deadlineFor(started, maxDuration)
  const dunning = await settle(runFeeDunning({ deadlineAt }))
  const isSunday = new Date(`${today}T12:00:00Z`).getUTCDay() === 0
  const digest = isSunday ? await settle(runWeeklyDigest({ deadlineAt, scheduled: true })) : { skipped: true, reason: 'Weekly digest runs on Sundays' }
  const summary = { dunning, digest }
  logCronSummary('engagement', started, summary)
  await lock.release(summary)
  return NextResponse.json(summary)
}
