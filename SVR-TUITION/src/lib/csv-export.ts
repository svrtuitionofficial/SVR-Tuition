/**
 * CSV Export utilities for admin panel
 */

import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'
import type { Profile, Attendance, Payment, Marks } from '@/types/database'

export type ExportType = 'students' | 'tutors' | 'attendance' | 'payments' | 'marks' | 'analytics'

interface ExportOptions {
  dateFrom?: string
  dateTo?: string
  batchId?: string
  status?: string
}

/**
 * Generate CSV content from data
 */
function generateCSV<T extends Record<string, unknown>>(
  data: T[],
  columns: { key: keyof T; header: string }[]
): string {
  const headers = columns.map(col => col.header).join(',')
  const rows = data.map(item => 
    columns.map(col => {
      const value = item[col.key]
      if (value === null || value === undefined) return ''
      if (typeof value === 'string' && (value.includes(',') || value.includes('"') || value.includes('\n'))) {
        return `"${value.replace(/"/g, '""')}"`
      }
      return String(value)
    }).join(',')
  )
  return [headers, ...rows].join('\n')
}

/**
 * Download CSV file
 */
export function downloadCSV(content: string, filename: string) {
  const blob = new Blob([content], { type: 'text/csv;charset=utf-8;' })
  const link = document.createElement('a')
  const url = URL.createObjectURL(blob)
  link.setAttribute('href', url)
  link.setAttribute('download', `${filename}_${getTodayIST()}.csv`)
  link.style.visibility = 'hidden'
  document.body.appendChild(link)
  link.click()
  document.body.removeChild(link)
}

/**
 * Export students list
 */
export async function exportStudents(): Promise<string> {
  const supabase = createClient()
  
  const query = supabase
    .from('profiles')
    .select('*, enrollments(batch:batches(name))')
    .eq('role', 'student')
    .order('full_name')
  
  const { data, error } = await query
  
  if (error) throw error
  
  const columns: { key: string; header: string }[] = [
    { key: 'full_name', header: 'Name' },
    { key: 'email', header: 'Email' },
    { key: 'phone', header: 'Phone' },
    { key: 'is_active', header: 'Active' },
    { key: 'created_at', header: 'Joined Date' },
  ]
  
  const formattedData = data?.map((student: Profile & { enrollments: unknown }) => ({
    ...student,
    is_active: student.is_active ? 'Yes' : 'No',
    created_at: new Date(student.created_at).toLocaleDateString('en-IN'),
    batches: (student.enrollments as unknown as { batch: { name: string } }[])
      ?.map(e => e.batch?.name)
      .filter(Boolean)
      .join('; ') || 'None'
  })) || []
  
  return generateCSV(formattedData, [...columns, { key: 'batches', header: 'Batches' }])
}

/**
 * Export tutors list
 */
export async function exportTutors(): Promise<string> {
  const supabase = createClient()
  
  const { data, error } = await supabase
    .from('profiles')
    .select('*, batch_tutors(batch:batches(name))')
    .eq('role', 'tutor')
    .order('full_name')
  
  if (error) throw error
  
  const columns: { key: string; header: string }[] = [
    { key: 'full_name', header: 'Name' },
    { key: 'email', header: 'Email' },
    { key: 'phone', header: 'Phone' },
    { key: 'is_active', header: 'Active' },
    { key: 'created_at', header: 'Joined Date' },
  ]
  
  const formattedData = data?.map((tutor: Profile & { batch_tutors: unknown }) => ({
    ...tutor,
    is_active: tutor.is_active ? 'Yes' : 'No',
    created_at: new Date(tutor.created_at).toLocaleDateString('en-IN'),
    batches: (tutor.batch_tutors as unknown as { batch: { name: string } }[])
      ?.map(bt => bt.batch?.name)
      .filter(Boolean)
      .join('; ') || 'None'
  })) || []
  
  return generateCSV(formattedData, [...columns, { key: 'batches', header: 'Batches' }])
}

/**
 * Export attendance records
 */
