/**
 * T5 AI-drafted report card remarks: per-student month stats for a batch (one set of batch-wide queries, not one
 * report card per student), the prompt and the reply check.
 */
import type { TutorTurn } from '@/lib/ai-tutor'
import { monthRange, type Db } from '@/lib/report-card/data'
import { isObj, text, type Checked } from './json'

export const REMARK_DRAFTS_PER_DAY = 40
export const MAX_REMARK_BATCH = 30

export interface StudentStats {
  studentId: string
  name: string
  attendancePercent: number | null
  classes: number
  averagePercent: number | null
  previousAveragePercent: number | null
  trend: 'up' | 'down' | 'steady' | null
  tests: number
  homeworkDone: number
  homeworkTotal: number
}

export interface StatsInput {
  students: Array<{ id: string; name: string }>
  attendance: Array<{ student_id: string; status: string | null }>
  /** Exams of the month and of the month before ([previous] marks the latter). */
  exams: Array<{ id: string; total_marks: number | null; previous: boolean }>
  marks: Array<{ exam_id: string; student_id: string; score: number | null }>
  /** Homework due in the month: student_id null = the whole batch. */
  homework: Array<{ id: string; student_id: string | null }>
  submissions: Array<{ homework_id: string; student_id: string }>
}

const avg = (xs: number[]) => (xs.length ? Math.round(xs.reduce((a, b) => a + b, 0) / xs.length) : null)

export function computeStats(input: StatsInput): StudentStats[] {
  const exams = new Map(input.exams.map((e) => [e.id, e]))
  return input.students.map((s) => {
    const att = input.attendance.filter((a) => a.student_id === s.id)
    const attended = att.filter((a) => a.status === 'present' || a.status === 'late').length
    const percents = (previous: boolean) =>
      input.marks
        .filter((m) => m.student_id === s.id && m.score != null && exams.get(m.exam_id)?.previous === previous && Number(exams.get(m.exam_id)?.total_marks) > 0)
        .map((m) => (Number(m.score) / Number(exams.get(m.exam_id)!.total_marks)) * 100)
    const now = percents(false)
    const averagePercent = avg(now)
    const previousAveragePercent = avg(percents(true))
    const diff = averagePercent != null && previousAveragePercent != null ? averagePercent - previousAveragePercent : null
    const hw = input.homework.filter((h) => !h.student_id || h.student_id === s.id)
    const hwIds = new Set(hw.map((h) => h.id))
    const done = new Set(input.submissions.filter((x) => x.student_id === s.id && hwIds.has(x.homework_id)).map((x) => x.homework_id)).size
    return {
      studentId: s.id,
      name: s.name,
      attendancePercent: att.length ? Math.round((attended / att.length) * 100) : null,
      classes: att.length,
      averagePercent,
      previousAveragePercent,
      trend: diff == null ? null : diff >= 5 ? 'up' : diff <= -5 ? 'down' : 'steady',
      tests: now.length,
      homeworkDone: done,
      homeworkTotal: hw.length,
    }
  })
}

const NIL = ['00000000-0000-0000-0000-000000000000']

