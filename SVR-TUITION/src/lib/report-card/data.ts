/**
 * Monthly report card data: everything we know about one student for one IST calendar month.
 * `buildReportCard` is pure (tested); `loadReportCardData` runs the queries with the service-role client.
 */

// Loosely typed on purpose: quizzes / quiz_submissions are not in the generated Database types.
export type Db = { from: (table: string) => any }

const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']
const QUIZ_REMARK = 'Auto-graded online quiz'

export type FeeStatus = 'paid' | 'pending' | 'due'

export interface ReportCardData {
  studentId: string
  studentName: string
  studentEmail: string | null
  month: number
  year: number
  monthLabel: string
  batchNames: string[]
  /** lateMinutes: total minutes late across the month's late arrivals (0 when not recorded). */
  attendance: { present: number; late: number; absent: number; total: number; percent: number | null; lateMinutes: number }
  assessments: Array<{ name: string; date: string; score: number | null; total: number; percent: number | null; classAverage: number | null; grade: string }>
  averagePercent: number | null
  testPapers: { assigned: number; submitted: number; graded: number }
  homework: { assigned: number; submitted: number; onTime: number }
  quizzes: { attempted: number; averagePercent: number | null }
  fee: { status: FeeStatus; label: string; amountPaise: number | null; method: string | null; paidAt: string | null }
  remarks: string[]
  overallPercent: number | null
  grade: string
  summary: string
}

export interface RawReportInput {
  student: { id: string; full_name: string | null; email: string | null }
  month: number
  year: number
  batchNames: string[]
  attendance: Array<{ status: string | null; late_minutes?: number | null }>
  exams: Array<{ id: string; name: string; exam_date: string; total_marks: number | null }>
  /** Marks of every student for [exams] (class averages). */
  marks: Array<{ exam_id: string; student_id: string; score: number | null; remarks: string | null }>
  /** Exams that back an online quiz: reported under quizzes, not tests. */
  quizExamIds: string[]
  quizSubmissions: Array<{ score: number | null; max_score: number | null }>
  testPapers: Array<{ id: string }>
  testSubmissions: Array<{ test_paper_id: string; grade: string | null; graded_at: string | null }>
  /** Write-type homework due in the month. */
  homework: Array<{ id: string; due_date: string | null }>
  homeworkSubmissions: Array<{ homework_id: string; submitted_at: string | null }>
  payments: Array<{ status: string | null; amount: number | null; payment_method: string | null; paid_at: string | null }>
  /** Approved month remarks (report_card_remarks, 20261006_ai.sql); listed before the per-test remarks. */
  approvedRemarks?: string[]
}

export function monthLabel(month: number, year: number): string {
  return `${MONTHS[month - 1] ?? ''} ${year}`.trim()
}

export function isValidMonth(month: unknown, year: unknown): boolean {
  return Number.isInteger(month) && Number.isInteger(year) && (month as number) >= 1 && (month as number) <= 12 && (year as number) >= 2020 && (year as number) <= 2100
}

/** IST calendar parts of [now]. */
function istParts(now: Date): { year: number; month: number } {
  const ist = new Date(now.getTime() + 330 * 60 * 1000)
  return { year: ist.getUTCFullYear(), month: ist.getUTCMonth() + 1 }
}

/** The month before [now] in IST — what a report card on the 1st covers. */
export function previousMonthIST(now = new Date()): { month: number; year: number } {
  const { year, month } = istParts(now)
  return month === 1 ? { month: 12, year: year - 1 } : { month: month - 1, year }
}

/** True up to and including the current IST month (a month-to-date card is allowed, a future one is not). */
export function isNotFutureMonth(month: number, year: number, now = new Date()): boolean {
  const cur = istParts(now)
  return year * 12 + month <= cur.year * 12 + cur.month
}

const pad = (n: number) => String(n).padStart(2, '0')

/** Date bounds (inclusive DATE strings) and timestamp bounds (IST, end exclusive) of a month. */
export function monthRange(month: number, year: number) {
  const last = new Date(Date.UTC(year, month, 0)).getUTCDate()
  const next = month === 12 ? { y: year + 1, m: 1 } : { y: year, m: month + 1 }
  return {
    startDate: `${year}-${pad(month)}-01`,
    endDate: `${year}-${pad(month)}-${pad(last)}`,
    startTs: `${year}-${pad(month)}-01T00:00:00+05:30`,
    endTs: `${next.y}-${pad(next.m)}-01T00:00:00+05:30`,
  }
}