export async function exportAttendance(options?: ExportOptions): Promise<string> {
  const supabase = createClient()
  
  let query = supabase
    .from('attendance')
    .select('*, student:profiles!attendance_student_id_fkey(full_name), batch:batches(name)')
    .order('date', { ascending: false })
  
  if (options?.dateFrom) {
    query = query.gte('date', options.dateFrom)
  }
  if (options?.dateTo) {
    query = query.lte('date', options.dateTo)
  }
  if (options?.batchId) {
    query = query.eq('batch_id', options.batchId)
  }
  
  const { data, error } = await query.limit(5000)
  
  if (error) throw error
  
  const formattedData = data?.map((record: Attendance & { student: unknown; batch: unknown }) => ({
    student_name: (record.student as unknown as { full_name: string })?.full_name || 'Unknown',
    batch_name: (record.batch as unknown as { name: string })?.name || 'Unknown',
    date: record.date,
    status: record.status.charAt(0).toUpperCase() + record.status.slice(1),
    notes: record.notes || '',
  })) || []
  
  return generateCSV(formattedData, [
    { key: 'student_name', header: 'Student' },
    { key: 'batch_name', header: 'Batch' },
    { key: 'date', header: 'Date' },
    { key: 'status', header: 'Status' },
    { key: 'notes', header: 'Notes' },
  ])
}

/**
 * Export payment records
 */
export async function exportPayments(options?: ExportOptions): Promise<string> {
  const supabase = createClient()
  
  let query = supabase
    .from('payments')
    .select('*, student:profiles!payments_student_id_fkey(full_name, email)')
    .order('created_at', { ascending: false })
  
  if (options?.status) {
    query = query.eq('status', options.status)
  }
  if (options?.dateFrom) {
    query = query.gte('created_at', options.dateFrom)
  }
  if (options?.dateTo) {
    query = query.lte('created_at', options.dateTo)
  }
  
  const { data, error } = await query.limit(5000)
  
  if (error) throw error
  
  const formattedData = data?.map((payment: Payment & { student: unknown }) => ({
    student_name: (payment.student as unknown as { full_name: string })?.full_name || 'Unknown',
    student_email: (payment.student as unknown as { email: string })?.email || '',
    amount: `₹${(payment.amount / 100).toFixed(2)}`,
    status: payment.status.charAt(0).toUpperCase() + payment.status.slice(1),
    description: payment.description || (payment.month && payment.year ? `Fee for ${payment.month}/${payment.year}` : 'Tuition Fee'),
    due_date: payment.due_date ? new Date(payment.due_date).toLocaleDateString('en-IN') : '',
    paid_at: payment.paid_at ? new Date(payment.paid_at).toLocaleDateString('en-IN') : '',
    created_at: new Date(payment.created_at).toLocaleDateString('en-IN'),
  })) || []
  
  return generateCSV(formattedData, [
    { key: 'student_name', header: 'Student' },
    { key: 'student_email', header: 'Email' },
    { key: 'amount', header: 'Amount' },
    { key: 'status', header: 'Status' },
    { key: 'description', header: 'Description' },
    { key: 'due_date', header: 'Due Date' },
    { key: 'paid_at', header: 'Paid Date' },
    { key: 'created_at', header: 'Created' },
  ])
}

/**
 * Export marks/results
 */
