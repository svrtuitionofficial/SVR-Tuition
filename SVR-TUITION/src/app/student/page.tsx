import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { getCurrentUser } from '@/app/auth/actions'
import {
  ClipboardCheck,
  FileText,
  ArrowRight,
  BookOpen,
  MessageSquare,
  TrendingUp,
  Clock,
  Award,
  CalendarCheck2,
  ReceiptText,
  ListChecks,
  MessageCircleQuestion,
  Trophy,
  Users,
  GraduationCap,
  CalendarDays,
  Target,
  FolderOpen,
} from 'lucide-react'
import Link from 'next/link'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { unstable_cache } from 'next/cache'
import dynamic from 'next/dynamic'
import { StudentWelcomeHero } from '@/components/student/StudentWelcomeHero'
import { TodayTuitionScheduleWidget } from '@/components/timings/TodayTuitionScheduleWidget'
import { getTodayIST } from '@/lib/date-utils'
import { isHomeworkOverdue, isHomeworkPending } from '@/lib/homework-status'

const StudentQuickNotificationsPanel = dynamic(() => import('@/components/student/StudentQuickNotificationsPanel').then(mod => mod.StudentQuickNotificationsPanel))

interface StudentDashboardSnapshot {
  enrollments: any[]
  enrolledCount: number
  totalAttendance: number
  presentAttendance: number
  pendingHomeworkCount: number
  pendingHomeworkRows: Array<{
    homework?: { id?: string; title?: string; due_date?: string | null } | null
  }>
  marksData: any[]
  uniqueUpcomingTests: any[]
}

async function fetchStudentDashboardSnapshot(queryClient: any, studentId: string): Promise<StudentDashboardSnapshot> {
  const dateBoundary = getTodayIST()

  const [
    enrollmentsResult,
    attendanceRowsResult,
    marksResult,
  ] = await Promise.all([
    queryClient
      .from('enrollments')
      .select('batch_id, batch:batch_id(id, name, subject, schedule, batch_tutors(tutor_id, profiles(full_name)))', { count: 'planned' })
      .eq('student_id', studentId)
      .eq('is_active', true),
    queryClient
      .from('attendance')
      .select('status')
      .eq('student_id', studentId),
    queryClient
      .from('marks')
      .select('score, exam:exam_id(total_marks)')
      .eq('student_id', studentId),
  ])

  const enrollments = enrollmentsResult.data || []
  const attendanceRows = attendanceRowsResult.data || []
  const enrolledBatchIds = [...new Set(enrollments.map((row: any) => row.batch_id).filter(Boolean))]

  // Fetch all pending/overdue homework for these batches
  let pendingHomeworkRows: StudentDashboardSnapshot['pendingHomeworkRows'] = []
  let pendingHomeworkCount = 0

  if (enrolledBatchIds.length > 0) {
    const [{ data: homeworkData }, { data: submissionsData }] = await Promise.all([
      queryClient
        .from('homework')
        .select('id, title, due_date, homework_type')
        .in('batch_id', enrolledBatchIds)
        .order('due_date', { ascending: true }),
      queryClient
        .from('homework_submissions')
        .select('homework_id')
        .eq('student_id', studentId)
    ])

    const submittedIds = new Set((submissionsData || []).map((s: any) => s.homework_id))
    const today = getTodayIST()

    // Same rule as the Homework list (lib/homework-status): the tile counts pending + overdue.
    const unsubmitted = (homeworkData || []).filter((h: any) => {
      const submitted = submittedIds.has(h.id)
      return isHomeworkPending(submitted, h.due_date, today) || isHomeworkOverdue(submitted, h.due_date, today)
    })

    pendingHomeworkCount = unsubmitted.length
    pendingHomeworkRows = unsubmitted.slice(0, 10).map((h: any) => ({ homework: h }))
  }

  let upcomingTestsQuery = queryClient
    .from('test_papers')
    .select('id, title, test_date, batch_id, student_id')
    .gte('test_date', dateBoundary)
    .order('test_date', { ascending: true })
    .limit(10)

  if (enrolledBatchIds.length > 0) {
    upcomingTestsQuery = upcomingTestsQuery.or(
      `student_id.eq.${studentId},batch_id.in.(${enrolledBatchIds.join(',')})`
    )
  } else {
    upcomingTestsQuery = upcomingTestsQuery.eq('student_id', studentId)
  }

  const { data: upcomingTests } = await upcomingTestsQuery

  const uniqueUpcomingTests = Array.from(
    new Map((upcomingTests || []).map((test: any) => [test.id, test])).values()
  ).slice(0, 5)

  return {
    enrollments,
    enrolledCount: enrollmentsResult.count ?? enrollments.length,
    totalAttendance: attendanceRows.length,
    presentAttendance: attendanceRows.filter((row: { status?: string }) => row.status === 'present' || row.status === 'late').length,
    pendingHomeworkCount,
    pendingHomeworkRows,
    marksData: marksResult.data || [],
    uniqueUpcomingTests,
  }
}