/** 100 -> "1 h 40 min", 45 -> "45 min", 120 -> "2 h". */
export function formatMinutes(total: number): string {
  const h = Math.floor(total / 60)
  const m = total % 60
  if (!h) return `${m} min`
  return m ? `${h} h ${m} min` : `${h} h`
}

/** "3 (1 h 40 min)", or just "3" when no minutes were recorded. */
export function lateArrivalsLabel(attendance: Pick<ReportCardData['attendance'], 'late' | 'lateMinutes'>): string {
  return attendance.lateMinutes > 0 ? `${attendance.late} (${formatMinutes(attendance.lateMinutes)})` : String(attendance.late)
}

export function gradeFor(percent: number | null): string {
  if (percent == null) return '-'
  return percent >= 90 ? 'A+' : percent >= 75 ? 'A' : percent >= 60 ? 'B' : percent >= 40 ? 'C' : 'D'
}

const pct = (score: number | null | undefined, total: number | null | undefined): number | null =>
  score == null || !total ? null : Math.round((Number(score) / Number(total)) * 100)

const mean = (xs: number[]): number | null => (xs.length ? Math.round(xs.reduce((a, b) => a + b, 0) / xs.length) : null)

export function paymentMethodLabel(method: string | null | undefined): string | null {
  const m = (method ?? '').trim().toLowerCase()
  if (!m) return null
  if (m === 'gpay') return 'GPay'
  if (m === 'upi') return 'UPI'
  return m.charAt(0).toUpperCase() + m.slice(1).replace(/_/g, ' ')
}

/** paid beats pending (awaiting approval) beats due (no entry, or only rejected / refunded ones). */
export function summarizeFee(payments: RawReportInput['payments']): ReportCardData['fee'] {
  const status = (s: string | null) => (s ?? '').trim().toLowerCase()
  const paid = payments.find((p) => ['paid', 'confirmed'].includes(status(p.status)))
  if (paid) {
    return { status: 'paid', label: 'Paid', amountPaise: paid.amount ?? null, method: paymentMethodLabel(paid.payment_method), paidAt: paid.paid_at }
  }
  const pending = payments.find((p) => status(p.status) === 'pending')
  if (pending) {
    return { status: 'pending', label: 'Pending approval', amountPaise: pending.amount ?? null, method: paymentMethodLabel(pending.payment_method), paidAt: null }
  }
  return { status: 'due', label: 'Due', amountPaise: null, method: null, paidAt: null }
}

