import { NextRequest, NextResponse } from 'next/server'
import { sanitizeUUID } from '@/lib/sanitize'
import { missingSchema, requireStaff, setupNeeded, type Staff } from '@/lib/ops/auth'

type Delivery = {
  id: string
  run_no: number
  user_id: string | null
  recipient_name: string | null
  recipient_role: string | null
  phone: string | null
  email: string | null
  notification_id: string | null
  push_status: string | null
  email_status: string | null
  wa_status: string | null
  wa_sent_at: string | null
  created_at: string
}

async function loadOwned(staff: Staff, rawId: string) {
  const id = sanitizeUUID(rawId)
  if (!id) return { response: NextResponse.json({ error: 'Invalid message' }, { status: 400 }) }
  const { data, error } = await staff.db.from('scheduled_messages').select('*').eq('id', id).maybeSingle()
  if (error) return { response: missingSchema(error) ? setupNeeded() : NextResponse.json({ error: error.message }, { status: 500 }) }
  if (!data || (staff.role !== 'admin' && data.created_by !== staff.userId)) return { response: NextResponse.json({ error: 'Message not found' }, { status: 404 }) }
  return { message: data }
}

/**
 * GET → the message, its latest run's recipients (push / email / WhatsApp status, read flag of the in-app row)
 * and the totals. Admins see every message, tutors their own.
 */
export async function GET(_request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const staff = await requireStaff({ tutors: true })
  if (staff instanceof NextResponse) return staff
  const owned = await loadOwned(staff, (await params).id)
  if ('response' in owned) return owned.response
  const message = owned.message

  const runNo = Math.max(1, Number(message.run_count) || 1)
  const { data, error } = await staff.db
    .from('message_deliveries')
    .select('id, run_no, user_id, recipient_name, recipient_role, phone, email, notification_id, push_status, email_status, wa_status, wa_sent_at, created_at')
    .eq('message_id', message.id)
    .eq('run_no', runNo)
    .order('recipient_name', { ascending: true })
    .limit(2000)
  if (error) return NextResponse.json({ error: error.message }, { status: 500 })
  const rows = (data ?? []) as Delivery[]

  const read = new Set<string>()
  const ids = rows.map((r) => r.notification_id).filter((v): v is string => !!v)
  for (let i = 0; i < ids.length; i += 200) {
    const { data: n } = await staff.db.from('notifications').select('id, read').in('id', ids.slice(i, i + 200))
    for (const r of (n ?? []) as Array<{ id: string; read: boolean | null }>) if (r.read) read.add(r.id)
  }

  const count = (f: (r: Delivery) => boolean) => rows.filter(f).length
  const summary = {
    run: runNo,
    recipients: rows.length,
    inapp: ids.length,
    read: read.size,
    pushSent: count((r) => r.push_status === 'sent'),
    pushFailed: count((r) => r.push_status === 'failed'),
    pushMuted: count((r) => r.push_status === 'suppressed'),
    noDevice: count((r) => r.push_status === 'skipped' && !!r.user_id),
    emailSent: count((r) => r.email_status === 'sent'),
    emailPending: count((r) => r.email_status === 'pending' || r.email_status === 'sending'),
    emailFailed: count((r) => r.email_status === 'failed'),
    waTotal: count((r) => r.wa_status !== null),
    waSent: count((r) => r.wa_status === 'sent'),
  }
  return NextResponse.json({
    message,
    summary,
    deliveries: rows.map((r) => ({
      id: r.id,
      name: r.recipient_name,
      role: r.recipient_role,
      phone: r.phone,
      hasApp: !!r.user_id,
      push: r.push_status,
      email: r.email_status,
      read: r.notification_id ? read.has(r.notification_id) : null,
      wa: r.wa_status,
    })),
  })
}

/** PATCH { action: 'cancel' } stops a scheduled (or repeating) message before its next send. */
export async function PATCH(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const staff = await requireStaff({ tutors: true })
  if (staff instanceof NextResponse) return staff
  const owned = await loadOwned(staff, (await params).id)
  if ('response' in owned) return owned.response
  const body = (await request.json().catch(() => null)) as { action?: unknown } | null
  if (body?.action !== 'cancel') return NextResponse.json({ error: 'Unknown action' }, { status: 400 })
  const { data, error } = await staff.db
    .from('scheduled_messages')
    .update({ status: 'cancelled', updated_at: new Date().toISOString() })
    .eq('id', owned.message.id)
    .eq('status', 'scheduled')
    .select('id')
    .maybeSingle()
  if (error) return NextResponse.json({ error: error.message }, { status: 500 })
  if (!data) return NextResponse.json({ error: 'Only a scheduled message that has not started sending can be cancelled' }, { status: 409 })
  return NextResponse.json({ success: true })
}