/** Month stats of every active student of [batchId]. */
export async function loadBatchStats(db: Db, batchId: string, month: number, year: number): Promise<StudentStats[]> {
  const r = monthRange(month, year)
  const prev = month === 1 ? monthRange(12, year - 1) : monthRange(month - 1, year)
  const { data: enr, error } = await db.from('enrollments').select('student_id').eq('batch_id', batchId).eq('is_active', true).limit(500)
  if (error) throw new Error(error.message)
  const ids = [...new Set(((enr ?? []) as Array<{ student_id: string }>).map((e) => e.student_id))]
  if (!ids.length) return []
  const [profiles, attendance, exams, homework] = await Promise.all([
    db.from('profiles').select('id, full_name, email').in('id', ids),
    db.from('attendance').select('student_id, status').eq('batch_id', batchId).gte('date', r.startDate).lte('date', r.endDate).limit(10_000),
    db.from('exams').select('id, exam_date, total_marks').eq('batch_id', batchId).gte('exam_date', prev.startDate).lte('exam_date', r.endDate).limit(200),
    db.from('homework').select('id, student_id, homework_type').eq('batch_id', batchId).gte('due_date', r.startTs).lt('due_date', r.endTs).limit(300),
  ])
  const examRows = ((exams.data ?? []) as Array<{ id: string; exam_date: string; total_marks: number | null }>).map((e) => ({ ...e, previous: e.exam_date < r.startDate }))
  const hwRows = ((homework.data ?? []) as Array<{ id: string; student_id: string | null; homework_type?: string | null }>).filter((h) => h.homework_type !== 'study')
  const examIds = examRows.map((e) => e.id)
  const hwIds = hwRows.map((h) => h.id)
  const [marks, subs] = await Promise.all([
    db.from('marks').select('exam_id, student_id, score').in('exam_id', examIds.length ? examIds : NIL).limit(10_000),
    db.from('homework_submissions').select('homework_id, student_id').in('homework_id', hwIds.length ? hwIds : NIL).limit(10_000),
  ])
  const names = new Map(((profiles.data ?? []) as Array<{ id: string; full_name: string | null; email: string | null }>).map((p) => [p.id, p.full_name?.trim() || p.email || 'Student']))
  return computeStats({
    students: ids.map((id) => ({ id, name: names.get(id) ?? 'Student' })).sort((a, b) => a.name.localeCompare(b.name)),
    attendance: (attendance.data ?? []) as StatsInput['attendance'],
    exams: examRows,
    marks: (marks.data ?? []) as StatsInput['marks'],
    homework: hwRows,
    submissions: (subs.data ?? []) as StatsInput['submissions'],
  })
}

export const REMARKS_SYSTEM = `You write monthly report card remarks for students of an Indian tuition centre (CBSE / State board). Parents read them.
For each student write ONE or TWO short sentences (max 45 words): constructive, specific to the numbers, warm and professional; praise what is good and name one concrete thing to improve. Never mention other students, ranks, names or exact percentages; never say anything harsh or about behaviour you do not know. Use wording without names or pronouns (e.g. "Shows good progress in...", "Needs to...").
JSON schema: {"remarks": [{"key": string (the S-number given), "remark": string}]}`

const fmt = (v: number | null, suffix = '%') => (v == null ? 'no data' : `${v}${suffix}`)

/** Students as anonymous S1..Sn lines: the model never sees a name or an id. */
export function buildRemarkTurns(stats: StudentStats[], subject: string): TutorTurn[] {
  const lines = stats.map(
    (s, i) =>
      `S${i + 1}: attendance ${fmt(s.attendancePercent)} of ${s.classes} classes; test average ${fmt(s.averagePercent)} over ${s.tests} test${s.tests === 1 ? '' : 's'}` +
      `${s.trend ? ` (trend ${s.trend} from last month ${fmt(s.previousAveragePercent)})` : ''}; homework ${s.homeworkTotal ? `${s.homeworkDone}/${s.homeworkTotal} submitted` : 'none set'}.`
  )
  return [{ role: 'user', text: `Subject: ${subject || 'tuition'}.\nWrite a remark for each student:\n${lines.join('\n')}` }]
}

/** key -> remark for every S-number; fails when more than a few are missing. */
export function checkRemarks(raw: unknown, count: number): Checked<Map<number, string>> {
  const list = isObj(raw) && Array.isArray(raw.remarks) ? raw.remarks : Array.isArray(raw) ? raw : null
  if (!list) return { ok: false, error: 'expected {"remarks": [...]}' }
  const out = new Map<number, string>()
  for (const r of list) {
    if (!isObj(r)) continue
    const n = Number(String(r.key ?? '').replace(/\D/g, ''))
    const remark = text(r.remark, 400)
    if (Number.isInteger(n) && n >= 1 && n <= count && remark) out.set(n - 1, remark)
  }
  if (out.size < Math.max(1, count - 2)) return { ok: false, error: `need a remark for each of S1 to S${count}, got ${out.size}` }
  return { ok: true, value: out }
}
