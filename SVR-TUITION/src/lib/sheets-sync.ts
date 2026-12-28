import { createAdminClient } from './supabase/admin'
import { isGoogleConfigured } from './google-auth'
import { ensureSheets, writeSheetWithFormat, SheetRow } from './google-sheets'
import { isPaidLikePaymentStatus } from './payment-status'
import { getDaysAgoIST } from './date-utils'

const ALL_SHEETS = ['Dashboard', 'Students', 'Tutors', 'Batches', 'Attendance', 'Payments', 'Marks', 'Homework']

export type SyncType = 'all' | 'students' | 'tutors' | 'batches' | 'attendance' | 'payments' | 'marks' | 'homework' | 'dashboard'

export interface SyncResult {
  sheet: string
  rowCount: number
  success: boolean
  error?: string
}

function fmt(val: unknown): string {
  if (val === null || val === undefined) return ''
  if (typeof val === 'boolean') return val ? 'Yes' : 'No'
  return String(val)
}

function fmtAmount(paise: number): string {
  return `₹${(paise / 100).toLocaleString('en-IN', { minimumFractionDigits: 2 })}`
}

function fmtDate(iso: string | null | undefined): string {
  if (!iso) return ''
  try {
    return new Date(iso).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' })
  } catch {
    return iso
  }
}

function fmtMonth(month: number | null, year: number | null): string {
  if (!month || !year) return ''
  return new Date(year, month - 1, 1).toLocaleString('en-IN', { month: 'long', year: 'numeric' })
}

function isPaidStatus(status: string): boolean {
  return isPaidLikePaymentStatus(status)
}

type Page<T> = { data: T[] | null; error: unknown }
type Rangeable<T> = { range: (from: number, to: number) => PromiseLike<Page<T>> }

/**
 * PostgREST returns at most 1000 rows per request, which silently truncated exports of a growing centre.
 * Re-issues [query] page by page with .range() until a short page (hard cap [max] rows).
 */
async function all<T>(query: Rangeable<T>, max = 50_000): Promise<{ data: T[]; error: unknown }> {
  const PAGE = 1000
  const data: T[] = []
  for (let from = 0; from < max; from += PAGE) {
    const { data: page, error } = await query.range(from, Math.min(from + PAGE, max) - 1)
    if (error) return { data, error }
    data.push(...(page ?? []))
    if (!page || page.length < PAGE) break
  }
  return { data, error: null }
}

// ─── Individual sync functions ────────────────────────────────────────────────

async function syncDashboard(): Promise<SyncResult> {
  const supabase = createAdminClient()
  if (!supabase) return { sheet: 'Dashboard', rowCount: 0, success: false, error: 'Supabase admin client not configured' }

  try {
    const [students, tutors, batches, payments, attendance] = await Promise.all([
      all(supabase.from('profiles').select('id, is_active').eq('role', 'student')),
      all(supabase.from('profiles').select('id, is_active').eq('role', 'tutor')),
      all(supabase.from('batches').select('id, is_active')),
      all(supabase.from('payments').select('amount, status')),
      all(supabase.from('attendance').select('status').gte('date', getDaysAgoIST(30))),
    ])

    const studentsData = students.data as Array<{ id: string; is_active: boolean }> | null
    const tutorsData = tutors.data as Array<{ id: string; is_active: boolean }> | null
    const batchesData = batches.data as Array<{ id: string; is_active: boolean }> | null
    const paymentsData = payments.data as Array<{ amount: number; status: string }> | null

    const totalStudents = studentsData?.length ?? 0
    const activeStudents = studentsData?.filter((s) => s.is_active).length ?? 0
    const totalTutors = tutorsData?.length ?? 0
    const activeTutors = tutorsData?.filter((t) => t.is_active).length ?? 0
    const totalBatches = batchesData?.length ?? 0
    const activeBatches = batchesData?.filter((b) => b.is_active).length ?? 0
    const totalRevenue = paymentsData?.filter((p) => isPaidStatus(p.status)).reduce((s, p) => s + p.amount, 0) ?? 0
    const pendingAmount = paymentsData?.filter((p) => p.status === 'pending').reduce((s, p) => s + p.amount, 0) ?? 0
    const attendanceRecords = attendance.data ?? []
    const presentCount = (attendanceRecords as Array<{ status: string }>).filter((a) => a.status === 'present').length
    const attendanceRate = attendanceRecords.length > 0 ? Math.round((presentCount / attendanceRecords.length) * 100) : 0
    const now = new Date().toLocaleString('en-IN', { timeZone: 'Asia/Kolkata' })

    const rows: SheetRow[] = [
      ['Metric', 'Value', 'Last Updated'],
      ['Total Students', totalStudents, now],
      ['Active Students', activeStudents, ''],
      ['Total Tutors', totalTutors, ''],
      ['Active Tutors', activeTutors, ''],
      ['Total Batches', totalBatches, ''],
      ['Active Batches', activeBatches, ''],
      ['Total Revenue', fmtAmount(totalRevenue), ''],
      ['Pending Payments', fmtAmount(pendingAmount), ''],
      ['Attendance Rate (30 days)', `${attendanceRate}%`, ''],
    ]

    await writeSheetWithFormat('Dashboard', rows)
    return { sheet: 'Dashboard', rowCount: rows.length - 1, success: true }
  } catch (error) {
    return { sheet: 'Dashboard', rowCount: 0, success: false, error: String(error) }
  }
}