export async function exportMarks(options?: ExportOptions): Promise<string> {
  const supabase = createClient()
  
  let query = supabase
    .from('marks')
    .select('*, student:profiles!marks_student_id_fkey(full_name), exam:exams(name, total_marks, exam_date, batch:batches(name))')
    .order('created_at', { ascending: false })
  
  if (options?.batchId) {
    query = query.eq('exam.batch_id', options.batchId)
  }
  
  const { data, error } = await query.limit(5000)
  
  if (error) throw error
  
  const formattedData = data?.map((mark: Marks & { student: unknown; exam: unknown }) => {
    const exam = mark.exam as unknown as { name: string; total_marks: number; exam_date: string; batch: { name: string } }
    return {
      student_name: (mark.student as unknown as { full_name: string })?.full_name || 'Unknown',
      exam_name: exam?.name || 'Unknown',
      batch_name: exam?.batch?.name || 'Unknown',
      exam_date: exam?.exam_date ? new Date(exam.exam_date).toLocaleDateString('en-IN') : '',
      score: mark.score,
      total_marks: exam?.total_marks || 100,
      percentage: `${((mark.score / (exam?.total_marks || 100)) * 100).toFixed(1)}%`,
      remarks: mark.remarks || '',
    }
  }) || []
  
  return generateCSV(formattedData, [
    { key: 'student_name', header: 'Student' },
    { key: 'batch_name', header: 'Batch' },
    { key: 'exam_name', header: 'Exam' },
    { key: 'exam_date', header: 'Date' },
    { key: 'score', header: 'Score' },
    { key: 'total_marks', header: 'Total' },
    { key: 'percentage', header: 'Percentage' },
    { key: 'remarks', header: 'Remarks' },
  ])
}

/**
 * Export analytics data
 */
export async function exportAnalytics(options?: ExportOptions): Promise<string> {
  const supabase = createClient()
  
  let query = supabase
    .from('analytics_daily')
    .select('*')
    .order('date', { ascending: false })
  
  if (options?.dateFrom) {
    query = query.gte('date', options.dateFrom)
  }
  if (options?.dateTo) {
    query = query.lte('date', options.dateTo)
  }
  
  const { data, error } = await query.limit(365)
  
  if (error) throw error
  
  const formattedData = data?.map((record: {
    date: string
    total_students: number
    active_students: number
    total_tutors: number
    active_tutors: number
    total_batches: number
    active_batches: number
    attendance_rate: number | null
    payments_collected: number
    payments_pending: number
    new_enrollments: number
    homework_submitted: number
    tests_taken: number
    messages_sent: number
  }) => ({
    date: record.date,
    total_students: record.total_students,
    active_students: record.active_students,
    total_tutors: record.total_tutors,
    active_tutors: record.active_tutors,
    total_batches: record.total_batches,
    active_batches: record.active_batches,
    attendance_rate: `${record.attendance_rate?.toFixed(1) || 0}%`,
    payments_collected: `₹${(record.payments_collected / 100).toFixed(2)}`,
    payments_pending: `₹${(record.payments_pending / 100).toFixed(2)}`,
    new_enrollments: record.new_enrollments,
    homework_submitted: record.homework_submitted,
    tests_taken: record.tests_taken,
    messages_sent: record.messages_sent,
  })) || []
  
  return generateCSV(formattedData, [
    { key: 'date', header: 'Date' },
    { key: 'active_students', header: 'Active Students' },
    { key: 'active_tutors', header: 'Active Tutors' },
    { key: 'active_batches', header: 'Active Batches' },
    { key: 'attendance_rate', header: 'Attendance Rate' },
    { key: 'payments_collected', header: 'Collected' },
    { key: 'payments_pending', header: 'Pending' },
    { key: 'new_enrollments', header: 'New Enrollments' },
    { key: 'homework_submitted', header: 'Homework' },
    { key: 'tests_taken', header: 'Tests' },
    { key: 'messages_sent', header: 'Messages' },
  ])
}

/**
 * Export data by type
 */
export async function exportData(type: ExportType, options?: ExportOptions): Promise<void> {
  let csv: string
  let filename: string
  
  switch (type) {
    case 'students':
      csv = await exportStudents()
      filename = 'students_export'
      break
    case 'tutors':
      csv = await exportTutors()
      filename = 'tutors_export'
      break
    case 'attendance':
      csv = await exportAttendance(options)
      filename = 'attendance_export'
      break
    case 'payments':
      csv = await exportPayments(options)
      filename = 'payments_export'
      break
    case 'marks':
      csv = await exportMarks(options)
      filename = 'marks_export'
      break
    case 'analytics':
      csv = await exportAnalytics(options)
      filename = 'analytics_export'
      break
    default:
      throw new Error(`Unknown export type: ${type}`)
  }
  
  downloadCSV(csv, filename)
}
