import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { getCurrentUser } from '@/app/auth/actions'
import { Calendar, ClipboardCheck, FileText, BarChart3, Sparkles, ArrowRight, BookOpen, MessageSquare, TrendingUp, Clock, Award, CalendarCheck2, ReceiptText } from 'lucide-react'
import Link from 'next/link'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { unstable_cache } from 'next/cache'
import { NotificationBell } from '@/components/ui/NotificationToggle'
import dynamic from 'next/dynamic'
import { StudentWelcomeHero } from '@/components/student/StudentWelcomeHero'
import { TodayTuitionScheduleWidget } from '@/components/timings/TodayTuitionScheduleWidget'
import { getTodayIST } from '@/lib/date-utils'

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

    const unsubmitted = (homeworkData || []).filter((h: any) => {
      const isSubmitted = submittedIds.has(h.id)
      if (isSubmitted) return false

      if (h.homework_type === 'study') {
        // Study tasks are only "pending" on the dashboard if they are not past due
        return !h.due_date || h.due_date >= today
      }

      // Write tasks are always pending until submitted
      return true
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

  const messagesPromise = supabase
    .from('messages')
    .select('*, sender:profiles!sender_id(full_name)')
    .eq('receiver_id', user.id)
    .order('created_at', { ascending: false })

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

  // Filter today's classes
  const today = new Date()
  const dayNames = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday']
  const todayName = dayNames[today.getDay()]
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
      icon: Calendar,
      gradient: 'from-blue-500 to-cyan-500',
      shadowColor: 'shadow-blue-500/20',
      trend: '+' + enrolledCount + ' active',
    },
    {
      title: 'Attendance Rate',
      value: `${attendanceRate}%`,
      icon: ClipboardCheck,
      gradient: attendanceRate >= 75 ? 'from-emerald-500 to-teal-500' : 'from-amber-500 to-orange-500',
      shadowColor: attendanceRate >= 75 ? 'shadow-emerald-500/20' : 'shadow-amber-500/20',
      trend: `${presentCount}/${totalAttendance} days`,
      href: '/student/attendance',
    },
    {
      title: 'Pending Homework',
      value: pendingHomeworkCount,
      icon: FileText,
      gradient: pendingHomeworkCount > 0 ? 'from-amber-500 to-orange-500' : 'from-emerald-500 to-teal-500',
      shadowColor: pendingHomeworkCount > 0 ? 'shadow-amber-500/20' : 'shadow-emerald-500/20',
      trend: pendingHomeworkCount > 0 ? 'Submit soon!' : 'All done! 🎉',
    },
    {
      title: 'Average Score',
      value: `${avgScore}%`,
      icon: BarChart3,
      gradient: avgScore >= 60 ? 'from-blue-500 to-indigo-500' : 'from-rose-500 to-pink-500',
      shadowColor: avgScore >= 60 ? 'shadow-blue-500/20' : 'shadow-rose-500/20',
      trend: marksData.length > 0 ? `${marksData.length} tests` : 'No tests yet',
    },
  ]

  const quickActions = [
    {
      href: '/student/attendance',
      icon: CalendarCheck2,
      label: 'View Attendance',
      gradient: 'from-emerald-400 via-emerald-500 to-teal-600',
      ringColor: 'ring-emerald-100 dark:ring-emerald-950/60',
      shadowColor: 'shadow-emerald-500/25',
      badge: `${attendanceRate}%`,
      badgeColor:
        attendanceRate >= 75
          ? 'bg-emerald-50 text-emerald-700 border-emerald-200/80 dark:bg-emerald-950/60 dark:text-emerald-300 dark:border-emerald-800/60'
          : 'bg-amber-50 text-amber-700 border-amber-200/80 dark:bg-amber-950/60 dark:text-amber-300 dark:border-amber-800/60',
      dotColor: attendanceRate >= 75 ? 'bg-emerald-500' : 'bg-amber-500',
    },
    {
      href: '/student/payments',
      icon: ReceiptText,
      label: 'Fee Status',
      gradient: 'from-indigo-500 via-purple-600 to-violet-700',
      ringColor: 'ring-indigo-100 dark:ring-indigo-950/60',
      shadowColor: 'shadow-indigo-500/25',
      badge: 'Receipts',
      badgeColor:
        'bg-indigo-50 text-indigo-700 border-indigo-200/80 dark:bg-indigo-950/60 dark:text-indigo-300 dark:border-indigo-800/60',
      dotColor: 'bg-indigo-500',
    },
  ]

  const upcomingHomeworkDue = pendingHomeworkRows
    .map((row) => row.homework)
    .filter(
      (homework): homework is { id: string; title?: string; due_date: string } =>
        Boolean(homework?.id && homework?.due_date)
    )
    .filter((homework) => getDueSortKey(homework.due_date) >= startOfToday.getTime())
    .sort((a, b) => getDueSortKey(a.due_date) - getDueSortKey(b.due_date))
    .slice(0, 3)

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

  const recentNotifications = notificationsResult.data || []
  const recentMessages = (messagesResult.data || []).map((msg: any) => ({
    id: `msg-${msg.id}`,
    title: `Message from ${msg.sender?.full_name || 'Tutor'}`,
    message: msg.text,
    created_at: msg.created_at,
    link: '/student/chat',
    kind: 'message',
    is_read: msg.is_read
  }))

  const upcomingTask = (() => {
    const nextHw = upcomingHomeworkDue[0]
    const nextTest = uniqueUpcomingTests[0]

    if (nextHw && nextTest) {
      if (getDueSortKey(nextHw.due_date) <= getDueSortKey(nextTest.test_date)) {
        return {
          title: nextHw.title || 'Homework',
          dueLabel: getDueLabel(nextHw.due_date),
          kind: 'homework' as const,
        }
      } else {
        return {
          title: nextTest.title || 'Test paper',
          dueLabel: getDueLabel(nextTest.test_date),
          kind: 'test' as const,
        }
      }
    }

    if (nextHw) {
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

  return (
    <div className="space-y-6 lg:space-y-8">
      {/* Welcome Header */}
      <StudentWelcomeHero
        user={user}
        todayTiming={todayTiming}
        pendingHomeworkCount={pendingHomeworkCount}
        upcomingTask={upcomingTask}
      />

      {/* Stats Grid */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4 lg:gap-6">
        {stats.map((stat) => {
          const card = (
            <Card className={`group relative overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs hover:shadow-xl dark:hover:shadow-indigo-500/5 transition-all duration-300 hover:-translate-y-1 ${stat.href ? 'cursor-pointer' : ''}`}>
              <div className={`absolute -right-6 -top-6 w-28 h-28 rounded-full bg-gradient-to-br ${stat.gradient} opacity-10 group-hover:opacity-20 blur-xl transition-opacity`} />
              <CardHeader className="flex flex-row items-center justify-between pb-2 p-4 lg:p-6 lg:pb-2 relative z-10">
                <CardTitle className="text-xs lg:text-sm font-semibold text-slate-500 dark:text-slate-400">
                  {stat.title}
                </CardTitle>
                <div className={`p-2.5 rounded-2xl bg-gradient-to-br ${stat.gradient} shadow-md ${stat.shadowColor} group-hover:scale-105 transition-transform`}>
                  <stat.icon className="h-4 w-4 lg:h-5 lg:w-5 text-white" />
                </div>
              </CardHeader>
              <CardContent className="p-4 pt-0 lg:p-6 lg:pt-0 relative z-10">
                <div className="text-2xl lg:text-3xl font-black tracking-tight text-slate-900 dark:text-slate-100">
                  {stat.value}
                </div>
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

      {/* Today's Classes Alert */}
      {todayClasses.length > 0 && (
        <Card className="overflow-hidden border-l-4 border-l-emerald-500 bg-emerald-50/50 dark:bg-emerald-950/20">
          <CardContent className="p-5 lg:p-6">
            <div className="flex items-center gap-3 mb-4">
              <div className="p-2 rounded-xl bg-emerald-500 shadow-lg shadow-emerald-500/20">
                <Calendar className="h-5 w-5 text-white" />
              </div>
              <div>
                <h3 className="font-semibold text-emerald-800 dark:text-emerald-200">Today&apos;s Classes ({todayClasses.length})</h3>
                <p className="text-sm text-emerald-600 dark:text-emerald-400">Don&apos;t miss your scheduled classes!</p>
              </div>
            </div>
            <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-3">
              {todayClasses.map((batch: any) => (
                <div key={batch.id} className="flex items-center gap-3 p-3 bg-white dark:bg-slate-800 rounded-xl border border-emerald-200 dark:border-emerald-800/50">
                  <Clock className="h-5 w-5 text-emerald-500" />
                  <div>
                    <p className="font-medium">{batch.name}</p>
                    <p className="text-xs text-muted-foreground">
                      {batch.schedule_time} • {batch.subject}
                    </p>
                    {batch.tutor && (
                      <p className="text-xs text-muted-foreground mt-0.5">
                        with {batch.tutor.full_name}
                      </p>
                    )}
                  </div>
                </div>
              ))}
            </div>
          </CardContent>
        </Card>
      )}

      {/* Quick Actions */}
      <Card className="overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs">
        <CardHeader className="flex flex-row items-center justify-between border-b border-slate-100 p-4 sm:p-5 dark:border-slate-800/80">
          <CardTitle className="flex items-center gap-2 text-base sm:text-lg font-bold text-slate-900 dark:text-slate-100">
            <span className="h-5 w-1.5 rounded-full bg-gradient-to-b from-blue-600 via-indigo-600 to-purple-600" />
            Quick Actions
          </CardTitle>
          <span className="rounded-full bg-slate-100 px-2.5 py-0.5 text-xs font-semibold text-slate-600 dark:bg-slate-800 dark:text-slate-300">
            Direct Shortcuts
          </span>
        </CardHeader>
        <CardContent className="grid grid-cols-2 gap-3.5 p-3.5 sm:gap-5 sm:p-6">
          {quickActions.map((action) => (
            <Link
              key={action.href}
              href={action.href}
              prefetch
              className="group relative flex flex-col items-center justify-center overflow-hidden rounded-2xl sm:rounded-3xl border border-slate-200/80 bg-white/95 p-4 sm:p-6 text-center shadow-xs transition-all duration-300 hover:-translate-y-1 hover:border-indigo-300 hover:bg-white hover:shadow-lg dark:border-slate-800/90 dark:bg-slate-900/90 dark:hover:border-indigo-700"
            >
              {/* Subtle ambient lighting mesh on hover */}
              <div
                aria-hidden="true"
                className={`pointer-events-none absolute -right-6 -top-6 h-28 w-28 rounded-full bg-gradient-to-br ${action.gradient} opacity-10 blur-xl transition-opacity duration-300 group-hover:opacity-35`}
              />

              {/* Status Badge in top-right corner */}
              {action.badge && (
                <div className="absolute right-2.5 top-2.5 z-10 sm:right-3.5 sm:top-3.5">
                  <span
                    className={`inline-flex items-center gap-1 rounded-full px-2 py-0.5 sm:px-2.5 sm:py-1 text-[10px] sm:text-xs font-bold border shadow-2xs backdrop-blur-sm ${action.badgeColor}`}
                  >
                    {action.dotColor && (
                      <span className={`h-1.5 w-1.5 rounded-full ${action.dotColor} animate-pulse`} />
                    )}
                    {action.badge}
                  </span>
                </div>
              )}

              {/* High-End Multi-Layer Icon / Logo */}
              <div className="relative my-1.5 sm:my-2 flex items-center justify-center">
                <div
                  className={`flex h-13 w-13 sm:h-16 sm:w-16 items-center justify-center rounded-2xl bg-gradient-to-br ${action.gradient} text-white shadow-lg ${action.shadowColor} ring-4 ${action.ringColor} transition-transform duration-300 group-hover:scale-110 group-hover:rotate-1`}
                >
                  <action.icon className="h-6 w-6 sm:h-8 sm:w-8 stroke-[2.2] drop-shadow-xs" />
                </div>
              </div>

              {/* Action Title */}
              <span className="mt-2 text-xs sm:text-sm md:text-base font-extrabold text-slate-900 transition-colors group-hover:text-indigo-600 dark:text-slate-100 dark:group-hover:text-indigo-400">
                {action.label}
              </span>
            </Link>
          ))}
        </CardContent>
      </Card>

      {/* Two Column Layout */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-6 content-auto">
        {/* Today's Classes (if none scheduled) */}
        {todayClasses.length === 0 && (
          <Card className="overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs">
            <CardHeader className="p-5 lg:p-6 border-b border-border/50">
              <CardTitle className="text-lg lg:text-xl flex items-center gap-2">
                <span className="w-2 h-6 rounded-full bg-gradient-to-b from-emerald-500 to-teal-500" />
                Today&apos;s Classes
              </CardTitle>
            </CardHeader>
            <CardContent className="p-5 lg:p-6">
              <div className="flex flex-col items-center justify-center py-8 text-center">
                <div className="w-16 h-16 rounded-2xl bg-emerald-50 dark:bg-emerald-950/40 text-emerald-600 dark:text-emerald-400 flex items-center justify-center mb-4 shadow-sm">
                  <Calendar className="w-8 h-8" />
                </div>
                <p className="font-semibold text-slate-800 dark:text-slate-200">
                  No classes scheduled for today
                </p>
                <p className="text-xs text-slate-500 dark:text-slate-400 mt-1">
                  Enjoy your study break or review past assignments! 🎉
                </p>
              </div>
            </CardContent>
          </Card>
        )}

        {/* Recent Notifications */}
        <Card className="overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs">
          <CardHeader className="flex flex-row items-center justify-between border-b border-slate-100 p-4 sm:p-5 dark:border-slate-800/80">
            <CardTitle className="flex items-center gap-2 text-base sm:text-lg font-bold text-slate-900 dark:text-slate-100">
              <span className="h-5 w-1.5 rounded-full bg-gradient-to-b from-blue-600 via-indigo-600 to-purple-600" />
              Quick Notifications
            </CardTitle>
            {quickNotifications.length > 0 && (
              <span className="rounded-full bg-indigo-50 px-2.5 py-0.5 text-xs font-bold text-indigo-700 border border-indigo-200/60 dark:border-indigo-800/60 dark:bg-indigo-950/60 dark:text-indigo-300">
                {quickNotifications.length} items
              </span>
            )}
          </CardHeader>
          <CardContent className="p-4 sm:p-5">
            <StudentQuickNotificationsPanel notifications={quickNotifications} />
          </CardContent>
        </Card>

        {/* Performance Summary */}
        {todayClasses.length > 0 && (
          <Card className="overflow-hidden rounded-3xl border border-slate-200/80 bg-white/85 dark:border-slate-800 dark:bg-slate-900/85 backdrop-blur-md shadow-xs">
            <CardHeader className="p-5 lg:p-6 border-b border-border/50">
              <CardTitle className="text-lg lg:text-xl flex items-center gap-2">
                <span className="w-2 h-6 rounded-full bg-gradient-to-b from-purple-500 to-pink-500" />
                Performance Summary
              </CardTitle>
            </CardHeader>
            <CardContent className="p-5 lg:p-6">
              <div className="space-y-4">
                <div>
                  <div className="flex justify-between text-sm mb-1">
                    <span className="text-muted-foreground">Attendance</span>
                    <span className="font-semibold">{attendanceRate}%</span>
                  </div>
                  <div className="h-2 bg-muted rounded-full overflow-hidden">
                    <div 
                      className={`h-full rounded-full transition-all duration-500 ${attendanceRate >= 75 ? 'bg-emerald-500' : 'bg-amber-500'}`}
                      style={{ width: `${Math.min(attendanceRate, 100)}%` }}
                    />
                  </div>
                </div>
                <div>
                  <div className="flex justify-between text-sm mb-1">
                    <span className="text-muted-foreground">Average Score</span>
                    <span className="font-semibold">{avgScore}%</span>
                  </div>
                  <div className="h-2 bg-muted rounded-full overflow-hidden">
                    <div 
                      className={`h-full rounded-full transition-all duration-500 ${avgScore >= 60 ? 'bg-blue-500' : 'bg-rose-500'}`}
                      style={{ width: `${Math.min(avgScore, 100)}%` }}
                    />
                  </div>
                </div>
                <div className="pt-2 flex items-center justify-center gap-4 text-sm">
                  {attendanceRate >= 75 && avgScore >= 60 ? (
                    <div className="flex items-center gap-2 text-emerald-600 dark:text-emerald-400">
                      <Award className="w-5 h-5" />
                      <span className="font-medium">Great performance! Keep it up! 🌟</span>
                    </div>
                  ) : (
                    <div className="flex items-center gap-2 text-amber-600 dark:text-amber-400">
                      <TrendingUp className="w-5 h-5" />
                      <span className="font-medium">Room for improvement. You can do it! 💪</span>
                    </div>
                  )}
                </div>
              </div>
            </CardContent>
          </Card>
        )}
      </div>
    </div>
  )
}
