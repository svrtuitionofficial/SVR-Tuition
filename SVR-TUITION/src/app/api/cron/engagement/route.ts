import { NextRequest, NextResponse } from 'next/server'
import { runFeeDunning, runWeeklyDigest } from '@/lib/engagement-jobs'
import { getTodayIST } from '@/lib/date-utils'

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
  if (!isAuthorizedCronRequest(request)) {
    return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  }
  const dunning = await settle(runFeeDunning())
  const isSunday = new Date(`${getTodayIST()}T12:00:00Z`).getUTCDay() === 0
  const digest = isSunday ? await settle(runWeeklyDigest()) : { skipped: true, reason: 'Weekly digest runs on Sundays' }
  return NextResponse.json({ dunning, digest })
}
