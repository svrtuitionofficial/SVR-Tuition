'use client'

import { useState, useEffect } from 'react'
import dynamic from 'next/dynamic'
import { createClient } from '@/lib/supabase/client'
import { Profile, Attendance, Marks, Payment, TuitionTiming } from '@/types/database'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { buildGPayDeepLink, getMobilePlatform, toLocalDateTimeInputValue } from '@/lib/upi-payment'
import { getTodayIST, getDaysAgoIST } from '@/lib/date-utils'
import { toast } from 'sonner'
import { TodayTuitionScheduleWidget } from '@/components/timings/TodayTuitionScheduleWidget'
import { 
  Eye, 
  Users, 
  Calendar, 
  BookOpen, 
  CreditCard,
  TrendingUp,
  TrendingDown,
  CheckCircle,
  XCircle,
  Clock,
  AlertTriangle,
  Sparkles,
  Wallet,
  MessageSquare
} from 'lucide-react'

interface StudentData {
  student: Profile
  recentAttendance: Attendance[]
  recentMarks: (Marks & { exam?: { name: string; total_marks: number } })[]
  pendingPayments: Payment[]
  attendanceRate: number
}

const PaymentConfirmationModal = dynamic(
  () => import('@/components/ui/PaymentConfirmationModal').then((mod) => mod.PaymentConfirmationModal),
  { ssr: false }
)

