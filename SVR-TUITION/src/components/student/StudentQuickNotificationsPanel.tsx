'use client'

import { useMemo, useState } from 'react'
import Link from 'next/link'
import { Bell, Clock, MessageSquare, BookOpen, FileText, ChevronRight, Sparkles } from 'lucide-react'

type QuickNotification = {
  id: string
  title?: string | null
  message?: string | null
  created_at?: string | null
  link?: string | null
  kind?: string | null
  is_read?: boolean | null
}

interface StudentQuickNotificationsPanelProps {
  notifications: QuickNotification[]
}

const PAGE_SIZE = 5

function formatNotificationTime(value: string | null | undefined): string {
  if (!value) return 'Date unavailable'

  const date = new Date(value)
  if (Number.isNaN(date.getTime())) {
    return 'Date unavailable'
  }

  const now = new Date()
  const isToday =
    date.getDate() === now.getDate() &&
    date.getMonth() === now.getMonth() &&
    date.getFullYear() === now.getFullYear()

  const yesterday = new Date(now)
  yesterday.setDate(yesterday.getDate() - 1)
  const isYesterday =
    date.getDate() === yesterday.getDate() &&
    date.getMonth() === yesterday.getMonth() &&
    date.getFullYear() === yesterday.getFullYear()

  const timeStr = date.toLocaleTimeString('en-IN', {
    hour: 'numeric',
    minute: '2-digit',
    hour12: true,
  })

  if (isToday) {
    return `Today, ${timeStr}`
  }

  if (isYesterday) {
    return `Yesterday, ${timeStr}`
  }

  const dateStr = date.toLocaleDateString('en-IN', {
    day: 'numeric',
    month: 'short',
  })

  return `${dateStr} • ${timeStr}`
}

export function StudentQuickNotificationsPanel({ notifications }: StudentQuickNotificationsPanelProps) {
  const [visibleCount, setVisibleCount] = useState(PAGE_SIZE)

  const visibleNotifications = useMemo(
    () => notifications.slice(0, visibleCount),
    [notifications, visibleCount]
  )

  const hasMore = visibleCount < notifications.length
  const remainingCount = notifications.length - visibleCount

  if (notifications.length === 0) {
    return (
      <div className="flex h-[360px] flex-col items-center justify-center text-center p-6">
        <div className="relative mb-3 flex h-14 w-14 items-center justify-center rounded-2xl bg-indigo-50 text-indigo-600 shadow-sm dark:bg-indigo-950/40 dark:text-indigo-400">
          <Bell className="h-7 w-7" />
          <Sparkles className="absolute -top-1 -right-1 h-4 w-4 text-amber-500 animate-pulse" />
        </div>
        <p className="font-bold text-sm text-slate-800 dark:text-slate-200">No notifications right now</p>
        <p className="mt-1 text-xs text-slate-500 dark:text-slate-400 max-w-xs">
          New tutor messages, homework reminders, and exam schedules will appear here.
        </p>
      </div>
    )
  }

  return (
    <div className="flex h-[380px] flex-col justify-between">
      <div className="flex-1 space-y-2.5 overflow-y-auto pr-1.5 scrollbar-thin scrollbar-thumb-slate-200 dark:scrollbar-thumb-slate-800">
        {visibleNotifications.map((notif) => {
          const isMessage = notif.kind === 'message'
          const isHomework = notif.kind === 'homework-due'
          const isTest = notif.kind === 'test-due'

          return (
            <div
              key={notif.id}
              className="group relative flex items-start gap-3 rounded-2xl border border-slate-200/70 bg-white/70 p-3.5 shadow-2xs backdrop-blur-sm transition-all duration-200 hover:-translate-y-0.5 hover:border-indigo-300 hover:bg-white hover:shadow-sm dark:border-slate-800/80 dark:bg-slate-900/60 dark:hover:border-indigo-700 dark:hover:bg-slate-900"
            >
              {/* Icon Container with semantic gradients */}
              <div
                className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-xl text-white shadow-sm transition-transform group-hover:scale-105 ${
                  isMessage
                    ? 'bg-gradient-to-br from-rose-500 to-pink-600 shadow-rose-500/20'
                    : isHomework
                      ? 'bg-gradient-to-br from-amber-500 to-orange-500 shadow-amber-500/20'
                      : isTest
                        ? 'bg-gradient-to-br from-blue-500 to-cyan-600 shadow-blue-500/20'
                        : 'bg-gradient-to-br from-indigo-500 to-purple-600 shadow-indigo-500/20'
                }`}
              >
                {isMessage ? (
                  <MessageSquare className="h-5 w-5" />
                ) : isHomework ? (
                  <BookOpen className="h-5 w-5" />
                ) : isTest ? (
                  <FileText className="h-5 w-5" />
                ) : (
                  <Bell className="h-5 w-5" />
                )}
              </div>

              {/* Message Details */}
              <div className="min-w-0 flex-1">
                <div className="flex items-center justify-between gap-2">
                  <p className="text-xs sm:text-sm font-bold text-slate-900 dark:text-slate-100 group-hover:text-indigo-600 dark:group-hover:text-indigo-400 transition-colors truncate">
                    {notif.title || 'Notification'}
                  </p>
                  <span className="text-[10px] font-medium text-slate-400 dark:text-slate-500 shrink-0">
                    {formatNotificationTime(notif.created_at)}
                  </span>
                </div>

                <p className="mt-1 line-clamp-2 text-xs text-slate-600 dark:text-slate-300 leading-relaxed">
                  {notif.message || 'No description provided.'}
                </p>
              </div>

              {/* Action Link Pill */}
              {notif.link && (
                <Link
                  href={notif.link}
                  prefetch
                  className="shrink-0 self-center inline-flex items-center gap-1 rounded-xl border border-indigo-200/80 bg-indigo-50/80 px-2.5 py-1 text-xs font-bold text-indigo-700 shadow-2xs transition-all hover:bg-indigo-100 hover:scale-105 active:scale-95 dark:border-indigo-800/70 dark:bg-indigo-950/60 dark:text-indigo-300 dark:hover:bg-indigo-900/80"
                >
                  <span>View</span>
                  <ChevronRight className="h-3 w-3" />
                </Link>
              )}
            </div>
          )
        })}
      </div>

      {/* Modern Load More Footer */}
      {hasMore && (
        <div className="mt-2.5 pt-2 border-t border-slate-100 dark:border-slate-800/80">
          <button
            type="button"
            onClick={() => setVisibleCount((count) => count + PAGE_SIZE)}
            className="w-full inline-flex items-center justify-center gap-1.5 rounded-2xl border border-slate-200/80 bg-slate-50/80 py-2.5 text-xs font-bold text-slate-700 shadow-2xs backdrop-blur-sm transition-all hover:border-indigo-300 hover:bg-white hover:text-indigo-600 hover:shadow-xs active:scale-[0.99] dark:border-slate-800 dark:bg-slate-900/80 dark:text-slate-300 dark:hover:border-indigo-700 dark:hover:text-indigo-300"
          >
            <span>Show more notifications</span>
            <span className="rounded-full bg-slate-200/70 dark:bg-slate-800 px-1.5 py-0.2 text-[10px] text-slate-600 dark:text-slate-400">
              +{remainingCount}
            </span>
          </button>
        </div>
      )}
    </div>
  )
}
