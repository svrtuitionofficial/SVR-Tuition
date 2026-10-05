/**
 * The 15-minute ops runner (/api/cron/scheduled-messages): due scheduled messages, automatic triggers,
 * live-class reminders, lead follow-up reminders and the email queue. Every step is idempotent.
 */
import { claimItems, fetchAllByKey, isMissingDbObject } from '@/lib/cron'
import { buildRecipients, parseAudience, resolveTargets, type StudentTarget } from './audience'
import { deliverMessage, notifyUsers, sendPendingEmails, type DeliveryStats, type MessageRow } from './deliver'
import { displayDate, istMidnight, istParts, istTime, monthLabel, nextRunAt, rupees, type Repeat, type SendTo } from './template'

type Db = any

export type ScheduledRow = MessageRow & {
  audience: unknown
  send_to: SendTo
  send_at: string
  repeat: Repeat
  run_count: number
  sender_role: string | null
}

/** A "sending" row older than this is a crashed run: it is picked up again (its delivery rows make that safe). */
const STUCK_MS = 10 * 60_000

/** Sends one claimed message (status already 'sending') and moves it to sent / next repeat / failed. */
export async function processMessage(db: Db, row: ScheduledRow, now = new Date()): Promise<DeliveryStats | { error: string }> {
  const runNo = (row.run_count ?? 0) + 1
  try {
    const targets = await resolveTargets(db, parseAudience(row.audience), { role: row.sender_role, userId: row.created_by })
    if ('error' in targets) throw new Error(targets.error)
    const recipients = await buildRecipients(db, targets, row.send_to, { texts: [row.title, row.body], senderName: row.sender_name, senderRole: row.sender_role, now })
    const stats = await deliverMessage(db, row, recipients, runNo)
    const next = nextRunAt(new Date(row.send_at), row.repeat, now)
    await db
      .from('scheduled_messages')
      .update({
        status: next ? 'scheduled' : 'sent',
        send_at: next ? next.toISOString() : row.send_at,
        run_count: runNo,
        last_run_at: now.toISOString(),
        locked_at: null,
        error: null,
        stats,
        updated_at: now.toISOString(),
      })
      .eq('id', row.id)
    return stats
  } catch (e) {
    const error = e instanceof Error ? e.message : 'Send failed'
    await db.from('scheduled_messages').update({ status: 'failed', locked_at: null, error: error.slice(0, 500), updated_at: now.toISOString() }).eq('id', row.id)
    return { error }
  }
}

/** Claims and sends due scheduled messages until [deadlineAt]. */
async function runDueMessages(db: Db, deadlineAt: number, now: Date) {
  const stuckBefore = new Date(now.getTime() - STUCK_MS).toISOString()
  const { data, error } = await db
    .from('scheduled_messages')
    .select('id')
    .or(`and(status.eq.scheduled,send_at.lte.${now.toISOString()}),and(status.eq.sending,locked_at.lt.${stuckBefore})`)
    .order('send_at', { ascending: true })
    .limit(20)
  if (error) throw error
  let sent = 0
  let failed = 0
  for (const { id } of (data ?? []) as Array<{ id: string }>) {
    if (Date.now() >= deadlineAt) break
    const { data: claimed } = await db
      .from('scheduled_messages')
      .update({ status: 'sending', locked_at: new Date().toISOString() })
      .eq('id', id)
      .or(`status.eq.scheduled,and(status.eq.sending,locked_at.lt.${stuckBefore})`)
      .select('*')
      .maybeSingle()
    if (!claimed) continue
    const result = await processMessage(db, claimed as ScheduledRow, now)
    if ('error' in result) failed++
    else sent++
  }
  return { due: data?.length ?? 0, sent, failed }
}

// ---------------------------------------------------------------------------------------------------------
// Automatic triggers
// ---------------------------------------------------------------------------------------------------------

type TriggerItem = StudentTarget & { key: string; period: string }
type Trigger = { event: string; channels: string[]; send_to: SendTo; config: Record<string, unknown> | null; template: { id: string; title: string; body: string; category: string } | null }

