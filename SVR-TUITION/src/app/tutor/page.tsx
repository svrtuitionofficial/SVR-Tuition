import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { getCurrentUser } from '@/app/auth/actions'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import {
  Users,
  Calendar,
  ClipboardCheck,
  FileText,
  Sparkles,
  ArrowRight,
  MessageSquare,
  BookOpen,
  Clock,
  TrendingUp,
  ListChecks,
  IndianRupee,
  FolderUp,
  UsersRound,
  FileBarChart,
  RadioTower,
  MessageCircleQuestion,
  TriangleAlert,
  CheckCircle2,
} from 'lucide-react'
import { redirect } from 'next/navigation'
import Link from 'next/link'
import dynamic from 'next/dynamic'
import { NotificationBell } from '@/components/ui/NotificationToggle'
import { TodayTuitionScheduleWidget } from '@/components/timings/TodayTuitionScheduleWidget'
import { TodayTimeline, type TodayBatch } from '@/components/tutor-dashboard/TodayTimeline'
import { getTodayIST, getStartOfWeekIST, getISTDateParts, getDaysAgoIST } from '@/lib/date-utils'
import { isPaidLikePaymentStatus } from '@/lib/payment-status'
import { formatRupees } from '@/lib/fee-format'

const DashboardBatchMessage = dynamic(() => import('./DashboardBatchMessage').then(mod => mod.DashboardBatchMessage))

type BatchSchedule = {
  days?: string[]
  time?: string
}

type BatchLite = {
  id: string
  name: string
  subject: string
  schedule: BatchSchedule | null
  is_active: boolean
}

type TutorBatchLinkRaw = {
  batch_id: string
  is_primary: boolean
  batches: BatchLite[] | BatchLite | null
}

type TutorBatchLink = {
  batch_id: string
  is_primary: boolean
  batches: BatchLite | null
}

type AbsentStreak = { name: string; days: number }

function joinNames(names: string[]): string {
  return names.slice(0, 4).join(', ') + (names.length > 4 ? ` +${names.length - 4}` : '')
}

