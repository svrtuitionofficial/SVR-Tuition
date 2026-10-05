import { NextRequest, NextResponse } from 'next/server'
import { acquireCronLock, deadlineFor } from '@/lib/cron'
import { getViewer } from '@/lib/report-card/auth'
import { isNotFutureMonth, isValidMonth } from '@/lib/report-card/data'
import { readMonth } from '@/lib/report-card/roster'
import { decideScope, scopeStudents, tutorBatchIds } from '@/lib/report-card/scope'
import { isReportCardMailerConfigured, ReportCardsUnavailableError, runReportCardEmails } from '@/lib/report-card/send'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/** Stop starting new mails this long before maxDuration: one PDF + SMTP round trip can take a few seconds. */
const RESERVE_MS = 15_000
/** How long a send call may hold the month's lock (a crashed call frees it after this). */
const LOCK_TTL_SECONDS = 75
const LOCK_RETRY_SECONDS = 30
/** Most students one explicit resend (`force`) may cover. */
const MAX_FORCE = 100

/**
 * POST /api/report-cards/send
 * Body: { month, year, scope: 'all' | 'batch' | 'students', batchId?, studentIds?, channel: 'email', cursor?, force? }
 * `force` (scope 'students', up to 100): email again even when the month was already emailed.
 * Emails the month's report card (PDF) to every student in scope and their linked parents, ~45 s per call.
 * Students are processed in id order after [cursor]; the answer carries the next cursor so the client keeps
 * calling until `remaining` is 0. Students already emailed for the month are skipped (never a duplicate).
 * One call per month at a time: a second sender gets 429 with `retryAfter`.
 */
export async function POST(request: NextRequest) {
  const started = Date.now()
  const viewer = await getViewer()
  if (viewer instanceof NextResponse) return viewer

  let body: Record<string, unknown>
  try {
    body = (await request.json()) as Record<string, unknown>
  } catch {
    return NextResponse.json({ error: 'Invalid JSON body' }, { status: 400 })
  }
  if (!body || typeof body !== 'object') return NextResponse.json({ error: 'Invalid JSON body' }, { status: 400 })

  const channel = typeof body.channel === 'string' ? body.channel : 'email'
  if (channel !== 'email') {
    return NextResponse.json({ error: 'Only email report cards are sent by the server. WhatsApp messages are sent from the app.' }, { status: 400 })
  }
  const { month, year } = readMonth(body)
  if (!isValidMonth(month, year)) return NextResponse.json({ error: 'Choose a valid month' }, { status: 400 })
  if (!isNotFutureMonth(month, year)) return NextResponse.json({ error: 'Report cards cannot be sent for a future month' }, { status: 400 })

  const batches = viewer.role === 'tutor' ? await tutorBatchIds(viewer.admin, viewer.userId) : []
  const decision = decideScope(viewer.role, batches, { scope: body.scope, batchId: body.batchId, studentIds: body.studentIds })
  if (!decision.ok) return NextResponse.json({ error: decision.error }, { status: decision.status })

  if (!isReportCardMailerConfigured()) {
    return NextResponse.json({ error: 'Email service is not configured. Set GMAIL_USER and GMAIL_APP_PASSWORD.' }, { status: 503 })
  }

  let students: Awaited<ReturnType<typeof scopeStudents>>
  try {
    students = await scopeStudents(viewer.admin, decision)
  } catch (error) {
    return NextResponse.json({ error: error instanceof Error ? error.message : 'Could not load students' }, { status: 500 })
  }
  const cursor = typeof body.cursor === 'string' && body.cursor ? body.cursor : null
  // scopeStudents sorts by id, so "after the cursor" is a stable resume point across calls.
  const pending = cursor ? students.filter((s) => s.id > cursor) : students
  const total = students.length

  const lock = await acquireCronLock(viewer.admin, 'report-cards:send', `${year}-${String(month).padStart(2, '0')}`, LOCK_TTL_SECONDS)
  if (!lock) {
    return NextResponse.json(
      { error: 'Another report card send is in progress for this month. Please wait.', retryAfter: LOCK_RETRY_SECONDS },
      { status: 429, headers: { 'Retry-After': String(LOCK_RETRY_SECONDS) } }
    )
  }

  try {
    const run = await runReportCardEmails(viewer.admin, {
      studentIds: pending.map((s) => s.id),
      month,
      year,
      sentBy: viewer.userId,
      deadlineAt: deadlineFor(started, maxDuration, RESERVE_MS),
      // Resend only for a hand-picked list: a whole-school resend by mistake would mail every family twice.
      force: body.force === true && decision.studentIds != null && decision.studentIds.length <= MAX_FORCE,
    })
    const nextCursor = run.processed > 0 ? pending[run.processed - 1].id : (cursor ?? '')
    const result = {
      total,
      sent: run.sent,
      skipped: run.skipped,
      failed: run.failed,
      processed: run.processed,
      remaining: Math.max(0, pending.length - run.processed),
      stoppedForLimit: run.stoppedForLimit,
      failures: run.failures,
      cursor: nextCursor,
    }
    await lock.release({ ...result, failures: result.failures.length, ms: Date.now() - started })
    return NextResponse.json(result, { headers: { 'Cache-Control': 'private, no-store' } })
  } catch (error) {
    await lock.release({ error: error instanceof Error ? error.message : 'failed', ms: Date.now() - started })
    if (error instanceof ReportCardsUnavailableError) {
      return NextResponse.json({ error: error.message, code: 'unavailable' }, { status: 503 })
    }
    console.error('[report-cards] send failed:', error)
    return NextResponse.json({ error: error instanceof Error ? error.message : 'Could not send report cards' }, { status: 500 })
  }
}