export default function ParentDashboard() {
  const [studentsData, setStudentsData] = useState<StudentData[]>([])
  const [todayTiming, setTodayTiming] = useState<TuitionTiming | null>(null)
  const [loading, setLoading] = useState(true)
  const [selectedStudent, setSelectedStudent] = useState<string | null>(null)
  const [selectedPayment, setSelectedPayment] = useState<Payment | null>(null)
  const [selectedPaymentStudent, setSelectedPaymentStudent] = useState<Profile | null>(null)
  const [showConfirmModal, setShowConfirmModal] = useState(false)
  const [transactionIdInput, setTransactionIdInput] = useState('')
  const [paidAmountInput, setPaidAmountInput] = useState('')
  const [paidAtInput, setPaidAtInput] = useState('')
  const [savingPaymentDetails, setSavingPaymentDetails] = useState(false)
  const supabase = createClient()

  useEffect(() => {
    loadData()
  }, [])

  async function loadData() {
    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) return

      const cacheKey = `offline:parent-dashboard:${user.id}`
      const cached = await readOfflineCache<StudentData[]>(cacheKey)
      if (cached && cached.length > 0) {
        setStudentsData(cached)
        if (cached.length > 0 && !selectedStudent) {
          setSelectedStudent(cached[0].student.id)
        }
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      // Get linked students
      const { data: links } = await supabase
        .from('parent_student')
        .select('student_id')
        .eq('parent_id', user.id)

      if (!links || links.length === 0) {
        setLoading(false)
        return
      }

      const studentIds = links.map((l: { student_id: string }) => l.student_id)
      
      // Get student profiles
      const { data: students } = await supabase
        .from('profiles')
        .select('*')
        .in('id', studentIds)

      if (!students) {
        setLoading(false)
        return
      }

      const attendanceFromDate = getDaysAgoIST(30)

      const [
        { data: attendanceRows, error: attendanceError },
        { data: marksRows, error: marksError },
        { data: pendingPaymentRows, error: pendingPaymentsError },
        { data: timingData },
      ] = await Promise.all([
        supabase
          .from('attendance')
          .select('*')
          .in('student_id', studentIds)
          .gte('date', attendanceFromDate)
          .order('date', { ascending: false }),
        supabase
          .from('marks')
          .select('*, exam:exams(name, total_marks)')
          .in('student_id', studentIds)
          .order('created_at', { ascending: false }),
        supabase
          .from('payments')
          .select('*')
          .in('student_id', studentIds)
          .eq('status', 'pending')
          .order('due_date', { ascending: true }),
        supabase
          .from('tuition_timings')
          .select('*')
          .eq('date', getTodayIST())
          .is('batch_id', null)
          .maybeSingle(),
      ])

      if (timingData) {
        setTodayTiming(timingData as TuitionTiming)
      }

      if (attendanceError) throw attendanceError
      if (marksError) throw marksError
      if (pendingPaymentsError) throw pendingPaymentsError

      const attendanceByStudent = new Map<string, Attendance[]>()
      for (const row of (attendanceRows || []) as Attendance[]) {
        const existing = attendanceByStudent.get(row.student_id) || []
        existing.push(row)
        attendanceByStudent.set(row.student_id, existing)
      }

      type MarkWithExam = Marks & { exam?: { name: string; total_marks: number } }
      const marksByStudent = new Map<string, MarkWithExam[]>()
      for (const row of (marksRows || []) as MarkWithExam[]) {
        const existing = marksByStudent.get(row.student_id) || []
        if (existing.length < 5) {
          existing.push(row)
          marksByStudent.set(row.student_id, existing)
        }
      }

      const pendingPaymentsByStudent = new Map<string, Payment[]>()
      for (const row of (pendingPaymentRows || []) as Payment[]) {
        const existing = pendingPaymentsByStudent.get(row.student_id) || []
        existing.push(row)
        pendingPaymentsByStudent.set(row.student_id, existing)
      }

      const data = (students as Profile[]).map((student) => {
        const studentAttendance = attendanceByStudent.get(student.id) || []
        const presentCount = studentAttendance.filter((attendanceEntry) => attendanceEntry.status === 'present').length
        const attendanceRate = studentAttendance.length > 0
          ? (presentCount / studentAttendance.length) * 100
          : 0

        return {
          student,
          recentAttendance: studentAttendance.slice(0, 10),
          recentMarks: marksByStudent.get(student.id) || [],
          pendingPayments: pendingPaymentsByStudent.get(student.id) || [],
          attendanceRate,
        }
      })

      setStudentsData(data)
      if (data.length > 0 && !selectedStudent) {
        setSelectedStudent(data[0].student.id)
      }
      await writeOfflineCache(cacheKey, data, 10 * 60 * 1000)
    } catch (error) {
      console.error('Error loading data:', error)
    } finally {
      setLoading(false)
    }
  }

  function buildGPayLink(payment: Payment) {
    const transactionNote = payment.month
      ? `Fee payment - ${payment.month}/${payment.year || ''}`
      : `Fee payment - ${payment.description || 'SVR Tuition'}`

    return buildGPayDeepLink({
      amountRupees: payment.amount / 100,
      transactionNote,
    })
  }

  function handlePayNow(payment: Payment, student: Profile) {
    setSelectedPayment(payment)
    setSelectedPaymentStudent(student)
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
        body: JSON.stringify({
          paymentId: selectedPayment.id,
          transactionId,
          amountPaid: Math.round(amountRupees * 100),
          paidAt: parsedPaidAt.toISOString(),
        }),
      })

      const result = await response.json().catch(() => ({}))

      if (!response.ok) {
        throw new Error(result.error || 'Failed to record payment attempt')
      }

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

  const currentStudentData = studentsData.find(d => d.student.id === selectedStudent)

  if (loading) {
    return (
      <div className="min-h-[50vh] flex items-center justify-center">
        <div className="text-center">
          <div className="animate-spin rounded-full h-12 w-12 border-4 border-primary border-t-transparent mx-auto mb-4"></div>
          <p className="text-muted-foreground">Loading your children&apos;s data...</p>
        </div>
      </div>
    )
  }

  if (studentsData.length === 0) {
    return (
      <div className="min-h-[50vh] flex items-center justify-center">
        <Card className="max-w-md w-full mx-auto">
          <CardContent className="pt-8 pb-8 text-center">
            <div className="w-20 h-20 rounded-2xl bg-amber-100 dark:bg-amber-900/30 flex items-center justify-center mx-auto mb-6">
              <Users className="w-10 h-10 text-amber-600 dark:text-amber-400" />
            </div>
            <h2 className="text-2xl font-bold mb-2">No Students Linked</h2>
            <p className="text-muted-foreground mb-4">
                Contact the administrator to link your account with your child&apos;s profile.
            </p>
            <Button variant="outline">
              <MessageSquare className="w-4 h-4 mr-2" />
              Contact Admin
            </Button>
          </CardContent>
        </Card>
      </div>
    )
  }

  return (
    <div className="space-y-6 lg:space-y-8">
      {/* Header */}
      <div className="relative">
        <div className="absolute -top-4 -left-4 w-32 h-32 rounded-full bg-gradient-to-br from-amber-500/20 to-orange-500/20 blur-2xl" />
        <div className="relative flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
          <div>
            <div className="flex items-center gap-2 mb-2">
              <div className="p-1.5 rounded-lg bg-amber-500/10">
                <Sparkles className="w-4 h-4 text-amber-500" />
              </div>
              <span className="text-sm font-medium text-amber-600 dark:text-amber-400">Parent Dashboard</span>
            </div>
            <h1 className="text-3xl lg:text-4xl font-bold tracking-tight">
              Monitor <span className="bg-gradient-to-r from-amber-600 via-orange-600 to-red-600 bg-clip-text text-transparent">Progress</span> 👁️
            </h1>
            <p className="text-muted-foreground mt-2">
              Track your child&apos;s academic journey
            </p>
          </div>

          {/* Student Selector */}
          {studentsData.length > 1 && (
            <select
              value={selectedStudent || ''}
              onChange={(e) => setSelectedStudent(e.target.value)}
              className="px-4 py-2 rounded-xl bg-background border border-border focus:outline-none focus:ring-2 focus:ring-amber-500 focus:border-amber-500"
            >
              {studentsData.map(d => (
                <option key={d.student.id} value={d.student.id}>
                  {d.student.full_name}
                </option>
              ))}
            </select>
          )}
        </div>
      </div>

      {currentStudentData && (
        <>
          {/* Student Card */}
          <Card className="overflow-hidden border-l-4 border-l-amber-500 bg-gradient-to-r from-amber-50 to-orange-50 dark:from-amber-950/20 dark:to-orange-950/20">
            <CardContent className="p-6">
              <div className="flex items-center gap-4">
                <div className="w-16 h-16 rounded-2xl bg-gradient-to-br from-amber-400 to-orange-500 flex items-center justify-center text-2xl font-bold text-white shadow-lg shadow-amber-500/30">
                  {currentStudentData.student.full_name?.[0]?.toUpperCase() || 'S'}
                </div>
                <div>
                  <h2 className="text-2xl font-bold">
                    {currentStudentData.student.full_name}
                  </h2>
                  <p className="text-muted-foreground">{currentStudentData.student.email}</p>
                </div>
              </div>
            </CardContent>
          </Card>

          {/* Today's Tuition Schedule Widget */}
          <TodayTuitionScheduleWidget
            timing={todayTiming}
            role="parent"
            manageHref="/parent/calendar"
          />

          {/* Stats Grid */}
          <div className="grid grid-cols-2 lg:grid-cols-4 gap-4 lg:gap-6">
            {/* Attendance Rate */}
            <Card className="group hover:shadow-lg transition-all duration-300 hover:-translate-y-1">
              <CardContent className="pt-6">
                <div className="flex items-center justify-between mb-4">
                  <div className={`p-3 rounded-xl ${currentStudentData.attendanceRate >= 75 ? 'bg-green-100 dark:bg-green-900/30' : 'bg-red-100 dark:bg-red-900/30'}`}>
                    <Calendar className={`w-6 h-6 ${currentStudentData.attendanceRate >= 75 ? 'text-green-600 dark:text-green-400' : 'text-red-600 dark:text-red-400'}`} />
                  </div>
                  {currentStudentData.attendanceRate >= 75 ? (
                    <TrendingUp className="w-5 h-5 text-green-500" />
                  ) : (
                    <TrendingDown className="w-5 h-5 text-red-500" />
                  )}
                </div>
                <p className="text-3xl font-bold">
                  {currentStudentData.attendanceRate.toFixed(0)}%
                </p>
                <p className="text-sm text-muted-foreground mt-1">Attendance (30 days)</p>
              </CardContent>
            </Card>

            {/* Recent Score Average */}
            <Card className="group hover:shadow-lg transition-all duration-300 hover:-translate-y-1">
              <CardContent className="pt-6">
                <div className="flex items-center justify-between mb-4">
                  <div className="p-3 rounded-xl bg-blue-100 dark:bg-blue-900/30">
                    <BookOpen className="w-6 h-6 text-blue-600 dark:text-blue-400" />
                  </div>
                </div>
                <p className="text-3xl font-bold">
                  {currentStudentData.recentMarks.length > 0
                    ? (currentStudentData.recentMarks.reduce((acc, m) => {
                        const total = m.exam?.total_marks || 100
                        return acc + (m.score / total) * 100
                      }, 0) / currentStudentData.recentMarks.length).toFixed(0)
                    : 'N/A'}
                  {currentStudentData.recentMarks.length > 0 && '%'}
                </p>
                <p className="text-sm text-muted-foreground mt-1">Average Score</p>
              </CardContent>
            </Card>

            {/* Pending Payments */}
            <Card className="group hover:shadow-lg transition-all duration-300 hover:-translate-y-1">
              <CardContent className="pt-6">
                <div className="flex items-center justify-between mb-4">
                  <div className={`p-3 rounded-xl ${currentStudentData.pendingPayments.length > 0 ? 'bg-amber-100 dark:bg-amber-900/30' : 'bg-emerald-100 dark:bg-emerald-900/30'}`}>
                    <CreditCard className={`w-6 h-6 ${currentStudentData.pendingPayments.length > 0 ? 'text-amber-600 dark:text-amber-400' : 'text-emerald-600 dark:text-emerald-400'}`} />
                  </div>
                  {currentStudentData.pendingPayments.length > 0 && (
                    <AlertTriangle className="w-5 h-5 text-amber-500" />
                  )}
                </div>
                <p className="text-3xl font-bold">
                  {currentStudentData.pendingPayments.length}
                </p>
                <p className="text-sm text-muted-foreground mt-1">Pending Payments</p>
              </CardContent>
            </Card>

            {/* Total Pending Amount */}
            <Card className="group hover:shadow-lg transition-all duration-300 hover:-translate-y-1">
              <CardContent className="pt-6">
                <div className="flex items-center justify-between mb-4">
                  <div className="p-3 rounded-xl bg-rose-100 dark:bg-rose-900/30">
                    <Wallet className="w-6 h-6 text-rose-600 dark:text-rose-400" />
                  </div>
                </div>
                <p className="text-3xl font-bold">
                  ₹{(currentStudentData.pendingPayments.reduce((acc, p) => acc + p.amount, 0) / 100).toLocaleString()}
                </p>
                <p className="text-sm text-muted-foreground mt-1">Total Due</p>
              </CardContent>
            </Card>
          </div>

          {/* Recent Activity Grid */}
          <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
            {/* Recent Attendance */}
            <Card>
              <CardHeader className="border-b">
                <CardTitle className="flex items-center gap-2">
                  <span className="w-2 h-6 rounded-full bg-gradient-to-b from-green-500 to-emerald-500" />
                  Recent Attendance
                </CardTitle>
              </CardHeader>
              <CardContent className="pt-6">
                {currentStudentData.recentAttendance.length > 0 ? (
                  <div className="space-y-3">
                    {currentStudentData.recentAttendance.slice(0, 5).map((attendance) => (
                      <div key={attendance.id} className="flex items-center justify-between p-3 rounded-xl bg-muted/50">
                        <span className="text-foreground">
                          {new Date(attendance.date).toLocaleDateString('en-IN', {
                            weekday: 'short',
                            day: 'numeric',
                            month: 'short'
                          })}
                        </span>
                        <span className={`flex items-center gap-2 px-3 py-1 rounded-full text-sm font-medium ${
                          attendance.status === 'present'
                            ? 'bg-green-100 dark:bg-green-900/30 text-green-700 dark:text-green-300'
                            : attendance.status === 'absent'
                            ? 'bg-red-100 dark:bg-red-900/30 text-red-700 dark:text-red-300'
                            : 'bg-amber-100 dark:bg-amber-900/30 text-amber-700 dark:text-amber-300'
                        }`}>
                          {attendance.status === 'present' && <CheckCircle className="w-4 h-4" />}
                          {attendance.status === 'absent' && <XCircle className="w-4 h-4" />}
                          {attendance.status === 'late' && <Clock className="w-4 h-4" />}
                          {attendance.status.charAt(0).toUpperCase() + attendance.status.slice(1)}
                        </span>
                      </div>
                    ))}
                  </div>
                ) : (
                  <div className="text-center py-8">
                    <Calendar className="w-12 h-12 text-muted-foreground mx-auto mb-3 opacity-50" />
                    <p className="text-muted-foreground">No recent attendance records</p>
                  </div>
                )}
              </CardContent>
            </Card>

            {/* Recent Results */}
            <Card>
              <CardHeader className="border-b">
                <CardTitle className="flex items-center gap-2">
                  <span className="w-2 h-6 rounded-full bg-gradient-to-b from-blue-500 to-indigo-500" />
                  Recent Results
                </CardTitle>
              </CardHeader>
              <CardContent className="pt-6">
                {currentStudentData.recentMarks.length > 0 ? (
                  <div className="space-y-3">
                    {currentStudentData.recentMarks.map((mark) => {
                      const totalMarks = mark.exam?.total_marks || 100
                      const percentage = (mark.score / totalMarks) * 100
                      return (
                        <div key={mark.id} className="p-3 rounded-xl bg-muted/50">
                          <div className="flex items-center justify-between mb-2">
                            <span className="font-medium">
                              {mark.exam?.name || 'Exam'}
                            </span>
                            <span className={`font-bold ${
                              percentage >= 80 ? 'text-green-600 dark:text-green-400' :
                              percentage >= 60 ? 'text-blue-600 dark:text-blue-400' :
                              percentage >= 40 ? 'text-amber-600 dark:text-amber-400' : 'text-red-600 dark:text-red-400'
                            }`}>
                              {mark.score}/{totalMarks}
                            </span>
                          </div>
                          <div className="w-full h-2 bg-muted rounded-full overflow-hidden">
                            <div 
                              className={`h-full rounded-full transition-all duration-500 ${
                                percentage >= 80 ? 'bg-green-500' :
                                percentage >= 60 ? 'bg-blue-500' :
                                percentage >= 40 ? 'bg-amber-500' : 'bg-red-500'
                              }`}
                              style={{ width: `${percentage}%` }}
                            />
                          </div>
                        </div>
                      )
                    })}
                  </div>
                ) : (
                  <div className="text-center py-8">
                    <BookOpen className="w-12 h-12 text-muted-foreground mx-auto mb-3 opacity-50" />
                    <p className="text-muted-foreground">No recent results</p>
                  </div>
                )}
              </CardContent>
            </Card>
          </div>

          {/* Pending Payments Section */}
          {currentStudentData.pendingPayments.length > 0 && (
            <Card className="overflow-hidden border-l-4 border-l-amber-500">
              <CardHeader className="bg-amber-50 dark:bg-amber-950/20 border-b">
                <CardTitle className="flex items-center gap-2 text-amber-800 dark:text-amber-200">
                  <AlertTriangle className="w-5 h-5" />
                  Pending Payments
                </CardTitle>
              </CardHeader>
              <CardContent className="pt-6">
                <div className="space-y-3">
                  {currentStudentData.pendingPayments.map((payment) => {
                    const isOverdue = payment.due_date && new Date(payment.due_date) < new Date()
                    return (
                      <div key={payment.id} className={`flex items-center justify-between p-4 rounded-xl border ${
                        isOverdue ? 'bg-red-50 dark:bg-red-950/20 border-red-200 dark:border-red-900/50' : 'bg-muted/50 border-border'
                      }`}>
                        <div>
                          <p className="font-medium">
                            {payment.description || `Fee for ${payment.month}/${payment.year}`}
                          </p>
                          {payment.due_date && (
                            <p className={`text-sm ${isOverdue ? 'text-red-600 dark:text-red-400' : 'text-muted-foreground'}`}>
                              Due: {new Date(payment.due_date).toLocaleDateString('en-IN')}
                              {isOverdue && ' (Overdue!)'}
                            </p>
                          )}
                        </div>
                        <div className="flex items-center gap-4">
                          <span className="text-xl font-bold text-amber-600 dark:text-amber-400">
                            ₹{(payment.amount / 100).toLocaleString()}
                          </span>
                          <Button 
                            className="bg-gradient-to-r from-amber-500 to-orange-500 hover:from-amber-600 hover:to-orange-600"
                            onClick={() => handlePayNow(payment, currentStudentData.student)}
                          >
                            <Wallet className="w-4 h-4 mr-2" />
                            Pay Now
                          </Button>
                        </div>
                      </div>
                    )
                  })}
                </div>
              </CardContent>
            </Card>
          )}
        </>
      )}

      <PaymentConfirmationModal
        open={showConfirmModal && !!selectedPayment}
        paymentLabel={selectedPayment
          ? (selectedPayment.description || `Fee for ${selectedPayment.month}/${selectedPayment.year}`)
          : 'Fee Payment'}
        dueAmountPaise={selectedPayment?.amount || 0}
        studentLabel={selectedPaymentStudent ? (selectedPaymentStudent.full_name || selectedPaymentStudent.email) : undefined}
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