async function syncStudents(): Promise<SyncResult> {
  const supabase = createAdminClient()
  if (!supabase) return { sheet: 'Students', rowCount: 0, success: false, error: 'Supabase admin client not configured' }

  try {
    const { data, error } = await all(supabase
      .from('profiles')
      .select('id, full_name, email, phone, is_active, is_suspended, suspension_reason, created_at')
      .eq('role', 'student')
      .order('full_name'))

    if (error) throw error

    type StudentRow = {
      id: string
      full_name: string | null
      email: string
      phone: string | null
      is_active: boolean
      is_suspended: boolean
      suspension_reason: string | null
      created_at: string
    }
    const typedData = (data ?? []) as StudentRow[]

    const header: SheetRow = ['ID', 'Full Name', 'Email', 'Phone', 'Active', 'Suspended', 'Suspension Reason', 'Joined']
    const rows: SheetRow[] = typedData.map((s) => [
      s.id,
      fmt(s.full_name),
      s.email,
      fmt(s.phone),
      s.is_active ? 'Active' : 'Inactive',
      s.is_suspended ? 'Yes' : 'No',
      fmt(s.suspension_reason),
      fmtDate(s.created_at),
    ])

    await writeSheetWithFormat('Students', [header, ...rows])
    return { sheet: 'Students', rowCount: rows.length, success: true }
  } catch (error) {
    return { sheet: 'Students', rowCount: 0, success: false, error: String(error) }
  }
}

async function syncTutors(): Promise<SyncResult> {
  const supabase = createAdminClient()
  if (!supabase) return { sheet: 'Tutors', rowCount: 0, success: false, error: 'Supabase admin client not configured' }

  try {
    const { data, error } = await all(supabase
      .from('profiles')
      .select('id, full_name, email, phone, is_active, created_at')
      .eq('role', 'tutor')
      .order('full_name'))

    if (error) throw error

    type TutorRow = {
      id: string
      full_name: string | null
      email: string
      phone: string | null
      is_active: boolean
      created_at: string
    }
    const typedData = (data ?? []) as TutorRow[]

    const header: SheetRow = ['ID', 'Full Name', 'Email', 'Phone', 'Active', 'Joined']
    const rows: SheetRow[] = typedData.map((t) => [
      t.id,
      fmt(t.full_name),
      t.email,
      fmt(t.phone),
      t.is_active ? 'Active' : 'Inactive',
      fmtDate(t.created_at),
    ])

    await writeSheetWithFormat('Tutors', [header, ...rows])
    return { sheet: 'Tutors', rowCount: rows.length, success: true }
  } catch (error) {
    return { sheet: 'Tutors', rowCount: 0, success: false, error: String(error) }
  }
}

type SharedRef = {
  profiles?: Array<{ id: string; full_name: string | null; email: string; role: string }>
  batches?: Array<{ id: string; name: string }>
}

async function loadProfiles(supabase: NonNullable<ReturnType<typeof createAdminClient>>, shared?: SharedRef) {
  if (shared?.profiles) return shared.profiles
  const { data, error } = await all(supabase.from('profiles').select('id, full_name, email, role'))
  if (error) throw error
  return (data ?? []) as Array<{ id: string; full_name: string | null; email: string; role: string }>
}

