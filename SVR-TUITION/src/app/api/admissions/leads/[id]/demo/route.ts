import { NextRequest, NextResponse } from 'next/server'
import { cleanText, sanitizeUUID } from '@/lib/sanitize'
import { missingSchema, requireStaff, setupNeeded } from '@/lib/ops/auth'
import { notifyUsers } from '@/lib/ops/deliver'
import { displayDate, istParts, istTime } from '@/lib/ops/template'

/**
 * POST { batchId, demoAt: ISO, note? } (admin): books a demo class for the lead, moves it to "demo scheduled",
 * sets a follow-up for after the demo, logs it and tells the batch's tutors who is coming.
 */
export async function POST(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const staff = await requireStaff({ tutors: false })
  if (staff instanceof NextResponse) return staff
  const db = staff.db
  const id = sanitizeUUID((await params).id)
  const b = ((await request.json().catch(() => null)) ?? {}) as Record<string, unknown>
  const batchId = typeof b.batchId === 'string' ? sanitizeUUID(b.batchId) : null
  const at = typeof b.demoAt === 'string' ? Date.parse(b.demoAt) : NaN
  if (!id) return NextResponse.json({ error: 'Invalid lead' }, { status: 400 })
  if (!batchId) return NextResponse.json({ error: 'Choose the batch for the demo' }, { status: 400 })
  if (!Number.isFinite(at) || at < Date.now() - 86_400_000) return NextResponse.json({ error: 'Pick the demo date and time' }, { status: 400 })
  const demoAt = new Date(at)

  const { data: lead, error } = await db.from('leads').select('id, name, standard, status').eq('id', id).maybeSingle()
  if (error) return missingSchema(error) ? setupNeeded() : NextResponse.json({ error: error.message }, { status: 500 })
  if (!lead) return NextResponse.json({ error: 'Lead not found' }, { status: 404 })
  const { data: batch } = await db.from('batches').select('id, name').eq('id', batchId).maybeSingle()
  if (!batch) return NextResponse.json({ error: 'Batch not found' }, { status: 404 })

  const { error: updateError } = await db
    .from('leads')
    .update({ status: 'demo_scheduled', demo_at: demoAt.toISOString(), demo_batch_id: batchId, next_follow_up_at: new Date(at + 2 * 3_600_000).toISOString() })
    .eq('id', id)
  if (updateError) return NextResponse.json({ error: updateError.message }, { status: 500 })
  const when = `${displayDate(istParts(demoAt).date)} at ${istTime(demoAt)}`
  const note = cleanText(b.note, 300)
  await db.from('lead_activities').insert({ lead_id: id, kind: 'demo', note: `Demo in ${batch.name} on ${when}${note ? ` · ${note}` : ''}`, from_status: lead.status, to_status: 'demo_scheduled', created_by: staff.userId })

  const { data: tutors } = await db.from('batch_tutors').select('tutor_id').eq('batch_id', batchId)
  const tutorIds = ((tutors ?? []) as Array<{ tutor_id: string }>).map((t) => t.tutor_id)
  await notifyUsers(db, tutorIds, {
    title: 'Demo class booked',
    message: `${lead.name}${lead.standard ? ` (${lead.standard})` : ''} will attend a demo of ${batch.name} on ${when}.${note ? ` ${note}` : ''}`,
    type: 'class',
    link: '/tutor/notifications',
    senderId: staff.userId,
    senderName: staff.name,
  })
  return NextResponse.json({ success: true, tutorsNotified: tutorIds.length, when })
}
