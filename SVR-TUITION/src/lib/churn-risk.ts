/**
 * Dropout / churn early-warning heuristic (port of the Flutter app's lib/churn_risk.dart, shared by
 * admin Analytics and the tutor "My Students" radar).
 * A student is flagged on any of:
 *  - attendance: last 3 weeks dropped >20 points vs the 3 weeks before, or is under 50%
 *  - homework:   2+ most recent written homework in a row not submitted
 *  - scores:     latest test below 40%
 *  - fees:       a pending fee overdue by more than 15 days
 * RLS scopes what each role can read, so a tutor simply sees fewer inputs (e.g. no fee flag without the
 * tutor payments policy).
 */

import type { SupabaseClient } from '@supabase/supabase-js'
import { idChunks } from '@/lib/select-all'
import { getDaysAgoIST, getTodayIST } from '@/lib/date-utils'

export type RiskFlag = 'attendance' | 'homework' | 'scores' | 'fees'

export interface StudentRisk {
  studentId: string
  flags: RiskFlag[]
  reasons: string[]
}

type Row = Record<string, any>

const PAGE = 1000
/** Default due day when a fee row has no due_date (matches backend reminders). */
const DEADLINE_DAY = 10

export interface ChurnInputs {
  /** Students to score. */
  ids: string[]
  /** Active `enrollments` rows (student_id, batch_id). */
  enrollments: Row[]
  /** `attendance` rows of the last 42 days (student_id, date, status). */
  attendance: Row[]
  /** Written `homework` rows due in the last 42 days (id, batch_id, student_id, due_date). */
  homework: Row[]
  /** `"<homework_id>:<student_id>"` keys of submitted homework. */
  submitted: Set<string>
  /** `marks` rows newest first (student_id, score, exam: { total_marks }). */
  marks: Row[]
  /** Pending `payments` rows (student_id, due_date, month, year). */
  payments: Row[]
  /** YYYY-MM-DD (IST). */
  today: string
  /** YYYY-MM-DD 21 days ago (IST). */
  d21: string
}

function dayDiffFromMs(from: string, toMs: number): number {
  return Math.round((toMs - Date.parse(`${from}T00:00:00Z`)) / 86400000)
}

function examOf(row: Row): Row | null {
  const raw = row.exam
  if (Array.isArray(raw)) return (raw[0] as Row) ?? null
  return raw && typeof raw === 'object' ? (raw as Row) : null
}

/** Pure scoring step: everything `loadChurnRisk` reads, folded into per-student flags. */
export function computeChurnRisk(input: ChurnInputs): StudentRisk[] {
  const { ids, enrollments, attendance, homework, submitted, marks, payments, today, d21 } = input

  const batchesOf = new Map<string, Set<string>>()
  for (const e of enrollments) {
    const sid = String(e.student_id ?? '')
    if (!batchesOf.has(sid)) batchesOf.set(sid, new Set())
    batchesOf.get(sid)!.add(String(e.batch_id ?? ''))
  }
  const byStudent = (rows: Row[]) => {
    const m = new Map<string, Row[]>()
    for (const r of rows) {
      const sid = String(r.student_id ?? '')
      if (!m.has(sid)) m.set(sid, [])
      m.get(sid)!.push(r)
    }
    return m
  }

  // Index homework once instead of filtering the full list per student.
  const hwByStudent = new Map<string, Row[]>()
  const hwByBatch = new Map<string, Row[]>()
  for (const h of homework) {
    const key = h.student_id ? hwByStudent : hwByBatch
    const id = String(h.student_id ?? h.batch_id ?? '')
    if (!key.has(id)) key.set(id, [])
    key.get(id)!.push(h)
  }
  const newestFirst = (a: Row, b: Row) => String(b.due_date).localeCompare(String(a.due_date))
  for (const rows of hwByBatch.values()) rows.sort(newestFirst)

  // Single pass over attendance: avoid allocating per-student row arrays and repeated filter() copies.
  const attStats = new Map<string, [number, number, number, number]>()
  for (const a of attendance) {
    const sid = String(a.student_id ?? '')
    let stats = attStats.get(sid)
    if (!stats) {
      stats = [0, 0, 0, 0] // [recentTotal, recentPresent, priorTotal, priorPresent]
      attStats.set(sid, stats)
    }
    const isPresent = a.status !== 'absent' ? 1 : 0
    if (String(a.date) >= d21) {
      stats[0]++
      stats[1] += isPresent
    } else {
      stats[2]++
      stats[3] += isPresent
    }
  }

  const latestByStudent = new Map<string, Row>()
  for (const row of marks) {
    const id = String(row.student_id ?? '')
    if (!latestByStudent.has(id)) latestByStudent.set(id, row)
  }
  const payBy = byStudent(payments)
  const todayMs = Date.parse(`${today}T00:00:00Z`)

  const result: StudentRisk[] = []
  for (const id of ids) {
    const flags: RiskFlag[] = []
    const reasons: string[] = []

    const stats = attStats.get(id)
    if (stats) {
      const [recentTotal, recentPresent, priorTotal, priorPresent] = stats
      const recent = recentTotal ? recentPresent / recentTotal : null
      const prior = priorTotal ? priorPresent / priorTotal : null
      if (recent != null && prior != null && recentTotal >= 2 && prior - recent > 0.2) {
        flags.push('attendance')
        reasons.push(`Attendance ${Math.round(recent * 100)}% (was ${Math.round(prior * 100)}%)`)
      } else if (recent != null && recentTotal >= 3 && recent < 0.5) {
        flags.push('attendance')
        reasons.push(`Attendance ${Math.round(recent * 100)}% last 3 weeks`)
      }
    }

    const batches = batchesOf.get(id) ?? new Set<string>()
    // Reuse the batch order for the common single-class case. Stable ties keep personal work first.
    const due = batches.size === 1 && !hwByStudent.has(id)
      ? hwByBatch.get(batches.values().next().value!) ?? []
      : [...(hwByStudent.get(id) ?? []), ...[...batches].flatMap(b => hwByBatch.get(b) ?? [])].sort(newestFirst)
    let missed = 0
    for (const h of due) {
      if (submitted.has(`${h.id}:${id}`)) break
      missed++
    }
    if (missed >= 2) {
      flags.push('homework')
      reasons.push(`${missed} homework missed in a row`)
    }

    const latest = latestByStudent.get(id)
    const totalMarks = latest ? Number(examOf(latest)?.total_marks ?? 0) : 0
    if (latest && totalMarks) {
      const pct = Math.round((Number(latest.score ?? 0) / totalMarks) * 100)
      if (pct < 40) {
        flags.push('scores')
        reasons.push(`Last test ${pct}%`)
      }
    }

    let overdueDays = 0
    for (const p of payBy.get(id) ?? []) {
      const rawDue = typeof p.due_date === 'string' && p.due_date ? p.due_date : null
      const year = Number(p.year ?? 0)
      const month = Number(p.month ?? 0)
      const dueDate = rawDue
        ? rawDue.slice(0, 10)
        : year && month
          ? `${year}-${String(month).padStart(2, '0')}-${DEADLINE_DAY}`
          : null
      const d = dueDate ? dayDiffFromMs(dueDate, todayMs) : 0
      if (d > overdueDays) overdueDays = d
    }
    if (overdueDays > 15) {
      flags.push('fees')
      reasons.push(`Fee overdue ${overdueDays} days`)
    }

    if (flags.length) result.push({ studentId: id, flags, reasons })
  }
  // Stable: most flags first.
  return result
    .map((r, i) => ({ r, i }))
    .sort((a, b) => b.r.flags.length - a.r.flags.length || a.i - b.i)
    .map(({ r }) => r)
}