async function loadBatchesRef(supabase: NonNullable<ReturnType<typeof createAdminClient>>, shared?: SharedRef) {
  if (shared?.batches) return shared.batches
  const { data, error } = await all(supabase.from('batches').select('id, name'))
  if (error) throw error
  return (data ?? []) as Array<{ id: string; name: string }>
}

async function syncBatches(shared?: SharedRef): Promise<SyncResult> {
  const supabase = createAdminClient()
  if (!supabase) return { sheet: 'Batches', rowCount: 0, success: false, error: 'Supabase admin client not configured' }

  try {
    const [batchesRes, enrollmentsRes, batchTutorsRes, allProfiles] = await Promise.all([
      all(supabase.from('batches').select('id, name, subject, capacity, is_active, created_at').order('name')),
      all(supabase.from('enrollments').select('batch_id, student_id').eq('is_active', true)),
      all(supabase.from('batch_tutors').select('batch_id, tutor_id, is_primary')),
      loadProfiles(supabase, shared),
    ])

    if (batchesRes.error) throw batchesRes.error

    type EnrollmentRow = { batch_id: string; student_id: string }
    type BatchTutorRow = { batch_id: string; tutor_id: string; is_primary: boolean }
    type BatchRow = { id: string; name: string; subject: string; capacity: number; is_active: boolean; created_at: string }

    const enrollments = (enrollmentsRes.data ?? []) as EnrollmentRow[]
    const batchTutors = (batchTutorsRes.data ?? []) as BatchTutorRow[]
    const profiles = allProfiles.filter((p) => p.role === 'tutor')
    const batches = (batchesRes.data ?? []) as BatchRow[]

    const enrollmentCounts = new Map<string, number>()
    for (const e of enrollments) {
      enrollmentCounts.set(e.batch_id, (enrollmentCounts.get(e.batch_id) ?? 0) + 1)
    }

    const tutorNameMap = new Map(profiles.map((p) => [p.id, p.full_name ?? 'Unknown']))
    const batchTutorMap = new Map<string, string[]>()
    for (const bt of batchTutors) {
      const list = batchTutorMap.get(bt.batch_id) ?? []
      list.push(tutorNameMap.get(bt.tutor_id) ?? 'Unknown')
      batchTutorMap.set(bt.batch_id, list)
    }

    const header: SheetRow = ['ID', 'Name', 'Subject', 'Capacity', 'Enrolled', 'Active', 'Tutors', 'Created']
    const rows: SheetRow[] = batches.map((b) => [
      b.id,
      b.name,
      b.subject,
      b.capacity,
      enrollmentCounts.get(b.id) ?? 0,
      b.is_active ? 'Active' : 'Inactive',
      (batchTutorMap.get(b.id) ?? []).join(', '),
      fmtDate(b.created_at),
    ])

    await writeSheetWithFormat('Batches', [header, ...rows])
    return { sheet: 'Batches', rowCount: rows.length, success: true }
  } catch (error) {
    return { sheet: 'Batches', rowCount: 0, success: false, error: String(error) }
  }
}

async function syncAttendance(shared?: SharedRef): Promise<SyncResult> {
  const supabase = createAdminClient()
  if (!supabase) return { sheet: 'Attendance', rowCount: 0, success: false, error: 'Supabase admin client not configured' }

  try {
    const [attendanceRes, profileRows, batchRows] = await Promise.all([
      all(supabase
        .from('attendance')
        .select('date, student_id, batch_id, status, notes, marked_by')
        .order('date', { ascending: false })
        .limit(5000), 5000),
      loadProfiles(supabase, shared),
      loadBatchesRef(supabase, shared),
    ])

    if (attendanceRes.error) throw attendanceRes.error

    const attendanceRows = (attendanceRes.data ?? []) as Array<{
      date: string
      student_id: string
      batch_id: string
      status: string
      notes: string | null
      marked_by: string | null
    }>

    const studentMap = new Map(profileRows.map((p) => [p.id, p.full_name ?? 'Unknown']))
    const batchMap = new Map(batchRows.map((b) => [b.id, b.name]))
    const markerMap = new Map(profileRows.map((p) => [p.id, p.full_name ?? 'Unknown']))

    const header: SheetRow = ['Date', 'Student', 'Batch', 'Status', 'Notes', 'Marked By']
    const rows: SheetRow[] = attendanceRows.map((a) => [
      fmtDate(a.date),
      studentMap.get(a.student_id) ?? a.student_id,
      batchMap.get(a.batch_id) ?? a.batch_id,
      a.status.charAt(0).toUpperCase() + a.status.slice(1),
      fmt(a.notes),
      a.marked_by ? (markerMap.get(a.marked_by) ?? a.marked_by) : '',
    ])

    await writeSheetWithFormat('Attendance', [header, ...rows])
    return { sheet: 'Attendance', rowCount: rows.length, success: true }
  } catch (error) {
    return { sheet: 'Attendance', rowCount: 0, success: false, error: String(error) }
  }
}

