'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import dynamic from 'next/dynamic'
import Link from 'next/link'
import { createClient } from '@/lib/supabase/client'
import { Profile, Attendance, Marks, Payment, TuitionTiming } from '@/types/database'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { buildGPayDeepLink, getMobilePlatform, toLocalDateTimeInputValue } from '@/lib/upi-payment'
import { getTodayIST, getDaysAgoIST } from '@/lib/date-utils'
import { computeStudentDues } from '@/lib/tuition-dues'
import { formatRupees } from '@/lib/fee-format'
import { cn } from '@/lib/utils'
import { toast } from 'sonner'
import { TodayTuitionScheduleWidget } from '@/components/timings/TodayTuitionScheduleWidget'
import { useLinkedStudents } from '@/components/parent/useLinkedStudents'
import { NoStudentsLinked, ParentErrorState, StudentSelector, accountIssueOf } from '@/components/parent/ParentShared'
import {
  Calendar,
  BookOpen,
  CreditCard,
  CheckCircle,
  XCircle,
  Clock,
  AlertTriangle,
  Sparkles,
  Wallet,
  IndianRupee,
  CalendarDays,
  Award,
  Phone,
  ArrowRight,
  Trophy,
  ClipboardCheck,
  CheckCircle2,
  RefreshCw,
} from 'lucide-react'

type MarkWithExam = Marks & { exam?: { name: string; total_marks: number } | null }

interface StudentData {
  studentId: string
  recentAttendance: Attendance[]
  recentMarks: MarkWithExam[]
  payments: Payment[]
  attendanceRate: number
}

interface DashboardData {
  students: StudentData[]
  timing: TuitionTiming | null
}

const PaymentConfirmationModal = dynamic(
  () => import('@/components/ui/PaymentConfirmationModal').then((mod) => mod.PaymentConfirmationModal),
  { ssr: false }
)

function totalMarksOf(m: MarkWithExam): number {
  const t = m.exam?.total_marks
  return typeof t === 'number' && t !== 0 ? t : 100
}

function scoreColor(pct: number): string {
  return pct >= 80 ? 'text-green-600 dark:text-green-400' : pct >= 60 ? 'text-blue-600 dark:text-blue-400' : pct >= 40 ? 'text-amber-600 dark:text-amber-400' : 'text-red-600 dark:text-red-400'
}

function scoreBar(pct: number): string {
  return pct >= 80 ? 'bg-green-500' : pct >= 60 ? 'bg-blue-500' : pct >= 40 ? 'bg-amber-500' : 'bg-red-500'
}

function scoreSoft(pct: number): string {
  return pct >= 80
    ? 'bg-green-500/10 border-green-500/25 text-green-700 dark:text-green-300'
    : pct >= 60
      ? 'bg-blue-500/10 border-blue-500/25 text-blue-700 dark:text-blue-300'
      : pct >= 40
        ? 'bg-amber-500/10 border-amber-500/25 text-amber-700 dark:text-amber-300'
        : 'bg-red-500/10 border-red-500/25 text-red-700 dark:text-red-300'
}

const ATT: Record<string, { cls: string; Icon: typeof CheckCircle }> = {
  present: { cls: 'bg-green-100 dark:bg-green-900/30 text-green-700 dark:text-green-300 border-green-200 dark:border-green-800/50', Icon: CheckCircle },
  absent: { cls: 'bg-red-100 dark:bg-red-900/30 text-red-700 dark:text-red-300 border-red-200 dark:border-red-800/50', Icon: XCircle },
  late: { cls: 'bg-amber-100 dark:bg-amber-900/30 text-amber-700 dark:text-amber-300 border-amber-200 dark:border-amber-800/50', Icon: Clock },
}