export function buildReportCard(input: RawReportInput): ReportCardData {
  const sid = input.student.id

  // Attendance: late still came to class (single pass).
  let present = 0
  let late = 0
  let absent = 0
  let lateMinutes = 0
  for (const a of input.attendance) {
    if (a.status === 'present') present++
    else if (a.status === 'late') {
      late++
      if (a.late_minutes) lateMinutes += Number(a.late_minutes)
    } else if (a.status === 'absent') absent++
  }
  const total = present + late + absent
  const attendance = { present, late, absent, total, percent: total ? Math.round(((present + late) / total) * 100) : null, lateMinutes }

  // Index scored marks by exam and collect student remarks in one pass (avoids O(exams × marks)).
  const quizExams = new Set(input.quizExamIds)
  const marksByExam = new Map<string, RawReportInput['marks']>()
  const ownRemarks: string[] = []
  for (const m of input.marks) {
    if (m.student_id === sid && !quizExams.has(m.exam_id)) {
      const r = (m.remarks ?? '').trim()
      if (r && r !== QUIZ_REMARK) ownRemarks.push(r)
    }
    if (m.score == null) continue
    const list = marksByExam.get(m.exam_id)
    if (list) list.push(m)
    else marksByExam.set(m.exam_id, [m])
  }

  // Tests & exams (quiz-backed exams excluded), with the class average of everyone marked.
  const assessments = input.exams
    .filter((e) => !quizExams.has(e.id))
    .sort((a, b) => a.exam_date.localeCompare(b.exam_date))
    .map((e) => {
      const totalMarks = Number(e.total_marks) || 0
      const rows = marksByExam.get(e.id) ?? []
      let ownScore: number | null = null
      let classSum = 0
      let classCount = 0
      for (const m of rows) {
        if (m.student_id === sid) ownScore = m.score
        const p = pct(m.score, totalMarks)
        if (p != null) {
          classSum += p
          classCount++
        }
      }
      const percent = pct(ownScore, totalMarks)
      const classAverage = classCount ? Math.round(classSum / classCount) : null
      return { name: e.name, date: e.exam_date, score: ownScore, total: totalMarks, percent, classAverage, grade: gradeFor(percent) }
    })
  const averagePercent = mean(assessments.map((a) => a.percent).filter((p): p is number => p != null))

  const paperIds = new Set(input.testPapers.map((p) => p.id))
  const papersSubmitted = new Set<string>()
  const papersGraded = new Set<string>()
  for (const s of input.testSubmissions) {
    if (!paperIds.has(s.test_paper_id)) continue
    papersSubmitted.add(s.test_paper_id)
    if (s.graded_at || s.grade) papersGraded.add(s.test_paper_id)
  }
  const testPapers = { assigned: paperIds.size, submitted: papersSubmitted.size, graded: papersGraded.size }

  const dueById = new Map(input.homework.map((h) => [h.id, h.due_date ? new Date(h.due_date).getTime() : null]))
  const submittedHw = new Map<string, boolean>()
  for (const s of input.homeworkSubmissions) {
    if (!dueById.has(s.homework_id)) continue
    const dueMs = dueById.get(s.homework_id)
    const onTime = dueMs == null || !s.submitted_at || new Date(s.submitted_at).getTime() <= dueMs
    submittedHw.set(s.homework_id, (submittedHw.get(s.homework_id) ?? false) || onTime)
  }
  let hwOnTime = 0
  for (const ok of submittedHw.values()) if (ok) hwOnTime++
  const homework = { assigned: dueById.size, submitted: submittedHw.size, onTime: hwOnTime }

  const quizPercents: number[] = []
  for (const q of input.quizSubmissions) {
    const p = pct(q.score, q.max_score)
    if (p != null) quizPercents.push(p)
  }
  const quizzes = { attempted: input.quizSubmissions.length, averagePercent: mean(quizPercents) }

  const fee = summarizeFee(input.payments)

  const remarks = [
    ...new Set([
      ...(input.approvedRemarks ?? []).map((r) => r.trim()).filter(Boolean),
      ...ownRemarks,
    ]),
  ]

  const overallPercent = averagePercent ?? quizzes.averagePercent
  const grade = gradeFor(overallPercent)
  const summary = [
    attendance.percent != null ? `Attendance ${attendance.percent}%` : null,
    attendance.late ? `Late arrivals: ${lateArrivalsLabel(attendance)}` : null,
    overallPercent != null ? `Average ${overallPercent}% (Grade ${grade})` : null,
    homework.assigned ? `Homework on time ${homework.onTime}/${homework.assigned}` : null,
    `Fee: ${fee.label}`,
  ]
    .filter(Boolean)
    .join(' | ')

  return {
    studentId: sid,
    studentName: input.student.full_name?.trim() || input.student.email || 'Student',
    studentEmail: input.student.email,
    month: input.month,
    year: input.year,
    monthLabel: monthLabel(input.month, input.year),
    batchNames: input.batchNames,
    attendance,
    assessments,
    averagePercent,
    testPapers,
    homework,
    quizzes,
    fee,
    remarks,
    overallPercent,
    grade,
    summary,
  }
}

/** The month's attendance with late minutes; without them while 20260930_attendance_late.sql is not applied. */
async function monthAttendance(db: Db, studentId: string, r: ReturnType<typeof monthRange>): Promise<RawReportInput['attendance']> {
  const q = (columns: string) => db.from('attendance').select(columns).eq('student_id', studentId).gte('date', r.startDate).lte('date', r.endDate)
  const withMinutes = await q('status, late_minutes')
  if (!withMinutes.error) return withMinutes.data ?? []
  return rows<{ status: string }>(q('status'))
}

