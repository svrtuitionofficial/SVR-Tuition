import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { cleanText, sanitizeUUID } from '@/lib/sanitize'
import { notifyUsers, requireFullAdmin, type AnyDb } from '@/lib/admin-control/auth'
import { APPROVAL_LABELS, executeApproval, type ApprovalRecord } from '@/lib/admin-control/approvals'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * POST /api/admin/approvals/:id/decide — owner only. Body: { decision: 'approve' | 'reject', note? }.
 * The pending request is claimed atomically (status pending → approved / rejected), so a double tap or two owners
 * never run the action twice. Approve then performs it (delete student, fee waiver, refund, discount, salary
 * payment); if that fails the request ends 'failed' with the error. The requester is notified either way.
 */
export async function POST(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const viewer = await requireFullAdmin()
  if (viewer instanceof NextResponse) return viewer
  const id = sanitizeUUID((await params).id)
  if (!id) return NextResponse.json({ error: 'Invalid request id' }, { status: 400 })

  const body = (await request.json().catch(() => null)) as { decision?: string; note?: unknown } | null
  const decision = body?.decision
  if (decision !== 'approve' && decision !== 'reject') return NextResponse.json({ error: 'Choose approve or reject' }, { status: 400 })
  const note = cleanText(body?.note, 1000, true) || null
  if (decision === 'reject' && !note) return NextResponse.json({ error: 'Add a note saying why' }, { status: 400 })

  const service = createAdminClient() as AnyDb
  if (!service) return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  const owner = viewer.supabase as AnyDb

  const { data: claimed, error: claimError } = await service
    .from('approval_requests')
    .update({ status: decision === 'approve' ? 'approved' : 'rejected', decided_by: viewer.userId, decided_at: new Date().toISOString(), note })
    .eq('id', id)
    .eq('status', 'pending')
    .select('id, type, payload, reason, summary, requested_by')
    .maybeSingle()
  if (claimError) return NextResponse.json({ error: claimError.message }, { status: 500 })
  if (!claimed) return NextResponse.json({ error: 'This request was already decided or cancelled' }, { status: 409 })
  const req = claimed as ApprovalRecord & { summary: string; requested_by: string }

  let status = decision === 'approve' ? 'approved' : 'rejected'
  let result: Record<string, unknown> | null = null
  let failure: string | null = null
  if (decision === 'approve') {
    try {
      result = await executeApproval({ owner, service, ownerId: viewer.userId }, req)
    } catch (e) {
      failure = e instanceof Error ? e.message : 'The action failed'
      status = 'failed'
      result = { error: failure }
    }
    await service.from('approval_requests').update({ status, result }).eq('id', id)
  }

  const label = APPROVAL_LABELS[req.type] ?? 'Request'
  const { data: requester } = await service.from('profiles').select('role').eq('id', req.requested_by).maybeSingle()
  const prefix = (requester as { role?: string } | null)?.role === 'tutor' ? '/tutor' : '/admin'
  await notifyUsers(service, [req.requested_by], {
    title: status === 'approved' ? `${label} approved` : status === 'rejected' ? `${label} rejected` : `${label} approved but not completed`,
    message: `${req.summary}${note ? ` · Owner: ${note}` : ''}${failure ? ` · ${failure}` : ''}`.slice(0, 500),
    link: `${prefix}/notifications`,
    senderId: viewer.userId,
    relatedId: id,
  }).catch(() => 0)

  return NextResponse.json({ status, result, error: failure }, { headers: { 'Cache-Control': 'private, no-store' } })
}
