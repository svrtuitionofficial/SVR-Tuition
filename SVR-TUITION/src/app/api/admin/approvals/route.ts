import { NextRequest, NextResponse } from 'next/server'
import { getViewer } from '@/lib/report-card/auth'
import { dbRateLimit, tooManyRequests } from '@/lib/rate-limit'
import { fullAdminIds, notifyUsers, type AnyDb } from '@/lib/admin-control/auth'
import { APPROVAL_LABELS, parseApprovalRequest } from '@/lib/admin-control/approvals'

export const dynamic = 'force-dynamic'

/**
 * POST /api/admin/approvals — a sub-admin or tutor asks the owner to approve an action.
 * Body: { type, summary, reason?, amount? (paise), payload }. Inserted with the caller's own token (RLS:
 * requested_by = caller), then every owner gets an in-app notification + push.
 */
export async function POST(request: NextRequest) {
  const viewer = await getViewer()
  if (viewer instanceof NextResponse) return viewer
  if (viewer.role !== 'admin' && viewer.role !== 'tutor') return NextResponse.json({ error: 'Only staff can request approvals' }, { status: 403 })

  const limit = await dbRateLimit(viewer.admin, `approval-request:${viewer.userId}`, 60, 3600)
  if (!limit.success) return tooManyRequests(limit)

  const parsed = parseApprovalRequest(await request.json().catch(() => null))
  if (!parsed.ok) return NextResponse.json({ error: parsed.error }, { status: 400 })
  const v = parsed.value

  const { data, error } = await (viewer.supabase as AnyDb)
    .from('approval_requests')
    .insert({ type: v.type, summary: v.summary, reason: v.reason, amount: v.amount, payload: v.payload, requested_by: viewer.userId })
    .select('id')
    .single()
  if (error) {
    const missing = /42P01|PGRST205|does not exist/i.test(`${error.code ?? ''} ${error.message ?? ''}`)
    return NextResponse.json({ error: missing ? 'Approvals are not set up yet (20261006_admin_control.sql)' : error.message, code: missing ? 'unavailable' : undefined }, { status: missing ? 503 : 400 })
  }

  try {
    const owners = (await fullAdminIds(viewer.admin)).filter((id) => id !== viewer.userId)
    await notifyUsers(viewer.admin, owners, {
      title: `Approval needed: ${APPROVAL_LABELS[v.type]}`,
      message: v.summary,
      link: '/admin/approvals',
      senderId: viewer.userId,
      relatedId: (data as { id: string }).id,
      priority: 'high',
    })
  } catch (e) {
    console.warn('[approvals] owner notification failed:', e instanceof Error ? e.message : e)
  }
  return NextResponse.json({ id: (data as { id: string }).id }, { headers: { 'Cache-Control': 'private, no-store' } })
}