async function all(build: (from: number, to: number) => PromiseLike<{ data: Row[] | null; error: unknown }>): Promise<Row[]> {
  const rows: Row[] = []
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await build(from, from + PAGE - 1)
    if (error) throw error
    rows.push(...(data ?? []))
    if ((data ?? []).length < PAGE) return rows
  }
}

/** Pass studentIds to scope (tutor); omit to scan every active enrollment (admin). */
export async function loadChurnRisk(supabase: SupabaseClient, studentIds?: string[]): Promise<StudentRisk[]> {
  if (studentIds && studentIds.length === 0) return []
  const today = getTodayIST()
  const d21 = getDaysAgoIST(21)
  const d42 = getDaysAgoIST(42)
  // The untyped browser client makes the builder generics explode (TS2589); `any` keeps the chain readable.
  const scoped = (q: any): any => (studentIds ? q.in('student_id', studentIds) : q)

  const enrollments = await all((f, t) => scoped(supabase.from('enrollments').select('student_id, batch_id').eq('is_active', true)).order('id').range(f, t))
  const ids = studentIds ?? [...new Set(enrollments.map((e) => String(e.student_id)))]
  if (ids.length === 0) return []
  const batchIds = [...new Set(enrollments.map((e) => String(e.batch_id)))]

  const [attendance, homework, marks, payments] = await Promise.all([
    all((f, t) => scoped(supabase.from('attendance').select('student_id, date, status').gte('date', d42).lte('date', today)).order('id').range(f, t)),
    batchIds.length
      ? all((f, t) =>
          supabase
            .from('homework')
            .select('id, batch_id, student_id, due_date')
            .eq('homework_type', 'write')
            .in('batch_id', batchIds)
            .gte('due_date', `${d42}T00:00:00+05:30`)
            .lte('due_date', new Date().toISOString())
            .order('id').range(f, t)
        )
      : Promise.resolve([] as Row[]),
    all((f, t) =>
      scoped(supabase.from('marks').select('student_id, score, updated_at, exam:exam_id(total_marks)').gte('updated_at', `${getDaysAgoIST(120)}T00:00:00+05:30`))
        .order('updated_at', { ascending: false })
        .order('id').range(f, t)
    ),
    all((f, t) => scoped(supabase.from('payments').select('student_id, due_date, month, year').eq('status', 'pending')).order('id').range(f, t)).catch(() => [] as Row[]),
  ])

  const submitted = new Set<string>()
  const hwIds = homework.map((h) => String(h.id))
  // Three independent pages at most. Keep pagination within each chunk sequential.
  for (let i = 0; i < hwIds.length; i += 600) {
    await Promise.all(idChunks(hwIds.slice(i, i + 600)).map(async chunk => {
      const rows = await all((f, t) => scoped(supabase.from('homework_submissions').select('homework_id, student_id').in('homework_id', chunk)).order('id').range(f, t))
      for (const r of rows) submitted.add(`${r.homework_id}:${r.student_id}`)
    }))
  }

  return computeChurnRisk({ ids, enrollments, attendance, homework, submitted, marks, payments, today, d21 })
}
