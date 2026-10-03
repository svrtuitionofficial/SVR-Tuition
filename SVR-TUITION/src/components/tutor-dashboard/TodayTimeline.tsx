'use client'

import { useEffect, useMemo, useState } from 'react'
import Link from 'next/link'
import { ArrowRight, CalendarClock, ChevronRight, FileText, MessageCircleQuestion, Zap } from 'lucide-react'
import { cn } from '@/lib/utils'
import { getISTDateParts, formatDisplayDateIST } from '@/lib/date-utils'
import { classStates, orderBySchedule, type ClassState } from '@/lib/schedule-slot'

export interface TodayBatch {
  id: string
  name: string
  subject: string
  scheduleTime: string
  batchId: string
}

interface Props {
  batches: TodayBatch[]
  pendingReviews: number
  openDoubts: number
}

const STATE_META: Record<ClassState, { label: string; badge: string; dot: string; hollow: boolean }> = {
  done: { label: 'Done', badge: 'bg-slate-100 text-slate-600 dark:bg-slate-800 dark:text-slate-400', dot: 'bg-slate-400', hollow: false },
  now: { label: 'Now', badge: 'bg-emerald-100 text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300', dot: 'bg-emerald-500 animate-pulse', hollow: false },
  next: { label: 'Next', badge: 'bg-indigo-100 text-indigo-700 dark:bg-indigo-500/20 dark:text-indigo-300', dot: 'bg-indigo-500', hollow: false },
  later: { label: 'Later', badge: 'bg-slate-100 text-slate-600 dark:bg-slate-800 dark:text-slate-400', dot: 'border-2 border-slate-300 dark:border-slate-600', hollow: true },
  tbd: { label: 'Time TBD', badge: 'bg-amber-100 text-amber-700 dark:bg-amber-500/20 dark:text-amber-300', dot: 'border-2 border-amber-500', hollow: true },
}

function plural(n: number, one: string, many: string) {
  return `${n} ${n === 1 ? one : many}`
}

/**
 * Today's classes on a vertical rail in start-time order with Done / Now / Next / Later from IST now,
 * then the two grading queues. Only this card ticks each minute, not the whole dashboard.
 * Port of the Flutter `_TodayTimeline` (tutor dashboard).
 */
