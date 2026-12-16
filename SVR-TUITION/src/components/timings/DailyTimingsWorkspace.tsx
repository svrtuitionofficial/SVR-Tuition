'use client'

import React, { useState, useEffect, useMemo, useCallback, useRef } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import {
  Sun,
  Moon,
  Calendar as CalendarIcon,
  ChevronLeft,
  ChevronRight,
  Clock,
  Sparkles,
  Layers,
  Plus,
  Edit2,
  Palmtree,
  CheckCircle2,
  CalendarDays,
  List,
  Filter,
  RefreshCw,
  Info,
  CalendarRange
} from 'lucide-react'
import { TuitionTiming, TuitionTimingInsert } from '@/types/database'
import {
  BatchOption,
  DayTimingData,
  formatTimeDisplay,
  formatTimeRange
} from '@/types/timings'
import { TimingEntryDialog } from './TimingEntryDialog'
import { getTodayIST, getStartOfMonthIST, getEndOfMonthIST, formatDateIST } from '@/lib/date-utils'
import { toast } from 'sonner'

interface DailyTimingsWorkspaceProps {
  role: 'admin' | 'tutor'
  batches: BatchOption[]
  initialBatchId?: string | null
  /**
   * Tutors: start on their own batch and warn before writing the centre-wide schedule, which is the admin's.
   * Admin leaves this off and keeps landing on Center-Wide.
   */
  preferBatchScope?: boolean
}

const MONTH_NAMES = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December'
]

const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']