function getCachedStudentDashboardSnapshot(studentId: string) {
  return unstable_cache(
    async () => {
      const adminClient = createAdminClient()
      if (!adminClient) {
        return null
      }

      return fetchStudentDashboardSnapshot(adminClient, studentId)
    },
    [`student-dashboard-snapshot:${studentId}`],
    {
      // Keep dashboard quick to open while allowing frequent refresh.
      revalidate: 90,
    }
  )()
}

const SUBJECT_PILL: Array<{ keys: string[]; cls: string }> = [
  { keys: ['sci', 'phys', 'chem', 'bio'], cls: 'bg-emerald-50 text-emerald-700 border-emerald-200 dark:bg-emerald-500/15 dark:text-emerald-300 dark:border-emerald-500/30' },
  { keys: ['math', 'alg', 'geom', 'calc', 'arith'], cls: 'bg-indigo-50 text-indigo-700 border-indigo-200 dark:bg-indigo-500/15 dark:text-indigo-300 dark:border-indigo-500/30' },
  { keys: ['eng', 'gramm', 'lit'], cls: 'bg-sky-50 text-sky-700 border-sky-200 dark:bg-sky-500/15 dark:text-sky-300 dark:border-sky-500/30' },
  { keys: ['soc', 'hist', 'geog', 'civ', 'econ'], cls: 'bg-amber-50 text-amber-700 border-amber-200 dark:bg-amber-500/15 dark:text-amber-300 dark:border-amber-500/30' },
]

function subjectPill(subject: string): string {
  const s = subject.toLowerCase()
  return SUBJECT_PILL.find((p) => p.keys.some((k) => s.includes(k)))?.cls || 'bg-violet-50 text-violet-700 border-violet-200 dark:bg-violet-500/15 dark:text-violet-300 dark:border-violet-500/30'
}

