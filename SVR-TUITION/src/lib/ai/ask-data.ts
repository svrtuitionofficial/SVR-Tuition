/**
 * A4 Ask Your Data: a fixed set of read-only server functions over the service-role client. The model only picks
 * one function and its parameters (validated here); it never writes SQL and never sees the rows: it gets a
 * server-written summary line to phrase the answer from.
 */
import type { TutorTurn } from '@/lib/ai-tutor'
import { selectAll, idChunks } from '@/lib/select-all'
import { isObj, text, type Checked } from './json'

export const ASK_DATA_PER_DAY = 100
const MAX_ROWS = 200

export type Db = { from: (table: string) => any }
type Cell = string | number | null
export interface ToolResult {
  columns: string[]
  rows: Cell[][]
  /** Aggregate-only line (no names) the model words the answer from; also the fallback answer. */
  summary: string
  actions: Array<{ label: string; route: string }>
}
export interface Ctx {
  db: Db
  /** IST date, YYYY-MM-DD. */
  today: string
}

type Param =
  | { kind: 'int'; min: number; max: number; default: number; about: string }
  | { kind: 'enum'; values: readonly string[]; default: string; about: string }
  | { kind: 'month' | 'year'; about: string }
  | { kind: 'text'; about: string }
type Params = Record<string, number | string | null>

interface Tool {
  description: string
  params: Record<string, Param>
  run: (ctx: Ctx, p: Params) => Promise<ToolResult>
}

// ---------------------------------------------------------------------------
// Dates (pure, IST calendar strings)
// ---------------------------------------------------------------------------

/** YYYY-MM-DD shifted by [days]. */
export function shiftDate(date: string, days: number): string {
  const d = new Date(`${date}T12:00:00Z`)
  d.setUTCDate(d.getUTCDate() + days)
  return d.toISOString().slice(0, 10)
}
const startTs = (date: string) => `${date}T00:00:00+05:30`
const istDate = (ts: string | null | undefined) => (ts ? new Date(new Date(ts).getTime() + 330 * 60_000).toISOString().slice(0, 10) : '')
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
const monthName = (m: number, y: number) => `${MONTHS[m - 1]} ${y}`
const rupees = (paise: number) => Math.round(Number(paise) || 0) / 100
const inr = (paise: number) => `₹${rupees(paise).toLocaleString('en-IN')}`
const pct = (a: number, b: number) => (b ? Math.round((a / b) * 100) : 0)

// ---------------------------------------------------------------------------
// Shared reads (paged, bounded)
// ---------------------------------------------------------------------------

type Student = { id: string; name: string; dob: string | null; created_at: string }

async function activeStudents(db: Db): Promise<Map<string, Student>> {
  const rows = await selectAll<{ id: string; full_name: string | null; email: string | null; date_of_birth: string | null; created_at: string }>((from, to) =>
    db.from('profiles').select('id, full_name, email, date_of_birth, created_at').eq('role', 'student').eq('is_active', true).order('id').range(from, to)
  )
  return new Map(rows.map((r) => [r.id, { id: r.id, name: r.full_name?.trim() || r.email || 'Student', dob: r.date_of_birth, created_at: r.created_at }]))
}

async function activeEnrollments(db: Db): Promise<Array<{ student_id: string; batch_id: string }>> {
  return selectAll((from, to) => db.from('enrollments').select('student_id, batch_id').eq('is_active', true).order('id').range(from, to))
}

async function batchNames(db: Db): Promise<Map<string, { name: string; subject: string; capacity: number | null; active: boolean }>> {
  const { data, error } = await db.from('batches').select('id, name, subject, capacity, is_active').limit(1000)
  if (error) throw new Error(error.message)
  return new Map(((data ?? []) as Array<{ id: string; name: string; subject: string; capacity: number | null; is_active: boolean }>).map((b) => [b.id, { name: b.name, subject: b.subject, capacity: b.capacity, active: b.is_active }]))
}

