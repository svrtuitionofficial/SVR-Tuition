'use client'

import React, { useCallback, useEffect, useMemo, useState } from 'react'
import {
  BookOpen,
  CalendarDays,
  ChevronLeft,
  ChevronRight,
  Clock,
  FileText,
  List,
  RefreshCw,
  UserRound,
} from 'lucide-react'
import { createClient } from '@/lib/supabase/client'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { NoStudentsLinked, ParentErrorState, StudentSelector } from '@/components/parent/ParentShared'
import { useLinkedStudents } from '@/components/parent/useLinkedStudents'
import { getTodayIST } from '@/lib/date-utils'
import { formatWorkDoneTimeRange, type SharedWorkDoneEntry } from '@/lib/work-done'

const MONTH_NAMES = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
]
const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']

export function WorkDoneViewerWorkspace({ role }: { role: 'student' | 'parent' }) {
  if (role === 'parent') {
    return <ParentWorkDoneView />
  }
  return <WorkDoneFeed studentId={null} title="Work Done & Class Log" subtitle="See the subjects, topics, and portions your tutors have shared for each day." />
}

function ParentWorkDoneView() {
  const family = useLinkedStudents()
  if (family.error) {
    return <ParentErrorState error={family.error} onRetry={family.refresh} />
  }
  if (family.loading) {
    return <p className="py-10 text-center text-sm text-muted-foreground">Loading linked students…</p>
  }
  if (!family.selectedId) {
    return <NoStudentsLinked />
  }
  return (
    <div className="space-y-4">
      <StudentSelector students={family.students} value={family.selectedId} onChange={family.select} />
      <WorkDoneFeed
        key={family.selectedId}
        studentId={family.selectedId}
        title="Work Done & Class Log"
        subtitle="View shared daily subjects, topics, and portions completed for your child."
      />
    </div>
  )
}

