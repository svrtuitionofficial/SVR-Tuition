import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { isAuthorizedCronRequest } from '@/lib/cron-auth'
import { acquireCronLock, deadlineFor, logCronSummary } from '@/lib/cron'
import { getTodayIST } from '@/lib/date-utils'
import { runFeeDueReminders } from '@/lib/fees/fee-due'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * Fee-due reminders with a one-tap UPI pay link, daily at 09:00 IST (vercel.json "30 3 * * *"). It only sends on the
 * due day from fee_rules (and on the last grace day when a late fee is set); every other day it returns skipped.
 */
export async function GET(request: NextRequest) {
  const started = Date.now()
  if (!isAuthorizedCronRequest(request)) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  const db = createAdminClient()
  if (!db) return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  const lock = await acquireCronLock(db, 'fee-due', getTodayIST(), maxDuration + 10)
  if (!lock) return NextResponse.json(logCronSummary('fee-due', started, { success: true, skipped: true, reason: 'Another run is in progress' }))
  try {
    const result = await runFeeDueReminders(db, { deadlineAt: deadlineFor(started, maxDuration) })
    logCronSummary('fee-due', started, { ...result })
    await lock.release({ ...result })
    return NextResponse.json(result)
  } catch (error) {
    await lock.release({ success: false })
    const message = error instanceof Error ? error.message : 'Unexpected error'
    logCronSummary('fee-due', started, { success: false, error: message })
    return NextResponse.json({ success: false, error: message }, { status: 500 })
  }
}