export function TodayTimeline({ batches, pendingReviews, openDoubts }: Props) {
  const rows = useMemo(() => orderBySchedule(batches, (b) => b.scheduleTime), [batches])
  const [tick, setTick] = useState(0)
  useEffect(() => {
    if (rows.length === 0) return
    const t = setInterval(() => setTick((x) => x + 1), 60_000)
    return () => clearInterval(t)
  }, [rows.length])
  const now = useMemo(() => getISTDateParts(new Date()), [tick])
  const states = classStates(
    rows.map((r) => r.slot),
    now.hour * 60 + now.minute
  )

  const task = (icon: React.ReactNode, text: string, href: string, last = false) => (
    <li className="relative flex items-start gap-3">
      <span className="relative z-10 mt-2.5 flex h-6 w-6 items-center justify-center rounded-full bg-card">{icon}</span>
      <Link href={href} className={cn('flex min-h-[44px] flex-1 items-center justify-between gap-2 rounded-xl px-1 text-sm font-semibold text-slate-800 hover:bg-slate-50 dark:text-slate-200 dark:hover:bg-slate-800/60', !last && 'mb-3')}>
        <span className="tabular-nums">{text}</span>
        <ChevronRight className="h-4 w-4 text-slate-400" />
      </Link>
    </li>
  )

  return (
    <section className="rounded-3xl border border-slate-200/70 bg-card p-5 shadow-sm dark:border-slate-800 lg:p-6">
      <header className="mb-4 flex items-start justify-between gap-3">
        <div>
          <h2 className="text-lg font-bold text-slate-900 dark:text-slate-100">Today</h2>
          <p className="text-xs text-slate-500 dark:text-slate-400">{formatDisplayDateIST(new Date(), { weekday: 'long', day: 'numeric', month: 'short' })}</p>
        </div>
        {rows.length > 0 && <span className="rounded-full bg-indigo-100 px-2.5 py-1 text-xs font-bold text-indigo-700 dark:bg-indigo-500/20 dark:text-indigo-300">{plural(rows.length, 'class', 'classes')}</span>}
      </header>

      {rows.length === 0 && (
        <div className="mb-4 flex flex-col items-center rounded-2xl border border-dashed border-slate-200 p-6 text-center dark:border-slate-800">
          <CalendarClock className="mb-2 h-7 w-7 text-slate-400" />
          <p className="text-sm font-bold text-slate-800 dark:text-slate-200">No classes today</p>
          <p className="mt-1 text-xs text-slate-500 dark:text-slate-400">None of your batches meet today. Set today&apos;s timings so students know when to come.</p>
          <Link href="/tutor/timings" className="mt-3 inline-flex items-center gap-1 rounded-xl bg-indigo-600 px-3 py-1.5 text-xs font-bold text-white hover:bg-indigo-500">
            Plan timings <ArrowRight className="h-3.5 w-3.5" />
          </Link>
        </div>
      )}

      <div className="relative">
        <span aria-hidden="true" className="absolute bottom-6 left-[11px] top-3 w-0.5 bg-slate-200 dark:bg-slate-800" />
        <ul className="relative">
          {rows.map(({ item: b, slot }, i) => {
            const state = states[i]
            const meta = STATE_META[state]
            const done = state === 'done'
            // An unparseable time ('Evenings') is still worth showing next to the TBD badge; the placeholder is not.
            const time = slot == null && b.scheduleTime === 'Time TBD' ? null : b.scheduleTime
            return (
              <li key={`${b.batchId}-${b.id}`} className="relative mb-4 flex items-start gap-3">
                <span className="relative z-10 mt-0.5 flex h-6 w-6 items-center justify-center rounded-full bg-card">
                  <span className={cn('h-3 w-3 rounded-full', meta.dot, meta.hollow && 'bg-transparent')} />
                </span>
                <div className="min-w-0 flex-1">
                  <div className="flex flex-wrap items-center gap-2">
                    {time && <span className={cn('text-sm font-bold tabular-nums', done ? 'text-slate-400' : 'text-slate-900 dark:text-slate-100')}>{time}</span>}
                    <span className={cn('rounded-full px-2 py-0.5 text-[11px] font-bold', meta.badge)}>{meta.label}</span>
                  </div>
                  <p className={cn('truncate font-semibold', done ? 'text-slate-400' : 'text-slate-900 dark:text-slate-100')}>{b.name}</p>
                  {b.subject && <p className="truncate text-xs text-slate-500 dark:text-slate-400">{b.subject}</p>}
                  <div className="mt-2 flex flex-wrap gap-2">
                    <Link
                      href={`/tutor/attendance?batchId=${b.batchId}&preset=present`}
                      className="inline-flex items-center gap-1 rounded-xl bg-indigo-600 px-3 py-1.5 text-xs font-bold text-white hover:bg-indigo-500"
                    >
                      <Zap className="h-3.5 w-3.5" /> Quick mark
                    </Link>
                    <Link
                      href={`/tutor/attendance?batchId=${b.batchId}`}
                      className="inline-flex items-center gap-1 rounded-xl border border-slate-200 px-3 py-1.5 text-xs font-bold text-slate-700 hover:bg-slate-50 dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800"
                    >
                      Open <ArrowRight className="h-3.5 w-3.5" />
                    </Link>
                  </div>
                </div>
              </li>
            )
          })}
          {task(
            <FileText className={cn('h-4 w-4', pendingReviews > 0 ? 'text-rose-600' : 'text-emerald-600')} />,
            pendingReviews > 0 ? `${plural(pendingReviews, 'submission', 'submissions')} to grade` : 'No submissions to grade',
            '/tutor/homework'
          )}
          {task(
            <MessageCircleQuestion className={cn('h-4 w-4', openDoubts > 0 ? 'text-teal-600' : 'text-emerald-600')} />,
            openDoubts > 0 ? plural(openDoubts, 'open doubt', 'open doubts') : 'No open doubts',
            '/tutor/doubts',
            true
          )}
        </ul>
      </div>
    </section>
  )
}
