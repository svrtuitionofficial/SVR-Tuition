'use client'

import React, { useEffect, useMemo, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'
import { TodayBatchSubjects } from './TodayBatchSubjects'
import Link from 'next/link'
import { Card, CardContent } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Sun, Moon, Clock, Palmtree, ArrowRight, Sparkles, Calendar } from 'lucide-react'
import { TuitionTiming } from '@/types/database'
import { formatTimeRange } from '@/types/timings'
import { formatDisplayDateIST } from '@/lib/date-utils'

interface TodayTuitionScheduleWidgetProps {
  timing?: TuitionTiming | null
  role?: 'admin' | 'tutor' | 'student' | 'parent'
  manageHref?: string
  studentId?: string
}

export function TodayTuitionScheduleWidget({
  timing,
  role = 'student',
  manageHref = '/student/calendar',
  studentId,
}: TodayTuitionScheduleWidgetProps) {
  const supabase = useMemo(() => createClient(), [])
  const [liveTiming, setLiveTiming] = useState<TuitionTiming | null>(timing ?? null)
  useEffect(() => {
    setLiveTiming(timing ?? null)
  }, [timing])

  useEffect(() => {
    if (role !== 'student' && role !== 'parent') return
    const today = getTodayIST()
    const channel = supabase
      .channel(`today-center-timing:${role}:${studentId || 'self'}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'tuition_timings' }, async () => {
        const { data } = await supabase
          .from('tuition_timings')
          .select('*')
          .eq('date', today)
          .is('batch_id', null)
          .maybeSingle()
        setLiveTiming((data as TuitionTiming | null) ?? null)
      })
      .subscribe()
    return () => {
      void supabase.removeChannel(channel)
    }
  }, [supabase, role, studentId])

  const activeTiming = liveTiming
  const isHoliday = Boolean(activeTiming?.is_holiday)
  const holidayReason = activeTiming?.holiday_reason || 'Center Closed'

  const hasMorning = activeTiming && !isHoliday && activeTiming.morning_active && activeTiming.morning_start_time
  const hasEvening = activeTiming && !isHoliday && activeTiming.evening_active && activeTiming.evening_start_time

  const canManage = role === 'admin' || role === 'tutor'
  const editLink = role === 'admin' ? '/admin/timings' : role === 'tutor' ? '/tutor/timings' : manageHref

  const todayFormatted = formatDisplayDateIST(new Date(), {
    weekday: 'long',
    month: 'short',
    day: 'numeric',
  })

  return (
    <Card className="relative overflow-hidden border border-slate-200/80 bg-gradient-to-br from-slate-50 via-white to-emerald-50/30 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-emerald-950/20">
      <div className="absolute -right-8 -top-8 h-28 w-28 rounded-full bg-emerald-500/10 blur-2xl" />
      <div className="absolute -left-6 -bottom-6 h-24 w-24 rounded-full bg-amber-500/10 blur-2xl" />

      <CardContent className="p-5 lg:p-6 relative">
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-3 mb-4">
          <div className="flex items-center gap-2.5">
            <div className="p-2 rounded-xl bg-gradient-to-br from-emerald-500 to-teal-600 text-white shadow-sm">
              <Clock className="h-4 w-4" />
            </div>
            <div>
              <div className="flex items-center gap-2">
                <h3 className="font-bold text-slate-900 dark:text-slate-100 text-base">
                  Today&apos;s Tuition Schedule
                </h3>
                <span className="text-xs font-medium text-emerald-700 bg-emerald-100 dark:bg-emerald-950 dark:text-emerald-300 px-2 py-0.5 rounded-full">
                  {todayFormatted}
                </span>
              </div>
              <p className="text-xs text-slate-500 dark:text-slate-400">
                Daily morning and evening tuition timings
              </p>
            </div>
          </div>

          {canManage ? (
            <Button asChild size="sm" variant="outline" className="text-xs gap-1.5 self-start sm:self-auto border-emerald-300 dark:border-emerald-800 text-emerald-700 dark:text-emerald-300 hover:bg-emerald-50 dark:hover:bg-emerald-950/50">
              <Link href={editLink}>
                Manage Timings
                <ArrowRight className="w-3.5 h-3.5" />
              </Link>
            </Button>
          ) : (
            <Button asChild size="sm" variant="ghost" className="text-xs gap-1 self-start sm:self-auto text-slate-600 dark:text-slate-400">
              <Link href={manageHref}>
                View Calendar
                <ArrowRight className="w-3.5 h-3.5" />
              </Link>
            </Button>
          )}
        </div>

        {(role === 'student' || role === 'parent') && <TodayBatchSubjects studentId={studentId} />}
        {isHoliday ? (
          <div className="flex items-center gap-3 p-4 rounded-xl border border-rose-200 bg-rose-50/80 text-rose-900 dark:border-rose-900/50 dark:bg-rose-950/30 dark:text-rose-200">
            <div className="p-2 rounded-lg bg-rose-500 text-white">
              <Palmtree className="w-5 h-5" />
            </div>
            <div>
              <p className="font-semibold text-sm">Holiday / Tuition Closed Today</p>
              <p className="text-xs text-rose-700 dark:text-rose-300">
                Reason: {holidayReason}
              </p>
            </div>
          </div>
        ) : (
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3.5">
            {/* Morning Session Card */}
            <div className="relative overflow-hidden rounded-xl border border-amber-200/80 bg-gradient-to-br from-amber-50/70 via-white to-amber-50/30 p-4 dark:border-amber-900/40 dark:from-slate-900 dark:via-slate-900 dark:to-amber-950/20">
              <div className="flex items-center justify-between gap-2 mb-2">
                <div className="flex items-center gap-2">
                  <div className="p-1.5 rounded-lg bg-amber-500 text-white shadow-xs">
                    <Sun className="w-4 h-4" />
                  </div>
                  <span className="font-semibold text-sm text-slate-900 dark:text-slate-100">
                    Morning Tuition
                  </span>
                </div>
                <span
                  className={`text-[10px] font-semibold px-2 py-0.5 rounded-full ${
                    hasMorning
                      ? 'bg-amber-100 text-amber-800 dark:bg-amber-950 dark:text-amber-300'
                      : 'bg-slate-100 text-slate-600 dark:bg-slate-800 dark:text-slate-400'
                  }`}
                >
                  {hasMorning ? 'Scheduled' : 'Not Scheduled'}
                </span>
              </div>

              <div className="text-base font-bold text-slate-900 dark:text-slate-100">
                {hasMorning
                  ? formatTimeRange(activeTiming?.morning_start_time, activeTiming?.morning_end_time)
                  : '06:00 AM – 08:00 AM (Default)'}
              </div>

              {activeTiming?.morning_subject && <p className="mt-1 font-semibold text-sm text-amber-900 dark:text-amber-200">{activeTiming.morning_subject}</p>}
              {activeTiming?.morning_notes ? (
                <p className="mt-1 text-xs text-amber-800 dark:text-amber-300 line-clamp-1">
                  📝 {activeTiming.morning_notes}
                </p>
              ) : !activeTiming?.morning_subject ? (
                <p className="mt-1 text-xs text-slate-500 dark:text-slate-400">
                  Morning academic session
                </p>
              ) : null}
            </div>

            {/* Evening Session Card */}
            <div className="relative overflow-hidden rounded-xl border border-indigo-200/80 bg-gradient-to-br from-indigo-50/70 via-white to-indigo-50/30 p-4 dark:border-indigo-900/40 dark:from-slate-900 dark:via-slate-900 dark:to-indigo-950/20">
              <div className="flex items-center justify-between gap-2 mb-2">
                <div className="flex items-center gap-2">
                  <div className="p-1.5 rounded-lg bg-indigo-600 text-white shadow-xs">
                    <Moon className="w-4 h-4" />
                  </div>
                  <span className="font-semibold text-sm text-slate-900 dark:text-slate-100">
                    Evening Tuition
                  </span>
                </div>
                <span
                  className={`text-[10px] font-semibold px-2 py-0.5 rounded-full ${
                    hasEvening
                      ? 'bg-indigo-100 text-indigo-800 dark:bg-indigo-950 dark:text-indigo-300'
                      : 'bg-slate-100 text-slate-600 dark:bg-slate-800 dark:text-slate-400'
                  }`}
                >
                  {hasEvening ? 'Scheduled' : 'Not Scheduled'}
                </span>
              </div>

              <div className="text-base font-bold text-slate-900 dark:text-slate-100">
                {hasEvening
                  ? formatTimeRange(activeTiming?.evening_start_time, activeTiming?.evening_end_time)
                  : '05:30 PM – 08:30 PM (Default)'}
              </div>

              {activeTiming?.evening_subject && <p className="mt-1 font-semibold text-sm text-indigo-900 dark:text-indigo-200">{activeTiming.evening_subject}</p>}
              {activeTiming?.evening_notes ? (
                <p className="mt-1 text-xs text-indigo-800 dark:text-indigo-300 line-clamp-1">
                  📝 {activeTiming.evening_notes}
                </p>
              ) : !activeTiming?.evening_subject ? (
                <p className="mt-1 text-xs text-slate-500 dark:text-slate-400">
                  Evening academic session
                </p>
              ) : null}
            </div>
          </div>
        )}
      </CardContent>
    </Card>
  )
}
