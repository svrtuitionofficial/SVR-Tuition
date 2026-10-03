'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Attendance } from '@/types/database'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { getStartOfMonthIST, getEndOfMonthIST } from '@/lib/date-utils'
import { Button } from '@/components/ui/button'
import { cn } from '@/lib/utils'
import { useLinkedStudents } from '@/components/parent/useLinkedStudents'
import { NoStudentsLinked, ParentErrorState, ReadOnlyNotice, StudentSelector } from '@/components/parent/ParentShared'
import { Calendar, CheckCircle, XCircle, Clock, ChevronLeft, ChevronRight, RefreshCw } from 'lucide-react'

type AttendanceRow = Attendance & { batch?: { name: string } }

const STATUS: Record<string, { color: string; bg: string; label: string; Icon: typeof CheckCircle }> = {
  present: { color: 'text-green-500', bg: 'bg-green-500/20 border-green-500/30', label: 'Present', Icon: CheckCircle },
  absent: { color: 'text-red-500', bg: 'bg-red-500/20 border-red-500/30', label: 'Absent', Icon: XCircle },
  late: { color: 'text-amber-500', bg: 'bg-amber-500/20 border-amber-500/30', label: 'Late', Icon: Clock },
}

function monthKeyOf(d: Date) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`
}

export default function ParentAttendancePage() {
  const supabase = useMemo(() => createClient(), [])
  const ls = useLinkedStudents()
  const sid = ls.selectedId
  const [currentMonth, setCurrentMonth] = useState(new Date())
  const [month, setMonth] = useState<{ key: string; rows: AttendanceRow[] } | null>(null)
  const [monthError, setMonthError] = useState<string | null>(null)

  const key = `${sid}:${monthKeyOf(currentMonth)}`

  const loadAttendance = useCallback(async () => {
    if (!sid || !ls.uid) return
    const cacheKey = `offline:parent-attendance:${ls.uid}:${sid}:${monthKeyOf(currentMonth)}`
    try {
      const cached = await readOfflineCache<AttendanceRow[]>(cacheKey)
      if (cached && cached.length > 0) {
        setMonth({ key, rows: cached })
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }
      const { data, error } = await supabase
        .from('attendance')
        .select('*, batch:batches(name)')
        .eq('student_id', sid)
        .gte('date', getStartOfMonthIST(currentMonth))
        .lte('date', getEndOfMonthIST(currentMonth))
        .order('date', { ascending: true })
      if (error) throw error
      const next = (data || []) as AttendanceRow[]
      setMonth({ key, rows: next })
      setMonthError(null)
      await writeOfflineCache(cacheKey, next, 20 * 60 * 1000)
    } catch (e) {
      setMonthError(e instanceof Error ? e.message : 'Could not load attendance')
    }
  }, [supabase, sid, ls.uid, currentMonth, key])

  useEffect(() => {
    void loadAttendance()
  }, [loadAttendance])

  const rows = month?.key === key ? month.rows : null

  const days = useMemo(() => {
    const year = currentMonth.getFullYear()
    const m = currentMonth.getMonth()
    const daysInMonth = new Date(year, m + 1, 0).getDate()
    const firstDayOfMonth = new Date(year, m, 1).getDay()
    const byDate = new Map<string, AttendanceRow[]>()
    for (const a of rows ?? []) {
      const list = byDate.get(a.date) || []
      list.push(a)
      byDate.set(a.date, list)
    }
    const out: Array<{ day: number; date: string; attendance: AttendanceRow[] } | null> = []
    for (let i = 0; i < firstDayOfMonth; i++) out.push(null)
    for (let day = 1; day <= daysInMonth; day++) {
      const dateStr = `${year}-${String(m + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`
      out.push({ day, date: dateStr, attendance: byDate.get(dateStr) || [] })
    }
    return out
  }, [currentMonth, rows])

  const presentDays = rows?.filter((a) => a.status === 'present').length ?? 0
  const absentDays = rows?.filter((a) => a.status === 'absent').length ?? 0
  const lateDays = rows?.filter((a) => a.status === 'late').length ?? 0
  const totalDays = rows?.length ?? 0
  const attendanceRate = totalDays > 0 ? (presentDays / totalDays) * 100 : 0

  if (ls.loading && ls.students.length === 0) {
    return (
      <div className="min-h-screen flex items-center justify-center">
        <div className="animate-spin rounded-full h-12 w-12 border-t-2 border-b-2 border-amber-500"></div>
      </div>
    )
  }

  if (ls.error && ls.students.length === 0) {
    return <ParentErrorState error={ls.error} onRetry={() => void ls.refresh()} />
  }

  if (ls.students.length === 0) {
    return <NoStudentsLinked />
  }

  return (
    <div className="space-y-8">
      {/* Header */}
      <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
        <div>
          <h1 className="text-3xl font-bold text-foreground flex items-center gap-3">
            <div className="p-2 rounded-xl bg-gradient-to-br from-green-400/20 to-emerald-500/20">
              <Calendar className="w-8 h-8 text-green-400" />
            </div>
            Attendance Records
          </h1>
          <p className="text-muted-foreground mt-1">View your child&apos;s attendance history</p>
        </div>

        <div className="flex items-center gap-2 flex-wrap">
          <StudentSelector students={ls.students} value={ls.selectedId} onChange={ls.select} />
          <Button
            variant="outline"
            size="icon-sm"
            className="rounded-xl"
            onClick={() => {
              void ls.refresh()
              void loadAttendance()
            }}
            aria-label="Refresh attendance"
            title="Refresh"
          >
            <RefreshCw className={cn('w-4 h-4', ls.refreshing && 'animate-spin')} />
          </Button>
        </div>
      </div>

      {/* Stats */}
      <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
        <div className="p-4 rounded-xl bg-green-500/10 border border-green-500/20">
          <div className="flex items-center gap-2 mb-2">
            <CheckCircle className="w-5 h-5 text-green-500" />
            <span className="text-sm text-muted-foreground">Present</span>
          </div>
          <p className="text-2xl font-bold text-green-500">{presentDays}</p>
        </div>
        <div className="p-4 rounded-xl bg-red-500/10 border border-red-500/20">
          <div className="flex items-center gap-2 mb-2">
            <XCircle className="w-5 h-5 text-red-500" />
            <span className="text-sm text-muted-foreground">Absent</span>
          </div>
          <p className="text-2xl font-bold text-red-500">{absentDays}</p>
        </div>
        <div className="p-4 rounded-xl bg-amber-500/10 border border-amber-500/20">
          <div className="flex items-center gap-2 mb-2">
            <Clock className="w-5 h-5 text-amber-500" />
            <span className="text-sm text-muted-foreground">Late</span>
          </div>
          <p className="text-2xl font-bold text-amber-500">{lateDays}</p>
        </div>
        <div className="p-4 rounded-xl bg-blue-500/10 border border-blue-500/20">
          <div className="flex items-center gap-2 mb-2">
            <Calendar className="w-5 h-5 text-blue-500" />
            <span className="text-sm text-muted-foreground">Rate</span>
          </div>
          <p className="text-2xl font-bold text-blue-500">{attendanceRate.toFixed(1)}%</p>
        </div>
      </div>

      {/* Calendar */}
      <div className="p-4 sm:p-6 rounded-2xl bg-card border border-border backdrop-blur-sm">
        <div className="flex items-center justify-between mb-6">
          <Button type="button" variant="ghost" size="icon-sm" onClick={() => setCurrentMonth(new Date(currentMonth.getFullYear(), currentMonth.getMonth() - 1, 1))} aria-label="Previous month" className="text-muted-foreground">
            <ChevronLeft className="w-5 h-5" />
          </Button>
          <h2 className="text-lg sm:text-xl font-semibold text-foreground truncate">{currentMonth.toLocaleDateString('en-IN', { month: 'long', year: 'numeric' })}</h2>
          <Button type="button" variant="ghost" size="icon-sm" onClick={() => setCurrentMonth(new Date(currentMonth.getFullYear(), currentMonth.getMonth() + 1, 1))} aria-label="Next month" className="text-muted-foreground">
            <ChevronRight className="w-5 h-5" />
          </Button>
        </div>

        {rows === null ? (
          monthError ? (
            <ParentErrorState error={monthError} onRetry={() => void loadAttendance()} />
          ) : (
            <div className="h-64 rounded-xl bg-muted animate-pulse" />
          )
        ) : (
          <>
            <div className="grid grid-cols-7 gap-1 sm:gap-2 mb-2">
              {['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map((day) => (
                <div key={day} className="text-center text-xs sm:text-sm font-medium text-muted-foreground py-2">
                  {day}
                </div>
              ))}
            </div>

            <div className="grid grid-cols-7 gap-1 sm:gap-2">
              {days.map((dayData, index) => {
                const status = dayData && dayData.attendance.length > 0 ? STATUS[dayData.attendance[0].status] : null
                return (
                  <div
                    key={index}
                    title={status && dayData ? `${dayData.date}: ${status.label}` : undefined}
                    className={cn(
                      'aspect-square p-1 sm:p-2 rounded-lg sm:rounded-xl border transition-colors',
                      dayData ? (status ? status.bg : 'bg-muted border-border') : 'bg-transparent border-transparent'
                    )}
                  >
                    {dayData && (
                      <div className="h-full flex flex-col items-center justify-center gap-0.5">
                        <span className="text-[11px] sm:text-sm text-foreground">{dayData.day}</span>
                        {status && <status.Icon className={cn('w-3 h-3 sm:w-4 sm:h-4', status.color)} />}
                      </div>
                    )}
                  </div>
                )
              })}
            </div>
          </>
        )}

        <div className="flex items-center justify-center gap-6 mt-6 pt-6 border-t border-border flex-wrap">
          {Object.values(STATUS).map((s) => (
            <div key={s.label} className="flex items-center gap-2">
              <s.Icon className={cn('w-4 h-4', s.color)} />
              <span className="text-sm text-muted-foreground">{s.label}</span>
            </div>
          ))}
        </div>
      </div>

      <ReadOnlyNotice text="This is a read-only view. Contact the tuition center for any attendance corrections." />
    </div>
  )
}
