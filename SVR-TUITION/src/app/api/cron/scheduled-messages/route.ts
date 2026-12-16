import { dispatchAssignmentPush } from '@/lib/assignment-push'
import { NextRequest, NextResponse } from 'next/server'
import { isAuthorizedCronRequest } from '@/lib/cron-auth'
import { createAdminClient } from '@/lib/supabase/admin'
import { acquireCronLock, deadlineFor, logCronSummary } from '@/lib/cron'
import { runOpsCron } from '@/lib/ops/runner'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * Every 15 minutes (GitHub Actions .github/workflows/scheduled-messages.yml, Bearer CRON_SECRET): due scheduled
 * messages, automatic message triggers, live-class reminders, admissions follow-up reminders and queued emails.
 */
async function run(request: NextRequest) {
  const started = Date.now()
  if (!isAuthorizedCronRequest(request)) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  const db = createAdminClient()
  if (!db) return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  // One run per 15-minute slot; an overlapping trigger (manual + scheduled) is skipped.
  const slot = String(Math.floor(started / (15 * 60_000)))
  const lock = await acquireCronLock(db, 'scheduled-messages', slot, maxDuration + 10)
  if (!lock) return NextResponse.json(logCronSummary('scheduled-messages', started, { skipped: true, reason: 'Another run is in progress' }))
  await dispatchAssignmentPush()
  const summary = await runOpsCron(db, { deadlineAt: deadlineFor(started, maxDuration) })
  logCronSummary('scheduled-messages', started, summary)
  await lock.release(summary)
  return NextResponse.json(summary)
}

export const GET = run
export const POST = run