/** studentId -> "Batch A, Batch B". */
function batchesOf(enrollments: Array<{ student_id: string; batch_id: string }>, batches: Map<string, { name: string }>): Map<string, string> {
  const out = new Map<string, string[]>()
  for (const e of enrollments) {
    const name = batches.get(e.batch_id)?.name
    if (name) (out.get(e.student_id) ?? out.set(e.student_id, []).get(e.student_id)!).push(name)
  }
  return new Map([...out].map(([k, v]) => [k, [...new Set(v)].sort().join(', ')]))
}

async function attendanceSince(db: Db, from: string, columns = 'student_id, batch_id, date, status'): Promise<Array<{ student_id: string; batch_id: string; date: string; status: string; marked_by?: string | null }>> {
  return selectAll((a, b) => db.from('attendance').select(columns).gte('date', from).order('id').range(a, b), 30_000)
}

const cap = (rows: Cell[][]) => rows.slice(0, MAX_ROWS)

// ---------------------------------------------------------------------------
// The tools
// ---------------------------------------------------------------------------

export const TOOLS: Record<string, Tool> = {
  unpaid_students: {
    description: 'Students (active, enrolled) with no paid fee for a month',
    params: { month: { kind: 'month', about: '1-12, default this month' }, year: { kind: 'year', about: 'default this year' } },
    async run({ db }, p) {
      const month = Number(p.month)
      const year = Number(p.year)
      const [students, enr, batches, payments] = await Promise.all([
        activeStudents(db),
        activeEnrollments(db),
        batchNames(db),
        selectAll<{ student_id: string; status: string }>((a, b) => db.from('payments').select('student_id, status').eq('month', month).eq('year', year).order('id').range(a, b)),
      ])
      const paid = new Set(payments.filter((x) => ['paid', 'confirmed'].includes(x.status)).map((x) => x.student_id))
      const pending = new Set(payments.filter((x) => x.status === 'pending').map((x) => x.student_id))
      const names = batchesOf(enr, batches)
      const rows = [...new Set(enr.map((e) => e.student_id))]
        .filter((id) => students.has(id) && !paid.has(id))
        .map((id) => [students.get(id)!.name, names.get(id) ?? '', pending.has(id) ? 'Awaiting approval' : 'Not paid'] as Cell[])
        .sort((a, b) => String(a[0]).localeCompare(String(b[0])))
      const waiting = rows.filter((r) => r[2] === 'Awaiting approval').length
      return {
        columns: ['Student', 'Batches', 'Status'],
        rows: cap(rows),
        summary: `${rows.length} enrolled students have not paid for ${monthName(month, year)} (${waiting} of them have a payment awaiting approval).`,
        actions: [{ label: 'Open payments', route: '/admin/payments' }],
      }
    },
  },

  low_attendance: {
    description: 'Students whose attendance is below a percentage over the last N days',
    params: { below: { kind: 'int', min: 1, max: 100, default: 75, about: 'percent threshold' }, days: { kind: 'int', min: 7, max: 180, default: 30, about: 'look-back days' } },
    async run({ db, today }, p) {
      const [students, rows] = await Promise.all([activeStudents(db), attendanceSince(db, shiftDate(today, -Number(p.days)))])
      const tally = new Map<string, { att: number; total: number }>()
      for (const r of rows) {
        const t = tally.get(r.student_id) ?? tally.set(r.student_id, { att: 0, total: 0 }).get(r.student_id)!
        t.total++
        if (r.status === 'present' || r.status === 'late') t.att++
      }
      const out = [...tally]
        .filter(([id, t]) => students.has(id) && t.total >= 3 && pct(t.att, t.total) < Number(p.below))
        .map(([id, t]) => [students.get(id)!.name, t.att, t.total, pct(t.att, t.total)] as Cell[])
        .sort((a, b) => Number(a[3]) - Number(b[3]))
      return {
        columns: ['Student', 'Attended', 'Classes', 'Attendance %'],
        rows: cap(out),
        summary: `${out.length} students attended less than ${p.below}% of classes in the last ${p.days} days (students with at least 3 classes).`,
        actions: [{ label: 'Open students', route: '/admin/students' }],
      }
    },
  },

  batch_capacity: {
    description: 'Fill rate of every active batch: enrolled students vs capacity',
    params: {},
    async run({ db }) {
      const [batches, enr] = await Promise.all([batchNames(db), activeEnrollments(db)])
      const count = new Map<string, number>()
      for (const e of enr) count.set(e.batch_id, (count.get(e.batch_id) ?? 0) + 1)
      const rows = [...batches]
        .filter(([, b]) => b.active)
        .map(([id, b]) => [b.name, b.subject, count.get(id) ?? 0, b.capacity ?? null, b.capacity ? pct(count.get(id) ?? 0, b.capacity) : null] as Cell[])
        .sort((a, b) => Number(b[4] ?? -1) - Number(a[4] ?? -1))
      const full = rows.filter((r) => Number(r[4]) >= 100).length
      const seats = rows.reduce((s, r) => s + Math.max(0, Number(r[3] ?? 0) - Number(r[2])), 0)
      return {
        columns: ['Batch', 'Subject', 'Enrolled', 'Capacity', 'Fill %'],
        rows: cap(rows),
        summary: `${rows.length} active batches, ${full} full, ${seats} seats free in total.`,
        actions: [{ label: 'Open capacity', route: '/admin/capacity' }],
      }
    },
  },

  inactive_students: {
    description: 'Enrolled students who have not attended any class in the last N days (dropout risk)',
    params: { days: { kind: 'int', min: 7, max: 120, default: 14, about: 'days without attending' } },
    async run({ db, today }, p) {
      const [students, enr, batches, rows] = await Promise.all([activeStudents(db), activeEnrollments(db), batchNames(db), attendanceSince(db, shiftDate(today, -Number(p.days)), 'student_id, status')])
      const came = new Set(rows.filter((r) => r.status === 'present' || r.status === 'late').map((r) => r.student_id))
      const names = batchesOf(enr, batches)
      const out = [...new Set(enr.map((e) => e.student_id))]
        .filter((id) => students.has(id) && !came.has(id))
        .map((id) => [students.get(id)!.name, names.get(id) ?? '', istDate(students.get(id)!.created_at)] as Cell[])
        .sort((a, b) => String(a[0]).localeCompare(String(b[0])))
      return {
        columns: ['Student', 'Batches', 'Joined'],
        rows: cap(out),
        summary: `${out.length} enrolled students have not attended a class in the last ${p.days} days.`,
        actions: [{ label: 'Open students', route: '/admin/students' }],
      }
    },
  },

  performers: {
    description: 'Top or bottom students by average test percentage over the last N days, optionally for one batch',
    params: {
      order: { kind: 'enum', values: ['top', 'bottom'], default: 'top', about: 'top or bottom' },
      limit: { kind: 'int', min: 3, max: 50, default: 10, about: 'how many students' },
      days: { kind: 'int', min: 7, max: 365, default: 90, about: 'look-back days' },
      batch: { kind: 'text', about: 'optional batch name (part of it is enough)' },
    },
    async run({ db, today }, p) {
      const [students, batches] = await Promise.all([activeStudents(db), batchNames(db)])
      const want = String(p.batch ?? '').toLowerCase()
      const batchIds = want ? [...batches].filter(([, b]) => b.name.toLowerCase().includes(want)).map(([id]) => id) : null
      if (batchIds && !batchIds.length) return { columns: [], rows: [], summary: `No batch matches "${p.batch}".`, actions: [{ label: 'Open batches', route: '/admin/batches' }] }
      let q = db.from('exams').select('id, total_marks').gte('exam_date', shiftDate(today, -Number(p.days))).lte('exam_date', today)
      if (batchIds) q = q.in('batch_id', batchIds)
      const { data: exams } = await q.limit(1000)
      const totals = new Map(((exams ?? []) as Array<{ id: string; total_marks: number | null }>).filter((e) => Number(e.total_marks) > 0).map((e) => [e.id, Number(e.total_marks)]))
      const marks: Array<{ exam_id: string; student_id: string; score: number | null }> = []
      for (const ids of idChunks([...totals.keys()])) {
        const { data } = await db.from('marks').select('exam_id, student_id, score').in('exam_id', ids).limit(20_000)
        marks.push(...((data ?? []) as typeof marks))
      }
      const per = new Map<string, number[]>()
      for (const m of marks) {
        if (m.score == null || !students.has(m.student_id)) continue
        ;(per.get(m.student_id) ?? per.set(m.student_id, []).get(m.student_id)!).push((Number(m.score) / totals.get(m.exam_id)!) * 100)
      }
      const ranked = [...per]
        .map(([id, xs]) => [students.get(id)!.name, xs.length, Math.round(xs.reduce((a, b) => a + b, 0) / xs.length)] as Cell[])
        .sort((a, b) => (p.order === 'bottom' ? Number(a[2]) - Number(b[2]) : Number(b[2]) - Number(a[2])))
        .slice(0, Number(p.limit))
      return {
        columns: ['Student', 'Tests', 'Average %'],
        rows: ranked,
        summary: `${p.order === 'bottom' ? 'Lowest' : 'Highest'} ${ranked.length} average scores across ${totals.size} tests in the last ${p.days} days${want ? ` for batches matching "${p.batch}"` : ''}.`,
        actions: [{ label: 'Open exams', route: '/admin/exams' }],
      }
    },
  },

  revenue_by_month: {
    description: 'Fees collected (paid payments) per month for the last N months',
    params: { months: { kind: 'int', min: 1, max: 24, default: 6, about: 'number of months' } },
    run: ({ db, today }, p) => revenue(db, today, Number(p.months)),
  },

  pending_verifications: {
    description: 'Payments submitted by families that are waiting for admin approval',
    params: {},
    async run({ db }) {
      const [students, { data }] = await Promise.all([activeStudents(db), db.from('payments').select('student_id, amount, month, year, payment_method, created_at').eq('status', 'pending').order('created_at').limit(MAX_ROWS)])
      const rows = ((data ?? []) as Array<{ student_id: string; amount: number; month: number | null; year: number | null; payment_method: string | null; created_at: string }>).map(
        (r) => [students.get(r.student_id)?.name ?? 'Student', r.month && r.year ? monthName(r.month, r.year) : '', rupees(r.amount), r.payment_method ?? '', istDate(r.created_at)] as Cell[]
      )
      const total = rows.reduce((s, r) => s + Number(r[2]), 0)
      return {
        columns: ['Student', 'For month', 'Amount (₹)', 'Method', 'Submitted'],
        rows,
        summary: `${rows.length} payments are awaiting approval, ₹${total.toLocaleString('en-IN')} in total.`,
        actions: [{ label: 'Review payments', route: '/admin/payments' }],
      }
    },
  },

  tutor_classes: {
    description: 'Number of classes each tutor took (attendance marked) in the last N days',
    params: { days: { kind: 'int', min: 1, max: 120, default: 30, about: 'look-back days' } },
    async run({ db, today }, p) {
      const rows = await attendanceSince(db, shiftDate(today, -Number(p.days)), 'batch_id, date, marked_by')
      const per = new Map<string, Set<string>>()
      const batchesPer = new Map<string, Set<string>>()
      for (const r of rows) {
        if (!r.marked_by) continue
        ;(per.get(r.marked_by) ?? per.set(r.marked_by, new Set()).get(r.marked_by)!).add(`${r.batch_id}|${r.date}`)
        ;(batchesPer.get(r.marked_by) ?? batchesPer.set(r.marked_by, new Set()).get(r.marked_by)!).add(r.batch_id)
      }
      const ids = [...per.keys()]
      const { data: people } = ids.length ? await db.from('profiles').select('id, full_name, email, role').in('id', ids) : { data: [] }
      const who = new Map(((people ?? []) as Array<{ id: string; full_name: string | null; email: string; role: string }>).map((x) => [x.id, `${x.full_name?.trim() || x.email}${x.role === 'admin' ? ' (admin)' : ''}`]))
      const out = ids.map((id) => [who.get(id) ?? 'Unknown', per.get(id)!.size, batchesPer.get(id)!.size] as Cell[]).sort((a, b) => Number(b[1]) - Number(a[1]))
      return {
        columns: ['Marked by', 'Classes', 'Batches'],
        rows: cap(out),
        summary: `${out.length} staff members marked ${out.reduce((s, r) => s + Number(r[1]), 0)} classes in the last ${p.days} days.`,
        actions: [{ label: 'Tutor activity', route: '/admin/tutor-activity' }],
      }
    },
  },

  new_admissions: {
    description: 'Students who joined (account created) in the last N days',
    params: { days: { kind: 'int', min: 1, max: 365, default: 30, about: 'look-back days' } },
    async run({ db, today }, p) {
      const [students, enr, batches] = await Promise.all([activeStudents(db), activeEnrollments(db), batchNames(db)])
      const since = shiftDate(today, -Number(p.days))
      const names = batchesOf(enr, batches)
      const out = [...students.values()]
        .filter((s) => istDate(s.created_at) >= since)
        .sort((a, b) => b.created_at.localeCompare(a.created_at))
        .map((s) => [s.name, istDate(s.created_at), names.get(s.id) || 'Not enrolled'] as Cell[])
      const unenrolled = out.filter((r) => r[2] === 'Not enrolled').length
      return {
        columns: ['Student', 'Joined', 'Batches'],
        rows: cap(out),
        summary: `${out.length} new students joined in the last ${p.days} days; ${unenrolled} are not in a batch yet.`,
        actions: [{ label: 'Admissions', route: '/admin/admissions' }],
      }
    },
  },

  homework_completion: {
    description: 'Homework submission rate per batch for homework due in the last N days',
    params: { days: { kind: 'int', min: 7, max: 120, default: 30, about: 'look-back days' } },
    async run({ db, today }, p) {
      const [batches, enr, { data: hw }] = await Promise.all([
        batchNames(db),
        activeEnrollments(db),
        db.from('homework').select('id, batch_id, student_id, homework_type').gte('due_date', startTs(shiftDate(today, -Number(p.days)))).lt('due_date', startTs(shiftDate(today, 1))).limit(2000),
      ])
      const list = ((hw ?? []) as Array<{ id: string; batch_id: string; student_id: string | null; homework_type?: string | null }>).filter((h) => h.homework_type !== 'study')
      const size = new Map<string, number>()
      for (const e of enr) size.set(e.batch_id, (size.get(e.batch_id) ?? 0) + 1)
      const done = new Map<string, number>()
      for (const ids of idChunks(list.map((h) => h.id))) {
        const { data } = await db.from('homework_submissions').select('homework_id').in('homework_id', ids).limit(20_000)
        for (const s of (data ?? []) as Array<{ homework_id: string }>) done.set(s.homework_id, (done.get(s.homework_id) ?? 0) + 1)
      }
      const per = new Map<string, { set: number; got: number; expected: number }>()
      for (const h of list) {
        const t = per.get(h.batch_id) ?? per.set(h.batch_id, { set: 0, got: 0, expected: 0 }).get(h.batch_id)!
        t.set++
        t.expected += h.student_id ? 1 : size.get(h.batch_id) ?? 0
        t.got += done.get(h.id) ?? 0
      }
      const out = [...per]
        .map(([id, t]) => [batches.get(id)?.name ?? 'Batch', t.set, t.got, t.expected, pct(Math.min(t.got, t.expected), t.expected)] as Cell[])
        .sort((a, b) => Number(a[4]) - Number(b[4]))
      return {
        columns: ['Batch', 'Homework set', 'Submitted', 'Expected', 'Completion %'],
        rows: cap(out),
        summary: `${list.length} homework tasks were due in the last ${p.days} days across ${out.length} batches.`,
        actions: [],
      }
    },
  },

  absent_streak: {
    description: 'Students absent in each of their last N marked classes in a row',
    params: { days: { kind: 'int', min: 2, max: 10, default: 3, about: 'consecutive absences' } },
    async run({ db, today }, p) {
      const n = Number(p.days)
      const [students, enr, batches, rows] = await Promise.all([activeStudents(db), activeEnrollments(db), batchNames(db), attendanceSince(db, shiftDate(today, -45), 'student_id, date, status')])
      const per = new Map<string, Array<{ date: string; status: string }>>()
      for (const r of rows) (per.get(r.student_id) ?? per.set(r.student_id, []).get(r.student_id)!).push(r)
      const names = batchesOf(enr, batches)
      const out: Cell[][] = []
      for (const [id, list] of per) {
        if (!students.has(id)) continue
        list.sort((a, b) => b.date.localeCompare(a.date))
        let streak = 0
        while (streak < list.length && list[streak].status === 'absent') streak++
        if (streak >= n) out.push([students.get(id)!.name, names.get(id) ?? '', streak, list[streak - 1].date])
      }
      out.sort((a, b) => Number(b[2]) - Number(a[2]))
      return {
        columns: ['Student', 'Batches', 'Absent in a row', 'Absent since'],
        rows: cap(out),
        summary: `${out.length} students were absent in at least their last ${n} classes in a row.`,
        actions: [{ label: 'Open students', route: '/admin/students' }],
      }
    },
  },

  upcoming_exams: {
    description: 'Exams scheduled in the next N days',
    params: { days: { kind: 'int', min: 1, max: 90, default: 14, about: 'days ahead' } },
    async run({ db, today }, p) {
      const [batches, { data }] = await Promise.all([
        batchNames(db),
        db.from('exams').select('name, batch_id, exam_date, total_marks').gte('exam_date', today).lte('exam_date', shiftDate(today, Number(p.days))).order('exam_date').limit(MAX_ROWS),
      ])
      const rows = ((data ?? []) as Array<{ name: string; batch_id: string; exam_date: string; total_marks: number | null }>).map((e) => [e.name, batches.get(e.batch_id)?.name ?? '', e.exam_date, e.total_marks] as Cell[])
      return { columns: ['Exam', 'Batch', 'Date', 'Marks'], rows, summary: `${rows.length} exams are scheduled in the next ${p.days} days.`, actions: [{ label: 'Open exams', route: '/admin/exams' }] }
    },
  },

  fees_collected: {
    description: 'Fees collected (approved payments) today, this week or this month',
    params: { period: { kind: 'enum', values: ['today', 'week', 'month'], default: 'today', about: 'today, week (since Monday) or month' } },
    async run({ db, today }, p) {
      const day = new Date(`${today}T12:00:00Z`).getUTCDay()
      const from = p.period === 'month' ? `${today.slice(0, 8)}01` : p.period === 'week' ? shiftDate(today, day === 0 ? -6 : 1 - day) : today
      const [students, rows] = await Promise.all([
        activeStudents(db),
        selectAll<{ student_id: string; amount: number; payment_method: string | null; paid_at: string }>((a, b) =>
          db.from('payments').select('student_id, amount, payment_method, paid_at').eq('status', 'paid').gte('paid_at', startTs(from)).order('paid_at', { ascending: false }).range(a, b)
        ),
      ])
      const total = rows.reduce((s, r) => s + (Number(r.amount) || 0), 0)
      return {
        columns: ['Student', 'Amount (₹)', 'Method', 'Paid on'],
        rows: cap(rows.map((r) => [students.get(r.student_id)?.name ?? 'Student', rupees(r.amount), r.payment_method ?? '', istDate(r.paid_at)])),
        summary: `${inr(total)} collected from ${rows.length} payments ${p.period === 'today' ? 'today' : p.period === 'week' ? 'this week' : 'this month'}.`,
        actions: [{ label: 'Open finance', route: '/admin/finance' }],
      }
    },
  },

  students_without_parents: {
    description: 'Active students who have no parent account linked',
    params: {},
    async run({ db }) {
      const [students, links] = await Promise.all([activeStudents(db), selectAll<{ student_id: string }>((a, b) => db.from('parent_student').select('student_id').order('id').range(a, b))])
      const linked = new Set(links.map((l) => l.student_id))
      const out = [...students.values()].filter((s) => !linked.has(s.id)).map((s) => [s.name, istDate(s.created_at)] as Cell[]).sort((a, b) => String(a[0]).localeCompare(String(b[0])))
      return { columns: ['Student', 'Joined'], rows: cap(out), summary: `${out.length} of ${students.size} active students have no parent linked.`, actions: [{ label: 'Link parents', route: '/admin/linking' }] }
    },
  },

  birthdays: {
    description: 'Student birthdays in the next N days',
    params: { days: { kind: 'int', min: 0, max: 31, default: 7, about: 'days ahead (0 = today)' } },
    async run({ db, today }, p) {
      const students = await activeStudents(db)
      const out: Cell[][] = []
      for (const s of students.values()) {
        const inDays = daysToBirthday(s.dob, today)
        if (inDays != null && inDays <= Number(p.days)) out.push([s.name, s.dob!.slice(5), inDays, Number(shiftDate(today, inDays).slice(0, 4)) - Number(s.dob!.slice(0, 4))])
      }
      out.sort((a, b) => Number(a[2]) - Number(b[2]))
      return { columns: ['Student', 'Birthday (MM-DD)', 'In days', 'Turns'], rows: cap(out), summary: `${out.length} students have a birthday in the next ${p.days} days.`, actions: [] }
    },
  },
}