const TRIGGER_LABEL: Record<string, string> = {
  absent: 'Absent alert',
  fee_due: 'Fee due reminder',
  marks_entered: 'Marks entered',
  birthday: 'Birthday wish',
  homework_missed: 'Homework missed',
}

async function batchNames(db: Db, ids: string[]): Promise<Map<string, string>> {
  const out = new Map<string, string>()
  const unique = [...new Set(ids.filter(Boolean))]
  for (let i = 0; i < unique.length; i += 200) {
    const { data } = await db.from('batches').select('id, name').in('id', unique.slice(i, i + 200))
    for (const b of (data ?? []) as Array<{ id: string; name: string }>) out.set(b.id, b.name)
  }
  return out
}

async function activeStudents<T extends Record<string, unknown>>(db: Db, columns: string, extra?: (q: any) => any): Promise<T[]> {
  return fetchAllByKey<T>((after, size) => {
    let q = db.from('profiles').select(columns).eq('role', 'student').eq('is_active', true)
    if (extra) q = extra(q)
    if (after) q = q.gt('id', after)
    return q.order('id', { ascending: true }).limit(size)
  }, 'id' as keyof T & string)
}

/** Attendance saved today (and late yesterday) as absent. */
async function absentItems(db: Db, now: Date): Promise<TriggerItem[]> {
  const today = istParts(now).date
  const yesterday = istParts(new Date(now.getTime() - 86_400_000)).date
  const lateYesterday = new Date(now.getTime() - 2 * 3_600_000).toISOString()
  const { data, error } = await db.from('attendance').select('student_id, batch_id, date, created_at').in('date', [yesterday, today]).eq('status', 'absent').limit(3000)
  if (error) throw error
  const rows = ((data ?? []) as Array<{ student_id: string; batch_id: string; date: string; created_at: string }>).filter((r) => r.date === today || r.created_at >= lateYesterday)
  const names = await batchNames(db, rows.map((r) => r.batch_id))
  return rows.map((r) => ({ key: `${r.student_id}:${r.batch_id}`, period: r.date, studentId: r.student_id, batchId: r.batch_id, vars: { batch: names.get(r.batch_id), date: displayDate(r.date) } }))
}

/** On the configured day of the month (from 9 am IST): active students without a paid fee row this month. */
async function feeDueItems(db: Db, now: Date, config: Record<string, unknown> | null): Promise<TriggerItem[]> {
  const ist = istParts(now)
  const day = Math.min(28, Math.max(1, Number(config?.day) || 10))
  if (ist.day !== day || ist.hour < 9) return []
  const students = await activeStudents<{ id: string }>(db, 'id')
  const payments = await fetchAllByKey<{ id: string; student_id: string; amount: number; status: string | null }>((after, size) => {
    let q = db.from('payments').select('id, student_id, amount, status').eq('year', ist.year).eq('month', ist.month)
    if (after) q = q.gt('id', after)
    return q.order('id', { ascending: true }).limit(size)
  }, 'id')
  const paid = new Set<string>()
  const due = new Map<string, number>()
  for (const p of payments) {
    const s = String(p.status ?? '').toLowerCase()
    if (s === 'paid' || s === 'confirmed') paid.add(p.student_id)
    else if (s !== 'refunded') due.set(p.student_id, (due.get(p.student_id) ?? 0) + (Number(p.amount) || 0))
  }
  const period = `${ist.year}-${String(ist.month).padStart(2, '0')}`
  return students
    .filter((s) => !paid.has(s.id))
    .map((s) => ({ key: s.id, period, studentId: s.id, batchId: null, vars: { amount: due.get(s.id) ? rupees(due.get(s.id)!) : undefined, month: monthLabel(ist.year, ist.month) } }))
}