async function syncPayments(shared?: SharedRef): Promise<SyncResult> {
  const supabase = createAdminClient()
  if (!supabase) return { sheet: 'Payments', rowCount: 0, success: false, error: 'Supabase admin client not configured' }

  try {
    const [paymentsRes, allProfiles] = await Promise.all([
      all(supabase.from('payments').select('student_id, amount, status, month, year, due_date, paid_at, description, is_overdue, payment_method').order('created_at', { ascending: false })),
      loadProfiles(supabase, shared),
    ])

    if (paymentsRes.error) throw paymentsRes.error

    const paymentRows = (paymentsRes.data ?? []) as Array<{
      student_id: string
      amount: number
      status: string
      month: number | null
      year: number | null
      due_date: string | null
      paid_at: string | null
      description: string | null
      is_overdue: boolean
      payment_method: string | null
    }>
    const paymentStudentRows = allProfiles.filter((p) => p.role === 'student')

    const studentMap = new Map(paymentStudentRows.map((p) => [p.id, `${p.full_name ?? 'Unknown'} (${p.email})`]))

    const header: SheetRow = ['Student', 'Amount', 'Status', 'Period', 'Due Date', 'Paid At', 'Description', 'Overdue', 'Payment Method']
    const rows: SheetRow[] = paymentRows.map((p) => [
      studentMap.get(p.student_id) ?? p.student_id,
      fmtAmount(p.amount),
      p.status.charAt(0).toUpperCase() + p.status.slice(1),
      fmtMonth(p.month, p.year),
      fmtDate(p.due_date),
      fmtDate(p.paid_at),
      fmt(p.description),
      p.is_overdue ? 'Yes' : 'No',
      fmt(p.payment_method),
    ])

    await writeSheetWithFormat('Payments', [header, ...rows])
    return { sheet: 'Payments', rowCount: rows.length, success: true }
  } catch (error) {
    return { sheet: 'Payments', rowCount: 0, success: false, error: String(error) }
  }
}

async function syncMarks(shared?: SharedRef): Promise<SyncResult> {
  const supabase = createAdminClient()
  if (!supabase) return { sheet: 'Marks', rowCount: 0, success: false, error: 'Supabase admin client not configured' }

  try {
    const [marksRes, examsRes, markStudentRows, markBatchRows] = await Promise.all([
      all(supabase.from('marks').select('exam_id, student_id, score, remarks').order('created_at', { ascending: false })),
      all(supabase.from('exams').select('id, name, batch_id, total_marks, exam_date')),
      loadProfiles(supabase, shared),
      loadBatchesRef(supabase, shared),
    ])

    if (marksRes.error) throw marksRes.error

    const markRows = (marksRes.data ?? []) as Array<{
      exam_id: string
      student_id: string
      score: number
      remarks: string | null
    }>
    const examRows = (examsRes.data ?? []) as Array<{
      id: string
      name: string
      batch_id: string
      total_marks: number
      exam_date: string
    }>

    const examMap = new Map(examRows.map((e) => [e.id, e]))
    const studentMap = new Map(markStudentRows.map((p) => [p.id, p.full_name ?? 'Unknown']))
    const batchMap = new Map(markBatchRows.map((b) => [b.id, b.name]))

    const header: SheetRow = ['Student', 'Exam', 'Batch', 'Score', 'Total Marks', 'Percentage', 'Grade', 'Remarks', 'Exam Date']
    const rows: SheetRow[] = markRows.map((m) => {
      const exam = examMap.get(m.exam_id)
      const percentage = exam ? Math.round((m.score / exam.total_marks) * 100) : null
      const grade = percentage !== null
        ? percentage >= 90 ? 'A+' : percentage >= 80 ? 'A' : percentage >= 70 ? 'B' : percentage >= 60 ? 'C' : percentage >= 50 ? 'D' : 'F'
        : ''
      return [
        studentMap.get(m.student_id) ?? m.student_id,
        exam?.name ?? m.exam_id,
        exam ? (batchMap.get(exam.batch_id) ?? exam.batch_id) : '',
        m.score,
        exam?.total_marks ?? '',
        percentage !== null ? `${percentage}%` : '',
        grade,
        fmt(m.remarks),
        exam ? fmtDate(exam.exam_date) : '',
      ]
    })

    await writeSheetWithFormat('Marks', [header, ...rows])
    return { sheet: 'Marks', rowCount: rows.length, success: true }
  } catch (error) {
    return { sheet: 'Marks', rowCount: 0, success: false, error: String(error) }
  }
}