/** Days from [today] to the next birthday on [dob] (YYYY-MM-DD); 29 Feb counts on 28 Feb in other years. */
export function daysToBirthday(dob: string | null, today: string): number | null {
  if (!dob || !/^\d{4}-\d{2}-\d{2}/.test(dob)) return null
  const y = Number(today.slice(0, 4))
  const md = dob.slice(5, 10)
  const on = (year: number) => {
    const leap = (year % 4 === 0 && year % 100 !== 0) || year % 400 === 0
    return `${year}-${md === '02-29' && !leap ? '02-28' : md}`
  }
  let next = on(y)
  if (next < today) next = on(y + 1)
  return Math.round((Date.parse(`${next}T12:00:00Z`) - Date.parse(`${today}T12:00:00Z`)) / 86_400_000)
}

async function revenue(db: Db, today: string, months: number): Promise<ToolResult> {
  const [y, m] = [Number(today.slice(0, 4)), Number(today.slice(5, 7))]
  const keys: string[] = []
  for (let i = months - 1; i >= 0; i--) {
    const idx = y * 12 + (m - 1) - i
    keys.push(`${Math.floor(idx / 12)}-${String((idx % 12) + 1).padStart(2, '0')}`)
  }
  const rows = await selectAll<{ amount: number; paid_at: string }>((a, b) =>
    db.from('payments').select('amount, paid_at').eq('status', 'paid').gte('paid_at', startTs(`${keys[0]}-01`)).order('id').range(a, b), 50_000
  )
  const sum = new Map(keys.map((k) => [k, { n: 0, paise: 0 }]))
  for (const r of rows) {
    const k = istDate(r.paid_at).slice(0, 7)
    const t = sum.get(k)
    if (t) {
      t.n++
      t.paise += Number(r.amount) || 0
    }
  }
  const out = keys.map((k) => [monthName(Number(k.slice(5)), Number(k.slice(0, 4))), sum.get(k)!.n, rupees(sum.get(k)!.paise)] as Cell[])
  const total = [...sum.values()].reduce((s, t) => s + t.paise, 0)
  return {
    columns: ['Month', 'Payments', 'Amount (₹)'],
    rows: out,
    summary: `${inr(total)} collected over the last ${months} months; ${out[out.length - 1][0]} so far: ₹${Number(out[out.length - 1][2]).toLocaleString('en-IN')}.`,
    actions: [{ label: 'Open finance', route: '/admin/finance' }],
  }
}

