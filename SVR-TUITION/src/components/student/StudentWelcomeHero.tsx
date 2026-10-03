'use client'

import { useState, useMemo, useEffect } from 'react'
import Link from 'next/link'
import { Sun, Moon, Palmtree, BookOpen, FileText, ChevronRight, Calendar, Zap, Bell } from 'lucide-react'
import { NotificationBell } from '@/components/ui/NotificationToggle'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { UserProfileDialog } from '@/components/profile/UserProfileDialog'
import { TuitionTiming, Profile } from '@/types/database'
import { formatTimeRange } from '@/types/timings'
import { getISTDateParts, formatDisplayDateIST } from '@/lib/date-utils'

interface UpcomingTaskInfo {
  title: string
  dueLabel: string
  kind: 'homework' | 'test'
}

interface StudentWelcomeHeroProps {
  user: {
    id: string
    full_name?: string | null
    email?: string | null
    avatar_url?: string | null
    role?: any
  }
  todayTiming?: TuitionTiming | null
  pendingHomeworkCount: number
  upcomingTask?: UpcomingTaskInfo | null
  /** Unread notifications + messages for the live alerts pill (Flutter hero). */
  unreadCount?: number
}

export function StudentWelcomeHero({
  user,
  todayTiming,
  pendingHomeworkCount,
  upcomingTask,
  unreadCount = 0,
}: StudentWelcomeHeroProps) {
  const [currentUser, setCurrentUser] = useState(user)
  const [isProfileOpen, setIsProfileOpen] = useState(false)

  useEffect(() => {
    setCurrentUser(user)
  }, [user])

  const firstName = currentUser?.full_name?.trim()?.split(' ')[0] || 'Student'
  const initial = firstName.charAt(0).toUpperCase() || 'S'

  const greeting = useMemo(() => {
    const { hour } = getISTDateParts(new Date())
    if (hour < 12) return 'Good morning'
    if (hour < 17) return 'Good afternoon'
    return 'Good evening'
  }, [])

  const formattedDate = useMemo(() => {
    return formatDisplayDateIST(new Date(), {
      weekday: 'short',
      day: 'numeric',
      month: 'short',
    })
  }, [])

  // Shift calculation
  const timingShiftInfo = useMemo(() => {
    if (!todayTiming) {
      return {
        label: 'Tuition Schedule',
        badge: 'Regular Batch',
        timeRange: 'Standard Hours',
        type: 'standard',
        href: '/student/calendar',
      }
    }

    if (todayTiming.is_holiday) {
      return {
        label: 'Holiday Today',
        badge: 'No Class',
        timeRange: todayTiming.holiday_reason || 'Tuition Closed',
        type: 'holiday',
        href: '/student/calendar',
      }
    }

    const start = todayTiming.morning_start_time || todayTiming.evening_start_time || '00:00'
    const end = todayTiming.morning_end_time || todayTiming.evening_end_time || '00:00'

    if (todayTiming.morning_start_time) {
      return {
        label: 'Morning Tuition',
        badge: 'Morning',
        timeRange: formatTimeRange(todayTiming.morning_start_time, todayTiming.morning_end_time),
        type: 'morning',
        href: '/student/calendar',
      }
    }

    if (todayTiming.evening_start_time) {
      return {
        label: 'Evening Tuition',
        badge: 'Evening',
        timeRange: formatTimeRange(todayTiming.evening_start_time, todayTiming.evening_end_time),
        type: 'evening',
        href: '/student/calendar',
      }
    }

    return {
      label: 'Tuition Hours',
      badge: 'Regular',
      timeRange: formatTimeRange(start, end),
      type: 'regular',
      href: '/student/calendar',
    }
  }, [todayTiming])

  // Single Upcoming Task priority: next test takes highest urgency, else pending homework
  const nextTaskInfo = useMemo(() => {
    if (upcomingTask) {
      return {
        label: upcomingTask.kind === 'test' ? 'Upcoming Exam' : 'Due Homework',
        badge: upcomingTask.kind === 'test' ? 'Exam' : 'Assignment',
        mainText: `${upcomingTask.title} (${upcomingTask.dueLabel})`,
        isTest: upcomingTask.kind === 'test',
        href: upcomingTask.kind === 'test' ? '/student/test-papers' : '/student/homework',
        hasTask: true,
      }
    }

    if (pendingHomeworkCount > 0) {
      return {
        label: 'Pending Tasks',
        badge: 'Action Needed',
        mainText: `${pendingHomeworkCount} homework ${pendingHomeworkCount === 1 ? 'task' : 'tasks'} pending`,
        isTest: false,
        href: '/student/homework',
        hasTask: true,
      }
    }

    return {
      label: 'Scheduled Tasks',
      badge: 'All clear',
      mainText: 'All caught up! 🎉',
      isTest: false,
      href: '/student/homework',
      hasTask: false,
    }
  }, [upcomingTask, pendingHomeworkCount])

  return (
    <section className="relative overflow-hidden rounded-3xl border border-slate-200/90 bg-gradient-to-br from-slate-50/90 via-white to-indigo-50/50 p-4 sm:p-5 lg:p-6 shadow-sm backdrop-blur-xl transition-all duration-300 dark:border-slate-800/90 dark:from-slate-950 dark:via-slate-900/90 dark:to-slate-950">
      {/* Subtle ambient lighting */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute -right-16 -top-16 h-48 w-48 rounded-full bg-indigo-500/10 blur-3xl dark:bg-indigo-500/15"
      />
      <div
        aria-hidden="true"
        className="pointer-events-none absolute -left-16 -bottom-16 h-44 w-44 rounded-full bg-blue-500/10 blur-3xl dark:bg-blue-500/15"
      />

      <div className="relative z-10 space-y-3.5 sm:space-y-4">
        {/* Top bar: Date pill + Live Notification Status */}
        <div className="flex items-center justify-between gap-2 border-b border-slate-200/70 pb-3 dark:border-slate-800/70">
          <div className="flex items-center gap-1.5 flex-wrap">
            <div className="inline-flex items-center gap-1.5 rounded-full border border-slate-200/90 bg-white/90 px-3 py-1 text-xs font-semibold text-slate-700 shadow-2xs backdrop-blur-sm dark:border-slate-800 dark:bg-slate-900/90 dark:text-slate-300">
              <Calendar className="h-3.5 w-3.5 text-indigo-600 dark:text-indigo-400" />
              <span>{formattedDate}</span>
            </div>
            {/* Streak / activity badge */}
            <span className="inline-flex items-center gap-1 rounded-full border border-amber-200 bg-amber-50 px-2.5 py-1 text-[11px] font-extrabold text-amber-800 dark:border-amber-500/35 dark:bg-amber-500/15 dark:text-amber-300">
              <Zap className="h-3 w-3 text-amber-500" />
              Active Learner
            </span>
          </div>

          <div className="flex items-center gap-2">
            <Link
              href="/student/notifications"
              prefetch
              aria-label={unreadCount > 0 ? `${unreadCount} new alerts` : 'Notifications'}
              className={`inline-flex items-center gap-1.5 rounded-full border px-3 py-1 text-[11px] font-bold transition-colors ${
                unreadCount > 0
                  ? 'border-indigo-200 bg-indigo-50 text-indigo-700 dark:border-indigo-500/40 dark:bg-indigo-500/15 dark:text-indigo-300'
                  : 'border-emerald-200 bg-emerald-50 text-emerald-700 dark:border-emerald-500/35 dark:bg-emerald-500/15 dark:text-emerald-300'
              }`}
            >
              <span className={`h-1.5 w-1.5 rounded-full ${unreadCount > 0 ? 'bg-indigo-500' : 'bg-emerald-500'}`} />
              <Bell className="h-3 w-3" />
              {unreadCount > 0 ? `${unreadCount} New Alerts` : 'Alerts Active'}
            </Link>
            <NotificationBell userId={currentUser.id} variant="hero" />
          </div>
        </div>

        {/* Hero Body: Identity + Upcoming Schedule/Task Pills (Side by Side) */}
        <div className="flex flex-col gap-4 lg:flex-row lg:items-center lg:justify-between">
          {/* Left: Refined Avatar & Professional Greeting */}
          <div className="flex items-center gap-3.5">
            <button
              type="button"
              onClick={() => setIsProfileOpen(true)}
              className="cursor-pointer group relative rounded-2xl transition-transform hover:scale-105 active:scale-95 focus:outline-hidden"
              title="Click to view/change your profile photo or character avatar"
            >
              <UserAvatar
                avatarUrl={currentUser.avatar_url}
                name={currentUser.full_name || currentUser.email}
                role="student"
                size="lg"
                animated={true}
                showStatus={true}
                isOnline={true}
              />
            </button>

            <div className="space-y-0.5">
              <span className="text-[11px] sm:text-xs font-semibold uppercase tracking-wider text-indigo-600 dark:text-indigo-400">
                {greeting},
              </span>

              <h1 className="text-xl sm:text-2xl lg:text-3xl font-extrabold tracking-tight text-slate-900 dark:text-slate-100">
                Welcome back,{' '}
                <span className="bg-gradient-to-r from-blue-600 via-indigo-600 to-slate-900 dark:from-sky-400 dark:via-indigo-300 dark:to-white bg-clip-text text-transparent">
                  {firstName}
                </span>
                !{' '}
                <span className="inline-block origin-bottom-right transition-transform duration-300 hover:rotate-12 cursor-default">
                  👋
                </span>
              </h1>
            </div>
          </div>

          {/* User Profile Dialog */}
          <UserProfileDialog
            user={currentUser as Profile}
            isOpen={isProfileOpen}
            onClose={() => setIsProfileOpen(false)}
            onProfileUpdated={(updated) => {
              setCurrentUser((prev) => ({ ...prev, ...updated }))
            }}
          />

          {/* Right: Side-by-Side Pill Cards for Upcoming Shift & Next Task */}
          <div className="grid grid-cols-2 gap-2 sm:gap-3 lg:flex lg:items-center">
            {/* Pill 1: Upcoming Tuition Time (Single Shift) */}
            <Link
              href={timingShiftInfo.href}
              prefetch
              className="group flex flex-1 items-center gap-2 sm:gap-2.5 rounded-2xl border border-slate-200/90 bg-white/90 p-2.5 sm:p-3 shadow-2xs transition-all duration-200 hover:border-indigo-300 hover:bg-white hover:shadow-md dark:border-slate-800/90 dark:bg-slate-900/90 dark:hover:border-indigo-700 dark:hover:bg-slate-900 lg:min-w-[195px]"
            >
              <div
                className={`flex h-8 w-8 sm:h-9 sm:w-9 shrink-0 items-center justify-center rounded-xl transition-transform group-hover:scale-105 ${
                  timingShiftInfo.type === 'holiday'
                    ? 'bg-rose-500/10 text-rose-600 dark:bg-rose-500/20 dark:text-rose-400'
                    : timingShiftInfo.type === 'morning'
                      ? 'bg-amber-500/10 text-amber-600 dark:bg-amber-500/20 dark:text-amber-400'
                      : 'bg-indigo-500/10 text-indigo-600 dark:bg-indigo-500/20 dark:text-indigo-400'
                }`}
              >
                {timingShiftInfo.type === 'holiday' ? (
                  <Palmtree className="h-4 w-4" />
                ) : timingShiftInfo.type === 'morning' ? (
                  <Sun className="h-4 w-4" />
                ) : (
                  <Moon className="h-4 w-4" />
                )}
              </div>

              <div className="min-w-0 flex-1 text-left">
                <div className="flex items-center justify-between gap-1">
                  <span className="truncate text-[10px] sm:text-[11px] font-semibold uppercase tracking-wider text-slate-500 dark:text-slate-400">
                    {timingShiftInfo.label}
                  </span>
                  <span
                    className={`shrink-0 rounded-md px-1 py-0.2 text-[9px] sm:text-[10px] font-bold ${
                      timingShiftInfo.type === 'holiday'
                        ? 'bg-rose-50 text-rose-700 dark:bg-rose-950/60 dark:text-rose-300'
                        : timingShiftInfo.type === 'morning'
                          ? 'bg-amber-50 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300'
                          : 'bg-indigo-50 text-indigo-700 dark:bg-indigo-950/60 dark:text-indigo-300'
                    }`}
                  >
                    {timingShiftInfo.badge}
                  </span>
                </div>

                <div className="mt-0.5 flex items-center justify-between gap-1 text-xs sm:text-sm font-bold text-slate-900 dark:text-slate-100">
                  <span className="truncate">{timingShiftInfo.timeRange}</span>
                  <ChevronRight className="h-3.5 w-3.5 shrink-0 text-slate-400 transition-transform group-hover:translate-x-0.5" />
                </div>
              </div>
            </Link>

            {/* Pill 2: Upcoming Scheduled Task */}
            <Link
              href={nextTaskInfo.href}
              prefetch
              className="group flex flex-1 items-center gap-2 sm:gap-2.5 rounded-2xl border border-slate-200/90 bg-white/90 p-2.5 sm:p-3 shadow-2xs transition-all duration-200 hover:border-indigo-300 hover:bg-white hover:shadow-md dark:border-slate-800/90 dark:bg-slate-900/90 dark:hover:border-indigo-700 dark:hover:bg-slate-900 lg:min-w-[195px]"
            >
              <div
                className={`flex h-8 w-8 sm:h-9 sm:w-9 shrink-0 items-center justify-center rounded-xl transition-transform group-hover:scale-105 ${
                  nextTaskInfo.isTest
                    ? 'bg-sky-500/10 text-sky-600 dark:bg-sky-500/20 dark:text-sky-400'
                    : 'bg-violet-500/10 text-violet-600 dark:bg-violet-500/20 dark:text-violet-400'
                }`}
              >
                {nextTaskInfo.isTest ? (
                  <FileText className="h-4 w-4" />
                ) : (
                  <BookOpen className="h-4 w-4" />
                )}
              </div>

              <div className="min-w-0 flex-1 text-left">
                <div className="flex items-center justify-between gap-1">
                  <span className="truncate text-[10px] sm:text-[11px] font-semibold uppercase tracking-wider text-slate-500 dark:text-slate-400">
                    {nextTaskInfo.label}
                  </span>
                  <span
                    className={`shrink-0 rounded-md px-1 py-0.2 text-[9px] sm:text-[10px] font-bold ${
                      nextTaskInfo.hasTask
                        ? 'bg-amber-50 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300'
                        : 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300'
                    }`}
                  >
                    {nextTaskInfo.badge}
                  </span>
                </div>

                <div className="mt-0.5 flex items-center justify-between gap-1 text-xs sm:text-sm font-bold text-slate-900 dark:text-slate-100">
                  <span className="truncate">{nextTaskInfo.mainText}</span>
                  <ChevronRight className="h-3.5 w-3.5 shrink-0 text-slate-400 transition-transform group-hover:translate-x-0.5" />
                </div>
              </div>
            </Link>
          </div>
        </div>
      </div>
    </section>
  )
}
