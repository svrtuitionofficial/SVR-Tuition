/**
 * Scheduled parent/student engagement jobs:
 *  - runFeeDunning: 3-stage fee reminders (T-3 days, due day, weekly while overdue) with a UPI pay deep link.
 *  - runWeeklyDigest: Sunday progress recap (attendance, homework, tests, fees, teacher note) to students + parents.
 * Both write in-app notifications and deliver push (Expo/Web) through send-push.
 */
import { createAdminClient } from '@/lib/supabase/admin'
import { sendPushToUser } from '@/lib/send-push'
import { getDaysAgoIST, getTodayIST } from '@/lib/date-utils'

type Db = any
type QueryResult<T> = { data: T[] | null; error: { message: string } | null }
type Delivery = { userId: string; title: string; message: string; link: string; type: 'payment' | 'announcement'; priority: 'normal' | 'high' }

export const DUNNING_SETTING_KEY = 'fee_dunning'
export type DunningConfig = { enabled: boolean; beforeDue: boolean; dueDay: boolean; overdueWeekly: boolean; lastRunDate?: string | null }
const DEFAULT_DUNNING: DunningConfig = { enabled: true, beforeDue: true, dueDay: true, overdueWeekly: true }
const DEADLINE_DAY = 10 // same default due day as payment-reminders.ts when a record has no due_date
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
const PAGE = 1000

function db(): Db {
  const client = createAdminClient()
  if (!client) throw new Error('Admin client unavailable')
  return client
}

/** PostgREST caps a response at 1000 rows; page through so a growing centre is never silently truncated. */
async function fetchAll<T>(build: (from: number, to: number) => PromiseLike<QueryResult<T>>): Promise<T[]> {
  const rows: T[] = []
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await build(from, from + PAGE - 1)
    if (error) throw new Error(error.message)
    rows.push(...(data || []))
    if (!data || data.length < PAGE) return rows
  }
}

const chunk = <T,>(list: T[], size: number): T[][] => Array.from({ length: Math.ceil(list.length / size) }, (_, i) => list.slice(i * size, i * size + size))
const rupees = (paise: number) => `₹${Math.round(paise / 100).toLocaleString('en-IN')}`
const dayDiff = (from: string, to: string) => Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86400000)
const prettyDate = (iso: string) => { const [y, m, d] = iso.split('-').map(Number); return `${d} ${MONTHS[m - 1]} ${y}` }

/** Active student names + parent ids that accept notifications. */
async function familyOf(client: Db, studentIds: string[]) {
  const names = new Map<string, string>()
  const parents = new Map<string, string[]>()
  for (const ids of chunk(studentIds, 200)) {
    const [{ data: students }, { data: links }] = await Promise.all([
      client.from('profiles').select('id, full_name, email').in('id', ids).eq('is_active', true),
      client.from('parent_student').select('parent_id, student_id').in('student_id', ids).eq('can_receive_notifications', true),
    ])
    for (const s of (students || []) as { id: string; full_name: string | null; email: string }[]) names.set(s.id, s.full_name?.trim() || s.email)
    for (const l of (links || []) as { parent_id: string; student_id: string }[]) parents.set(l.student_id, [...(parents.get(l.student_id) || []), l.parent_id])
  }
  return { names, parents }
}

async function deliver(client: Db, items: Delivery[]): Promise<{ notifications: number; pushSent: number }> {
  if (items.length === 0) return { notifications: 0, pushSent: 0 }
  const now = new Date().toISOString()
  const rows = items.map((r) => ({ user_id: r.userId, sender_id: null, sender_name: 'SVR Tuition', title: r.title, message: r.message.slice(0, 500), type: r.type, priority: r.priority, link: r.link, read: false, created_at: now }))
  for (const part of chunk(rows, 500)) {
    const { error } = await client.from('notifications').insert(part)
    if (error) console.error('[engagement] notification insert failed:', error.message)
  }
  let pushSent = 0
  for (const part of chunk(items, 10)) {
    const results = await Promise.all(part.map((r) => sendPushToUser(r.userId, { title: r.title, body: r.message, url: r.link, tag: `${r.type}-${r.userId}`, requireInteraction: r.priority === 'high' })))
    pushSent += results.filter((x) => x.success).length
  }
  return { notifications: rows.length, pushSent }
}

// ---------------------------------------------------------------------------
// Fee dunning
// ---------------------------------------------------------------------------
type Stage = 'upcoming' | 'due' | 'overdue'
type PendingPayment = { id: string; student_id: string; amount: number; month: number | null; year: number | null; due_date: string | null }
const RANK: Record<Stage, number> = { upcoming: 1, due: 2, overdue: 3 }