export default async function TutorDashboard() {
  const user = await getCurrentUser()
  const supabase = await createClient()

  if (!supabase || !user) {
    redirect('/login')
  }

  // Use admin client for counting
  const adminClient = createAdminClient()
  const countClient = adminClient ?? supabase

  // Fetch tutor's assigned batches. Use schedule JSON because batches table does not have day_of_week/start_time/end_time columns.
  const { data: batchTutorsData, error: batchTutorError } = await supabase
    .from('batch_tutors')
    .select('batch_id, is_primary, batches:batch_id(id, name, subject, schedule, is_active)')
    .eq('tutor_id', user.id)

  if (batchTutorError) {
    console.error('Failed to load tutor batch links:', batchTutorError)
  }

  // Normalize the batch data - Supabase can return either single object or array depending on relation type
  const batchTutors: TutorBatchLink[] = ((batchTutorsData || []) as TutorBatchLinkRaw[]).map(link => ({
    batch_id: link.batch_id,
    is_primary: link.is_primary,
    batches: Array.isArray(link.batches) ? link.batches[0] ?? null : link.batches
  }))
  const activeBatchLinks = batchTutors.filter((link) => link.batches?.is_active)
  const batchIds = [...new Set(activeBatchLinks.map((link) => link.batch_id))]

  let totalStudents = 0
  let pendingReviews = 0
  let weekAttendance = 0
  let feeCollectedByMe = 0
  let feeDue: string[] = []
  const absentStreaks: AbsentStreak[] = []
  let studentIds: string[] = []

  if (batchIds.length > 0) {
    const [enrollmentResult, reviewsResult, attendanceResult] = await Promise.all([
      countClient.from('enrollments').select('student_id').in('batch_id', batchIds).eq('is_active', true),
      // "Pending review" = no grade, same as the submissions screens: NULL or a legacy empty string.
      countClient
        .from('homework_submissions')
        .select('id, grade, homework:homework_id!inner(batch_id)', { count: 'exact', head: true })
        .or('grade.is.null,grade.eq.')
        .in('homework.batch_id', batchIds),
      countClient.from('attendance').select('id', { count: 'exact', head: true }).in('batch_id', batchIds).gte('date', getStartOfWeekIST()),
    ])

    if (enrollmentResult.error) console.error('Failed to load tutor students:', enrollmentResult.error)
    if (reviewsResult.error) console.error('Failed to load pending reviews:', reviewsResult.error)
    if (attendanceResult.error) console.error('Failed to load weekly attendance stats:', attendanceResult.error)

    studentIds = [...new Set(((enrollmentResult.data || []) as Array<{ student_id: string }>).map((row) => row.student_id))]
    totalStudents = studentIds.length
    pendingReviews = reviewsResult.count || 0
    weekAttendance = attendanceResult.count || 0

    if (studentIds.length > 0) {
      // Digest inputs: this month's fees and the last 3 weeks of attendance for absentee streaks.
      const now = getISTDateParts(new Date())
      const [payResult, recentResult, namesResult] = await Promise.all([
        supabase.from('payments').select('student_id, amount, status, paid_by').in('student_id', studentIds).eq('month', now.month).eq('year', now.year),
        countClient.from('attendance').select('student_id, date, status').in('batch_id', batchIds).gte('date', getDaysAgoIST(21)).order('date', { ascending: false }),
        countClient.from('profiles').select('id, full_name, email').in('id', studentIds),
      ])
      const nameOf = new Map<string, string>(
        ((namesResult.data || []) as Array<{ id: string; full_name: string | null; email: string }>).map((p) => [p.id, p.full_name?.trim() ? p.full_name : p.email])
      )
      const paidSet = new Set<string>()
      for (const p of (payResult.data || []) as Array<{ student_id: string; amount: number | null; status: string | null; paid_by: string | null }>) {
        if (!isPaidLikePaymentStatus(p.status)) continue
        paidSet.add(p.student_id)
        if (p.paid_by === user.id) feeCollectedByMe += Number(p.amount) || 0
      }
      feeDue = studentIds.filter((id) => !paidSet.has(id)).map((id) => nameOf.get(id) || 'Student').sort()

      // Leading run of 'absent' per student over their most recent class dates.
      const byStudent = new Map<string, Array<{ date: string; status: string }>>()
      for (const a of (recentResult.data || []) as Array<{ student_id: string; date: string; status: string }>) {
        const list = byStudent.get(a.student_id) || []
        list.push(a)
        byStudent.set(a.student_id, list)
      }
      for (const [id, rows] of byStudent) {
        const seen = new Set<string>()
        let days = 0
        for (const r of rows) {
          if (seen.has(r.date)) continue
          seen.add(r.date)
          if (r.status === 'absent') days++
          else break
        }
        if (days >= 2) absentStreaks.push({ name: nameOf.get(id) || 'Student', days })
      }
      absentStreaks.sort((a, b) => b.days - a.days)
    }
  }

  // RLS scopes doubts to this tutor's batches; a missing table just reads as 0.
  let openDoubts = 0
  try {
    const { count } = await supabase.from('doubts').select('id', { count: 'exact', head: true }).eq('status', 'open')
    openDoubts = count || 0
  } catch {
    openDoubts = 0
  }

  // Build today's classes from batch schedule JSON in IST.
  const { day, month, year } = getISTDateParts(new Date())
  const istDateObj = new Date(Date.UTC(year, month - 1, day, 12, 0, 0))
  const dayNames = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday']
  const todayName = dayNames[istDateObj.getUTCDay()]
  const todayBatches: TodayBatch[] = activeBatchLinks.flatMap((link) => {
    if (!link.batches) return []

    const schedule = (link.batches.schedule || {}) as BatchSchedule
    const scheduledDays = (schedule.days || []).map((d) => String(d).toLowerCase())

    if (!scheduledDays.includes(todayName)) {
      return []
    }

    return [{
      id: link.batches.id,
      name: link.batches.name,
      subject: link.batches.subject,
      scheduleTime: schedule.time || 'Time TBD',
      batchId: link.batch_id,
    }]
  })

  // Fetch today's tuition timing in IST: centre-wide row first, then this tutor's own batch row.
  const todayDateStr = getTodayIST()
  let todayTiming: any = null
  {
    const { data } = await countClient.from('tuition_timings').select('*').eq('date', todayDateStr).is('batch_id', null).maybeSingle()
    todayTiming = data
    if (!todayTiming && batchIds.length > 0) {
      const { data: own } = await countClient.from('tuition_timings').select('*').eq('date', todayDateStr).in('batch_id', batchIds).limit(1)
      todayTiming = own?.[0] ?? null
    }
  }

  const heroStats = [
    {
      title: "Today's Classes",
      value: todayBatches.length,
      icon: Clock,
      tone: todayBatches.length > 0 ? 'border-indigo-200 bg-indigo-50/60 text-indigo-600 dark:border-indigo-500/40 dark:bg-indigo-500/10 dark:text-indigo-300' : 'border-slate-200 bg-slate-50 text-slate-500 dark:border-slate-700 dark:bg-slate-800/60 dark:text-slate-400',
      sub: todayBatches.length > 0 ? 'Schedule in progress' : 'No classes scheduled',
      href: '/tutor/attendance',
    },
    {
      title: 'Pending Reviews',
      value: pendingReviews,
      icon: FileText,
      tone: pendingReviews > 0 ? 'border-rose-200 bg-rose-50/60 text-rose-600 dark:border-rose-500/40 dark:bg-rose-500/10 dark:text-rose-300' : 'border-emerald-200 bg-emerald-50/60 text-emerald-600 dark:border-emerald-500/40 dark:bg-emerald-500/10 dark:text-emerald-300',
      sub: pendingReviews > 0 ? 'Needs attention' : 'All reviewed',
      href: '/tutor/homework',
    },
  ]

  const stats = [
    {
      title: 'My Batches',
      value: String(activeBatchLinks.length),
      icon: Calendar,
      gradient: 'from-slate-700 to-slate-900 dark:from-slate-200 dark:to-white',
      trend: `${todayBatches.length} today`,
      href: '/tutor/batches',
    },
    {
      title: 'Total Students',
      value: String(totalStudents),
      icon: Users,
      gradient: 'from-sky-500 to-blue-600',
      trend: 'Across assigned batches',
      href: '/tutor/students',
    },
    {
      title: 'Fees Collected',
      value: formatRupees(feeCollectedByMe),
      icon: IndianRupee,
      gradient: 'from-emerald-500 to-green-600',
      trend: `${feeDue.length} student${feeDue.length === 1 ? '' : 's'} due this month`,
      href: '/tutor/fees',
    },
    {
      title: 'Open Doubts',
      value: String(openDoubts),
      icon: MessageCircleQuestion,
      gradient: openDoubts > 0 ? 'from-teal-500 to-cyan-600' : 'from-slate-500 to-slate-600',
      trend: openDoubts > 0 ? 'Students waiting' : 'Queue clear',
      href: '/tutor/doubts',
    },
  ]

  const quickActions = [
    { href: '/tutor/timings', icon: Clock, label: 'Tuition Timings', gradient: 'from-emerald-500 to-teal-600', desc: 'Daily Morning/Evening' },
    { href: '/tutor/attendance', icon: ClipboardCheck, label: 'Attendance Register', gradient: 'from-sky-500 to-blue-600', desc: 'Daily tracking' },
    { href: '/tutor/fees', icon: IndianRupee, label: 'Collect Fees', gradient: 'from-green-500 to-emerald-600', desc: 'Cash / GPay entry' },
    { href: '/tutor/materials', icon: FolderUp, label: 'Class Materials', gradient: 'from-teal-500 to-cyan-600', desc: 'Share notes & PDFs' },
    { href: '/tutor/test-papers/upload', icon: FileText, label: 'Publish Test', gradient: 'from-cyan-500 to-blue-700', desc: 'Share assessments' },
    { href: '/tutor/homework', icon: BookOpen, label: 'Review Homework', gradient: 'from-indigo-500 to-blue-700', desc: 'Grade submissions' },
    { href: '/tutor/chat', icon: MessageSquare, label: 'Student Messages', gradient: 'from-amber-500 to-orange-600', desc: 'Communication' },
    { href: '/tutor/students', icon: UsersRound, label: 'My Students', gradient: 'from-rose-500 to-pink-600', desc: 'Who needs attention' },
    { href: '/tutor/report-cards', icon: FileBarChart, label: 'Report Cards', gradient: 'from-blue-500 to-indigo-600', desc: 'Monthly progress reports' },
    { href: '/tutor/broadcasts', icon: RadioTower, label: 'Broadcasts', gradient: 'from-orange-500 to-amber-600', desc: 'Read receipts' },
    { href: '/tutor/quiz-builder', icon: ListChecks, label: 'Quiz Builder', gradient: 'from-violet-500 to-purple-600', desc: 'Publish timed quizzes' },
    { href: '/tutor/doubts', icon: MessageCircleQuestion, label: 'Doubt Desk', gradient: 'from-teal-500 to-emerald-600', desc: openDoubts > 0 ? `${openDoubts} open` : 'Answer doubts' },
  ]

  const needsNudge = absentStreaks.length > 0 || feeDue.length > 0 || pendingReviews > 0

  const digestRows = [
    {
      href: '/tutor/attendance',
      title: 'Absentee streaks',
      body: absentStreaks.length === 0 ? 'No one absent 2+ classes in a row' : joinNames(absentStreaks.map((s) => `${s.name} (${s.days})`)),
      count: absentStreaks.length,
      tone: absentStreaks.length > 0 ? 'bg-rose-100 text-rose-700 dark:bg-rose-500/20 dark:text-rose-300' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300',
    },
    {
      href: '/tutor/fees',
      title: 'Unpaid fees this month',
      body: feeDue.length === 0 ? 'Everyone has paid' : joinNames(feeDue),
      count: feeDue.length,
      tone: feeDue.length > 0 ? 'bg-amber-100 text-amber-700 dark:bg-amber-500/20 dark:text-amber-300' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300',
    },
    {
      href: '/tutor/homework',
      title: 'Ungraded submissions',
      body: pendingReviews === 0 ? 'Inbox zero' : `${pendingReviews} waiting for marks`,
      count: pendingReviews,
      tone: pendingReviews > 0 ? 'bg-rose-100 text-rose-700 dark:bg-rose-500/20 dark:text-rose-300' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300',
    },
  ]

  return (
    <div className="tutor-dashboard space-y-6 lg:space-y-8">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-slate-50 via-white to-slate-100/70 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950 lg:p-8">
        <div className="absolute -right-14 -top-14 hidden h-44 w-44 rounded-full bg-sky-500/10 blur-3xl lg:block" />
        <div className="absolute -left-10 -bottom-10 hidden h-36 w-36 rounded-full bg-indigo-500/10 blur-3xl lg:block" />
        <div className="relative">
          <div className="mb-3 inline-flex items-center gap-2 rounded-full border border-slate-200 bg-white/80 px-3 py-1 text-xs font-semibold tracking-wide text-slate-600 dark:border-slate-700 dark:bg-slate-900/70 dark:text-slate-300">
            <Sparkles className="h-3.5 w-3.5" />
            Tutor Operations Console
          </div>
          <div className="flex items-center justify-between gap-4">
            <h1 className="text-3xl font-semibold tracking-tight text-slate-900 dark:text-slate-100 lg:text-4xl">
              Welcome back, {user?.full_name?.split(' ')[0] || 'Tutor'}
            </h1>
            <NotificationBell userId={user.id} variant="hero" />
          </div>
          <p className="mt-3 max-w-3xl text-sm text-slate-600 dark:text-slate-300 lg:text-base">
            Monitor your assigned batches, student activity, attendance logs, and pending reviews from a single workspace.
          </p>
        </div>
      </section>

      {activeBatchLinks.length === 0 ? (
        <Card className="border border-amber-200/70 bg-amber-50/70 dark:border-amber-900/40 dark:bg-amber-950/20">
          <CardContent className="p-5 lg:p-6">
            <p className="text-sm font-medium text-amber-800 dark:text-amber-200">No active batches are linked to your tutor account.</p>
            <p className="mt-1 text-sm text-amber-700/90 dark:text-amber-300/90">
              Ask an admin to assign you through the linking center so students and classes appear here.
            </p>
          </CardContent>
        </Card>
      ) : (
        <TodayTimeline batches={todayBatches} pendingReviews={pendingReviews} openDoubts={openDoubts} />
      )}

      {/* Bento: the two numbers a tutor acts on first get the large tiles; the rest stay in the grid. */}
      <div className="grid grid-cols-2 gap-4 lg:gap-6">
        {heroStats.map((s) => (
          <Link key={s.title} href={s.href} className={`flex min-h-[132px] flex-col justify-between rounded-2xl border p-5 transition-all hover:-translate-y-0.5 hover:shadow-md ${s.tone}`}>
            <s.icon className="h-5 w-5" />
            <div>
              <p className="text-3xl font-black tabular-nums text-slate-900 dark:text-slate-100 lg:text-4xl">{s.value}</p>
              <p className="text-sm font-semibold text-slate-800 dark:text-slate-200">{s.title}</p>
              <p className="mt-0.5 text-xs font-semibold">{s.sub}</p>
            </div>
          </Link>
        ))}
      </div>

      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4 lg:gap-6">
        {stats.map((stat) => (
          <Link key={stat.title} href={stat.href} className="block rounded-xl focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring" aria-label={`Open ${stat.title}`}>
            <Card className="group relative h-full overflow-hidden border border-slate-200/70 bg-white/80 shadow-sm transition-all duration-300 hover:-translate-y-0.5 hover:shadow-md dark:border-slate-800 dark:bg-slate-900/70">
              <div className={`absolute right-0 top-0 h-20 w-20 translate-x-6 -translate-y-6 rounded-full bg-gradient-to-br ${stat.gradient} opacity-15`} />
              <CardHeader className="flex flex-row items-center justify-between p-4 pb-2 lg:p-6 lg:pb-2">
                <CardTitle className="text-xs font-medium uppercase tracking-wide text-slate-500 dark:text-slate-400 lg:text-sm">
                  {stat.title}
                </CardTitle>
                <div className={`rounded-xl bg-gradient-to-br ${stat.gradient} p-2.5 shadow-sm`}>
                  <stat.icon className="h-4 w-4 lg:h-5 lg:w-5 text-white" />
                </div>
              </CardHeader>
              <CardContent className="p-4 pt-0 lg:p-6 lg:pt-0">
                <div className="text-2xl font-semibold tabular-nums text-slate-900 dark:text-slate-100 lg:text-3xl">
                  {stat.value}
                </div>
                <p className="mt-1 flex items-center gap-1 text-xs text-slate-500 dark:text-slate-400">
                  <TrendingUp className="w-3 h-3" />
                  {stat.trend}
                </p>
              </CardContent>
            </Card>
          </Link>
        ))}
      </div>

      <TodayTuitionScheduleWidget
        timing={todayTiming}
        role="tutor"
        manageHref="/tutor/timings"
      />

      <Card className="overflow-hidden border border-slate-200/70 bg-white/80 dark:border-slate-800 dark:bg-slate-900/70">
        <CardHeader className="border-b border-slate-200/70 p-5 dark:border-slate-800 lg:p-6">
          <CardTitle className="flex items-center gap-2 text-lg text-slate-900 dark:text-slate-100 lg:text-xl">
            <span className="h-6 w-1.5 rounded-full bg-gradient-to-b from-sky-500 to-indigo-500" />
            Quick Actions
          </CardTitle>
        </CardHeader>
        <CardContent className="grid grid-cols-2 gap-4 p-5 md:grid-cols-3 lg:grid-cols-4 xl:grid-cols-6 lg:p-6">
          {quickActions.map((action) => (
            <Link
              key={action.href}
              href={action.href}
              className="group rounded-2xl border border-slate-200/70 bg-white p-4 text-center transition-all duration-300 hover:-translate-y-0.5 hover:border-slate-300 hover:shadow-md dark:border-slate-700 dark:bg-slate-900 dark:hover:border-slate-600"
            >
              <div className={`mx-auto mb-3 flex h-12 w-12 items-center justify-center rounded-xl bg-gradient-to-br ${action.gradient} transition-transform group-hover:scale-105 lg:h-14 lg:w-14`}>
                <action.icon className="h-6 w-6 text-white lg:h-7 lg:w-7" />
              </div>
              <span className="block text-sm font-medium text-slate-900 dark:text-slate-100 lg:text-base">{action.label}</span>
              <span className="text-xs text-slate-500 dark:text-slate-400">{action.desc}</span>
              <ArrowRight className="mx-auto mt-2 h-4 w-4 text-slate-400 opacity-0 transition-opacity group-hover:opacity-100" />
            </Link>
          ))}
          <DashboardBatchMessage
            batches={activeBatchLinks
              .filter(link => link.batches !== null)
              .map(link => ({
                id: link.batches!.id,
                name: link.batches!.name
              }))
            }
          />
        </CardContent>
      </Card>

      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
        <Card className="overflow-hidden border border-slate-200/70 bg-white/80 dark:border-slate-800 dark:bg-slate-900/70">
          <CardHeader className="flex flex-row items-center justify-between border-b border-slate-200/70 p-5 dark:border-slate-800 lg:p-6">
            <CardTitle className="flex items-center gap-2 text-lg text-slate-900 dark:text-slate-100 lg:text-xl">
              <span className="h-6 w-1.5 rounded-full bg-gradient-to-b from-rose-500 to-red-600" />
              Pending Tasks
            </CardTitle>
            <span className={`rounded-full px-2.5 py-1 text-xs font-medium ${pendingReviews > 0 ? 'bg-rose-100 text-rose-700 dark:bg-rose-900/30 dark:text-rose-300' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-900/30 dark:text-emerald-300'}`}>
              {pendingReviews} pending
            </span>
          </CardHeader>
          <CardContent className="p-5 lg:p-6">
            {pendingReviews > 0 ? (
              <div className="space-y-4">
                <div className="flex items-center gap-4 rounded-2xl border border-rose-200/80 bg-rose-50 p-4 dark:border-rose-900/50 dark:bg-rose-950/20">
                  <div className="rounded-xl bg-rose-500 p-3">
                    <FileText className="w-6 h-6 text-white" />
                  </div>
                  <div className="flex-1">
                    <p className="font-semibold text-rose-900 dark:text-rose-200">{pendingReviews} Homework Submissions</p>
                    <p className="text-sm text-rose-700 dark:text-rose-300">Waiting for your review</p>
                  </div>
                  <Link
                    href="/tutor/homework"
                    className="rounded-xl bg-rose-600 px-4 py-2 text-sm font-medium text-white transition-colors hover:bg-rose-500"
                  >
                    Review Now
                  </Link>
                </div>
                <p className="text-center text-xs text-slate-500 dark:text-slate-400">
                  Student feedback queue is pending.
                </p>
              </div>
            ) : (
              <div className="flex flex-col items-center justify-center py-8 text-center">
                <div className="mb-4 flex h-16 w-16 items-center justify-center rounded-2xl bg-emerald-50 dark:bg-emerald-950/30">
                  <CheckCircle2 className="h-8 w-8 text-emerald-500" />
                </div>
                <p className="font-medium text-emerald-600 dark:text-emerald-400">
                  All caught up!
                </p>
                <p className="mt-1 text-sm text-slate-500 dark:text-slate-400">
                  No pending reviews right now.
                </p>
              </div>
            )}
          </CardContent>
        </Card>

        {/* This Week's Digest: what needs a nudge */}
        <Card className="overflow-hidden border border-slate-200/70 bg-white/80 dark:border-slate-800 dark:bg-slate-900/70">
          <CardHeader className="flex flex-row items-center justify-between border-b border-slate-200/70 p-5 dark:border-slate-800 lg:p-6">
            <div>
              <CardTitle className="flex items-center gap-2 text-lg text-slate-900 dark:text-slate-100 lg:text-xl">
                <span className="h-6 w-1.5 rounded-full bg-gradient-to-b from-amber-500 to-orange-600" />
                This Week&apos;s Digest
              </CardTitle>
              <p className="mt-1 text-xs text-slate-500 dark:text-slate-400">What needs a nudge</p>
            </div>
            <TriangleAlert className={`h-5 w-5 ${needsNudge ? 'text-amber-600' : 'text-slate-400'}`} />
          </CardHeader>
          <CardContent className="space-y-2 p-5 lg:p-6">
            {digestRows.map((row) => (
              <Link key={row.title} href={row.href} className="flex items-center gap-3 rounded-xl bg-slate-50 p-3 transition-colors hover:bg-slate-100 dark:bg-slate-800/60 dark:hover:bg-slate-800">
                <div className="min-w-0 flex-1">
                  <p className="text-sm font-semibold text-slate-900 dark:text-slate-100">{row.title}</p>
                  <p className="line-clamp-2 text-xs text-slate-500 dark:text-slate-400">{row.body}</p>
                </div>
                <span className={`rounded-full px-2.5 py-1 text-xs font-bold ${row.tone}`}>{row.count}</span>
              </Link>
            ))}
          </CardContent>
        </Card>
      </div>

      <Card className="overflow-hidden border border-slate-200/70 bg-white/80 dark:border-slate-800 dark:bg-slate-900/70">
        <CardHeader className="border-b border-slate-200/70 p-5 dark:border-slate-800 lg:p-6">
          <CardTitle className="flex items-center gap-2 text-lg text-slate-900 dark:text-slate-100 lg:text-xl">
            <span className="h-6 w-1.5 rounded-full bg-gradient-to-b from-violet-500 to-indigo-600" />
            Weekly Activity
          </CardTitle>
        </CardHeader>
        <CardContent className="p-5 lg:p-6">
          <div className="grid grid-cols-2 gap-4">
            <div className="rounded-2xl border border-violet-200/70 bg-violet-50 p-4 text-center dark:border-violet-900/40 dark:bg-violet-950/20">
              <ClipboardCheck className="mx-auto mb-2 h-7 w-7 text-violet-500" />
              <p className="text-2xl font-semibold text-violet-700 dark:text-violet-300">{weekAttendance}</p>
              <p className="text-xs text-violet-600 dark:text-violet-400">Attendance Entries</p>
            </div>
            <div className="rounded-2xl border border-indigo-200/70 bg-indigo-50 p-4 text-center dark:border-indigo-900/40 dark:bg-indigo-950/20">
              <Users className="mx-auto mb-2 h-7 w-7 text-indigo-500" />
              <p className="text-2xl font-semibold text-indigo-700 dark:text-indigo-300">{totalStudents}</p>
              <p className="text-xs text-indigo-600 dark:text-indigo-400">Active Students</p>
            </div>
          </div>
        </CardContent>
      </Card>
    </div>
  )
}