/** Marks saved in the last day, one message per student per exam. */
async function marksItems(db: Db, now: Date): Promise<TriggerItem[]> {
  const since = new Date(now.getTime() - 26 * 3_600_000).toISOString()
  const { data, error } = await db.from('marks').select('id, student_id, created_at, exam:exams(name, exam_date, batch_id)').gte('created_at', since).limit(3000)
  if (error) throw error
  type Row = { id: string; student_id: string; created_at: string; exam: { name: string | null; exam_date: string | null; batch_id: string | null } | null }
  const rows = (data ?? []) as Row[]
  const names = await batchNames(db, rows.map((r) => r.exam?.batch_id ?? ''))
  return rows.map((r) => ({
    key: r.id,
    period: istParts(new Date(r.created_at)).date,
    studentId: r.student_id,
    batchId: r.exam?.batch_id ?? null,
    vars: { batch: r.exam?.batch_id ? names.get(r.exam.batch_id) : undefined, date: r.exam?.exam_date ? displayDate(r.exam.exam_date) : undefined },
  }))
}

/** From 8 am IST: active students born on today's day and month. */
async function birthdayItems(db: Db, now: Date): Promise<TriggerItem[]> {
  const ist = istParts(now)
  if (ist.hour < 8) return []
  const md = ist.date.slice(5)
  const students = await activeStudents<{ id: string; date_of_birth: string | null }>(db, 'id, date_of_birth', (q) => q.not('date_of_birth', 'is', null))
  return students.filter((s) => (s.date_of_birth ?? '').slice(5, 10) === md).map((s) => ({ key: s.id, period: ist.date, studentId: s.id, batchId: null }))
}

/** From 9 am IST: homework due yesterday that a student did not submit. */
async function homeworkMissedItems(db: Db, now: Date): Promise<TriggerItem[]> {
  const ist = istParts(now)
  if (ist.hour < 9) return []
  const yesterday = istParts(new Date(now.getTime() - 86_400_000)).date
  const { data: hw, error } = await db
    .from('homework')
    .select('id, batch_id, student_id')
    .gte('due_date', istMidnight(yesterday).toISOString())
    .lt('due_date', istMidnight(ist.date).toISOString())
    .limit(300)
  if (error) throw error
  const list = (hw ?? []) as Array<{ id: string; batch_id: string; student_id: string | null }>
  if (!list.length) return []
  const batchIds = [...new Set(list.filter((h) => !h.student_id).map((h) => h.batch_id))]
  const enrolled = new Map<string, string[]>()
  for (let i = 0; i < batchIds.length; i += 100) {
    const rows = await fetchAllByKey<{ id: string; student_id: string; batch_id: string }>((after, size) => {
      let q = db.from('enrollments').select('id, student_id, batch_id').in('batch_id', batchIds.slice(i, i + 100)).eq('is_active', true)
      if (after) q = q.gt('id', after)
      return q.order('id', { ascending: true }).limit(size)
    }, 'id')
    for (const e of rows) enrolled.set(e.batch_id, [...(enrolled.get(e.batch_id) ?? []), e.student_id])
  }
  const submitted = new Set<string>()
  const ids = list.map((h) => h.id)
  for (let i = 0; i < ids.length; i += 100) {
    const rows = await fetchAllByKey<{ id: string; homework_id: string; student_id: string }>((after, size) => {
      let q = db.from('homework_submissions').select('id, homework_id, student_id').in('homework_id', ids.slice(i, i + 100))
      if (after) q = q.gt('id', after)
      return q.order('id', { ascending: true }).limit(size)
    }, 'id')
    for (const s of rows) submitted.add(`${s.homework_id}:${s.student_id}`)
  }
  const names = await batchNames(db, list.map((h) => h.batch_id))
  const out: TriggerItem[] = []
  for (const h of list) {
    for (const studentId of h.student_id ? [h.student_id] : enrolled.get(h.batch_id) ?? []) {
      if (submitted.has(`${h.id}:${studentId}`)) continue
      out.push({ key: `${h.id}:${studentId}`, period: yesterday, studentId, batchId: h.batch_id, vars: { batch: names.get(h.batch_id), date: displayDate(yesterday) } })
    }
  }
  return out
}

async function itemsFor(db: Db, t: Trigger, now: Date): Promise<TriggerItem[]> {
  switch (t.event) {
    case 'absent':
      return absentItems(db, now)
    case 'fee_due':
      return feeDueItems(db, now, t.config)
    case 'marks_entered':
      return marksItems(db, now)
    case 'birthday':
      return birthdayItems(db, now)
    case 'homework_missed':
      return homeworkMissedItems(db, now)
    default:
      return []
  }
}