export default function ParentDashboard() {
  const supabase = useMemo(() => createClient(), [])
  const ls = useLinkedStudents()
  const ids = useMemo(() => ls.students.map((s) => s.id), [ls.students])
  const idsKey = ids.join(',')

  const [data, setData] = useState<DashboardData | null>(null)
  const [dataLoading, setDataLoading] = useState(false)
  const [dataError, setDataError] = useState<string | null>(null)
  const [refreshing, setRefreshing] = useState(false)

  const [selectedPayment, setSelectedPayment] = useState<Payment | null>(null)
  const [selectedPaymentStudent, setSelectedPaymentStudent] = useState<Profile | null>(null)
  const [showConfirmModal, setShowConfirmModal] = useState(false)
  const [transactionIdInput, setTransactionIdInput] = useState('')
  const [paidAmountInput, setPaidAmountInput] = useState('')
  const [paidAtInput, setPaidAtInput] = useState('')
  const [savingPaymentDetails, setSavingPaymentDetails] = useState(false)

  const loadData = useCallback(async () => {
    if (!ls.uid || ids.length === 0) return
    const cacheKey = `offline:parent-dashboard:v2:${ls.uid}`
    setDataLoading(true)
    try {
      const cached = await readOfflineCache<DashboardData>(cacheKey)
      if (cached && cached.students.length > 0) {
        setData(cached)
        setDataLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }

      const [attendanceResult, marksPerChild, paymentsResult, timingResult] = await Promise.all([
        supabase.from('attendance').select('*').in('student_id', ids).gte('date', getDaysAgoIST(30)).order('date', { ascending: false }),
        // Only the newest 5 per child are shown: one small query per child instead of every mark ever recorded.
        Promise.all(ids.map((id) => supabase.from('marks').select('*, exam:exams(name, total_marks)').eq('student_id', id).order('created_at', { ascending: false }).limit(5))),
        supabase.from('payments').select('*').in('student_id', ids).order('created_at', { ascending: false }),
        supabase.from('tuition_timings').select('*').eq('date', getTodayIST()).is('batch_id', null).maybeSingle(),
      ])
      if (attendanceResult.error) throw attendanceResult.error
      if (paymentsResult.error) throw paymentsResult.error
      const marksRows = marksPerChild.flatMap((r) => (r.data || []) as MarkWithExam[])
      const attendance = (attendanceResult.data || []) as Attendance[]
      const payments = (paymentsResult.data || []) as Payment[]

      const students: StudentData[] = ids.map((id) => {
        const rows = attendance.filter((a) => a.student_id === id)
        const present = rows.filter((a) => a.status === 'present').length
        return {
          studentId: id,
          recentAttendance: rows.slice(0, 10),
          recentMarks: marksRows.filter((m) => m.student_id === id).slice(0, 5),
          payments: payments.filter((p) => p.student_id === id),
          attendanceRate: rows.length > 0 ? (present / rows.length) * 100 : 0,
        }
      })
      const next: DashboardData = { students, timing: (timingResult.data as TuitionTiming | null) || null }
      setData(next)
      setDataError(null)
      await writeOfflineCache(cacheKey, next, 10 * 60 * 1000)
    } catch (error) {
      console.error('Error loading data:', error)
      setDataError(error instanceof Error ? error.message : 'Could not load dashboard')
    } finally {
      setDataLoading(false)
      setRefreshing(false)
    }
  }, [supabase, ls.uid, idsKey])

  useEffect(() => {
    void loadData()
  }, [loadData])

  const refresh = async () => {
    setRefreshing(true)
    await Promise.all([ls.refresh(), loadData()])
  }

  const student = ls.selected
  const cur = data?.students.find((d) => d.studentId === student?.id) ?? null
  const currentYear = new Date().getFullYear()
  const dues = useMemo(() => computeStudentDues(student?.created_at, cur?.payments ?? [], currentYear), [student?.created_at, cur?.payments, currentYear])

  function buildGPayLink(payment: Payment) {
    const transactionNote = payment.month ? `Fee payment - ${payment.month}/${payment.year || ''}` : `Fee payment - ${payment.description || 'SVR Tuition'}`
    return buildGPayDeepLink({ amountRupees: payment.amount / 100, transactionNote })
  }

  function handlePayNow(payment: Payment, who: Profile) {
    setSelectedPayment(payment)
    setSelectedPaymentStudent(who)
    setTransactionIdInput('')
    setPaidAmountInput((payment.amount / 100).toFixed(2))
    setPaidAtInput(toLocalDateTimeInputValue(new Date()))
    setShowConfirmModal(true)

    const platform = getMobilePlatform()
    if (platform !== 'other') {
      toast.info('Opening UPI app for payment. Submit UTR details here after completion.')
      window.location.href = buildGPayLink(payment)
    } else {
      toast.info('Please pay using the UPI details below and enter the transaction UTR number.')
    }
  }

  function closeConfirmModal() {
    setShowConfirmModal(false)
    setSelectedPayment(null)
    setSelectedPaymentStudent(null)
    setTransactionIdInput('')
    setPaidAmountInput('')
    setPaidAtInput('')
  }

  async function handleSubmitPaidDetails() {
    if (!selectedPayment) {
      toast.error('No payment selected for confirmation')
      return
    }
    const transactionId = transactionIdInput.trim()
    if (!transactionId) {
      toast.error('Please enter transaction ID / UTR')
      return
    }
    const amountRupees = Number(paidAmountInput)
    if (!Number.isFinite(amountRupees) || amountRupees <= 0) {
      toast.error('Please enter a valid paid amount')
      return
    }
    if (!paidAtInput) {
      toast.error('Please select paid date and time')
      return
    }
    const parsedPaidAt = new Date(paidAtInput)
    if (Number.isNaN(parsedPaidAt.getTime())) {
      toast.error('Invalid paid date and time')
      return
    }
    setSavingPaymentDetails(true)
    try {
      const response = await fetch('/api/payments/attempt', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ paymentId: selectedPayment.id, transactionId, amountPaid: Math.round(amountRupees * 100), paidAt: parsedPaidAt.toISOString() }),
      })
      const result = await response.json().catch(() => ({}))
      if (!response.ok) throw new Error(result.error || 'Failed to record payment attempt')
      toast.success('Payment details saved. Status updated to Paid.')
      closeConfirmModal()
      await loadData()
    } catch (error) {
      console.error('Error recording payment:', error)
      toast.error(error instanceof Error ? error.message : 'Failed to submit payment details')
    } finally {
      setSavingPaymentDetails(false)
    }
  }

  if (ls.loading && ls.students.length === 0) {
    return (
      <div className="min-h-[50vh] flex items-center justify-center">
        <div className="text-center">
          <div className="animate-spin rounded-full h-12 w-12 border-4 border-primary border-t-transparent mx-auto mb-4"></div>
          <p className="text-muted-foreground">Loading your children&apos;s data...</p>
        </div>
      </div>
    )
  }

  if (ls.error && ls.students.length === 0) {
    return <ParentErrorState error={ls.error} onRetry={() => void ls.refresh()} />
  }

  if (ls.students.length === 0) {
    return <NoStudentsLinked description="Contact the administrator to link your account with your child's profile." />
  }

  const issue = student ? accountIssueOf(student) : null
  const avg = cur && cur.recentMarks.length > 0 ? cur.recentMarks.reduce((acc, m) => acc + (m.score / totalMarksOf(m)) * 100, 0) / cur.recentMarks.length : null
  const goodAtt = (cur?.attendanceRate ?? 0) >= 75
  const pendingCount = dues.unpaidMonths.length
  const totalDue = dues.totalDuePaise

  const actions = student
    ? [
        { href: '/parent/payments', label: 'Tuition Fees', Icon: IndianRupee, color: 'from-indigo-500 to-indigo-700', soft: 'bg-indigo-50/60 dark:bg-indigo-500/10 border-indigo-200 dark:border-indigo-500/25', badge: totalDue > 0 ? `${formatRupees(totalDue)} Due` : 'All Clear', badgeCls: totalDue > 0 ? 'bg-rose-100 text-rose-700 dark:bg-rose-500/20 dark:text-rose-300' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300' },
        { href: '/parent/attendance', label: 'Attendance & Days', Icon: CalendarDays, color: 'from-emerald-500 to-emerald-700', soft: 'bg-emerald-50/60 dark:bg-emerald-500/10 border-emerald-200 dark:border-emerald-500/25', badge: `${(cur?.attendanceRate ?? 0).toFixed(0)}% Rate`, badgeCls: goodAtt ? 'bg-emerald-100 text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300' : 'bg-amber-100 text-amber-700 dark:bg-amber-500/20 dark:text-amber-300' },
        { href: '/parent/results', label: 'Exam Reports', Icon: Award, color: 'from-blue-500 to-blue-700', soft: 'bg-blue-50/60 dark:bg-blue-500/10 border-blue-200 dark:border-blue-500/25', badge: avg == null ? 'Pending' : `${avg.toFixed(0)}% Avg`, badgeCls: avg != null && avg >= 60 ? 'bg-blue-100 text-blue-700 dark:bg-blue-500/20 dark:text-blue-300' : 'bg-amber-100 text-amber-700 dark:bg-amber-500/20 dark:text-amber-300' },
        { href: '/contact', label: 'Admin Desk', Icon: Phone, color: 'from-amber-500 to-amber-700', soft: 'bg-amber-50/60 dark:bg-amber-500/10 border-amber-200 dark:border-amber-500/25', badge: 'Direct Help', badgeCls: 'bg-slate-100 text-slate-700 dark:bg-slate-800 dark:text-slate-300' },
      ]
    : []

  const tiles = cur
    ? [
        { href: '/parent/attendance', label: 'Attendance (30 days)', value: `${cur.attendanceRate.toFixed(0)}%`, Icon: ClipboardCheck, cls: goodAtt ? 'text-green-600 dark:text-green-400 bg-green-100 dark:bg-green-900/30' : 'text-red-600 dark:text-red-400 bg-red-100 dark:bg-red-900/30', sub: goodAtt ? 'Regular Attendance' : 'Attendance Alert' },
        { href: '/parent/results', label: 'Average Score', value: avg == null ? 'N/A' : `${avg.toFixed(0)}%`, Icon: Trophy, cls: 'text-blue-600 dark:text-blue-400 bg-blue-100 dark:bg-blue-900/30', sub: avg == null ? 'No tests recorded' : avg >= 75 ? 'Distinction' : avg >= 60 ? 'First Class' : 'Pass' },
        { href: '/parent/payments', label: 'Pending Payments', value: String(pendingCount), Icon: CreditCard, cls: pendingCount > 0 ? 'text-amber-600 dark:text-amber-400 bg-amber-100 dark:bg-amber-900/30' : 'text-emerald-600 dark:text-emerald-400 bg-emerald-100 dark:bg-emerald-900/30', sub: pendingCount > 0 ? `${pendingCount} month(s) pending` : 'All months paid' },
        { href: '/parent/payments', label: 'Total Outstanding', value: formatRupees(totalDue), Icon: Wallet, cls: totalDue > 0 ? 'text-rose-600 dark:text-rose-400 bg-rose-100 dark:bg-rose-900/30' : 'text-emerald-600 dark:text-emerald-400 bg-emerald-100 dark:bg-emerald-900/30', sub: totalDue > 0 ? 'Clear arrears' : 'Zero dues 🎉' },
      ]
    : []

  return (
    <div className="space-y-6 lg:space-y-8">
      {/* Header */}
      <div className="relative">
        <div className="absolute -top-4 -left-4 w-32 h-32 rounded-full bg-gradient-to-br from-amber-500/20 to-orange-500/20 blur-2xl" />
        <div className="relative flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
          <div>
            <div className="inline-flex items-center gap-1.5 mb-2 rounded-full border border-amber-200 bg-amber-50 px-2.5 py-1 dark:border-amber-500/30 dark:bg-amber-500/15">
              <Sparkles className="w-3.5 h-3.5 text-amber-500" />
              <span className="text-[10px] font-extrabold tracking-wider text-amber-800 dark:text-amber-300">PARENT ACADEMIC PORTAL</span>
            </div>
            <h1 className="text-3xl lg:text-4xl font-bold tracking-tight">
              Monitor <span className="bg-gradient-to-r from-amber-600 via-orange-600 to-red-600 bg-clip-text text-transparent">Progress</span> 🌟
            </h1>
            <p className="text-muted-foreground mt-2">Real-time updates on your child&apos;s attendance, marks, and tuition schedule</p>
          </div>
          <div className="flex items-center gap-2 flex-wrap">
            <StudentSelector students={ls.students} value={ls.selectedId} onChange={ls.select} />
            <Button variant="outline" size="icon-sm" className="rounded-xl" onClick={() => void refresh()} aria-label="Refresh dashboard" title="Refresh">
              <RefreshCw className={cn('w-4 h-4', (refreshing || ls.refreshing) && 'animate-spin')} />
            </Button>
          </div>
        </div>
      </div>

      {student && (
        <>
          {/* Child header card */}
          <Card className={cn('overflow-hidden rounded-3xl', issue ? 'border-rose-300 dark:border-rose-500/50' : '')}>
            <CardContent className="p-5 sm:p-6 space-y-4">
              <div className="flex items-center gap-4">
                <UserAvatar avatarUrl={student.avatar_url} name={student.full_name || student.email} role="student" size="lg" animated showStatus isOnline={!issue} />
                <div className="min-w-0 flex-1">
                  <div className="flex items-center justify-between gap-2">
                    <h2 className="text-xl sm:text-2xl font-extrabold truncate">{student.full_name || 'Student'}</h2>
                    {!issue && (
                      <span className="hidden sm:inline-flex items-center gap-1 rounded-full border border-emerald-200 bg-emerald-50 px-2 py-0.5 text-[10px] font-extrabold text-emerald-700 dark:border-emerald-500/30 dark:bg-emerald-500/15 dark:text-emerald-300">
                        <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" /> Active Student
                      </span>
                    )}
                  </div>
                  <p className="text-sm text-muted-foreground truncate">{student.email}</p>
                  {issue && (
                    <p className="mt-1.5 inline-flex items-center gap-1.5 rounded-full border border-rose-200 bg-rose-50 px-2.5 py-1 text-[11px] font-bold text-rose-700 dark:border-rose-500/30 dark:bg-rose-500/15 dark:text-rose-300">
                      <AlertTriangle className="w-3 h-3" /> {issue.label}: {issue.reason}
                    </p>
                  )}
                </div>
              </div>
              <div className="grid grid-cols-2 gap-2">
                <Button asChild variant="outline" size="sm" className="rounded-xl gap-1.5">
                  <Link href="/parent/results">
                    <Award className="w-4 h-4" /> Exam Results
                  </Link>
                </Button>
                <Button asChild variant="outline" size="sm" className="rounded-xl gap-1.5">
                  <Link href="/parent/calendar">
                    <Calendar className="w-4 h-4" /> Tuition Schedule
                  </Link>
                </Button>
              </div>
            </CardContent>
          </Card>

          <TodayTuitionScheduleWidget timing={data?.timing ?? null} role="parent" studentId={student.id} manageHref="/parent/calendar" />

          {dataLoading && !cur ? (
            <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
              {[0, 1, 2, 3].map((i) => (
                <div key={i} className="h-28 rounded-2xl bg-muted animate-pulse" />
              ))}
            </div>
          ) : dataError && !cur ? (
            <ParentErrorState error={dataError} onRetry={() => void loadData()} />
          ) : cur ? (
            <>
              {/* Parent Actions hub */}
              <Card className="overflow-hidden rounded-3xl">
                <CardHeader className="flex flex-row items-center justify-between border-b p-4 sm:p-5">
                  <CardTitle className="flex items-center gap-2 text-base sm:text-lg font-bold">
                    <span className="h-5 w-1.5 rounded-full bg-gradient-to-b from-amber-500 to-orange-600" />
                    Parent Actions
                  </CardTitle>
                  <span className="rounded-full bg-indigo-50 px-2.5 py-0.5 text-xs font-bold text-indigo-700 border border-indigo-200/60 dark:border-indigo-800/60 dark:bg-indigo-950/60 dark:text-indigo-300">Direct Shortcuts</span>
                </CardHeader>
                <CardContent className="grid grid-cols-2 lg:grid-cols-4 gap-3 p-4 sm:p-5">
                  {actions.map((a) => (
                    <Link key={a.label} href={a.href} aria-label={`${a.label}, ${a.badge}`} className={cn('group relative min-h-[120px] rounded-3xl border p-3.5 flex flex-col justify-between transition-all hover:-translate-y-0.5 hover:shadow-md', a.soft)}>
                      <div className="flex items-start justify-between gap-2">
                        <span className={cn('flex h-10 w-10 items-center justify-center rounded-xl bg-gradient-to-br text-white shadow-md', a.color)}>
                          <a.Icon className="w-5 h-5" />
                        </span>
                        <span className={cn('rounded-full px-2 py-0.5 text-[10px] font-extrabold truncate max-w-[110px]', a.badgeCls)}>{a.badge}</span>
                      </div>
                      <span className="text-sm font-extrabold text-foreground">{a.label}</span>
                    </Link>
                  ))}
                </CardContent>
              </Card>

              {/* Stats Grid */}
              <div className="grid grid-cols-2 lg:grid-cols-4 gap-4 lg:gap-6">
                {tiles.map((t) => (
                  <Link key={t.label} href={t.href} className="block rounded-xl focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring" aria-label={`Open ${t.label}`}>
                    <Card className="group h-full hover:shadow-lg transition-all duration-300 hover:-translate-y-1">
                      <CardContent className="pt-6">
                        <div className={cn('p-3 rounded-xl w-fit mb-4', t.cls)}>
                          <t.Icon className="w-6 h-6" />
                        </div>
                        <p className="text-2xl sm:text-3xl font-bold">{t.value}</p>
                        <p className="text-sm text-muted-foreground mt-1">{t.label}</p>
                        <p className="text-xs font-semibold mt-1 text-muted-foreground">{t.sub}</p>
                      </CardContent>
                    </Card>
                  </Link>
                ))}
              </div>

              {/* Recent Activity Grid */}
              <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
                <Card className="rounded-3xl">
                  <CardHeader className="border-b flex flex-row items-center justify-between gap-2">
                    <CardTitle className="flex items-center gap-2">
                      <span className="w-2 h-6 rounded-full bg-gradient-to-b from-green-500 to-emerald-500" />
                      Recent Attendance
                    </CardTitle>
                    <Link href="/parent/calendar" className="inline-flex items-center gap-1 text-xs font-bold text-emerald-700 dark:text-emerald-400 hover:underline">
                      Full Calendar <ArrowRight className="w-3.5 h-3.5" />
                    </Link>
                  </CardHeader>
                  <CardContent className="pt-6">
                    {cur.recentAttendance.length > 0 ? (
                      <div className="space-y-3">
                        {cur.recentAttendance.slice(0, 5).map((attendance) => {
                          const meta = ATT[attendance.status] ?? ATT.late
                          return (
                            <div key={attendance.id} className="flex items-center justify-between gap-3 p-3 rounded-xl bg-muted/50 border border-border">
                              <div className="flex items-center gap-3 min-w-0">
                                <span className={cn('w-9 h-9 rounded-lg flex items-center justify-center shrink-0 border', meta.cls)}>
                                  <meta.Icon className="w-4 h-4" />
                                </span>
                                <span className="text-sm font-semibold text-foreground truncate">
                                  {new Date(attendance.date).toLocaleDateString('en-IN', { weekday: 'long', day: 'numeric', month: 'short', year: 'numeric' })}
                                </span>
                              </div>
                              <span className={cn('px-3 py-1 rounded-full text-xs font-extrabold border shrink-0', meta.cls)}>{attendance.status.charAt(0).toUpperCase() + attendance.status.slice(1)}</span>
                            </div>
                          )
                        })}
                      </div>
                    ) : (
                      <div className="text-center py-8">
                        <Calendar className="w-12 h-12 text-muted-foreground mx-auto mb-3 opacity-50" />
                        <p className="text-muted-foreground">No recent attendance records</p>
                      </div>
                    )}
                  </CardContent>
                </Card>

                <Card className="rounded-3xl">
                  <CardHeader className="border-b flex flex-row items-center justify-between gap-2">
                    <CardTitle className="flex items-center gap-2">
                      <span className="w-2 h-6 rounded-full bg-gradient-to-b from-blue-500 to-indigo-500" />
                      Recent Exam Results
                    </CardTitle>
                    <Link href="/parent/results" className="inline-flex items-center gap-1 text-xs font-bold text-blue-700 dark:text-blue-400 hover:underline">
                      All Results <ArrowRight className="w-3.5 h-3.5" />
                    </Link>
                  </CardHeader>
                  <CardContent className="pt-6">
                    {cur.recentMarks.length > 0 ? (
                      <div className="space-y-3">
                        {cur.recentMarks.map((mark) => {
                          const total = totalMarksOf(mark)
                          const pct = (mark.score / total) * 100
                          const grade = pct >= 85 ? 'Grade A+' : pct >= 70 ? 'Grade A' : pct >= 55 ? 'Grade B' : 'Grade C'
                          return (
                            <div key={mark.id} className="p-3 rounded-xl bg-muted/50 border border-border">
                              <div className="flex items-center justify-between gap-2 mb-2">
                                <div className="min-w-0">
                                  <p className="font-semibold truncate">{mark.exam?.name || 'Exam Assessment'}</p>
                                  <p className={cn('text-xs font-bold', scoreColor(pct))}>{grade}</p>
                                </div>
                                <span className={cn('px-2.5 py-1 rounded-full text-xs font-extrabold border shrink-0', scoreSoft(pct))}>
                                  {mark.score}/{total} ({pct.toFixed(0)}%)
                                </span>
                              </div>
                              <div className="w-full h-2 bg-muted rounded-full overflow-hidden">
                                <div className={cn('h-full rounded-full transition-all duration-500', scoreBar(pct))} style={{ width: `${Math.min(pct, 100)}%` }} />
                              </div>
                            </div>
                          )
                        })}
                      </div>
                    ) : (
                      <div className="text-center py-8">
                        <BookOpen className="w-12 h-12 text-muted-foreground mx-auto mb-3 opacity-50" />
                        <p className="text-muted-foreground">No recent exam results</p>
                      </div>
                    )}
                  </CardContent>
                </Card>
              </div>

              {/* Tuition dues */}
              {dues.totalDuePaise > 0 ? (
                <Card className="overflow-hidden border-l-4 border-l-rose-500 rounded-2xl">
                  <CardHeader className="border-b">
                    <div className="flex items-center justify-between gap-3 flex-wrap">
                      <div className="flex items-center gap-2 min-w-0">
                        <AlertTriangle className="w-5 h-5 text-rose-600 shrink-0" />
                        <div className="min-w-0">
                          <CardTitle className="text-rose-800 dark:text-rose-200">Tuition Dues Pending</CardTitle>
                          <p className="text-xs text-rose-700 dark:text-rose-300 mt-0.5">
                            {dues.unpaidMonths.length} unpaid month(s) • Total {formatRupees(dues.totalDuePaise)}
                          </p>
                        </div>
                      </div>
                      <Button asChild size="sm" className="rounded-full bg-rose-600 hover:bg-rose-700 text-white gap-1.5">
                        <Link href="/parent/payments">
                          <CreditCard className="w-4 h-4" /> Pay with UPI
                        </Link>
                      </Button>
                    </div>
                  </CardHeader>
                  <CardContent className="pt-6 space-y-3">
                    {dues.unpaidMonths.slice(0, 3).map((mth) => {
                      const record = mth.paymentRecord
                      return (
                        <div key={`${mth.year}-${mth.month}`} className="flex items-center justify-between gap-3 p-4 rounded-xl border bg-rose-50/70 dark:bg-rose-500/10 border-rose-200 dark:border-rose-500/30">
                          <div className="min-w-0">
                            <p className="font-bold">
                              {mth.monthName} {mth.year}
                            </p>
                            <p className="text-xs text-muted-foreground">{mth.status === 'overdue' ? 'Past Due' : 'Current Month Fee'}</p>
                          </div>
                          <div className="flex items-center gap-3 shrink-0">
                            <span className="text-lg font-extrabold text-rose-600 dark:text-rose-400">{formatRupees(mth.amountPaise)}</span>
                            {record && (
                              <Button size="sm" className="bg-gradient-to-r from-amber-500 to-orange-500 hover:from-amber-600 hover:to-orange-600 rounded-xl" onClick={() => handlePayNow(record, student)}>
                                <Wallet className="w-4 h-4" /> Pay Now
                              </Button>
                            )}
                          </div>
                        </div>
                      )
                    })}
                    {dues.unpaidMonths.length > 3 && (
                      <p className="text-center text-xs text-muted-foreground">
                        + {dues.unpaidMonths.length - 3} more unpaid months • Total {formatRupees(dues.totalDuePaise)}
                      </p>
                    )}
                  </CardContent>
                </Card>
              ) : (
                <div className="flex items-center gap-4 rounded-3xl border border-emerald-200 bg-emerald-50 p-5 dark:border-emerald-500/25 dark:bg-emerald-500/10">
                  <span className="flex h-11 w-11 items-center justify-center rounded-2xl bg-emerald-100 text-emerald-600 dark:bg-emerald-500/20">
                    <CheckCircle2 className="w-5 h-5" />
                  </span>
                  <div>
                    <p className="text-sm font-extrabold text-emerald-800 dark:text-emerald-300">Tuition Fees Fully Up-to-Date</p>
                    <p className="text-xs text-muted-foreground">All payments are cleared. Thank you for your continued support! 🎉</p>
                  </div>
                </div>
              )}
            </>
          ) : null}
        </>
      )}

      <PaymentConfirmationModal
        open={showConfirmModal && !!selectedPayment}
        paymentLabel={selectedPayment ? selectedPayment.description || `Fee for ${selectedPayment.month}/${selectedPayment.year}` : 'Fee Payment'}
        dueAmountPaise={selectedPayment?.amount || 0}
        studentLabel={selectedPaymentStudent ? selectedPaymentStudent.full_name || selectedPaymentStudent.email : undefined}
        transactionId={transactionIdInput}
        paidAmount={paidAmountInput}
        paidAt={paidAtInput}
        saving={savingPaymentDetails}
        onClose={closeConfirmModal}
        onOpenGPayAgain={() => {
          if (selectedPayment) {
            const platform = getMobilePlatform()
            if (platform !== 'other') {
              window.location.href = buildGPayLink(selectedPayment)
            } else {
              toast.info('UPI ID: 9344628724@ybl — Pay via any UPI app and enter UTR.')
            }
          }
        }}
        onSubmit={handleSubmitPaidDetails}
        onTransactionIdChange={setTransactionIdInput}
        onPaidAmountChange={setPaidAmountInput}
        onPaidAtChange={setPaidAtInput}
      />

    </div>
  )
}