/** Rows, or [] when the query failed (e.g. an optional table that is not migrated yet). */
async function rows<T>(query: PromiseLike<{ data: T[] | null; error: unknown }>): Promise<T[]> {
  const { data, error } = await query
  if (error) console.warn('[report-card] query failed:', error)
  return data ?? []
}

export async function loadReportCardData(db: Db, studentId: string, month: number, year: number): Promise<ReportCardData | null> {
  const r = monthRange(month, year)
  const [{ data: student }, enrollments] = await Promise.all([
    db.from('profiles').select('id, full_name, email').eq('id', studentId).maybeSingle(),
    rows<{ batch_id: string }>(db.from('enrollments').select('batch_id').eq('student_id', studentId).eq('is_active', true)),
  ])
  if (!student) return null
  const batchIds = [...new Set(enrollments.map((e) => e.batch_id))]
  const inBatches = batchIds.length ? batchIds : ['00000000-0000-0000-0000-000000000000']
  const mine = (row: { student_id?: string | null }) => !row.student_id || row.student_id === studentId

  const [batches, attendance, exams, quizSubmissions, papers, homework, payments, approvedRemarks] = await Promise.all([
    rows<{ name: string }>(db.from('batches').select('name').in('id', inBatches)),
    monthAttendance(db, studentId, r),
    rows<RawReportInput['exams'][number]>(
      db.from('exams').select('id, name, exam_date, total_marks').in('batch_id', inBatches).gte('exam_date', r.startDate).lte('exam_date', r.endDate)
    ),
    rows<{ score: number | null; max_score: number | null }>(
      db.from('quiz_submissions').select('score, max_score').eq('student_id', studentId).gte('submitted_at', r.startTs).lt('submitted_at', r.endTs)
    ),
    rows<{ id: string; student_id: string | null }>(
      db.from('test_papers').select('id, student_id').in('batch_id', inBatches).gte('test_date', r.startDate).lte('test_date', r.endDate)
    ),
    rows<{ id: string; due_date: string | null; student_id: string | null; homework_type: string | null }>(
      db.from('homework').select('id, due_date, student_id, homework_type').in('batch_id', inBatches).gte('due_date', r.startTs).lt('due_date', r.endTs)
    ),
    rows<RawReportInput['payments'][number]>(
      db.from('payments').select('status, amount, payment_method, paid_at').eq('student_id', studentId).eq('month', month).eq('year', year)
    ),
    // [] until 20261006_ai.sql is applied.
    rows<{ remark: string }>(
      db.from('report_card_remarks').select('remark').eq('student_id', studentId).eq('month', month).eq('year', year).eq('approved', true)
    ),
  ])

  const examIds = exams.map((e) => e.id)
  const paperIds = papers.filter(mine).map((p) => p.id)
  // Study-type homework has nothing to hand in.
  const hw = homework.filter((h) => mine(h) && h.homework_type !== 'study')
  const none = Promise.resolve([] as never[])
  const [marks, quizExams, testSubmissions, homeworkSubmissions] = await Promise.all([
    examIds.length ? rows<RawReportInput['marks'][number]>(db.from('marks').select('exam_id, student_id, score, remarks').in('exam_id', examIds)) : none,
    examIds.length ? rows<{ exam_id: string }>(db.from('quizzes').select('exam_id').in('exam_id', examIds)) : none,
    paperIds.length
      ? rows<RawReportInput['testSubmissions'][number]>(
          db.from('test_submissions').select('test_paper_id, grade, graded_at').eq('student_id', studentId).in('test_paper_id', paperIds)
        )
      : none,
    hw.length
      ? rows<RawReportInput['homeworkSubmissions'][number]>(
          db.from('homework_submissions').select('homework_id, submitted_at').eq('student_id', studentId).in('homework_id', hw.map((h) => h.id))
        )
      : none,
  ])

  return buildReportCard({
    student,
    month,
    year,
    batchNames: batches.map((b) => b.name).filter(Boolean).sort(),
    attendance,
    exams,
    marks,
    quizExamIds: quizExams.map((q) => q.exam_id),
    quizSubmissions,
    testPapers: paperIds.map((id) => ({ id })),
    testSubmissions,
    homework: hw.map((h) => ({ id: h.id, due_date: h.due_date })),
    homeworkSubmissions,
    payments,
    approvedRemarks: approvedRemarks.map((r) => r.remark),
  })
}