function WorkDoneFeed({
  studentId,
  title,
  subtitle,
}: {
  studentId: string | null
  title: string
  subtitle: string
}) {
  const supabase = useMemo(() => createClient(), [])
  const todayIso = getTodayIST()
  const [monthCursor, setMonthCursor] = useState(() => ({
    year: Number(todayIso.slice(0, 4)),
    month0: Number(todayIso.slice(5, 7)) - 1,
  }))
  const [viewMode, setViewMode] = useState<'calendar' | 'list'>('list')
  const [entries, setEntries] = useState<SharedWorkDoneEntry[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)

  const monthValue = `${monthCursor.year}-${String(monthCursor.month0 + 1).padStart(2, '0')}`
  const lastDay = new Date(Date.UTC(monthCursor.year, monthCursor.month0 + 1, 0)).getUTCDate()
  const monthStart = `${monthValue}-01`
  const monthEnd = `${monthValue}-${String(lastDay).padStart(2, '0')}`
  const firstWeekdayOffset = new Date(Date.UTC(monthCursor.year, monthCursor.month0, 1)).getUTCDay()

  const load = useCallback(async () => {
    setLoading(true)
    try {
      const { data, error: rpcError } = await supabase.rpc('get_shared_work_done', {
        p_month_start: monthStart,
        p_month_end: monthEnd,
        p_student_id: studentId,
      })
      if (rpcError) throw rpcError
      setEntries((data || []) as SharedWorkDoneEntry[])
      setError(null)
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Could not load work-done log')
      setEntries([])
    } finally {
      setLoading(false)
    }
  }, [supabase, monthStart, monthEnd, studentId])

  useEffect(() => {
    void load()
    const onVisible = () => {
      if (document.visibilityState === 'visible') void load()
    }
    document.addEventListener('visibilitychange', onVisible)
    return () => document.removeEventListener('visibilitychange', onVisible)
  }, [load])

  const byDate = useMemo(() => {
    const map = new Map<string, SharedWorkDoneEntry[]>()
    for (const e of entries) {
      const arr = map.get(e.entry_date) ?? []
      arr.push(e)
      map.set(e.entry_date, arr)
    }
    return map
  }, [entries])

  const dates = useMemo(() => Array.from(byDate.keys()).sort((a, b) => b.localeCompare(a)), [byDate])

  const shiftMonth = (delta: number) => {
    setMonthCursor((prev) => {
      const d = new Date(Date.UTC(prev.year, prev.month0 + delta, 1))
      return { year: d.getUTCFullYear(), month0: d.getUTCMonth() }
    })
  }

  return (
    <div className="space-y-6 pb-12">
      <section className="rounded-3xl border border-slate-200/80 bg-gradient-to-br from-indigo-50 via-white to-purple-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="inline-flex items-center gap-2 rounded-full border border-indigo-200 bg-white/80 px-3 py-1 text-xs font-semibold text-indigo-800 dark:border-indigo-800 dark:bg-slate-900/70 dark:text-indigo-300 mb-2">
          <BookOpen className="h-3.5 w-3.5" />
          Shared Class Log
        </div>
        <h1 className="text-2xl font-bold tracking-tight">{title}</h1>
        <p className="text-sm text-muted-foreground mt-1">{subtitle}</p>
      </section>

      <div className="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-slate-200/80 bg-white p-4 shadow-sm dark:border-slate-800 dark:bg-slate-900">
        <div className="flex items-center gap-2">
          <Button variant="outline" size="icon" className="h-9 w-9 rounded-xl" onClick={() => shiftMonth(-1)} aria-label="Previous month">
            <ChevronLeft className="h-4 w-4" />
          </Button>
          <span className="min-w-[140px] text-center text-sm font-bold">
            {MONTH_NAMES[monthCursor.month0]} {monthCursor.year}
          </span>
          <Button variant="outline" size="icon" className="h-9 w-9 rounded-xl" onClick={() => shiftMonth(1)} aria-label="Next month">
            <ChevronRight className="h-4 w-4" />
          </Button>
        </div>

        <div className="flex items-center gap-2">
          <div className="flex items-center rounded-xl border border-slate-200 bg-slate-100 p-0.5 dark:border-slate-700 dark:bg-slate-800">
            <button
              type="button"
              onClick={() => setViewMode('list')}
              className={`flex items-center gap-1 rounded-lg px-2.5 py-1 text-xs font-medium ${
                viewMode === 'list' ? 'bg-white shadow-2xs dark:bg-slate-900' : 'text-slate-600 dark:text-slate-400'
              }`}
            >
              <List className="h-3.5 w-3.5" />
              List
            </button>
            <button
              type="button"
              onClick={() => setViewMode('calendar')}
              className={`flex items-center gap-1 rounded-lg px-2.5 py-1 text-xs font-medium ${
                viewMode === 'calendar' ? 'bg-white shadow-2xs dark:bg-slate-900' : 'text-slate-600 dark:text-slate-400'
              }`}
            >
              <CalendarDays className="h-3.5 w-3.5" />
              Calendar
            </button>
          </div>
          <Button variant="ghost" size="icon" className="h-9 w-9" onClick={() => void load()} aria-label="Refresh">
            <RefreshCw className={`h-4 w-4 ${loading ? 'animate-spin' : ''}`} />
          </Button>
        </div>
      </div>

      {loading ? (
        <p className="py-10 text-center text-sm text-muted-foreground" role="status">Loading shared class log…</p>
      ) : error ? (
        <Card>
          <CardContent className="py-10 text-center space-y-2">
            <p className="text-sm text-red-600">{error}</p>
            <Button variant="outline" size="sm" onClick={() => void load()}>Retry</Button>
          </CardContent>
        </Card>
      ) : entries.length === 0 ? (
        <Card>
          <CardContent className="py-12 text-center space-y-1">
            <BookOpen className="h-10 w-10 mx-auto text-muted-foreground/50" />
            <p className="text-sm font-medium">No updates shared for {MONTH_NAMES[monthCursor.month0]}</p>
            <p className="text-xs text-muted-foreground">Entries appear here when your tutor shares them.</p>
          </CardContent>
        </Card>
      ) : viewMode === 'calendar' ? (
        <Card className="overflow-hidden">
          <CardHeader className="p-4 border-b bg-slate-50/70 dark:bg-slate-900/50">
            <CardTitle className="text-sm font-semibold">{MONTH_NAMES[monthCursor.month0]} {monthCursor.year}</CardTitle>
          </CardHeader>
          <CardContent className="p-2.5 sm:p-4">
            <div className="grid grid-cols-7 gap-1 sm:gap-2 mb-2 text-center">
              {WEEKDAYS.map((wd) => (
                <div key={wd} className="rounded-lg bg-slate-100/70 py-1 text-[11px] font-bold text-slate-600 dark:bg-slate-800/60 dark:text-slate-300">
                  {wd}
                </div>
              ))}
            </div>
            <div className="grid grid-cols-7 gap-1 sm:gap-2">
              {Array.from({ length: firstWeekdayOffset }).map((_, i) => (
                <div key={`pad-${i}`} className="min-h-[76px] sm:min-h-[96px] rounded-xl border border-dashed border-slate-200/40" />
              ))}
              {Array.from({ length: lastDay }).map((_, idx) => {
                const day = idx + 1
                const dateStr = `${monthValue}-${String(day).padStart(2, '0')}`
                const items = byDate.get(dateStr) ?? []
                const isToday = dateStr === todayIso
                return (
                  <div
                    key={dateStr}
                    className={`min-h-[76px] sm:min-h-[96px] rounded-xl border p-1.5 space-y-1 ${
                      isToday ? 'border-indigo-500 bg-indigo-50/40 dark:bg-indigo-950/20' : 'border-slate-200 dark:border-slate-800'
                    }`}
                  >
                    <span className={`inline-flex h-5 w-5 items-center justify-center rounded-full text-[11px] font-bold ${isToday ? 'bg-indigo-600 text-white' : ''}`}>
                      {day}
                    </span>
                    {items.slice(0, 2).map((item) => (
                      <div key={item.id} className="rounded bg-indigo-100/90 px-1 py-0.5 text-[10px] font-medium text-indigo-900 truncate dark:bg-indigo-950/70 dark:text-indigo-200">
                        {item.subject || item.topic || 'Update'}
                      </div>
                    ))}
                    {items.length > 2 && (
                      <div className="text-[10px] text-indigo-600 font-medium">+{items.length - 2} more</div>
                    )}
                  </div>
                )
              })}
            </div>
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-4">
          {dates.map((dateStr) => (
            <div key={dateStr} className="space-y-2">
              <h2 className="text-xs font-bold uppercase tracking-wide text-muted-foreground px-1">
                {dateStr}
              </h2>
              {(byDate.get(dateStr) ?? []).map((entry) => {
                const timeRange = formatWorkDoneTimeRange(entry.start_time, entry.end_time)
                return (
                  <Card key={entry.id} className="shadow-2xs">
                    <CardContent className="p-4 space-y-1.5">
                      <div className="flex flex-wrap items-center gap-2">
                        {entry.subject && (
                          <span className="text-sm font-bold text-slate-900 dark:text-slate-100">
                            {entry.subject}
                          </span>
                        )}
                        {timeRange && (
                          <span className="inline-flex items-center gap-1 rounded-md bg-slate-100 px-2 py-0.5 text-xs font-medium text-slate-700 dark:bg-slate-800 dark:text-slate-300">
                            <Clock className="h-3 w-3" />
                            {timeRange}
                          </span>
                        )}
                        <span className="rounded-full bg-indigo-100 px-2 py-0.5 text-[10px] font-semibold text-indigo-700 dark:bg-indigo-950/70 dark:text-indigo-300">
                          {entry.scope_type === 'student' ? 'Personal' : entry.batch_name || 'Class'}
                        </span>
                      </div>
                      {entry.topic && (
                        <p className="text-xs font-semibold text-indigo-600 dark:text-indigo-400">
                          {entry.topic}
                        </p>
                      )}
                      {entry.portions_completed && (
                        <p className="text-sm text-slate-700 dark:text-slate-200">
                          {entry.portions_completed}
                        </p>
                      )}
                      {entry.pages_completed && (
                        <p className="inline-flex items-center gap-1.5 text-xs text-muted-foreground">
                          <FileText className="h-3.5 w-3.5" />
                          Pages: {entry.pages_completed}
                        </p>
                      )}
                      {entry.tutor_name && (
                        <p className="inline-flex items-center gap-1.5 text-xs text-muted-foreground ml-3">
                          <UserRound className="h-3.5 w-3.5" />
                          {entry.tutor_name}
                        </p>
                      )}
                      {entry.notes && (
                        <p className="rounded-lg bg-slate-50 px-3 py-2 text-xs text-slate-600 dark:bg-slate-900 dark:text-slate-300">
                          {entry.notes}
                        </p>
                      )}
                    </CardContent>
                  </Card>
                )
              })}
            </div>
          ))}
        </div>
      )}
    </div>
  )
}