export default async function StudentDashboard() {
  const user = await getCurrentUser()
  const supabase = await createClient()

  if (!supabase || !user) {
    return (
      <div className="flex items-center justify-center min-h-[50vh]">
        <div className="animate-spin rounded-full h-12 w-12 border-4 border-primary border-t-transparent"></div>
      </div>
    )
  }

  const notificationsPromise = supabase
    .from('notifications')
    .select('*')
    .eq('user_id', user.id)
    .order('created_at', { ascending: false })
    .limit(50)

  const messagesPromise = supabase
    .from('messages')
    .select('*, sender:profiles!sender_id(full_name)')
    .eq('receiver_id', user.id)
    .order('created_at', { ascending: false })
    .limit(50)

  const cachedSnapshot = await getCachedStudentDashboardSnapshot(user.id)
  const dashboardSnapshot = cachedSnapshot ?? await fetchStudentDashboardSnapshot(supabase, user.id)

  const todayIso = getTodayIST()
  const todayTimingPromise = supabase
    .from('tuition_timings')
    .select('*')
    .eq('date', todayIso)
    .is('batch_id', null)
    .maybeSingle()

  // Keep notifications, messages, and timing live while stable blocks are cached.
  const [notificationsResult, messagesResult, todayTimingResult] = await Promise.all([
    notificationsPromise,
    messagesPromise,
    todayTimingPromise
  ])

  const todayTiming = todayTimingResult.data || null

  // Calculate attendance rate
  const totalAttendance = dashboardSnapshot.totalAttendance
  const presentCount = dashboardSnapshot.presentAttendance
  const attendanceRate = totalAttendance > 0 ? Math.round((presentCount / totalAttendance) * 100) : 0

  // Calculate average score
  const marksData = dashboardSnapshot.marksData
  const totalObtained = marksData.reduce((sum: number, m: any) => sum + (m.score || 0), 0)
  const totalPossible = marksData.reduce((sum: number, m: any) => sum + (m.exam?.total_marks || 0), 0)
  const avgScore = totalPossible > 0 ? Math.round((totalObtained / totalPossible) * 100) : 0

  // Filter today's classes (IST weekday: a server a day off must not show another day's classes).
  const dayNames = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday']
  const todayName = dayNames[new Date(`${todayIso}T12:00:00Z`).getUTCDay()]
  const todayClasses = (dashboardSnapshot.enrollments || [])
    .map((enrollment: any) => {
      const batch = enrollment.batch
      if (!batch) return null

      const schedule = (batch.schedule || {}) as { days?: string[]; time?: string }
      const scheduledDays = (schedule.days || []).map((day) => String(day).toLowerCase())
      if (!scheduledDays.includes(todayName)) return null

      return {
        ...batch,
        schedule_time: schedule.time || 'Time TBD',
        tutor: batch.batch_tutors?.[0]?.profiles || null,
      }
    })
    .filter(Boolean)

  const startOfToday = new Date()
  startOfToday.setHours(0, 0, 0, 0)

  const parseDateValue = (dateValue: string) => {
    if (/^\d{4}-\d{2}-\d{2}$/.test(dateValue)) {
      const [year, month, day] = dateValue.split('-').map(Number)
      return new Date(year, month - 1, day)
    }

    return new Date(dateValue)
  }

  const getDueSortKey = (dateValue: string) => {
    const dueDate = parseDateValue(dateValue)
    dueDate.setHours(0, 0, 0, 0)
    return dueDate.getTime()
  }

  const getDueLabel = (dateValue: string) => {
    const diffMs = getDueSortKey(dateValue) - startOfToday.getTime()
    const diffDays = Math.round(diffMs / (1000 * 60 * 60 * 24))

    if (diffDays <= 0) return 'today'
    if (diffDays === 1) return 'tomorrow'
    return `in ${diffDays} days`
  }

  const uniqueUpcomingTests = dashboardSnapshot.uniqueUpcomingTests
  const pendingHomeworkCount = dashboardSnapshot.pendingHomeworkCount
  const enrolledCount = dashboardSnapshot.enrolledCount
  const pendingHomeworkRows = dashboardSnapshot.pendingHomeworkRows

  const stats = [
    {
      title: 'Enrolled Batches',
      value: enrolledCount,
      icon: Users,
      gradient: 'from-blue-500 to-cyan-500',
      shadowColor: 'shadow-blue-500/20',
      trend: `+${enrolledCount} active batches`,
      badge: 'Active',
      badgeClass: 'bg-blue-50 text-blue-700 border-blue-200/80 dark:bg-blue-950/60 dark:text-blue-300 dark:border-blue-800/60',
    },
    {
      title: 'Attendance Rate',
      value: `${attendanceRate}%`,
      icon: ClipboardCheck,
      gradient: attendanceRate >= 75 ? 'from-emerald-500 to-teal-500' : 'from-amber-500 to-orange-500',
      shadowColor: attendanceRate >= 75 ? 'shadow-emerald-500/20' : 'shadow-amber-500/20',
      trend: `${presentCount}/${totalAttendance} sessions attended`,
      href: '/student/attendance',
      badge: attendanceRate >= 75 ? 'Target Met' : 'Needs Focus',
      badgeClass: attendanceRate >= 75 ? 'bg-emerald-50 text-emerald-700 border-emerald-200/80 dark:bg-emerald-950/60 dark:text-emerald-300 dark:border-emerald-800/60' : 'bg-amber-50 text-amber-700 border-amber-200/80 dark:bg-amber-950/60 dark:text-amber-300 dark:border-amber-800/60',
    },
    {
      title: 'Pending Homework',
      value: pendingHomeworkCount,
      icon: BookOpen,
      gradient: pendingHomeworkCount > 0 ? 'from-amber-500 to-orange-500' : 'from-emerald-500 to-teal-500',
      shadowColor: pendingHomeworkCount > 0 ? 'shadow-amber-500/20' : 'shadow-emerald-500/20',
      trend: pendingHomeworkCount > 0 ? 'Submit soon!' : 'All caught up! 🎉',
      href: '/student/homework',
      badge: pendingHomeworkCount > 0 ? `${pendingHomeworkCount} Due` : 'Cleared',
      badgeClass: pendingHomeworkCount > 0 ? 'bg-amber-50 text-amber-700 border-amber-200/80 dark:bg-amber-950/60 dark:text-amber-300 dark:border-amber-800/60' : 'bg-emerald-50 text-emerald-700 border-emerald-200/80 dark:bg-emerald-950/60 dark:text-emerald-300 dark:border-emerald-800/60',
    },
    {
      title: 'Average Score',
      value: `${avgScore}%`,
      icon: Trophy,
      gradient: avgScore >= 75 ? 'from-emerald-500 to-teal-500' : avgScore >= 60 ? 'from-blue-500 to-indigo-500' : 'from-rose-500 to-pink-500',
      shadowColor: avgScore >= 60 ? 'shadow-blue-500/20' : 'shadow-rose-500/20',
      trend: marksData.length > 0 ? `${marksData.length} tests evaluated` : 'No tests yet',
      href: '/student/results',
      badge: avgScore >= 85 ? 'Grade A+' : avgScore >= 70 ? 'Grade A' : avgScore >= 55 ? 'Grade B' : 'Review',
      badgeClass: avgScore >= 70 ? 'bg-indigo-50 text-indigo-700 border-indigo-200/80 dark:bg-indigo-950/60 dark:text-indigo-300 dark:border-indigo-800/60' : 'bg-amber-50 text-amber-700 border-amber-200/80 dark:bg-amber-950/60 dark:text-amber-300 dark:border-amber-800/60',
    },
  ]

  const okBadge = 'bg-emerald-50 text-emerald-700 border-emerald-200/80 dark:bg-emerald-950/60 dark:text-emerald-300 dark:border-emerald-800/60'
  const warnBadge = 'bg-amber-50 text-amber-700 border-amber-200/80 dark:bg-amber-950/60 dark:text-amber-300 dark:border-amber-800/60'
  const infoBadge = 'bg-sky-50 text-sky-700 border-sky-200/80 dark:bg-sky-950/60 dark:text-sky-300 dark:border-sky-800/60'
  const indigoBadge = 'bg-indigo-50 text-indigo-700 border-indigo-200/80 dark:bg-indigo-950/60 dark:text-indigo-300 dark:border-indigo-800/60'
  const violetBadge = 'bg-violet-50 text-violet-700 border-violet-200/80 dark:bg-violet-950/60 dark:text-violet-300 dark:border-violet-800/60'

  const quickActions = [
    { href: '/student/attendance', icon: CalendarCheck2, label: 'Attendance', gradient: 'from-emerald-400 via-emerald-500 to-teal-600', ringColor: 'ring-emerald-100 dark:ring-emerald-950/60', shadowColor: 'shadow-emerald-500/25', badge: `${attendanceRate}%`, badgeColor: attendanceRate >= 75 ? okBadge : warnBadge, dotColor: attendanceRate >= 75 ? 'bg-emerald-500' : 'bg-amber-500' },
    { href: '/student/homework', icon: BookOpen, label: 'Homework', gradient: 'from-amber-400 via-amber-500 to-orange-600', ringColor: 'ring-amber-100 dark:ring-amber-950/60', shadowColor: 'shadow-amber-500/25', badge: pendingHomeworkCount > 0 ? `${pendingHomeworkCount} Due` : 'All Clear', badgeColor: pendingHomeworkCount > 0 ? warnBadge : okBadge, dotColor: pendingHomeworkCount > 0 ? 'bg-amber-500' : 'bg-emerald-500' },
    { href: '/student/quizzes', icon: ListChecks, label: 'Quizzes', gradient: 'from-violet-500 via-violet-600 to-purple-700', ringColor: 'ring-violet-100 dark:ring-violet-950/60', shadowColor: 'shadow-violet-500/25', badge: 'Timed MCQ', badgeColor: violetBadge, dotColor: 'bg-violet-500' },
    { href: '/student/doubts', icon: MessageCircleQuestion, label: 'Ask a Doubt', gradient: 'from-teal-400 via-teal-500 to-cyan-600', ringColor: 'ring-teal-100 dark:ring-teal-950/60', shadowColor: 'shadow-teal-500/25', badge: 'Tutor Replies', badgeColor: infoBadge, dotColor: 'bg-teal-500' },
    { href: '/student/payments', icon: ReceiptText, label: 'Fee Status', gradient: 'from-indigo-500 via-purple-600 to-violet-700', ringColor: 'ring-indigo-100 dark:ring-indigo-950/60', shadowColor: 'shadow-indigo-500/25', badge: 'Receipts', badgeColor: indigoBadge, dotColor: 'bg-indigo-500' },
    { href: '/student/test-papers', icon: FileText, label: 'Test Papers', gradient: 'from-cyan-400 via-cyan-500 to-sky-600', ringColor: 'ring-cyan-100 dark:ring-cyan-950/60', shadowColor: 'shadow-cyan-500/25', badge: 'Practice', badgeColor: infoBadge, dotColor: 'bg-cyan-500' },
    { href: '/student/results', icon: Award, label: 'Results', gradient: 'from-purple-500 via-fuchsia-600 to-pink-600', ringColor: 'ring-purple-100 dark:ring-purple-950/60', shadowColor: 'shadow-purple-500/25', badge: marksData.length > 0 ? `${avgScore}% Avg` : 'Pending', badgeColor: marksData.length > 0 && avgScore >= 60 ? okBadge : warnBadge, dotColor: avgScore >= 60 ? 'bg-emerald-500' : 'bg-amber-500' },
    { href: '/student/calendar', icon: CalendarDays, label: 'Calendar', gradient: 'from-sky-400 via-blue-500 to-indigo-600', ringColor: 'ring-sky-100 dark:ring-sky-950/60', shadowColor: 'shadow-sky-500/25', badge: todayClasses.length > 0 ? `${todayClasses.length} today` : 'Schedule', badgeColor: infoBadge, dotColor: 'bg-sky-500' },
    { href: '/student/chat', icon: MessageSquare, label: 'Faculty Chat', gradient: 'from-rose-400 via-rose-500 to-pink-600', ringColor: 'ring-rose-100 dark:ring-rose-950/60', shadowColor: 'shadow-rose-500/25', badge: 'Ask Doubts', badgeColor: 'bg-rose-50 text-rose-700 border-rose-200/80 dark:bg-rose-950/60 dark:text-rose-300 dark:border-rose-800/60', dotColor: 'bg-rose-500' },
    { href: '/student/materials', icon: FolderOpen, label: 'Class Materials', gradient: 'from-slate-500 via-slate-600 to-slate-800', ringColor: 'ring-slate-100 dark:ring-slate-800/60', shadowColor: 'shadow-slate-500/25', badge: 'Notes & PDFs', badgeColor: 'bg-slate-50 text-slate-700 border-slate-200/80 dark:bg-slate-800/60 dark:text-slate-300 dark:border-slate-700/60', dotColor: 'bg-slate-500' },
  ]

  const upcomingHomeworkDue = pendingHomeworkRows
    .map((row) => row.homework)
    .filter(
      (homework): homework is { id: string; title?: string; due_date: string } =>
        Boolean(homework?.id && homework?.due_date)
    )
    .filter((homework) => getDueSortKey(homework.due_date) >= startOfToday.getTime())
    .sort((a, b) => getDueSortKey(a.due_date) - getDueSortKey(b.due_date))

  const dueNotifications = [
    ...upcomingHomeworkDue.map((homework) => {
      const dueLabel = getDueLabel(homework.due_date)

      return {
        id: `due-homework-${homework.id}`,
        title: dueLabel === 'tomorrow' ? 'Tomorrow homework due' : 'Homework due soon',
        message: `${homework.title || 'Homework'} is due ${dueLabel}`,
        created_at: homework.due_date,
        link: '/student/homework',
        kind: 'homework-due',
      }
    }),
    ...uniqueUpcomingTests
      .filter((test: any) => Boolean(test?.test_date))
      .sort((a: any, b: any) => getDueSortKey(a.test_date) - getDueSortKey(b.test_date))
      .slice(0, 3)
      .map((test: any) => {
        const dueLabel = getDueLabel(test.test_date)

        return {
          id: `due-test-${test.id}`,
          title: dueLabel === 'tomorrow' ? 'Tomorrow test' : 'Upcoming test',
          message: `${test.title || 'Test paper'} is scheduled ${dueLabel}`,
          created_at: test.test_date,
          link: '/student/test-papers',
          kind: 'test-due',
        }
      }),
  ]

  const recentNotifications = (notificationsResult.data || []).map((n: any) => ({
    id: n.id,
    title: n.title,
    message: n.message,
    created_at: n.created_at,
    link: n.link,
    kind: 'announcement',
    is_read: n.read ?? n.is_read,
  }))
  const recentMessages = (messagesResult.data || []).map((msg: any) => ({
    id: `msg-${msg.id}`,
    // `sender:profiles!sender_id(full_name)` can be null under RLS: never claim a sender we do not have.
    title: msg.sender?.full_name ? `Message from ${msg.sender.full_name}` : 'New message',
    message: msg.text,
    created_at: msg.created_at,
    link: msg.sender_id ? `/student/chat/${msg.sender_id}` : '/student/chat',
    kind: 'message',
    is_read: msg.is_read
  }))

  const unreadCount = recentNotifications.filter((n: any) => !n.is_read).length + recentMessages.filter((m: any) => m.is_read !== true).length

  const upcomingTask = (() => {
    const nextHw = upcomingHomeworkDue[0]
    const nextTest = uniqueUpcomingTests[0]

    if (nextHw && (!nextTest || getDueSortKey(nextHw.due_date) <= getDueSortKey(nextTest.test_date))) {
      return {
        title: nextHw.title || 'Homework',
        dueLabel: getDueLabel(nextHw.due_date),
        kind: 'homework' as const,
      }
    }

    if (nextTest) {
      return {
        title: nextTest.title || 'Test paper',
        dueLabel: getDueLabel(nextTest.test_date),
        kind: 'test' as const,
      }
    }

    return null
  })()

  const quickNotifications = [...dueNotifications, ...recentNotifications, ...recentMessages]
    .sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime())

  const good = attendanceRate >= 75 && avgScore >= 60
  const needsScoreFocus = attendanceRate >= 75 && avgScore < 60
  const performance = good
    ? {
        message: 'Academic Excellence: Outstanding consistency and test performance! Keep up the brilliant momentum! 🌟',
        cls: 'bg-emerald-50 border-emerald-200 text-emerald-800 dark:bg-emerald-500/15 dark:border-emerald-500/30 dark:text-emerald-300',
        Icon: Award,
      }
    : needsScoreFocus
      ? {
          message: 'Growth Mindset: Great attendance record! Focus on reviewing test answers and asking doubts to boost your scores. 📈',
          cls: 'bg-blue-50 border-blue-200 text-blue-800 dark:bg-blue-500/15 dark:border-blue-500/30 dark:text-blue-300',
          Icon: TrendingUp,
        }
      : {
          message: 'Attendance Priority: Regular attendance is key to mastering subjects. Aim to attend every upcoming class! 💪',
          cls: 'bg-amber-50 border-amber-200 text-amber-800 dark:bg-amber-500/15 dark:border-amber-500/30 dark:text-amber-300',
          Icon: Target,
        }

  return (
    <div className="space-y-6 lg:space-y-8">
      {/* Welcome Header */}
      <StudentWelcomeHero
        user={user}
        todayTiming={todayTiming}
        pendingHomeworkCount={pendingHomeworkCount}
        upcomingTask={upcomingTask}
        unreadCount={unreadCount}
      />

      {/* Stats Grid */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4 lg:gap-6">
        {stats.map((stat) => {
          const card = (
            <Card className={`group relative overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs hover:shadow-xl dark:hover:shadow-indigo-500/5 transition-all duration-300 hover:-translate-y-1 h-full ${stat.href ? 'cursor-pointer' : ''}`}>
              <div className={`absolute -right-6 -top-6 w-28 h-28 rounded-full bg-gradient-to-br ${stat.gradient} opacity-10 group-hover:opacity-20 blur-xl transition-opacity`} />
              <CardHeader className="flex flex-row items-start justify-between pb-2 p-4 lg:p-6 lg:pb-2 relative z-10 gap-2">
                <div className={`p-2.5 rounded-2xl bg-gradient-to-br ${stat.gradient} shadow-md ${stat.shadowColor} group-hover:scale-105 transition-transform`}>
                  <stat.icon className="h-4 w-4 lg:h-5 lg:w-5 text-white" />
                </div>
                <span className={`inline-flex items-center rounded-full border px-2 py-0.5 text-[10px] font-bold ${stat.badgeClass}`}>{stat.badge}</span>
              </CardHeader>
              <CardContent className="p-4 pt-0 lg:p-6 lg:pt-0 relative z-10">
                <div className="text-2xl lg:text-3xl font-black tracking-tight text-slate-900 dark:text-slate-100">
                  {stat.value}
                </div>
                <CardTitle className="text-xs lg:text-sm font-semibold text-slate-500 dark:text-slate-400">
                  {stat.title}
                </CardTitle>
                <p className="text-xs font-medium text-slate-500 dark:text-slate-400 mt-1 flex items-center gap-1.5">
                  <TrendingUp className="w-3.5 h-3.5 text-indigo-500" />
                  {stat.trend}
                </p>
              </CardContent>
            </Card>
          )

          if (stat.href) {
            return (
              <Link
                key={stat.title}
                href={stat.href}
                prefetch
                className="block rounded-3xl focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2"
                aria-label={`Open ${stat.title}`}
              >
                {card}
              </Link>
            )
          }

          return (
            <div key={stat.title}>
              {card}
            </div>
          )
        })}
      </div>

      {/* Today's Tuition Schedule Widget */}
      <TodayTuitionScheduleWidget
        timing={todayTiming}
        role="student"
        manageHref="/student/calendar"
      />

      {/* Quick Actions */}
      <Card className="overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs">
        <CardHeader className="flex flex-row items-center justify-between border-b border-slate-100 p-4 sm:p-5 dark:border-slate-800/80">
          <CardTitle className="flex items-center gap-2 text-base sm:text-lg font-bold text-slate-900 dark:text-slate-100">
            <span className="h-5 w-1.5 rounded-full bg-gradient-to-b from-blue-600 via-indigo-600 to-purple-600" />
            Quick Actions
          </CardTitle>
          <span className="rounded-full bg-indigo-50 px-2.5 py-0.5 text-xs font-bold text-indigo-700 border border-indigo-200/60 dark:border-indigo-800/60 dark:bg-indigo-950/60 dark:text-indigo-300">
            {quickActions.length} Shortcuts
          </span>
        </CardHeader>
        <CardContent className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-5 gap-3.5 p-3.5 sm:gap-5 sm:p-6">
          {quickActions.map((action) => (
            <Link
              key={action.href}
              href={action.href}
              prefetch
              aria-label={`${action.label}, ${action.badge}`}
              className="group relative flex flex-col items-center justify-center overflow-hidden rounded-2xl sm:rounded-3xl border border-slate-200/80 bg-white/95 p-4 sm:p-6 text-center shadow-xs transition-all duration-300 hover:-translate-y-1 hover:border-indigo-300 hover:bg-white hover:shadow-lg dark:border-slate-800/90 dark:bg-slate-900/90 dark:hover:border-indigo-700"
            >
              <div
                aria-hidden="true"
                className={`pointer-events-none absolute -right-6 -top-6 h-28 w-28 rounded-full bg-gradient-to-br ${action.gradient} opacity-10 blur-xl transition-opacity duration-300 group-hover:opacity-35`}
              />

              {action.badge && (
                <div className="absolute right-2.5 top-2.5 z-10 sm:right-3.5 sm:top-3.5">
                  <span className={`inline-flex items-center gap-1 rounded-full px-2 py-0.5 sm:px-2.5 sm:py-1 text-[10px] sm:text-xs font-bold border shadow-2xs backdrop-blur-sm ${action.badgeColor}`}>
                    {action.dotColor && <span className={`h-1.5 w-1.5 rounded-full ${action.dotColor} animate-pulse`} />}
                    {action.badge}
                  </span>
                </div>
              )}

              <div className="relative my-1.5 sm:my-2 mt-6 flex items-center justify-center">
                <div
                  className={`flex h-13 w-13 sm:h-16 sm:w-16 items-center justify-center rounded-2xl bg-gradient-to-br ${action.gradient} text-white shadow-lg ${action.shadowColor} ring-4 ${action.ringColor} transition-transform duration-300 group-hover:scale-110 group-hover:rotate-1`}
                >
                  <action.icon className="h-6 w-6 sm:h-8 sm:w-8 stroke-[2.2] drop-shadow-xs" />
                </div>
              </div>

              <span className="mt-2 text-xs sm:text-sm md:text-base font-extrabold text-slate-900 transition-colors group-hover:text-indigo-600 dark:text-slate-100 dark:group-hover:text-indigo-400">
                {action.label}
              </span>
            </Link>
          ))}
        </CardContent>
      </Card>

      {/* Today's Classes */}
      <Card className="overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs">
        <CardHeader className="flex flex-row items-center justify-between gap-2 border-b border-slate-100 p-4 sm:p-5 dark:border-slate-800/80">
          <CardTitle className="flex items-center gap-2 text-base sm:text-lg font-bold text-slate-900 dark:text-slate-100">
            <span className="h-5 w-1.5 rounded-full bg-gradient-to-b from-emerald-500 to-teal-500" />
            Today&apos;s Classes{todayClasses.length > 0 ? ` (${todayClasses.length})` : ''}
          </CardTitle>
          {todayClasses.length > 0 && (
            <Link href="/student/calendar" className="inline-flex items-center gap-1 text-xs font-bold text-emerald-600 dark:text-emerald-400 hover:underline">
              Full Schedule <ArrowRight className="w-3.5 h-3.5" />
            </Link>
          )}
        </CardHeader>
        <CardContent className="p-4 sm:p-5">
          {todayClasses.length > 0 ? (
            <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-3">
              {todayClasses.map((batch: any) => (
                <div key={batch.id} className="flex items-center gap-3 p-3.5 rounded-2xl bg-emerald-50/60 dark:bg-emerald-500/5 border border-emerald-200 dark:border-emerald-500/25">
                  <div className="w-11 h-11 rounded-2xl bg-emerald-100 dark:bg-emerald-500/20 text-emerald-600 dark:text-emerald-400 flex items-center justify-center shrink-0">
                    <GraduationCap className="h-5 w-5" />
                  </div>
                  <div className="min-w-0 flex-1">
                    <div className="flex items-center justify-between gap-2">
                      <p className="font-extrabold text-sm truncate text-slate-900 dark:text-slate-100">{batch.name}</p>
                      {batch.subject && <span className={`shrink-0 rounded-full border px-2 py-0.5 text-[10px] font-extrabold ${subjectPill(String(batch.subject))}`}>{batch.subject}</span>}
                    </div>
                    <p className="text-xs text-muted-foreground mt-0.5 flex items-center gap-1 flex-wrap">
                      <Clock className="h-3 w-3" />
                      {batch.schedule_time}
                      {batch.tutor?.full_name && (
                        <>
                          <span>•</span>
                          <span className="font-bold text-emerald-600 dark:text-emerald-400">with {batch.tutor.full_name}</span>
                        </>
                      )}
                    </p>
                  </div>
                </div>
              ))}
            </div>
          ) : (
            <div className="flex flex-col items-center justify-center py-6 text-center">
              <div className="w-15 h-15 rounded-[20px] bg-emerald-50 dark:bg-emerald-950/40 border border-emerald-200 dark:border-emerald-500/30 text-emerald-600 dark:text-emerald-400 flex items-center justify-center mb-4 shadow-sm">
                <CalendarDays className="w-7 h-7" />
              </div>
              <p className="font-extrabold text-slate-800 dark:text-slate-200">No Classes Scheduled Today</p>
              <p className="text-xs text-slate-500 dark:text-slate-400 mt-1 max-w-xs">You are all clear! Great time to revise topics or take a timed practice quiz.</p>
              <Link
                href="/student/quizzes"
                className="mt-4 inline-flex items-center gap-1.5 rounded-xl bg-violet-600 hover:bg-violet-700 px-4 py-2 text-xs font-bold text-white shadow-md shadow-violet-500/25 transition-colors"
              >
                <ListChecks className="w-3.5 h-3.5" /> Practice Quizzes &amp; MCQs
              </Link>
            </div>
          )}
        </CardContent>
      </Card>

      {/* Two Column Layout */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6 content-auto">
        {/* Quick Notifications */}
        <Card className="overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs">
          <CardHeader className="flex flex-row items-center justify-between border-b border-slate-100 p-4 sm:p-5 dark:border-slate-800/80">
            <CardTitle className="flex items-center gap-2 text-base sm:text-lg font-bold text-slate-900 dark:text-slate-100">
              <span className="h-5 w-1.5 rounded-full bg-gradient-to-b from-blue-600 via-indigo-600 to-purple-600" />
              Quick Notifications
            </CardTitle>
            <span className="rounded-full bg-indigo-50 px-2.5 py-0.5 text-xs font-bold text-indigo-700 border border-indigo-200/60 dark:border-indigo-800/60 dark:bg-indigo-950/60 dark:text-indigo-300">
              {quickNotifications.length} items
            </span>
          </CardHeader>
          <CardContent className="p-4 sm:p-5">
            <StudentQuickNotificationsPanel notifications={quickNotifications} />
          </CardContent>
        </Card>

        {/* Academic Performance */}
        {(totalAttendance > 0 || marksData.length > 0) && (
          <Card className="overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs">
            <CardHeader className="flex flex-row items-center justify-between gap-2 p-4 sm:p-5 border-b border-slate-100 dark:border-slate-800/80">
              <CardTitle className="text-base sm:text-lg font-bold flex items-center gap-2 text-slate-900 dark:text-slate-100">
                <span className="h-5 w-1.5 rounded-full bg-gradient-to-b from-purple-500 to-pink-500" />
                Academic Performance
              </CardTitle>
              <Link href="/student/results" className="inline-flex items-center gap-1 text-xs font-bold text-purple-600 dark:text-purple-400 hover:underline">
                Detailed Report <ArrowRight className="w-3.5 h-3.5" />
              </Link>
            </CardHeader>
            <CardContent className="p-4 sm:p-5">
              <div className="space-y-4">
                {[
                  { label: 'Attendance Rate', value: attendanceRate, cls: attendanceRate >= 75 ? 'emerald' : 'amber' },
                  { label: 'Average Score', value: avgScore, cls: avgScore >= 75 ? 'emerald' : avgScore >= 60 ? 'blue' : 'rose' },
                ].map((row) => (
                  <div key={row.label}>
                    <div className="flex justify-between items-center text-sm mb-1.5">
                      <span className="text-xs font-bold text-slate-700 dark:text-slate-300">{row.label}</span>
                      <span className={`text-[11px] font-extrabold rounded-full px-2 py-0.5 border ${
                        row.cls === 'emerald' ? 'bg-emerald-50 text-emerald-700 border-emerald-200 dark:bg-emerald-500/15 dark:text-emerald-300 dark:border-emerald-500/30'
                          : row.cls === 'blue' ? 'bg-blue-50 text-blue-700 border-blue-200 dark:bg-blue-500/15 dark:text-blue-300 dark:border-blue-500/30'
                          : row.cls === 'amber' ? 'bg-amber-50 text-amber-700 border-amber-200 dark:bg-amber-500/15 dark:text-amber-300 dark:border-amber-500/30'
                          : 'bg-rose-50 text-rose-700 border-rose-200 dark:bg-rose-500/15 dark:text-rose-300 dark:border-rose-500/30'
                      }`}>{row.value}%</span>
                    </div>
                    <div className="h-2.5 bg-muted rounded-full overflow-hidden">
                      <div
                        className={`h-full rounded-full transition-all duration-500 ${row.cls === 'emerald' ? 'bg-emerald-500' : row.cls === 'blue' ? 'bg-blue-500' : row.cls === 'amber' ? 'bg-amber-500' : 'bg-rose-500'}`}
                        style={{ width: `${Math.min(row.value, 100)}%` }}
                      />
                    </div>
                  </div>
                ))}
                <div className={`flex items-center gap-3 rounded-2xl border p-3.5 ${performance.cls}`}>
                  <performance.Icon className="w-5 h-5 shrink-0" />
                  <p className="text-xs font-bold leading-relaxed">{performance.message}</p>
                </div>
              </div>
            </CardContent>
          </Card>
        )}
      </div>

    </div>
  )
}