export async function getDunningConfig(client: Db = db()): Promise<DunningConfig> {
  const { data } = await client.from('chat_settings').select('setting_value').eq('setting_key', DUNNING_SETTING_KEY).maybeSingle()
  return { ...DEFAULT_DUNNING, ...((data?.setting_value as Partial<DunningConfig>) || {}) }
}

/**
 * Scheduled mode fires each stage on its exact day (T-3, T-0, every 7th overdue day) so a daily run never repeats.
 * Manual mode (admin "Run now") reminds everyone currently inside any stage window.
 */
export async function runFeeDunning({ manual = false }: { manual?: boolean } = {}) {
  const client = db()
  const cfg = await getDunningConfig(client)
  const today = getTodayIST()
  if (!manual && !cfg.enabled) return { success: true, skipped: true, reason: 'Automatic fee reminders are turned off.' }
  if (!manual && cfg.lastRunDate === today) return { success: true, skipped: true, reason: 'Fee reminders already ran today.' }

  const pending = await fetchAll<PendingPayment>((f, t) => client.from('payments').select('id, student_id, amount, month, year, due_date').eq('status', 'pending').range(f, t))
  const byStudent = new Map<string, { stage: Stage; diff: number; total: number; payId: string; label: string; due: string; ids: string[] }>()
  for (const p of pending) {
    const due = p.due_date?.slice(0, 10) || (p.year && p.month ? `${p.year}-${String(p.month).padStart(2, '0')}-${DEADLINE_DAY}` : null)
    if (!due) continue
    const diff = dayDiff(today, due) // days until due; negative = overdue
    // Days since the last automatic run (1 normally): a missed cron day still fires the stage it skipped.
    const gap = Math.min(7, Math.max(1, cfg.lastRunDate ? dayDiff(cfg.lastRunDate, today) : 1))
    const hitSince = (pred: (d: number) => boolean) => Array.from({ length: gap }, (_, k) => diff + k).some(pred)
    const remind = manual
      ? diff <= 3
      : (cfg.beforeDue && hitSince((d) => d === 3)) || (cfg.dueDay && hitSince((d) => d === 0)) || (cfg.overdueWeekly && hitSince((d) => d < 0 && -d % 7 === 0))
    if (!remind) continue
    const stage: Stage = diff < 0 ? 'overdue' : diff === 0 ? 'due' : 'upcoming'
    const label = p.month && p.year ? `${MONTHS[p.month - 1]} ${p.year}` : 'tuition fee'
    const cur = byStudent.get(p.student_id)
    if (!cur) { byStudent.set(p.student_id, { stage, diff, total: p.amount, payId: p.id, label, due, ids: [p.id] }); continue }
    cur.total += p.amount
    cur.ids.push(p.id)
    if (RANK[stage] > RANK[cur.stage] || (stage === cur.stage && diff < cur.diff)) Object.assign(cur, { stage, diff, payId: p.id, label, due })
  }

  const { names, parents } = await familyOf(client, [...byStudent.keys()])
  const items: Delivery[] = []
  const counts: Record<Stage, number> = { upcoming: 0, due: 0, overdue: 0 }
  const remindedIds: string[] = []
  for (const [studentId, r] of byStudent) {
    const name = names.get(studentId)
    if (!name) continue // inactive / deleted student
    counts[r.stage]++
    remindedIds.push(...r.ids)
    const title = r.stage === 'upcoming' ? `Fee due in ${r.diff} day${r.diff === 1 ? '' : 's'}` : r.stage === 'due' ? 'Fee due today' : `Fee overdue by ${-r.diff} days`
    const when = r.stage === 'upcoming' ? `is due on ${prettyDate(r.due)}` : r.stage === 'due' ? 'is due today' : `was due on ${prettyDate(r.due)}`
    const payHint = 'Tap to pay instantly via UPI (GPay / PhonePe / Paytm).'
    const priority = r.stage === 'upcoming' ? 'normal' : 'high'
    items.push({ userId: studentId, title, message: `Your fee of ${rupees(r.total)} for ${r.label} ${when}. ${payHint}`, link: `/student/payments?pay=${r.payId}`, type: 'payment', priority })
    for (const parentId of parents.get(studentId) || []) {
      items.push({ userId: parentId, title, message: `${name}'s fee of ${rupees(r.total)} for ${r.label} ${when}. ${payHint}`, link: '/parent/payments', type: 'payment', priority })
    }
  }

  const delivered = await deliver(client, items)
  for (const ids of chunk(remindedIds, 200)) {
    await client.from('payments').update({ reminder_sent_at: new Date().toISOString() }).in('id', ids)
  }
  if (!manual) {
    await client.from('chat_settings').upsert({ setting_key: DUNNING_SETTING_KEY, setting_value: { ...cfg, lastRunDate: today }, updated_at: new Date().toISOString() }, { onConflict: 'setting_key' })
  }
  return { success: true, manual, studentsReminded: counts.upcoming + counts.due + counts.overdue, stages: counts, ...delivered }
}