// ---------------------------------------------------------------------------
// Parameter validation (the model's choice is untrusted input)
// ---------------------------------------------------------------------------

export function validateParams(name: string, raw: unknown, today: string): Checked<{ tool: string; params: Params }> {
  const tool = TOOLS[name]
  if (!tool) return { ok: false, error: `unknown tool "${name}"` }
  const given = isObj(raw) ? raw : {}
  const params: Params = {}
  for (const [key, spec] of Object.entries(tool.params)) {
    const v = given[key]
    const missing = v === undefined || v === null || v === ''
    switch (spec.kind) {
      case 'int': {
        const n = missing ? spec.default : Number(v)
        if (!Number.isInteger(n) || n < spec.min || n > spec.max) return { ok: false, error: `"${key}" must be a whole number from ${spec.min} to ${spec.max}` }
        params[key] = n
        break
      }
      case 'enum': {
        const s = missing ? spec.default : String(v).toLowerCase()
        if (!spec.values.includes(s)) return { ok: false, error: `"${key}" must be one of ${spec.values.join(', ')}` }
        params[key] = s
        break
      }
      case 'month': {
        const n = missing ? Number(today.slice(5, 7)) : Number(v)
        if (!Number.isInteger(n) || n < 1 || n > 12) return { ok: false, error: `"${key}" must be a month number 1-12` }
        params[key] = n
        break
      }
      case 'year': {
        const n = missing ? Number(today.slice(0, 4)) : Number(v)
        if (!Number.isInteger(n) || n < 2020 || n > 2100) return { ok: false, error: `"${key}" must be a 4-digit year` }
        params[key] = n
        break
      }
      case 'text':
        params[key] = missing ? null : text(v, 60) || null
        break
    }
  }
  return { ok: true, value: { tool: name, params } }
}

