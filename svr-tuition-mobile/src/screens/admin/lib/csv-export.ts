/**
 * CSV export (port of web src/lib/csv-export.ts). Same queries, columns and
 * filenames; the Blob download is replaced by the native share sheet.
 */
import { supabase } from '../../../lib/supabase'
import { getTodayIST } from '../../../lib/date-utils'
import { shareTextFile, toCsv } from '../../../lib/share'
import type { AnalyticsDaily, Attendance, Marks, Payment, Profile } from '../../../types/database'

export type ExportType = 'students' | 'tutors' | 'attendance' | 'payments' | 'marks' | 'analytics'

export type ExportOptions = {
  dateFrom?: string
  dateTo?: string
  batchId?: string
  status?: string
  month?: number
  year?: number
}

const dateIN = (v: string | null | undefined) => (v ? new Date(v).toLocaleDateString('en-IN') : '')
const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1)
type NamedBatch = { batch: { name: string } | null }

export async function exportStudents(): Promise<string> {
  const { data, error } = await supabase.from('profiles').select('*, enrollments(batch:batches(name))').eq('role', 'student').order('full_name')
  if (error) throw error
  const rows = ((data || []) as unknown as (Profile & { enrollments: NamedBatch[] | null })[]).map((s) => [
    s.full_name, s.email, s.phone, s.is_active ? 'Yes' : 'No', dateIN(s.created_at),
    (s.enrollments || []).map((e) => e.batch?.name).filter(Boolean).join('; ') || 'None',
  ])
  return toCsv(['Name', 'Email', 'Phone', 'Active', 'Joined Date', 'Batches'], rows)
}

export async function exportTutors(): Promise<string> {
  const { data, error } = await supabase.from('profiles').select('*, batch_tutors(batch:batches(name))').eq('role', 'tutor').order('full_name')
  if (error) throw error
  const rows = ((data || []) as unknown as (Profile & { batch_tutors: NamedBatch[] | null })[]).map((t) => [
    t.full_name, t.email, t.phone, t.is_active ? 'Yes' : 'No', dateIN(t.created_at),
    (t.batch_tutors || []).map((bt) => bt.batch?.name).filter(Boolean).join('; ') || 'None',
  ])
  return toCsv(['Name', 'Email', 'Phone', 'Active', 'Joined Date', 'Batches'], rows)
}

export async function exportAttendance(options?: ExportOptions): Promise<string> {
  let query = supabase.from('attendance').select('*, student:profiles!attendance_student_id_fkey(full_name), batch:batches(name)').order('date', { ascending: false })
  if (options?.dateFrom) query = query.gte('date', options.dateFrom)
  if (options?.dateTo) query = query.lte('date', options.dateTo)
  if (options?.batchId) query = query.eq('batch_id', options.batchId)
  const { data, error } = await query.limit(5000)
  if (error) throw error
  const rows = ((data || []) as unknown as (Attendance & { student: { full_name: string } | null; batch: { name: string } | null })[]).map((r) => [
    r.student?.full_name || 'Unknown', r.batch?.name || 'Unknown', r.date, cap(r.status), r.notes || '',
  ])
  return toCsv(['Student', 'Batch', 'Date', 'Status', 'Notes'], rows)
}

