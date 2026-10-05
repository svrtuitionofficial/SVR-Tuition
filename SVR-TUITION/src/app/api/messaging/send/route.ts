import { NextRequest, NextResponse } from 'next/server'
import { dbRateLimit, tooManyRequests } from '@/lib/rate-limit'
import { runAfterResponse } from '@/lib/late-alerts'
import { missingSchema, requireStaff, setupNeeded } from '@/lib/ops/auth'
import { parseCompose } from '@/lib/ops/compose'
import { resolveTargets } from '@/lib/ops/audience'
import { processMessage, type ScheduledRow } from '@/lib/ops/runner'
import { sendPendingEmails } from '@/lib/ops/deliver'

export const maxDuration = 60

/**
 * POST { title, body, templateId?, category?, audience: { all?, batchIds?, studentIds? }, audienceLabel?,
 *        sendTo: 'students'|'parents'|'both', channels: ('inapp'|'push'|'email'|'whatsapp_queue')[],
 *        sendAt?: ISO (omit = now), repeat?: 'none'|'daily'|'weekly' }
 * Admins: any audience. Tutors: only their own batches / students. Sends now (in-app + push right away, emails
 * drain in the background) or stores the schedule for the 15-minute runner.
 */
export async function POST(request: NextRequest) {
  const staff = await requireStaff({ tutors: true })
  if (staff instanceof NextResponse) return staff
  const parsed = parseCompose(await request.json().catch(() => null))
  if ('error' in parsed) return NextResponse.json({ error: parsed.error }, { status: 400 })

  const limit = await dbRateLimit(staff.db, `msg-send:${staff.userId}`, 60, 3600)
  if (!limit.success) return tooManyRequests(limit, 'Too many messages this hour. Please try again later.')

  const targets = await resolveTargets(staff.db, parsed.audience, { role: staff.role, userId: staff.userId })
  if ('error' in targets) return NextResponse.json({ error: targets.error }, { status: 403 })
  if (!targets.length) return NextResponse.json({ error: 'No active students in this audience' }, { status: 400 })

  const now = new Date()
  const { data: row, error } = await staff.db
    .from('scheduled_messages')
    .insert({
      created_by: staff.userId,
      sender_name: staff.name,
      sender_role: staff.role,
      title: parsed.title,
      body: parsed.body,
      template_id: parsed.templateId,
      category: parsed.category,
      audience: parsed.audience,
      audience_label: parsed.audienceLabel,
      send_to: parsed.sendTo,
      channels: parsed.channels,
      send_at: (parsed.sendAt ?? now).toISOString(),
      repeat: parsed.repeat,
      status: parsed.sendAt ? 'scheduled' : 'sending',
      locked_at: parsed.sendAt ? null : now.toISOString(),
    })
    .select('*')
    .single()
  if (error) return missingSchema(error) ? setupNeeded() : NextResponse.json({ error: error.message }, { status: 500 })

  if (parsed.sendAt) return NextResponse.json({ success: true, id: row.id, scheduled: true, sendAt: row.send_at })

  const stats = await processMessage(staff.db, row as ScheduledRow, now)
  if ('error' in stats) return NextResponse.json({ error: stats.error, id: row.id }, { status: 500 })
  if (stats.emailQueued) runAfterResponse(() => sendPendingEmails(staff.db, Date.now() + 45_000))
  return NextResponse.json({ success: true, id: row.id, scheduled: false, stats })
}
