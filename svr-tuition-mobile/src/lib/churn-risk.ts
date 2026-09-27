/**
 * Dropout / churn early-warning heuristic shared by admin Analytics and tutor Batches.
 * A student is flagged on any of:
 *  - attendance: last 3 weeks dropped >20 points vs the 3 weeks before, or is under 50%
 *  - homework:   2+ most recent written homework in a row not submitted
 *  - scores:     latest test below 40%
 *  - fees:       a pending fee overdue by more than 15 days
 * RLS scopes what each role can read, so a tutor simply sees fewer inputs (e.g. no fee flag without the tutor payments policy).
 */
import { supabase } from './supabase'
import { getDaysAgoIST, getTodayIST } from './date-utils'

export type RiskFlag = 'attendance' | 'homework' | 'scores' | 'fees'
export type StudentRisk = { studentId: string; flags: RiskFlag[]; reasons: string[] }

const PAGE = 1000
const DEADLINE_DAY = 10 // default due day when a fee row has no due_date (matches backend reminders)

// eslint-disable-next-line @typescript-eslint/no-explicit-any
async function all<T>(build: (from: number, to: number) => PromiseLike<{ data: any; error: any }>): Promise<T[]> {
  const rows: T[] = []
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await build(from, from + PAGE - 1)
    if (error) throw error
    rows.push(...((data || []) as T[]))
    if (!data || data.length < PAGE) return rows
  }
}

const dayDiff = (from: string, to: string) => Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86400000)

/** Pass studentIds to scope (tutor); omit to scan every active enrollment (admin). */
export async function loadChurnRisk(studentIds?: string[]): Promise<StudentRisk[]> {
  if (studentIds && studentIds.length === 0) return []
  const today = getTodayIST()
  const d21 = getDaysAgoIST(21)
  const d42 = getDaysAgoIST(42)
  // ponytail: .in() lists are fine for a tutor's roster; chunk them if one tutor ever has several hundred students.
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  const scoped = (q: any) => (studentIds ? q.in('student_id', studentIds) : q)

  const enrollments = await all<{ student_id: string; batch_id: string }>((f, t) => scoped(supabase.from('enrollments').select('student_id, batch_id').eq('is_active', true)).range(f, t))
  const ids = studentIds ?? [...new Set(enrollments.map((e) => e.student_id))]
  if (ids.length === 0) return []
  const batchIds = [...new Set(enrollments.map((e) => e.batch_id))]

  const [attendance, homework, marks, payments] = await Promise.all([
    all<{ student_id: string; date: string; status: string }>((f, t) => scoped(supabase.from('attendance').select('student_id, date, status').gte('date', d42).lte('date', today)).range(f, t)),
    batchIds.length
      ? all<{ id: string; batch_id: string; student_id: string | null; due_date: string }>((f, t) => supabase.from('homework').select('id, batch_id, student_id, due_date').eq('homework_type', 'write').in('batch_id', batchIds).gte('due_date', `${d42}T00:00:00+05:30`).lte('due_date', new Date().toISOString()).range(f, t))
      : Promise.resolve([]),
    all<{ student_id: string; score: number; exam: { total_marks: number } | null }>((f, t) => scoped(supabase.from('marks').select('student_id, score, updated_at, exam:exam_id(total_marks)').gte('updated_at', `${getDaysAgoIST(120)}T00:00:00+05:30`).order('updated_at', { ascending: false })).range(f, t)),
    all<{ student_id: string; due_date: string | null; month: number | null; year: number | null }>((f, t) => scoped(supabase.from('payments').select('student_id, due_date, month, year').eq('status', 'pending')).range(f, t)).catch(() => []),
  ])

  const submitted = new Set<string>()
  const hwIds = homework.map((h) => h.id)
  for (let i = 0; i < hwIds.length; i += 200) {
    const chunk = hwIds.slice(i, i + 200)
    const rows = await all<{ homework_id: string; student_id: string }>((f, t) => scoped(supabase.from('homework_submissions').select('homework_id, student_id').in('homework_id', chunk)).range(f, t))
    for (const r of rows) submitted.add(`${r.homework_id}:${r.student_id}`)
  }

  const batchesOf = new Map<string, Set<string>>()
  for (const e of enrollments) batchesOf.set(e.student_id, (batchesOf.get(e.student_id) || new Set()).add(e.batch_id))
  const byStudent = <T extends { student_id: string }>(rows: T[]) => {
    const m = new Map<string, T[]>()
    for (const r of rows) { const list = m.get(r.student_id); if (list) list.push(r); else m.set(r.student_id, [r]) }
    return m
  }
  // Index homework once instead of filtering the full list per student (O(students x homework) on a 3-year dataset).
  const hwByStudent = new Map<string, typeof homework>()
  const hwByBatch = new Map<string, typeof homework>()
  for (const h of homework) {
    const key = h.student_id ? hwByStudent : hwByBatch
    const id = h.student_id ?? h.batch_id
    const list = key.get(id); if (list) list.push(h); else key.set(id, [h])
  }
  const attBy = byStudent(attendance)
  const marksBy = byStudent(marks)
  const payBy = byStudent(payments)

  const result: StudentRisk[] = []
  for (const id of ids) {
    const flags: RiskFlag[] = []
    const reasons: string[] = []

    const att = attBy.get(id) || []
    const rate = (rows: typeof att) => (rows.length ? rows.filter((a) => a.status !== 'absent').length / rows.length : null)
    const recentRows = att.filter((a) => a.date >= d21)
    const recent = rate(recentRows)
    const prior = rate(att.filter((a) => a.date < d21))
    if (recent !== null && prior !== null && recentRows.length >= 2 && prior - recent > 0.2) {
      flags.push('attendance'); reasons.push(`Attendance ${Math.round(recent * 100)}% (was ${Math.round(prior * 100)}%)`)
    } else if (recent !== null && recentRows.length >= 3 && recent < 0.5) {
      flags.push('attendance'); reasons.push(`Attendance ${Math.round(recent * 100)}% last 3 weeks`)
    }

    const batches = batchesOf.get(id) || new Set<string>()
    const due = [...(hwByStudent.get(id) || []), ...[...batches].flatMap((b) => hwByBatch.get(b) || [])].sort((a, b) => b.due_date.localeCompare(a.due_date))
    let missed = 0
    for (const h of due) { if (submitted.has(`${h.id}:${id}`)) break; missed++ }
    if (missed >= 2) { flags.push('homework'); reasons.push(`${missed} homework missed in a row`) }

    const latest = (marksBy.get(id) || [])[0]
    if (latest?.exam?.total_marks) {
      const pct = Math.round((latest.score / latest.exam.total_marks) * 100)
      if (pct < 40) { flags.push('scores'); reasons.push(`Last test ${pct}%`) }
    }

    const overdueDays = Math.max(0, ...(payBy.get(id) || []).map((p) => {
      const dueDate = p.due_date?.slice(0, 10) || (p.year && p.month ? `${p.year}-${String(p.month).padStart(2, '0')}-${DEADLINE_DAY}` : null)
      return dueDate ? dayDiff(dueDate, today) : 0
    }))
    if (overdueDays > 15) { flags.push('fees'); reasons.push(`Fee overdue ${overdueDays} days`) }

    if (flags.length) result.push({ studentId: id, flags, reasons })
  }
  return result.sort((a, b) => b.flags.length - a.flags.length)
}