// ---------------------------------------------------------------------------
// Prompts
// ---------------------------------------------------------------------------

export type ToolChoice = { tool: string; params: Params } | { tool: null; reply: string }

export function toolCatalog(): string {
  return Object.entries(TOOLS)
    .map(([name, t]) => {
      const ps = Object.entries(t.params).map(([k, p]) => `${k} (${p.kind === 'enum' ? p.values.join('|') : p.kind}: ${p.about})`)
      return `- ${name}: ${t.description}.${ps.length ? ` Params: ${ps.join('; ')}.` : ''}`
    })
    .join('\n')
}

export function pickToolSystem(today: string): string {
  return `You route an Indian tuition centre admin's question to ONE reporting function. Today is ${today} (IST).
Functions:
${toolCatalog()}
Pick the single best function and its params (omit a param to use its default; months are numbers). If no function can answer, set "tool" to null and give a one-sentence "reply" saying what you can answer.
JSON schema: {"tool": string|null, "params": object, "reply": string}`
}

export function checkToolChoice(raw: unknown, today: string): Checked<ToolChoice> {
  if (!isObj(raw)) return { ok: false, error: 'expected {"tool", "params"}' }
  if (raw.tool === null || raw.tool === '' || raw.tool === undefined) {
    const reply = text(raw.reply, 400)
    return { ok: true, value: { tool: null, reply: reply || 'I can answer questions about fees, attendance, batches, tests, homework, exams and admissions.' } }
  }
  return validateParams(String(raw.tool), raw.params, today)
}

export const ANSWER_SYSTEM = `You are a concise analyst for an Indian tuition centre admin. Using only the facts given, answer the question in 1-3 short sentences, and suggest one practical next step when it helps. Do not invent numbers. Use ₹ for money.
JSON schema: {"answer": string}`

export function answerTurns(question: string, summary: string, rowCount: number): TutorTurn[] {
  return [{ role: 'user', text: `Question: ${question}\nFacts: ${summary}\nThe app shows a table of ${rowCount} rows below your answer.` }]
}

export async function runTool(choice: { tool: string; params: Params }, ctx: Ctx): Promise<ToolResult> {
  return TOOLS[choice.tool].run(ctx, choice.params)
}