/** Evaluates every enabled trigger; each claimed item is messaged once (cron_sent_items), as one logged send per run. */
async function runTriggers(db: Db, deadlineAt: number, now: Date) {
  const { data, error } = await db.from('message_triggers').select('event, channels, send_to, config, template:message_templates(id, title, body, category)').eq('enabled', true)
  if (error) throw error
  const out: Record<string, unknown> = {}
  for (const t of (data ?? []) as Trigger[]) {
    if (Date.now() >= deadlineAt) break
    if (!t.template?.body) {
      out[t.event] = { skipped: 'no template' }
      continue
    }
    try {
      const items = await itemsFor(db, t, now)
      // claimItems works per period: group, claim, keep what this run owns.
      const byPeriod = new Map<string, TriggerItem[]>()
      for (const it of items) byPeriod.set(it.period, [...(byPeriod.get(it.period) ?? []), it])
      const mine: TriggerItem[] = []
      for (const [period, list] of byPeriod) {
        const owned = await claimItems(db, `msg-trigger:${t.event}`, period, list.map((i) => i.key))
        mine.push(...list.filter((i) => owned.has(i.key)))
      }
      if (!mine.length) {
        out[t.event] = { found: items.length, sent: 0 }
        continue
      }
      const title = t.template.title || TRIGGER_LABEL[t.event] || 'SVR Tuition'
      const { data: msg, error: insertError } = await db
        .from('scheduled_messages')
        .insert({
          sender_name: 'SVR Tuition',
          sender_role: 'admin',
          title,
          body: t.template.body,
          template_id: t.template.id,
          category: t.template.category,
          audience: { studentIds: [...new Set(mine.map((i) => i.studentId))].slice(0, 2000) },
          audience_label: `Automatic · ${TRIGGER_LABEL[t.event] ?? t.event}`,
          send_to: t.send_to,
          channels: t.channels,
          send_at: now.toISOString(),
          status: 'sending',
          source: `trigger:${t.event}`,
          locked_at: now.toISOString(),
        })
        .select('id, title, body, channels, category, created_by, sender_name')
        .single()
      if (insertError) throw insertError
      const recipients = await buildRecipients(db, mine, t.send_to, { texts: [title, t.template.body], senderName: 'SVR Tuition', senderRole: 'admin', now })
      const stats = await deliverMessage(db, msg as MessageRow, recipients, 1)
      await db.from('scheduled_messages').update({ status: 'sent', run_count: 1, last_run_at: now.toISOString(), locked_at: null, stats }).eq('id', msg.id)
      out[t.event] = { found: items.length, students: mine.length, recipients: stats.recipients }
    } catch (e) {
      out[t.event] = { error: e instanceof Error ? e.message : String((e as { message?: string })?.message ?? e) }
    }
  }
  return out
}

// ---------------------------------------------------------------------------------------------------------
// Live class reminders and lead follow-ups
// ---------------------------------------------------------------------------------------------------------

/** Scheduled live classes starting within the next ~15 minutes: one reminder each to the batch's students. */
async function runLiveReminders(db: Db, now: Date) {
  const soon = new Date(now.getTime() + 16 * 60_000).toISOString()
  const recent = new Date(now.getTime() - 30 * 60_000).toISOString()
  const { data, error } = await db
    .from('live_classes')
    .select('id, batch_id, topic, scheduled_at')
    .eq('status', 'scheduled')
    .is('reminder_sent_at', null)
    .lte('scheduled_at', soon)
    .gte('scheduled_at', recent)
    .limit(50)
  if (error) throw error
  let reminded = 0
  for (const c of (data ?? []) as Array<{ id: string; batch_id: string; topic: string | null; scheduled_at: string }>) {
    const { data: claimed } = await db.from('live_classes').update({ reminder_sent_at: now.toISOString() }).eq('id', c.id).is('reminder_sent_at', null).select('id').maybeSingle()
    if (!claimed) continue
    const { data: enrolled } = await db.from('enrollments').select('student_id').eq('batch_id', c.batch_id).eq('is_active', true).limit(1000)
    const names = await batchNames(db, [c.batch_id])
    const at = istTime(new Date(c.scheduled_at))
    await notifyUsers(
      db,
      ((enrolled ?? []) as Array<{ student_id: string }>).map((e) => e.student_id),
      { title: `Live class at ${at}`, message: `${c.topic || 'Live class'} for ${names.get(c.batch_id) ?? 'your batch'} starts at ${at}. Open Live Classes to join.`, type: 'class', link: '/student/live', priority: 'high' }
    )
    reminded++
  }
  return { reminded }
}

