import { NextRequest, NextResponse } from 'next/server'
import { cleanText, sanitizeUUID } from '@/lib/sanitize'
import { dbRateLimit, tooManyRequests } from '@/lib/rate-limit'
import { missingSchema, requireStaff, setupNeeded } from '@/lib/ops/auth'
import { notifyUsers } from '@/lib/ops/deliver'
import { cleanMeetingUrl, displayDate, istParts, istTime } from '@/lib/ops/template'

/**
 * POST { batchId, topic?, meetingUrl, scheduledAt?: ISO, saveDefault?: boolean }  → start now or schedule
 * POST { classId }                                                                 → start a scheduled class now
 * Tutors of the batch (or admins). Starting ends any other live class of the batch and pushes
 * "Class is live now — tap to join" to its students; scheduling notifies them of the time and the runner
 * reminds them 10 minutes before.
 */
export async function POST(request: NextRequest) {
  const staff = await requireStaff({ tutors: true })
  if (staff instanceof NextResponse) return staff
  const db = staff.db
  const b = ((await request.json().catch(() => null)) ?? {}) as Record<string, unknown>
  const limit = await dbRateLimit(db, `live-start:${staff.userId}`, 30, 3600)
  if (!limit.success) return tooManyRequests(limit)
  const now = new Date()

  type Cls = { id: string; batch_id: string; topic: string | null; meeting_url: string | null; status: string; scheduled_at: string | null }
  let cls: Cls | null = null
  const classId = typeof b.classId === 'string' ? sanitizeUUID(b.classId) : null
  const batchId = classId ? null : typeof b.batchId === 'string' ? sanitizeUUID(b.batchId) : null
  if (classId) {
    const { data, error } = await db.from('live_classes').select('id, batch_id, topic, meeting_url, status, scheduled_at').eq('id', classId).maybeSingle()
    if (error) return missingSchema(error) ? setupNeeded() : NextResponse.json({ error: error.message }, { status: 500 })
    if (!data) return NextResponse.json({ error: 'Class not found' }, { status: 404 })
    cls = data as Cls
  } else if (!batchId) {
    return NextResponse.json({ error: 'Choose a batch' }, { status: 400 })
  }
  const targetBatch = cls?.batch_id ?? batchId!

  if (staff.role === 'tutor') {
    const { data: link } = await db.from('batch_tutors').select('id').eq('batch_id', targetBatch).eq('tutor_id', staff.userId).maybeSingle()
    if (!link) return NextResponse.json({ error: 'You are not assigned to this batch' }, { status: 403 })
  }
  const { data: batch } = await db.from('batches').select('id, name, is_active').eq('id', targetBatch).maybeSingle()
  if (!batch) return NextResponse.json({ error: 'Batch not found' }, { status: 404 })

  const meetingUrl = cls ? cls.meeting_url : cleanMeetingUrl(b.meetingUrl)
  if (!meetingUrl) return NextResponse.json({ error: 'Enter a valid https meeting link (Google Meet, Zoom or Jitsi)' }, { status: 400 })
  const topic = cls ? cls.topic : cleanText(b.topic, 120) || null

  let scheduledAt: Date | null = null
  if (!cls && typeof b.scheduledAt === 'string' && b.scheduledAt) {
    const t = Date.parse(b.scheduledAt)
    if (!Number.isFinite(t)) return NextResponse.json({ error: 'Invalid class time' }, { status: 400 })
    if (t > now.getTime() + 120_000) scheduledAt = new Date(t)
    if (t > now.getTime() + 60 * 86_400_000) return NextResponse.json({ error: 'Schedule at most 60 days ahead' }, { status: 400 })
  }
  if (cls && !['scheduled'].includes(cls.status)) return NextResponse.json({ error: 'This class has already started or ended' }, { status: 409 })

  if (!cls && b.saveDefault === true) {
    const { error } = await db.from('batch_live_settings').upsert({ batch_id: targetBatch, meeting_url: meetingUrl, updated_by: staff.userId, updated_at: now.toISOString() })
    if (error && missingSchema(error)) return setupNeeded()
  }

  let row: Cls
  if (scheduledAt) {
    const { data, error } = await db
      .from('live_classes')
      .insert({ batch_id: targetBatch, tutor_id: staff.userId, topic, meeting_url: meetingUrl, status: 'scheduled', scheduled_at: scheduledAt.toISOString() })
      .select('id, batch_id, topic, meeting_url, status, scheduled_at')
      .single()
    if (error) return missingSchema(error) ? setupNeeded() : NextResponse.json({ error: error.message }, { status: 500 })
    row = data as Cls
  } else {
    // One live class per batch: a forgotten earlier one is closed.
    await db.from('live_classes').update({ status: 'ended', ended_at: now.toISOString() }).eq('batch_id', targetBatch).in('status', ['live', 'active'])
    const res = cls
      ? await db.from('live_classes').update({ status: 'live', started_at: now.toISOString(), tutor_id: staff.userId }).eq('id', cls.id).eq('status', 'scheduled').select('id, batch_id, topic, meeting_url, status, scheduled_at').maybeSingle()
      : await db.from('live_classes').insert({ batch_id: targetBatch, tutor_id: staff.userId, topic, meeting_url: meetingUrl, status: 'live', started_at: now.toISOString() }).select('id, batch_id, topic, meeting_url, status, scheduled_at').single()
    if (res.error) return missingSchema(res.error) ? setupNeeded() : NextResponse.json({ error: res.error.message }, { status: 500 })
    if (!res.data) return NextResponse.json({ error: 'This class has already started' }, { status: 409 })
    row = res.data as Cls
  }

  const { data: enrolled } = await db.from('enrollments').select('student_id').eq('batch_id', targetBatch).eq('is_active', true).limit(1000)
  const students = ((enrolled ?? []) as Array<{ student_id: string }>).map((e) => e.student_id)
  const label = topic ? `${topic} · ${batch.name}` : batch.name
  const sent = scheduledAt
    ? await notifyUsers(db, students, {
        title: 'Live class scheduled',
        message: `${label} on ${displayDate(istParts(scheduledAt).date)} at ${istTime(scheduledAt)}. You will get a reminder 10 minutes before.`,
        type: 'class',
        link: '/student/live',
        senderId: staff.userId,
        senderName: staff.name,
      })
    : await notifyUsers(db, students, {
        title: 'Class is live now — tap to join',
        message: `${label} with ${staff.name} has started.`,
        type: 'class',
        link: '/student/live',
        senderId: staff.userId,
        senderName: staff.name,
        priority: 'high',
      })
  return NextResponse.json({ success: true, liveClass: row, notified: students.length, pushSent: sent.pushSent })
}
