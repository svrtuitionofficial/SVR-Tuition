import { NextRequest, NextResponse } from 'next/server'
import { runPaymentReminderDispatch } from '@/lib/payment-reminders'
import { createAdminClient } from '@/lib/supabase/admin'
import { acquireCronLock, deadlineFor, logCronSummary } from '@/lib/cron'
import { getTodayIST } from '@/lib/date-utils'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

function isAuthorizedCronRequest(request: NextRequest): boolean {
  const secret = process.env.CRON_SECRET

  if (!secret) {
    // Allow local manual testing when CRON_SECRET is not configured.
    return process.env.NODE_ENV !== 'production'
  }

  const authorizationHeader = request.headers.get('authorization')
  const bearerToken = authorizationHeader?.startsWith('Bearer ')
    ? authorizationHeader.slice('Bearer '.length)
    : null

  const alternateSecret = request.headers.get('x-cron-secret')

  return bearerToken === secret || alternateSecret === secret
}

/**
 * Monthly fee reminder emails. Vercel cron "0 3 10-12 * *" (08:30 IST on the 10th–12th): the first run sends,
 * the next two only resume whatever the time budget or Gmail's daily limit left (every payment row is stamped as
 * it is mailed, so nothing is mailed twice).
 */
export async function GET(request: NextRequest) {
  const started = Date.now()
  try {
    if (!isAuthorizedCronRequest(request)) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    const lock = await acquireCronLock(createAdminClient(), 'payment-reminders', getTodayIST(), maxDuration + 10)
    if (!lock) {
      return NextResponse.json(logCronSummary('payment-reminders', started, { success: true, skipped: true, reason: 'Another run is in progress' }))
    }
    try {
      const result = await runPaymentReminderDispatch({ force: false, deadlineAt: deadlineFor(started, maxDuration) })
      const { failures, ...counts } = result
      logCronSummary('payment-reminders', started, { ...counts, failures: failures?.length ?? 0 })
      await lock.release(counts)
      return NextResponse.json(result)
    } catch (error) {
      await lock.release({ success: false })
      throw error
    }
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error'
    logCronSummary('payment-reminders', started, { success: false, error: message })
    return NextResponse.json({ success: false, error: message }, { status: 500 })
  }
}