const STAGE_LABEL: Record<string, string> = { new: 'New', contacted: 'Contacted', demo_scheduled: 'Demo scheduled', demo_done: 'Demo done' }

/** Leads whose follow-up time has come: one reminder per follow-up time to the assigned admin (else every admin). */
async function runFollowUps(db: Db, now: Date) {
  const { data, error } = await db
    .from('leads')
    .select('id, name, status, assigned_to, next_follow_up_at, follow_up_notified_at')
    .not('status', 'in', '(joined,lost)')
    .lte('next_follow_up_at', now.toISOString())
    .order('next_follow_up_at', { ascending: true })
    .limit(200)
  if (error) throw error
  type Lead = { id: string; name: string; status: string; assigned_to: string | null; next_follow_up_at: string; follow_up_notified_at: string | null }
  const due = ((data ?? []) as Lead[]).filter((l) => !l.follow_up_notified_at || new Date(l.follow_up_notified_at) < new Date(l.next_follow_up_at))
  const byOwner = new Map<string, Lead[]>()
  for (const l of due) {
    const next = new Date(l.next_follow_up_at).toISOString()
    const { data: claimed } = await db
      .from('leads')
      .update({ follow_up_notified_at: now.toISOString() })
      .eq('id', l.id)
      .eq('next_follow_up_at', next)
      .or(`follow_up_notified_at.is.null,follow_up_notified_at.lt.${next}`)
      .select('id')
      .maybeSingle()
    if (!claimed) continue
    const owner = l.assigned_to ?? ''
    byOwner.set(owner, [...(byOwner.get(owner) ?? []), l])
  }
  let admins: string[] | null = null
  for (const [owner, leads] of byOwner) {
    let to = owner ? [owner] : null
    if (!to) {
      admins ??= (((await db.from('profiles').select('id').eq('role', 'admin').eq('is_active', true).limit(50)).data ?? []) as Array<{ id: string }>).map((a) => a.id)
      to = admins
    }
    const message =
      leads.length === 1
        ? `Call back ${leads[0].name} (${STAGE_LABEL[leads[0].status] ?? leads[0].status}).`
        : `${leads.length} leads to follow up: ${leads.slice(0, 4).map((l) => l.name).join(', ')}${leads.length > 4 ? '…' : ''}`
    await notifyUsers(db, to, { title: 'Admissions follow-up due', message, type: 'system', link: '/admin/admissions' })
  }
  return { reminded: due.length }
}

const settle = async (fn: () => Promise<unknown>) => {
  try {
    return await fn()
  } catch (e) {
    const err = e as { code?: string; message?: string }
    if (isMissingDbObject(err)) return { skipped: 'Run 20261006_ops.sql first' }
    return { error: err?.message ?? String(e) }
  }
}

export async function runOpsCron(db: Db, opts: { deadlineAt: number; now?: Date }): Promise<Record<string, unknown>> {
  const now = opts.now ?? new Date()
  return {
    scheduled: await settle(() => runDueMessages(db, opts.deadlineAt, now)),
    triggers: await settle(() => runTriggers(db, opts.deadlineAt, now)),
    liveReminders: await settle(() => runLiveReminders(db, now)),
    followUps: await settle(() => runFollowUps(db, now)),
    emails: await settle(() => sendPendingEmails(db, opts.deadlineAt)),
  }
}

