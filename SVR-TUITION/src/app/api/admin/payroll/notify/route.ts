import { NextRequest, NextResponse } from 'next/server'
import { sanitizeUUID } from '@/lib/sanitize'
import { dbRateLimit, tooManyRequests } from '@/lib/rate-limit'
import { notifyUsers, requireAdmin, type AnyDb } from '@/lib/admin-control/auth'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']

/**
 * POST /api/admin/payroll/notify { runId } — admin: tells every tutor on an approved / paid payroll run that their
 * payslip is ready (in-app notification + push, link /tutor/payslips). Amounts are not put in the notification.
 */
export async function POST(request: NextRequest) {
  const viewer = await requireAdmin()
  if (viewer instanceof NextResponse) return viewer
  const body = (await request.json().catch(() => null)) as { runId?: string } | null
  const runId = sanitizeUUID(body?.runId)
  if (!runId) return NextResponse.json({ error: 'Which payroll?' }, { status: 400 })

  const limit = await dbRateLimit(viewer.admin, `payroll-notify:${viewer.userId}`, 10, 3600)
  if (!limit.success) return tooManyRequests(limit)

  // The admin's own token: RLS + the run's status decide what can be read.
  const db = viewer.supabase as AnyDb
  const { data: run, error } = await db.from('payroll_runs').select('id, month, year, status').eq('id', runId).maybeSingle()
  if (error) return NextResponse.json({ error: error.message }, { status: 500 })
  if (!run) return NextResponse.json({ error: 'Payroll not found' }, { status: 404 })
  const r = run as { month: number; year: number; status: string }
  if (r.status === 'draft') return NextResponse.json({ error: 'Approve the payroll before notifying tutors' }, { status: 400 })

  const { data: lines, error: linesError } = await db.from('payroll_lines').select('tutor_id').eq('run_id', runId).limit(1000)
  if (linesError) return NextResponse.json({ error: linesError.message }, { status: 500 })
  const tutors = ((lines ?? []) as Array<{ tutor_id: string }>).map((l) => l.tutor_id)
  const period = `${MONTHS[r.month - 1]} ${r.year}`
  const notified = await notifyUsers(viewer.admin, tutors, {
    title: 'Payslip ready',
    message: `Your payslip for ${period} is ready. Open My payslips to view or download it.`,
    link: '/tutor/payslips',
    senderId: viewer.userId,
    relatedId: runId,
  })
  return NextResponse.json({ success: true, notified }, { headers: { 'Cache-Control': 'private, no-store' } })
}