export async function exportPayments(options?: ExportOptions): Promise<string> {
  let query = supabase.from('payments').select('*, student:profiles!payments_student_id_fkey(full_name, email)').order('created_at', { ascending: false })
  if (options?.status && options.status !== 'all') query = query.eq('status', options.status as Payment['status'])
  if (options?.dateFrom) query = query.gte('created_at', options.dateFrom)
  if (options?.dateTo) query = query.lte('created_at', options.dateTo)
  if (options?.month) query = query.eq('month', options.month)
  if (options?.year) query = query.eq('year', options.year)
  const { data, error } = await query.limit(5000)
  if (error) throw error
  const rows = ((data || []) as unknown as (Payment & { student: { full_name: string; email: string } | null })[]).map((p) => [
    p.student?.full_name || 'Unknown',
    p.student?.email || '',
    `₹${(p.amount / 100).toFixed(2)}`,
    cap(p.status),
    p.payment_method ? cap(p.payment_method) : 'Cash',
    p.transaction_id || 'N/A',
    p.month && p.year ? `${p.month}/${p.year}` : String(p.year || 'N/A'),
    p.description || (p.month && p.year ? `Fee for ${p.month}/${p.year}` : 'Tuition Fee'),
    dateIN(p.due_date),
    dateIN(p.paid_at),
    p.proof_url ? 'Yes' : 'No',
    dateIN(p.created_at),
  ])
  return toCsv(
    ['Student', 'Email', 'Amount', 'Status', 'Payment Method', 'Transaction ID / UTR', 'Period', 'Description', 'Due Date', 'Paid Date', 'Proof Attached', 'Created'],
    rows
  )
}

export async function exportMarks(options?: ExportOptions): Promise<string> {
  let query = supabase.from('marks').select('*, student:profiles!marks_student_id_fkey(full_name), exam:exams(name, total_marks, exam_date, batch:batches(name))').order('created_at', { ascending: false })
  if (options?.batchId) query = query.eq('exam.batch_id', options.batchId)
  const { data, error } = await query.limit(5000)
  if (error) throw error
  type ExamJoin = { name: string; total_marks: number; exam_date: string; batch: { name: string } | null } | null
  const rows = ((data || []) as unknown as (Marks & { student: { full_name: string } | null; exam: ExamJoin })[]).map((m) => {
    const total = m.exam?.total_marks || 100
    return [
      m.student?.full_name || 'Unknown', m.exam?.batch?.name || 'Unknown', m.exam?.name || 'Unknown', dateIN(m.exam?.exam_date),
      m.score, total, `${((m.score / total) * 100).toFixed(1)}%`, m.remarks || '',
    ]
  })
  return toCsv(['Student', 'Batch', 'Exam', 'Date', 'Score', 'Total', 'Percentage', 'Remarks'], rows)
}

export async function exportAnalytics(options?: ExportOptions): Promise<string> {
  let query = supabase.from('analytics_daily').select('*').order('date', { ascending: false })
  if (options?.dateFrom) query = query.gte('date', options.dateFrom)
  if (options?.dateTo) query = query.lte('date', options.dateTo)
  const { data, error } = await query.limit(365)
  if (error) throw error
  const rows = ((data || []) as AnalyticsDaily[]).map((r) => [
    r.date, r.active_students, r.active_tutors, r.active_batches, `${r.attendance_rate?.toFixed(1) || 0}%`,
    `₹${(r.payments_collected / 100).toFixed(2)}`, `₹${(r.payments_pending / 100).toFixed(2)}`,
    r.new_enrollments, r.homework_submitted, r.tests_taken, r.messages_sent,
  ])
  return toCsv(['Date', 'Active Students', 'Active Tutors', 'Active Batches', 'Attendance Rate', 'Collected', 'Pending', 'New Enrollments', 'Homework', 'Tests', 'Messages'], rows)
}

const EXPORTERS: Record<ExportType, { run: (o?: ExportOptions) => Promise<string>; filename: string }> = {
  students: { run: exportStudents, filename: 'students_export' },
  tutors: { run: exportTutors, filename: 'tutors_export' },
  attendance: { run: exportAttendance, filename: 'attendance_export' },
  payments: { run: exportPayments, filename: 'payments_export' },
  marks: { run: exportMarks, filename: 'marks_export' },
  analytics: { run: exportAnalytics, filename: 'analytics_export' },
}

/** Build the CSV and open the native share sheet (replaces downloadCSV). */
export async function exportData(type: ExportType, options?: ExportOptions): Promise<void> {
  const exporter = EXPORTERS[type]
  if (!exporter) throw new Error(`Unknown export type: ${type}`)
  const csv = await exporter.run(options)
  await shareTextFile(csv, `${exporter.filename}_${getTodayIST()}.csv`, 'text/csv')
}