// ---------------------------------------------------------------------------
// Weekly parent digest
// ---------------------------------------------------------------------------
type MarkRow = { student_id: string; score: number; remarks: string | null; exams: { name: string; total_marks: number } | { name: string; total_marks: number }[] | null }

export async function runWeeklyDigest() {
  const client = db()
  const today = getTodayIST()
  const from = getDaysAgoIST(6) // 7 calendar days including today
  const startTs = `${from}T00:00:00+05:30`
  const endTs = `${today}T23:59:59+05:30`

  const enrollments = await fetchAll<{ student_id: string; batch_id: string }>((f, t) => client.from('enrollments').select('student_id, batch_id').eq('is_active', true).range(f, t))
  const batchesOf = new Map<string, Set<string>>()
  for (const e of enrollments) batchesOf.set(e.student_id, (batchesOf.get(e.student_id) || new Set()).add(e.batch_id))
  const studentIds = [...batchesOf.keys()]
  if (studentIds.length === 0) return { success: true, skipped: true, reason: 'No enrolled students.' }

  const [attendance, homework, marks, payments] = await Promise.all([
    fetchAll<{ student_id: string; status: string }>((f, t) => client.from('attendance').select('student_id, status').gte('date', from).lte('date', today).range(f, t)),
    fetchAll<{ id: string; batch_id: string; student_id: string | null }>((f, t) => client.from('homework').select('id, batch_id, student_id').eq('homework_type', 'write').gte('due_date', startTs).lte('due_date', endTs).range(f, t)),
    fetchAll<MarkRow>((f, t) => client.from('marks').select('student_id, score, remarks, exams:exam_id(name, total_marks)').gte('updated_at', startTs).order('updated_at', { ascending: false }).range(f, t)),
    fetchAll<{ student_id: string; amount: number }>((f, t) => client.from('payments').select('student_id, amount').eq('status', 'pending').range(f, t)),
  ])
  const submitted = new Set<string>()
  for (const ids of chunk(homework.map((h) => h.id), 200)) {
    const rows = await fetchAll<{ homework_id: string; student_id: string }>((f, t) => client.from('homework_submissions').select('homework_id, student_id').in('homework_id', ids).range(f, t))
    for (const s of rows) submitted.add(`${s.homework_id}:${s.student_id}`)
  }

  const group = <T extends { student_id: string }>(rows: T[]) => rows.reduce((m, r) => m.set(r.student_id, [...(m.get(r.student_id) || []), r]), new Map<string, T[]>())
  const attBy = group(attendance)
  const marksBy = group(marks)
  const feeBy = new Map<string, number>()
  for (const p of payments) feeBy.set(p.student_id, (feeBy.get(p.student_id) || 0) + p.amount)

  const { names, parents } = await familyOf(client, studentIds)
  const items: Delivery[] = []
  for (const [studentId, name] of names) {
    const batches = batchesOf.get(studentId) || new Set<string>()
    const att = attBy.get(studentId) || []
    const present = att.filter((a) => a.status === 'present' || a.status === 'late').length
    const myHw = homework.filter((h) => (h.student_id ? h.student_id === studentId : batches.has(h.batch_id)))
    const done = myHw.filter((h) => submitted.has(`${h.id}:${studentId}`)).length
    const myMarks = (marksBy.get(studentId) || []).map((m) => ({ ...m, exam: Array.isArray(m.exams) ? m.exams[0] : m.exams }))
    const fee = feeBy.get(studentId) || 0
    const note = myMarks.find((m) => m.remarks?.trim() && m.remarks !== 'Auto-graded online quiz')?.remarks?.trim()
    const lines = [
      att.length ? `Attendance: ${present}/${att.length} classes (${Math.round((present / att.length) * 100)}%)` : 'Attendance: no classes marked this week',
      myHw.length ? `Homework: ${done} submitted, ${myHw.length - done} pending` : 'Homework: none due this week',
      myMarks.length ? `Tests: ${myMarks.slice(0, 3).map((m) => `${m.exam?.name || 'Test'} ${m.score}/${m.exam?.total_marks ?? 100}`).join(', ')}` : null,
      `Fees: ${fee > 0 ? `${rupees(fee)} due` : 'Clear (no dues)'}`,
      note ? `Teacher note: "${note.slice(0, 120)}"` : null,
    ].filter(Boolean).join('\n')
    items.push({ userId: studentId, title: 'Your weekly progress', message: lines, link: '/student', type: 'announcement', priority: 'normal' })
    for (const parentId of parents.get(studentId) || []) {
      items.push({ userId: parentId, title: `Weekly progress: ${name}`, message: lines, link: '/parent', type: 'announcement', priority: 'normal' })
    }
  }

  const delivered = await deliver(client, items)
  return { success: true, students: names.size, ...delivered }
}