export function DailyTimingsWorkspace({
  role,
  batches,
  initialBatchId = null,
  preferBatchScope = false,
}: DailyTimingsWorkspaceProps) {
  const supabase = useMemo(() => createClient(), [])

  // Active month/year navigation state
  const [currentDate, setCurrentDate] = useState(() => new Date())
  const [selectedBatchId, setSelectedBatchId] = useState<string | null>(initialBatchId)
  const [viewMode, setViewMode] = useState<'calendar' | 'list'>('calendar')
  // Set once the user deliberately picks Center-Wide, so the preferBatchScope default does not snap back.
  const centerChosen = useRef(false)

  useEffect(() => {
    if (preferBatchScope && !centerChosen.current && selectedBatchId === null && batches.length > 0) {
      setSelectedBatchId(batches[0].id)
    }
  }, [batches, preferBatchScope])

  // Timings data from Supabase
  const [timings, setTimings] = useState<TuitionTiming[]>([])
  const [loading, setLoading] = useState(true)

  // Dialog State
  const [isDialogOpen, setIsDialogOpen] = useState(false)
  const [activeDialogDate, setActiveDialogDate] = useState<string>('')
  const [activeTimingData, setActiveTimingData] = useState<TuitionTiming | null>(null)

  const selectedYear = currentDate.getFullYear()
  const selectedMonth = currentDate.getMonth() // 0-indexed

  // Format month bounds for database query
  const monthStartIso = useMemo(() => {
    return getStartOfMonthIST(new Date(selectedYear, selectedMonth, 1))
  }, [selectedYear, selectedMonth])

  const monthEndIso = useMemo(() => {
    return getEndOfMonthIST(new Date(selectedYear, selectedMonth, 1))
  }, [selectedYear, selectedMonth])

  // Fetch timings for current month and selected batch
  const fetchMonthlyTimings = useCallback(async () => {
    setLoading(true)
    try {
      let query = supabase
        .from('tuition_timings')
        .select('*')
        .gte('date', monthStartIso)
        .lte('date', monthEndIso)

      if (selectedBatchId) {
        query = query.eq('batch_id', selectedBatchId)
      } else {
        query = query.is('batch_id', null)
      }

      const { data, error } = await query.order('date', { ascending: true })

      if (error) {
        // Table might not exist or error occurred
        console.warn('Could not fetch tuition_timings:', error)
        setTimings([])
      } else {
        setTimings((data || []) as TuitionTiming[])
      }
    } catch (err) {
      console.error('Fetch error:', err)
      setTimings([])
    } finally {
      setLoading(false)
    }
  }, [supabase, monthStartIso, monthEndIso, selectedBatchId])

  useEffect(() => {
    fetchMonthlyTimings()
  }, [fetchMonthlyTimings])

  // Month navigation helpers
  const handlePrevMonth = () => {
    setCurrentDate((prev) => new Date(prev.getFullYear(), prev.getMonth() - 1, 1))
  }

  const handleNextMonth = () => {
    setCurrentDate((prev) => new Date(prev.getFullYear(), prev.getMonth() + 1, 1))
  }

  const handleJumpToToday = () => {
    setCurrentDate(new Date())
  }

  // Map of timings by date string
  const timingsMap = useMemo(() => {
    const map = new Map<string, TuitionTiming>()
    for (const t of timings) {
      map.set(t.date, t)
    }
    return map
  }, [timings])

  // Calculate calendar grid days for current month
  const calendarDays = useMemo<DayTimingData[]>(() => {
    const totalDaysInMonth = new Date(selectedYear, selectedMonth + 1, 0).getDate()
    const todayIso = getTodayIST()
    const days: DayTimingData[] = []

    for (let day = 1; day <= totalDaysInMonth; day++) {
      const dateObj = new Date(selectedYear, selectedMonth, day)
      const dateStr = `${selectedYear}-${String(selectedMonth + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`
      const dayIndex = dateObj.getDay()

      days.push({
        date: dateStr,
        dayNumber: day,
        dayName: WEEKDAYS[dayIndex],
        isToday: dateStr === todayIso,
        isPast: dateStr < todayIso,
        isWeekend: dayIndex === 0 || dayIndex === 6,
        timing: timingsMap.get(dateStr) || null,
      })
    }

    return days
  }, [selectedYear, selectedMonth, timingsMap])

  // First day offset (0 = Sunday, 1 = Monday, etc.)
  const firstDayWeekdayOffset = useMemo(() => {
    return new Date(selectedYear, selectedMonth, 1).getDay()
  }, [selectedYear, selectedMonth])

  // Summary statistics for the month
  const stats = useMemo(() => {
    let morningCount = 0
    let eveningCount = 0
    let holidayCount = 0

    for (const day of calendarDays) {
      if (day.timing) {
        if (day.timing.is_holiday) {
          holidayCount++
        } else {
          if (day.timing.morning_active && day.timing.morning_start_time) {
            morningCount++
          }
          if (day.timing.evening_active && day.timing.evening_start_time) {
            eveningCount++
          }
        }
      }
    }

    return {
      morningCount,
      eveningCount,
      holidayCount,
      totalDays: calendarDays.length,
    }
  }, [calendarDays])

  // Open entry modal for a specific day
  const handleOpenDayModal = (dateStr: string, existing?: TuitionTiming | null) => {
    setActiveDialogDate(dateStr)
    setActiveTimingData(existing || timingsMap.get(dateStr) || null)
    setIsDialogOpen(true)
  }

  // Handle Save (with single day or bulk weekdays/saturdays option)
  const handleSaveTiming = async (
    payload: Partial<TuitionTimingInsert>,
    bulkOption: 'single' | 'weekdays' | 'saturdays' | 'all-month' = 'single'
  ) => {
    const { data: authData } = await supabase.auth.getUser()
    const currentUserId = authData.user?.id || null

    const datesToUpdate: string[] = []

    if (bulkOption === 'single') {
      datesToUpdate.push(payload.date || activeDialogDate)
    } else {
      const totalDays = new Date(selectedYear, selectedMonth + 1, 0).getDate()

      for (let day = 1; day <= totalDays; day++) {
        const d = new Date(selectedYear, selectedMonth, day)
        const dayOfWeek = d.getDay()
        const dateStr = `${selectedYear}-${String(selectedMonth + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`

        if (bulkOption === 'weekdays' && dayOfWeek >= 1 && dayOfWeek <= 5) {
          datesToUpdate.push(dateStr)
        } else if (bulkOption === 'saturdays' && dayOfWeek === 6) {
          datesToUpdate.push(dateStr)
        } else if (bulkOption === 'all-month') {
          datesToUpdate.push(dateStr)
        }
      }
    }

    // Check for existing records for these dates and batch scope
    let existingQuery = supabase
      .from('tuition_timings')
      .select('id, date')
      .in('date', datesToUpdate)

    if (payload.batch_id) {
      existingQuery = existingQuery.eq('batch_id', payload.batch_id)
    } else {
      existingQuery = existingQuery.is('batch_id', null)
    }

    const { data: existingRecords, error: fetchErr } = await existingQuery
    if (fetchErr) {
      throw fetchErr
    }

    const existingMap = new Map((existingRecords || []).map((r: { id: string; date: string }) => [r.date, r.id]))
    const updates: any[] = []
    const inserts: any[] = []

    for (const d of datesToUpdate) {
      const rowData = {
        ...payload,
        date: d,
        created_by: currentUserId,
        updated_by: currentUserId,
        updated_at: new Date().toISOString(),
      }

      const existingId = existingMap.get(d)
      if (existingId) {
        updates.push({ ...rowData, id: existingId })
      } else {
        inserts.push(rowData)
      }
    }

    if (updates.length > 0) {
      const { error: updateErr } = await supabase
        .from('tuition_timings')
        .upsert(updates, { onConflict: 'id' })

      if (updateErr) {
        throw updateErr
      }
    }

    if (inserts.length > 0) {
      const { error: insertErr } = await supabase
        .from('tuition_timings')
        .insert(inserts)

      if (insertErr) {
        throw insertErr
      }
    }

    toast.success(
      bulkOption === 'single'
        ? `Saved tuition timings for ${payload.date}`
        : `Applied tuition timings to ${datesToUpdate.length} days in ${MONTH_NAMES[selectedMonth]}`
    )

    // The dialog can save under a different scope than the calendar is showing. Follow it, or the day still
    // reads "+ Set time" and "Remove Entry" would delete the other scope's row.
    const savedScope = payload.batch_id ?? null
    if (savedScope !== selectedBatchId) {
      centerChosen.current = savedScope === null
      setSelectedBatchId(savedScope) // the scope change refetches
      return
    }

    await fetchMonthlyTimings()
  }

  // Handle Delete
  const handleDeleteTiming = async (id: string) => {
    const { error } = await supabase
      .from('tuition_timings')
      .delete()
      .eq('id', id)

    if (error) {
      throw error
    }

    toast.success('Removed tuition timings for date')
    await fetchMonthlyTimings()
  }

  // Bulk Apply Standard Timings to Entire Month
  const handleApplyDefaultMonthTimings = async () => {
    const centerWideWarning =
      '\n\nThis writes the CENTRE-WIDE schedule every batch falls back to, not just your batch. Pick your batch above first if you only meant your own.'
    const scopeWarning = selectedBatchId === null && preferBatchScope ? centerWideWarning : ''
    if (!confirm(`Apply standard SVR tuition timings (Morning 06:00-08:00, Evening 17:30-20:30, Sunday Holidays) to all of ${MONTH_NAMES[selectedMonth]} ${selectedYear}?${scopeWarning}`)) {
      return
    }

    setLoading(true)
    try {
      const { data: authData } = await supabase.auth.getUser()
      const currentUserId = authData.user?.id || null
      const totalDays = new Date(selectedYear, selectedMonth + 1, 0).getDate()
      const rows = []

      for (let day = 1; day <= totalDays; day++) {
        const d = new Date(selectedYear, selectedMonth, day)
        const isSunday = d.getDay() === 0
        const dateStr = `${selectedYear}-${String(selectedMonth + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`

        rows.push({
          batch_id: selectedBatchId || null,
          date: dateStr,
          is_holiday: isSunday,
          holiday_reason: isSunday ? 'Sunday Holiday' : null,
          morning_active: !isSunday,
          morning_start_time: !isSunday ? '06:00' : null,
          morning_end_time: !isSunday ? '08:00' : null,
          evening_active: !isSunday,
          evening_start_time: !isSunday ? '17:30' : null,
          evening_end_time: !isSunday ? '20:30' : null,
          created_by: currentUserId,
          updated_by: currentUserId,
          updated_at: new Date().toISOString(),
        })
      }

      const allDates = rows.map((r) => r.date)
      let existingQuery = supabase
        .from('tuition_timings')
        .select('id, date')
        .in('date', allDates)

      if (selectedBatchId) {
        existingQuery = existingQuery.eq('batch_id', selectedBatchId)
      } else {
        existingQuery = existingQuery.is('batch_id', null)
      }

      const { data: existingRecords, error: fetchErr } = await existingQuery
      if (fetchErr) throw fetchErr

      const existingMap = new Map((existingRecords || []).map((r: { id: string; date: string }) => [r.date, r.id]))
      const updates: any[] = []
      const inserts: any[] = []

      for (const row of rows) {
        const existingId = existingMap.get(row.date)
        if (existingId) {
          updates.push({ ...row, id: existingId })
        } else {
          inserts.push(row)
        }
      }

      if (updates.length > 0) {
        const { error: updateErr } = await supabase
          .from('tuition_timings')
          .upsert(updates, { onConflict: 'id' })
        if (updateErr) throw updateErr
      }

      if (inserts.length > 0) {
        const { error: insertErr } = await supabase
          .from('tuition_timings')
          .insert(inserts)
        if (insertErr) throw insertErr
      }

      toast.success(`Standard timings configured for all ${totalDays} days of ${MONTH_NAMES[selectedMonth]}`)
      await fetchMonthlyTimings()
    } catch (err: any) {
      toast.error(err?.message || 'Failed to apply default month schedule')
    } finally {
      setLoading(false)
    }
  }

  const todayIso = getTodayIST()

  return (
    <div className="space-y-6">
      {/* Header Banner */}
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/80 bg-gradient-to-br from-emerald-50 via-white to-sky-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950 lg:p-8">
        <div className="absolute -right-12 -top-12 h-44 w-44 rounded-full bg-emerald-500/10 blur-3xl" />
        <div className="absolute -left-10 -bottom-10 h-40 w-40 rounded-full bg-amber-500/10 blur-3xl" />
        <div className="relative flex flex-col md:flex-row md:items-center justify-between gap-6">
          <div className="space-y-2">
            <div className="inline-flex items-center gap-2 rounded-full border border-emerald-200 bg-white/80 px-3 py-1 text-xs font-semibold tracking-wide text-emerald-800 dark:border-emerald-800 dark:bg-slate-900/70 dark:text-emerald-300">
              <Clock className="h-3.5 w-3.5" />
              Daily Tuition Timings Console
            </div>
            <h1 className="text-2xl lg:text-3xl font-bold tracking-tight text-slate-900 dark:text-slate-100">
              Morning & Evening Tuition Timings
            </h1>
            <p className="max-w-2xl text-sm text-slate-600 dark:text-slate-300">
              Configure daily morning and evening session hours for any day of the month. Keep students, parents, and tutors informed with live schedules.
            </p>
          </div>

          <div className="flex flex-wrap items-center gap-2.5">
            <Button
              onClick={() => handleOpenDayModal(todayIso)}
              className="gap-2 bg-emerald-600 hover:bg-emerald-700 text-white font-semibold text-sm shadow-md"
            >
              <Plus className="w-4 h-4" />
              Set Today&apos;s Timing
            </Button>
            <Button
              variant="outline"
              onClick={handleApplyDefaultMonthTimings}
              className="gap-2 text-xs border-slate-300 dark:border-slate-700"
            >
              <Sparkles className="w-3.5 h-3.5 text-amber-500" />
              Auto-Fill Standard Month
            </Button>
          </div>
        </div>
      </section>

      {/* Control Toolbar: Month Selector, Batch Filter, View Switch */}
      <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-4 p-4 rounded-2xl border border-slate-200/80 bg-white shadow-sm dark:border-slate-800 dark:bg-slate-900">
        {/* Month Navigation */}
        <div className="flex items-center gap-2">
          <Button
            variant="outline"
            size="icon"
            onClick={handlePrevMonth}
            className="h-9 w-9 rounded-xl"
            title="Previous Month"
          >
            <ChevronLeft className="w-4 h-4" />
          </Button>

          <div className="flex items-center gap-2">
            <h2 className="text-lg font-bold text-slate-900 dark:text-white min-w-[160px] text-center">
              {MONTH_NAMES[selectedMonth]} {selectedYear}
            </h2>
            <Button
              variant="ghost"
              size="sm"
              onClick={handleJumpToToday}
              className="text-xs text-emerald-600 hover:text-emerald-700 dark:text-emerald-400 h-8 font-semibold"
            >
              Today
            </Button>
          </div>

          <Button
            variant="outline"
            size="icon"
            onClick={handleNextMonth}
            className="h-9 w-9 rounded-xl"
            title="Next Month"
          >
            <ChevronRight className="w-4 h-4" />
          </Button>
        </div>

        {/* Filters and View Toggles */}
        <div className="flex flex-wrap items-center gap-3">
          {/* Batch Selector Dropdown */}
          <div className="flex items-center gap-2">
            <Filter className="w-4 h-4 text-slate-500 dark:text-slate-400" />
            <select
              value={selectedBatchId || ''}
              aria-label="Schedule scope"
              onChange={(e) => {
                centerChosen.current = e.target.value === ''
                setSelectedBatchId(e.target.value || null)
              }}
              className="h-9 rounded-xl border border-slate-300 bg-slate-50 px-3 py-1 text-xs font-medium text-slate-900 shadow-sm focus:border-emerald-500 focus:outline-none dark:border-slate-700 dark:bg-slate-800 dark:text-slate-100"
            >
              <option value="">🏫 Center-Wide (General Daily Schedule)</option>
              {batches.map((b) => (
                <option key={b.id} value={b.id}>
                  📚 {b.name} - {b.subject}
                </option>
              ))}
            </select>
          </div>

          {/* View Mode Toggle */}
          <div className="flex items-center rounded-xl border border-slate-200 bg-slate-100 p-0.5 dark:border-slate-700 dark:bg-slate-800">
            <button
              onClick={() => setViewMode('calendar')}
              className={`flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-medium transition-all ${
                viewMode === 'calendar'
                  ? 'bg-white text-slate-900 shadow-sm dark:bg-slate-900 dark:text-white'
                  : 'text-slate-600 hover:text-slate-900 dark:text-slate-400 dark:hover:text-white'
              }`}
            >
              <CalendarDays className="w-3.5 h-3.5" />
              Calendar
            </button>
            <button
              onClick={() => setViewMode('list')}
              className={`flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-medium transition-all ${
                viewMode === 'list'
                  ? 'bg-white text-slate-900 shadow-sm dark:bg-slate-900 dark:text-white'
                  : 'text-slate-600 hover:text-slate-900 dark:text-slate-400 dark:hover:text-white'
              }`}
            >
              <List className="w-3.5 h-3.5" />
              List
            </button>
          </div>

          <Button
            variant="ghost"
            size="icon"
            onClick={() => fetchMonthlyTimings()}
            className="h-9 w-9 rounded-xl text-slate-500"
            title="Refresh"
          >
            <RefreshCw className={`w-4 h-4 ${loading ? 'animate-spin' : ''}`} />
          </Button>
        </div>
      </div>

      {/* Month Statistics Cards */}
      <div className="grid grid-cols-2 sm:grid-cols-4 gap-3 lg:gap-4">
        <Card className="border border-amber-200/80 bg-gradient-to-br from-amber-50/70 to-white dark:border-amber-900/40 dark:from-slate-900 dark:to-amber-950/20 shadow-sm">
          <CardContent className="p-4">
            <div className="flex items-center justify-between">
              <span className="text-xs font-semibold uppercase tracking-wider text-amber-700 dark:text-amber-400">
                Morning Sessions
              </span>
              <div className="p-1.5 rounded-lg bg-amber-500 text-white">
                <Sun className="w-4 h-4" />
              </div>
            </div>
            <div className="mt-2 text-2xl font-bold text-slate-900 dark:text-white">
              {stats.morningCount}
              <span className="text-xs font-normal text-slate-500 dark:text-slate-400 ml-1.5">
                days scheduled
              </span>
            </div>
          </CardContent>
        </Card>

        <Card className="border border-indigo-200/80 bg-gradient-to-br from-indigo-50/70 to-white dark:border-indigo-900/40 dark:from-slate-900 dark:to-indigo-950/20 shadow-sm">
          <CardContent className="p-4">
            <div className="flex items-center justify-between">
              <span className="text-xs font-semibold uppercase tracking-wider text-indigo-700 dark:text-indigo-400">
                Evening Sessions
              </span>
              <div className="p-1.5 rounded-lg bg-indigo-600 text-white">
                <Moon className="w-4 h-4" />
              </div>
            </div>
            <div className="mt-2 text-2xl font-bold text-slate-900 dark:text-white">
              {stats.eveningCount}
              <span className="text-xs font-normal text-slate-500 dark:text-slate-400 ml-1.5">
                days scheduled
              </span>
            </div>
          </CardContent>
        </Card>

        <Card className="border border-rose-200/80 bg-gradient-to-br from-rose-50/70 to-white dark:border-rose-900/40 dark:from-slate-900 dark:to-rose-950/20 shadow-sm">
          <CardContent className="p-4">
            <div className="flex items-center justify-between">
              <span className="text-xs font-semibold uppercase tracking-wider text-rose-700 dark:text-rose-400">
                Holidays / Off
              </span>
              <div className="p-1.5 rounded-lg bg-rose-500 text-white">
                <Palmtree className="w-4 h-4" />
              </div>
            </div>
            <div className="mt-2 text-2xl font-bold text-slate-900 dark:text-white">
              {stats.holidayCount}
              <span className="text-xs font-normal text-slate-500 dark:text-slate-400 ml-1.5">
                holidays
              </span>
            </div>
          </CardContent>
        </Card>

        <Card className="border border-slate-200/80 bg-gradient-to-br from-slate-50 to-white dark:border-slate-800 dark:from-slate-900 dark:to-slate-950 shadow-sm">
          <CardContent className="p-4">
            <div className="flex items-center justify-between">
              <span className="text-xs font-semibold uppercase tracking-wider text-slate-600 dark:text-slate-400">
                Month Days
              </span>
              <div className="p-1.5 rounded-lg bg-slate-700 text-white dark:bg-slate-600">
                <CalendarRange className="w-4 h-4" />
              </div>
            </div>
            <div className="mt-2 text-2xl font-bold text-slate-900 dark:text-white">
              {stats.totalDays}
              <span className="text-xs font-normal text-slate-500 dark:text-slate-400 ml-1.5">
                total days
              </span>
            </div>
          </CardContent>
        </Card>
      </div>

      {/* CALENDAR GRID VIEW */}
      {viewMode === 'calendar' && (
        <Card className="border border-slate-200/80 shadow-sm overflow-hidden dark:border-slate-800">
          <CardHeader className="p-4 pb-3 border-b border-slate-200/70 bg-slate-50/70 dark:border-slate-800 dark:bg-slate-900/50 flex flex-row items-center justify-between">
            <div className="flex items-center gap-2">
              <CalendarDays className="w-4 h-4 text-emerald-600 dark:text-emerald-400" />
              <CardTitle className="text-sm font-semibold">
                Monthly Schedule Grid • {MONTH_NAMES[selectedMonth]} {selectedYear}
              </CardTitle>
            </div>
            <span className="text-xs text-slate-500 dark:text-slate-400 hidden sm:inline">
              Click on any day tile to enter or edit timings
            </span>
          </CardHeader>

          <CardContent className="p-3 sm:p-4">
            {/* Weekdays Header */}
            <div className="grid grid-cols-7 gap-1.5 sm:gap-2 mb-2 text-center">
              {WEEKDAYS.map((wd, i) => (
                <div
                  key={wd}
                  className={`text-xs font-bold py-1.5 rounded-lg ${
                    i === 0
                      ? 'text-rose-600 bg-rose-50/50 dark:bg-rose-950/20 dark:text-rose-400'
                      : i === 6
                      ? 'text-sky-600 bg-sky-50/50 dark:bg-sky-950/20 dark:text-sky-400'
                      : 'text-slate-600 bg-slate-100/70 dark:bg-slate-800/60 dark:text-slate-300'
                  }`}
                >
                  {wd}
                </div>
              ))}
            </div>

            {/* Day Tiles Grid */}
            <div className="grid grid-cols-7 gap-1.5 sm:gap-2.5">
              {/* Empty offset padding for days before month start */}
              {Array.from({ length: firstDayWeekdayOffset }).map((_, idx) => (
                <div
                  key={`pad-${idx}`}
                  className="min-h-[90px] sm:min-h-[120px] rounded-xl border border-dashed border-slate-200/50 bg-slate-50/30 dark:border-slate-800/40 dark:bg-slate-950/20 opacity-40"
                />
              ))}

              {/* Month Days */}
              {calendarDays.map((day) => {
                const t = day.timing
                const hasHoliday = t?.is_holiday
                const hasMorning = t && !hasHoliday && t.morning_active && t.morning_start_time
                const hasEvening = t && !hasHoliday && t.evening_active && t.evening_start_time
                const isConfigured = Boolean(t)

                return (
                  <div
                    key={day.date}
                    onClick={() => handleOpenDayModal(day.date, t)}
                    className={`group relative min-h-[90px] sm:min-h-[120px] p-2 sm:p-2.5 rounded-xl border transition-all duration-200 cursor-pointer flex flex-col justify-between ${
                      day.isToday
                        ? 'border-emerald-500 bg-emerald-50/40 ring-2 ring-emerald-500/20 dark:border-emerald-500 dark:bg-emerald-950/20'
                        : hasHoliday
                        ? 'border-rose-200/80 bg-rose-50/40 hover:border-rose-300 dark:border-rose-900/40 dark:bg-rose-950/20'
                        : isConfigured
                        ? 'border-slate-200 bg-white hover:border-emerald-300 hover:shadow-md dark:border-slate-800 dark:bg-slate-900'
                        : 'border-dashed border-slate-200 bg-slate-50/50 hover:border-slate-300 hover:bg-slate-100/70 dark:border-slate-800 dark:bg-slate-950/40'
                    }`}
                  >
                    {/* Day Number and Badges */}
                    <div className="flex items-center justify-between">
                      <span
                        className={`inline-flex items-center justify-center w-6 h-6 rounded-full text-xs font-bold ${
                          day.isToday
                            ? 'bg-emerald-600 text-white'
                            : day.isWeekend
                            ? 'text-rose-600 dark:text-rose-400'
                            : 'text-slate-800 dark:text-slate-200'
                        }`}
                      >
                        {day.dayNumber}
                      </span>

                      <div className="flex items-center gap-1">
                        {day.isToday && (
                          <span className="hidden sm:inline text-[10px] font-semibold text-emerald-700 bg-emerald-100 dark:bg-emerald-900/60 dark:text-emerald-300 px-1.5 py-0.5 rounded-full">
                            Today
                          </span>
                        )}
                        <Edit2 className="w-3 h-3 text-slate-400 opacity-0 group-hover:opacity-100 transition-opacity" />
                      </div>
                    </div>

                    {/* Session Pills / Status */}
                    <div className="space-y-1 my-1">
                      {hasHoliday ? (
                        <div className="flex items-center gap-1 px-1.5 py-1 rounded-lg bg-rose-100/90 text-rose-800 text-[10px] sm:text-xs font-medium dark:bg-rose-950/70 dark:text-rose-300">
                          <Palmtree className="w-3 h-3 shrink-0" />
                          <span className="truncate">
                            {t?.holiday_reason || 'Holiday'}
                          </span>
                        </div>
                      ) : (
                        <>
                          {/* Morning Timing Badge */}
                          {hasMorning ? (
                            <div className="flex items-center gap-1 px-1.5 py-0.5 rounded-md bg-amber-100/80 text-amber-900 text-[10px] font-medium dark:bg-amber-950/60 dark:text-amber-300">
                              <Sun className="w-3 h-3 text-amber-600 shrink-0" />
                              <span className="truncate">
                                {formatTimeRange(t?.morning_start_time, t?.morning_end_time)}
                              </span>
                            </div>
                          ) : isConfigured && t && !t.morning_active ? (
                            <div className="text-[10px] text-slate-400 italic px-1">
                              ☀️ M: Off
                            </div>
                          ) : null}

                          {/* Evening Timing Badge */}
                          {hasEvening ? (
                            <div className="flex items-center gap-1 px-1.5 py-0.5 rounded-md bg-indigo-100/80 text-indigo-900 text-[10px] font-medium dark:bg-indigo-950/60 dark:text-indigo-300">
                              <Moon className="w-3 h-3 text-indigo-600 shrink-0" />
                              <span className="truncate">
                                {formatTimeRange(t?.evening_start_time, t?.evening_end_time)}
                              </span>
                            </div>
                          ) : isConfigured && t && !t.evening_active ? (
                            <div className="text-[10px] text-slate-400 italic px-1">
                              🌙 E: Off
                            </div>
                          ) : null}

                          {!isConfigured && (
                            <div className="text-[10px] text-slate-400 italic text-center py-1">
                              + Set time
                            </div>
                          )}
                        </>
                      )}
                    </div>

                    {/* Subject / Notes preview if any */}
                    {(t?.morning_subject || t?.evening_subject || t?.morning_notes || t?.evening_notes) && !hasHoliday && (
                      <div className="hidden sm:block text-[9px] text-slate-600 dark:text-slate-300 truncate border-t border-slate-100 dark:border-slate-800 pt-0.5">
                        📘 {[t.morning_subject, t.evening_subject].filter(Boolean).join(' / ') || (t.morning_notes || t.evening_notes)}
                      </div>
                    )}
                  </div>
                )
              })}
            </div>
          </CardContent>
        </Card>
      )}

      {/* LIST / TABLE VIEW */}
      {viewMode === 'list' && (
        <Card className="border border-slate-200/80 shadow-sm overflow-hidden dark:border-slate-800">
          <CardHeader className="p-4 pb-3 border-b border-slate-200/70 bg-slate-50/70 dark:border-slate-800 dark:bg-slate-900/50 flex flex-row items-center justify-between">
            <CardTitle className="text-sm font-semibold">
              Day-by-Day Timings Schedule • {MONTH_NAMES[selectedMonth]} {selectedYear}
            </CardTitle>
            <span className="text-xs text-slate-500 dark:text-slate-400">
              {calendarDays.length} days total
            </span>
          </CardHeader>

          <CardContent className="p-0">
            <div className="divide-y divide-slate-200 dark:divide-slate-800">
              {calendarDays.map((day) => {
                const t = day.timing
                const hasHoliday = t?.is_holiday
                const hasMorning = t && !hasHoliday && t.morning_active && t.morning_start_time
                const hasEvening = t && !hasHoliday && t.evening_active && t.evening_start_time

                return (
                  <div
                    key={day.date}
                    className={`p-4 flex flex-col sm:flex-row sm:items-center justify-between gap-3 hover:bg-slate-50 dark:hover:bg-slate-900/50 transition-colors ${
                      day.isToday ? 'bg-emerald-50/30 dark:bg-emerald-950/20' : ''
                    }`}
                  >
                    {/* Date Details */}
                    <div className="flex items-center gap-3 min-w-[180px]">
                      <div
                        className={`w-10 h-10 rounded-xl flex flex-col items-center justify-center font-bold text-sm ${
                          day.isToday
                            ? 'bg-emerald-600 text-white'
                            : day.isWeekend
                            ? 'bg-rose-100 text-rose-800 dark:bg-rose-950 dark:text-rose-300'
                            : 'bg-slate-100 text-slate-800 dark:bg-slate-800 dark:text-slate-200'
                        }`}
                      >
                        <span className="text-[10px] font-medium leading-none uppercase">
                          {day.dayName}
                        </span>
                        <span className="text-base font-bold leading-none mt-0.5">
                          {day.dayNumber}
                        </span>
                      </div>
                      <div>
                        <div className="flex items-center gap-2">
                          <p className="font-semibold text-sm text-slate-900 dark:text-slate-100">
                            {MONTH_NAMES[selectedMonth]} {day.dayNumber}, {selectedYear}
                          </p>
                          {day.isToday && (
                            <span className="text-[10px] font-semibold text-emerald-700 bg-emerald-100 dark:bg-emerald-900/60 dark:text-emerald-300 px-1.5 py-0.5 rounded-full">
                              Today
                            </span>
                          )}
                        </div>
                        <p className="text-xs text-slate-500 dark:text-slate-400">
                          {day.dayName}
                        </p>
                      </div>
                    </div>

                    {/* Session Timings */}
                    <div className="flex-1 grid grid-cols-1 sm:grid-cols-2 gap-2 max-w-xl">
                      {hasHoliday ? (
                        <div className="sm:col-span-2 flex items-center gap-2 p-2 rounded-lg bg-rose-50 border border-rose-200 text-rose-800 text-xs font-medium dark:bg-rose-950/40 dark:border-rose-900/50 dark:text-rose-300">
                          <Palmtree className="w-4 h-4 text-rose-600" />
                          <span>Holiday / Off: {t?.holiday_reason || 'Center Closed'}</span>
                        </div>
                      ) : (
                        <>
                          {/* Morning */}
                          <div className="flex items-center gap-2 p-2 rounded-lg bg-amber-50/70 border border-amber-200/60 text-xs text-amber-900 dark:bg-amber-950/30 dark:border-amber-900/40 dark:text-amber-300">
                            <Sun className="w-3.5 h-3.5 text-amber-600 shrink-0" />
                            <div>
                              <span className="font-semibold">Morning: </span>
                              {hasMorning
                                ? formatTimeRange(t?.morning_start_time, t?.morning_end_time)
                                : 'No morning session'}
                              {t?.morning_subject && (
                                <p className="text-[11px] font-semibold text-amber-900 dark:text-amber-200 truncate">
                                  Subject: {t.morning_subject}
                                </p>
                              )}
                              {t?.morning_notes && (
                                <p className="text-[11px] text-amber-800/80 dark:text-amber-400/80 truncate">
                                  {t.morning_notes}
                                </p>
                              )}
                            </div>
                          </div>

                          {/* Evening */}
                          <div className="flex items-center gap-2 p-2 rounded-lg bg-indigo-50/70 border border-indigo-200/60 text-xs text-indigo-900 dark:bg-indigo-950/30 dark:border-indigo-900/40 dark:text-indigo-300">
                            <Moon className="w-3.5 h-3.5 text-indigo-600 shrink-0" />
                            <div>
                              <span className="font-semibold">Evening: </span>
                              {hasEvening
                                ? formatTimeRange(t?.evening_start_time, t?.evening_end_time)
                                : 'No evening session'}
                              {t?.evening_subject && (
                                <p className="text-[11px] font-semibold text-indigo-900 dark:text-indigo-200 truncate">
                                  Subject: {t.evening_subject}
                                </p>
                              )}
                              {t?.evening_notes && (
                                <p className="text-[11px] text-indigo-800/80 dark:text-indigo-400/80 truncate">
                                  {t.evening_notes}
                                </p>
                              )}
                            </div>
                          </div>
                        </>
                      )}
                    </div>

                    {/* Edit Button */}
                    <Button
                      variant="outline"
                      size="sm"
                      onClick={() => handleOpenDayModal(day.date, t)}
                      className="gap-1.5 text-xs self-end sm:self-center"
                    >
                      <Edit2 className="w-3.5 h-3.5" />
                      {t ? 'Edit' : 'Set Time'}
                    </Button>
                  </div>
                )
              })}
            </div>
          </CardContent>
        </Card>
      )}

      {/* Timing Entry Dialog */}
      <TimingEntryDialog
        isOpen={isDialogOpen}
        onClose={() => setIsDialogOpen(false)}
        date={activeDialogDate}
        batches={batches}
        selectedBatchId={selectedBatchId}
        existingTiming={activeTimingData}
        onSave={handleSaveTiming}
        onDelete={handleDeleteTiming}
      />
    </div>
  )
}