async function syncHomework(shared?: SharedRef): Promise<SyncResult> {
  const supabase = createAdminClient()
  if (!supabase) return { sheet: 'Homework', rowCount: 0, success: false, error: 'Supabase admin client not configured' }

  try {
    const [hwRes, submissionsRes, homeworkBatchRows] = await Promise.all([
      all(supabase.from('homework').select('id, title, batch_id, due_date, is_locked, created_at').order('created_at', { ascending: false })),
      all(supabase.from('homework_submissions').select('homework_id')),
      loadBatchesRef(supabase, shared),
    ])

    if (hwRes.error) throw hwRes.error

    const homeworkRows = (hwRes.data ?? []) as Array<{
      id: string
      title: string
      batch_id: string
      due_date: string | null
      is_locked: boolean
      created_at: string
    }>
    const homeworkSubmissionRows = (submissionsRes.data ?? []) as Array<{ homework_id: string }>

    const batchMap = new Map(homeworkBatchRows.map((b) => [b.id, b.name]))
    const submissionCounts = new Map<string, number>()
    for (const s of homeworkSubmissionRows) {
      submissionCounts.set(s.homework_id, (submissionCounts.get(s.homework_id) ?? 0) + 1)
    }

    const header: SheetRow = ['Title', 'Batch', 'Due Date', 'Submissions', 'Locked', 'Created']
    const rows: SheetRow[] = homeworkRows.map((h) => [
      h.title,
      batchMap.get(h.batch_id) ?? h.batch_id,
      fmtDate(h.due_date),
      submissionCounts.get(h.id) ?? 0,
      h.is_locked ? 'Locked' : 'Open',
      fmtDate(h.created_at),
    ])

    await writeSheetWithFormat('Homework', [header, ...rows])
    return { sheet: 'Homework', rowCount: rows.length, success: true }
  } catch (error) {
    return { sheet: 'Homework', rowCount: 0, success: false, error: String(error) }
  }
}

// ─── Main sync orchestrator ──────────────────────────────────────────────────

export async function runSync(type: SyncType): Promise<SyncResult[]> {
  if (!isGoogleConfigured()) {
    return [{ sheet: type, rowCount: 0, success: false, error: 'Google Sheets sync is disabled or not configured' }]
  }

  // Ensure all required sheets exist first
  await ensureSheets(ALL_SHEETS)

  const shared: SharedRef | undefined =
    type === 'all'
      ? await (async () => {
          const supabase = createAdminClient()
          if (!supabase) return undefined
          try {
            const [profiles, batches] = await Promise.all([
              loadProfiles(supabase),
              loadBatchesRef(supabase),
            ])
            return { profiles, batches }
          } catch {
            // Preserve per-sheet error reporting if preloading fails.
            return undefined
          }
        })()
      : undefined

  const syncMap: Record<Exclude<SyncType, 'all'>, () => Promise<SyncResult>> = {
    dashboard: syncDashboard,
    students: syncStudents,
    tutors: syncTutors,
    batches: () => syncBatches(shared),
    attendance: () => syncAttendance(shared),
    payments: () => syncPayments(shared),
    marks: () => syncMarks(shared),
    homework: () => syncHomework(shared),
  }

  if (type === 'all') {
    return Promise.all(Object.values(syncMap).map((fn) => fn()))
  }

  const result = await syncMap[type]()
  return [result]
}
