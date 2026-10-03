'use client'

import { useState, useEffect, useCallback, useMemo } from 'react'
import {
  Calendar,
  Check,
  X,
  Clock,
  Loader2,
  Sparkles,
  ClipboardCheck,
  Award,
  ChevronRight,
  Search,
  Filter,
  CheckCircle2,
  AlertCircle,
  TrendingUp,
  Percent
} from 'lucide-react'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { m, AnimatePresence } from '@/lib/motion'
import { useVibration } from '@/hooks/use-vibration'
import { Button } from '@/components/ui/button'
import { attendanceRate as computeAttendanceRate } from '@/lib/exam-countdown'
import type { Attendance, Batch } from '@/types/database'

interface AttendanceWithBatch extends Attendance {
  batch: Batch | null
  batch_name: string
}

interface AttendanceStats {
  total: number
  present: number
  absent: number
  late: number
}

export default function AttendanceClient() {
  const supabase = useMemo(() => createClient(), [])
  const { lightClick } = useVibration()
  const [attendance, setAttendance] = useState<AttendanceWithBatch[]>([])
  const [stats, setStats] = useState<AttendanceStats>({ total: 0, present: 0, absent: 0, late: 0 })
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [selectedBatch, setSelectedBatch] = useState<string>('all')
  const [statusFilter, setStatusFilter] = useState<'all' | 'present' | 'late' | 'absent'>('all')
  const [searchQuery, setSearchQuery] = useState('')

  const fetchAttendance = useCallback(async () => {
    setLoading(true)

    // Auth with offline fallback
    let userId: string | null = null
    try {
      const { data: { user } } = await supabase.auth.getUser()
      userId = user?.id ?? null
      if (userId && typeof localStorage !== 'undefined') {
        localStorage.setItem('svr:last-user-id', userId)
      }
    } catch { /* offline */ }

    if (!userId && typeof localStorage !== 'undefined') {
      userId = localStorage.getItem('svr:last-user-id')
    }
    if (!userId) {
      setLoading(false)
      return
    }

    const cacheKey = `offline:student-attendance:${userId}`
    const cached = await readOfflineCache<{ attendance: AttendanceWithBatch[]; stats: AttendanceStats }>(cacheKey)
    if (cached) {
      setAttendance(cached.attendance || [])
      setStats(cached.stats || { total: 0, present: 0, absent: 0, late: 0 })
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) {
        return
      }
    }

    try {
      // Rows for the list are capped at 60; the rate is computed over every row so this screen and the
      // dashboard tile ("Attendance Rate") always show the same number.
      const [{ data: attendanceData, error: rowsError }, { data: allRows, error: allError }] = await Promise.all([
        supabase.from('attendance').select('*').eq('student_id', userId).order('date', { ascending: false }).limit(60),
        supabase.from('attendance').select('status').eq('student_id', userId),
      ])
      if (rowsError) throw rowsError
      if (allError) throw allError

      // Fetch batch names
      const batchIds = [...new Set((attendanceData || []).map((a: Attendance) => a.batch_id))]
      let batchMap = new Map<string, Batch>()
      if (batchIds.length > 0) {
        const { data: batches } = await supabase
          .from('batches')
          .select('*')
          .in('id', batchIds)
        batchMap = new Map((batches || []).map((b: Batch) => [b.id, b]))
      }

      const enriched: AttendanceWithBatch[] = (attendanceData || []).map((a: Attendance) => ({
        ...a,
        batch: batchMap.get(a.batch_id) || null,
        batch_name: batchMap.get(a.batch_id)?.name || 'General Batch',
      }))

      const all = (allRows || []) as Array<{ status: string }>
      const nextStats: AttendanceStats = {
        total: all.length,
        present: all.filter((a) => a.status === 'present').length,
        absent: all.filter((a) => a.status === 'absent').length,
        late: all.filter((a) => a.status === 'late').length,
      }

      setAttendance(enriched)
      setStats(nextStats)
      setError(null)
      await writeOfflineCache(cacheKey, { attendance: enriched, stats: nextStats }, 7 * 24 * 60 * 60 * 1000)
    } catch (err) {
      if (!cached) {
        console.error('Failed to load attendance:', err)
        setError(err instanceof Error ? err.message : 'Could not load attendance')
      }
    } finally {
      setLoading(false)
    }
  }, [supabase])

  useOnlineSync(fetchAttendance)

  useEffect(() => {
    fetchAttendance()
  }, [fetchAttendance])

  // No sessions yet = 0 (not 100), same as the dashboard tile.
  const noSessions = stats.total === 0
  const attendanceRate = computeAttendanceRate(stats)

  // Batches for filter pills
  const uniqueBatches = useMemo(() => {
    const set = new Set<string>()
    attendance.forEach(a => {
      if (a.batch_name) set.add(a.batch_name)
    })
    return Array.from(set)
  }, [attendance])

  // Filtered attendance list
  const filteredAttendance = useMemo(() => {
    return attendance.filter(item => {
      const matchesBatch = selectedBatch === 'all' || item.batch_name === selectedBatch
      const matchesStatus = statusFilter === 'all' || item.status === statusFilter
      const q = searchQuery.toLowerCase().trim()
      const matchesSearch = !q ||
        item.batch_name?.toLowerCase().includes(q) ||
        item.date?.includes(q) ||
        item.status?.toLowerCase().includes(q)

      return matchesBatch && matchesStatus && matchesSearch
    })
  }, [attendance, selectedBatch, statusFilter, searchQuery])

  // Group by Date or Batch
  const groupedByBatch = useMemo(() => {
    return filteredAttendance.reduce((acc: Record<string, AttendanceWithBatch[]>, record) => {
      const batchName = record.batch_name
      if (!acc[batchName]) acc[batchName] = []
      acc[batchName].push(record)
      return acc
    }, {} as Record<string, AttendanceWithBatch[]>)
  }, [filteredAttendance])

  if (error && attendance.length === 0 && !loading) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[50vh] p-6 text-center space-y-3">
        <AlertCircle className="w-8 h-8 text-rose-500" />
        <h3 className="text-lg font-bold text-slate-900 dark:text-white">Could not load attendance</h3>
        <p className="text-xs text-slate-500 max-w-sm">{error}</p>
        <Button onClick={() => void fetchAttendance()} variant="outline" className="rounded-2xl">
          Try again
        </Button>
      </div>
    )
  }

  if (loading && attendance.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[60vh] space-y-4">
        <m.div
          animate={{ rotate: 360 }}
          transition={{ duration: 1.2, repeat: Infinity, ease: 'linear' }}
          className="w-12 h-12 border-[3px] border-emerald-600/20 border-t-emerald-600 rounded-full"
        />
        <p className="text-sm font-semibold text-slate-500 animate-pulse">Loading attendance history...</p>
      </div>
    )
  }

  return (
    <div className="space-y-4 max-w-xl mx-auto pb-16 px-1 sm:px-2">
      {/* 1. Sleek Modern Metric Header Banner */}
      <m.div
        initial={{ opacity: 0, y: 12 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.3, ease: [0.16, 1, 0.3, 1] }}
        className="relative overflow-hidden rounded-[24px] border border-slate-200/80 dark:border-slate-800 bg-white dark:bg-slate-900 p-5 sm:p-6 shadow-xs"
      >
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-5">
          <div className="space-y-1 min-w-0">
            <div className="flex items-center gap-2">
              <span className="w-2 h-2 rounded-full bg-emerald-500 animate-pulse" />
              <span className="text-xs font-bold text-slate-400 dark:text-slate-500 uppercase tracking-widest">
                Academic Attendance
              </span>
            </div>
            <div className="flex items-center gap-2">
              <h1 className="text-2xl sm:text-3xl font-extrabold tracking-tight text-slate-900 dark:text-white">
                Attendance Records
              </h1>
              <button
                type="button"
                onClick={() => void fetchAttendance()}
                aria-label="Refresh attendance"
                title="Refresh"
                className="inline-flex items-center justify-center w-7 h-7 rounded-full bg-slate-100 dark:bg-slate-800 border border-slate-200/70 dark:border-slate-700 text-slate-500 cursor-pointer"
              >
                <Loader2 className={`w-3.5 h-3.5 ${loading ? 'animate-spin' : ''}`} />
              </button>
            </div>
          </div>

          {/* Attendance Gauge Circle Metric */}
          <div className="flex items-center gap-4 bg-slate-50 dark:bg-slate-800/60 p-3.5 px-4 rounded-2xl border border-slate-100 dark:border-slate-800/80 shrink-0">
            <div className="relative w-14 h-14 flex items-center justify-center shrink-0">
              <svg className="w-full h-full -rotate-90" viewBox="0 0 36 36">
                {/* Background Ring */}
                <path
                  className="text-slate-200 dark:text-slate-700"
                  strokeWidth="3.5"
                  stroke="currentColor"
                  fill="none"
                  d="M18 2.0845 a 15.9155 15.9155 0 0 1 0 31.831 a 15.9155 15.9155 0 0 1 0 -31.831"
                />
                {/* Progress Ring */}
                <path
                  className={noSessions ? 'text-slate-400' : attendanceRate >= 75 ? 'text-emerald-500' : 'text-amber-500'}
                  strokeDasharray={`${Math.min(attendanceRate, 100)}, 100`}
                  strokeWidth="3.5"
                  strokeLinecap="round"
                  stroke="currentColor"
                  fill="none"
                  d="M18 2.0845 a 15.9155 15.9155 0 0 1 0 31.831 a 15.9155 15.9155 0 0 1 0 -31.831"
                />
              </svg>
              <span className="absolute text-xs font-black text-slate-900 dark:text-white">
                {attendanceRate}%
              </span>
            </div>

            <div className="space-y-0.5">
              <p className={`text-xs font-bold ${noSessions ? 'text-slate-500' : attendanceRate >= 75 ? 'text-emerald-600 dark:text-emerald-400' : 'text-amber-600 dark:text-amber-400'}`}>
                {noSessions ? 'No sessions yet' : attendanceRate >= 75 ? 'Good Standing' : 'Needs Attention'}
              </p>
              <p className="text-[11px] text-slate-400 dark:text-slate-500 font-medium">
                {noSessions ? 'Attendance appears once your first class is marked' : `${stats.present} of ${stats.total} sessions recorded`}
              </p>
            </div>
          </div>
        </div>
      </m.div>

      {/* 2. Structured Summary Stats Grid */}
      <div className="grid grid-cols-4 gap-2.5 sm:gap-3">
        <div className="p-3.5 sm:p-4 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-center shadow-2xs">
          <p className="text-[10px] sm:text-xs font-bold text-slate-400 dark:text-slate-500 uppercase tracking-wider">Total</p>
          <p className="text-base sm:text-xl font-extrabold text-slate-900 dark:text-white mt-0.5">{stats.total}</p>
        </div>
        <div className="p-3.5 sm:p-4 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-center shadow-2xs">
          <p className="text-[10px] sm:text-xs font-bold text-emerald-600 dark:text-emerald-400 uppercase tracking-wider">Present</p>
          <p className="text-base sm:text-xl font-extrabold text-emerald-600 dark:text-emerald-400 mt-0.5">{stats.present}</p>
        </div>
        <div className="p-3.5 sm:p-4 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-center shadow-2xs">
          <p className="text-[10px] sm:text-xs font-bold text-amber-500 uppercase tracking-wider">Late</p>
          <p className="text-base sm:text-xl font-extrabold text-amber-500 mt-0.5">{stats.late}</p>
        </div>
        <div className="p-3.5 sm:p-4 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-center shadow-2xs">
          <p className="text-[10px] sm:text-xs font-bold text-rose-500 uppercase tracking-wider">Absent</p>
          <p className="text-base sm:text-xl font-extrabold text-rose-500 mt-0.5">{stats.absent}</p>
        </div>
      </div>

      {/* 3. Search & Control Bar */}
      <div className="flex flex-col sm:flex-row items-stretch sm:items-center justify-between gap-2.5 pt-1">
        {/* Search */}
        <div className="relative flex-1">
          <Search className="absolute left-3.5 top-1/2 -translate-y-1/2 w-4 h-4 text-slate-400" />
          <input
            type="text"
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            placeholder="Search dates or subjects..."
            className="w-full pl-10 pr-9 py-2 rounded-xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-xs sm:text-sm font-medium focus:outline-none focus:ring-2 focus:ring-indigo-500/20 focus:border-indigo-500 transition-all shadow-2xs"
          />
          {searchQuery && (
            <button
              type="button"
              onClick={() => setSearchQuery('')}
              className="absolute right-3 top-1/2 -translate-y-1/2 text-slate-400 hover:text-slate-600 p-1"
            >
              <X className="w-3.5 h-3.5" />
            </button>
          )}
        </div>

        {/* Filter Pills */}
        <div className="flex items-center gap-1 overflow-x-auto no-scrollbar py-0.5 text-xs font-semibold select-none">
          <button
            type="button"
            onClick={() => {
              lightClick()
              setStatusFilter('all')
            }}
            className={`px-3 py-1.5 rounded-xl transition-all whitespace-nowrap ${
              statusFilter === 'all'
                ? 'bg-slate-900 text-white dark:bg-white dark:text-slate-950 shadow-2xs'
                : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
            }`}
          >
            All ({stats.total})
          </button>

          <button
            type="button"
            onClick={() => {
              lightClick()
              setStatusFilter('present')
            }}
            className={`px-3 py-1.5 rounded-xl transition-all whitespace-nowrap flex items-center gap-1.5 ${
              statusFilter === 'present'
                ? 'bg-emerald-600 text-white shadow-2xs'
                : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
            }`}
          >
            <Check className="w-3.5 h-3.5" />
            Present
          </button>

          {stats.late > 0 && (
            <button
              type="button"
              onClick={() => {
                lightClick()
                setStatusFilter('late')
              }}
              className={`px-3 py-1.5 rounded-xl transition-all whitespace-nowrap flex items-center gap-1.5 ${
                statusFilter === 'late'
                  ? 'bg-amber-500 text-white shadow-2xs'
                  : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
              }`}
            >
              <Clock className="w-3.5 h-3.5" />
              Late
            </button>
          )}

          {stats.absent > 0 && (
            <button
              type="button"
              onClick={() => {
                lightClick()
                setStatusFilter('absent')
              }}
              className={`px-3 py-1.5 rounded-xl transition-all whitespace-nowrap flex items-center gap-1.5 ${
                statusFilter === 'absent'
                  ? 'bg-rose-600 text-white shadow-2xs'
                  : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
              }`}
            >
              <X className="w-3.5 h-3.5" />
              Absent
            </button>
          )}
        </div>
      </div>

      {/* 4. Attendance Timeline Feed */}
      {filteredAttendance.length === 0 ? (
        <div className="rounded-2xl border border-slate-200/80 dark:border-slate-800 bg-white dark:bg-slate-900 p-8 text-center space-y-2 shadow-2xs">
          <p className="text-xs font-semibold text-slate-500 dark:text-slate-400">
            No attendance logs found matching criteria.
          </p>
        </div>
      ) : (
        <div className="space-y-4">
          {Object.entries(groupedByBatch).map(([batchName, records]) => (
            <div key={batchName} className="space-y-2">
              <div className="flex items-center justify-between px-1">
                <span className="text-xs font-bold text-slate-700 dark:text-slate-300 flex items-center gap-1.5">
                  <span className="w-1.5 h-1.5 rounded-full bg-indigo-500" />
                  {batchName}
                </span>
                <span className="text-[11px] font-semibold text-slate-400">
                  {records.length} logs
                </span>
              </div>

              <div className="space-y-1.5">
                {records.map((record) => {
                  const isPresent = record.status === 'present'
                  const isLate = record.status === 'late'
                  const isAbsent = record.status === 'absent'

                  const dateObj = new Date(record.date)
                  const formattedDate = dateObj.toLocaleDateString('en-US', {
                    weekday: 'short',
                    month: 'short',
                    day: 'numeric',
                    year: 'numeric'
                  })

                  return (
                    <m.div
                      key={record.id}
                      initial={{ opacity: 0, y: 6 }}
                      animate={{ opacity: 1, y: 0 }}
                      className="p-3 sm:p-3.5 rounded-xl bg-white dark:bg-slate-900 border border-slate-200/70 dark:border-slate-800/80 flex items-center justify-between gap-3 hover:border-slate-300 dark:hover:border-slate-700 transition-all shadow-2xs"
                    >
                      <div className="flex items-center gap-3 min-w-0">
                        <div className={`w-8 h-8 rounded-lg flex items-center justify-center shrink-0 ${
                          isPresent
                            ? 'bg-emerald-50 dark:bg-emerald-950/60 text-emerald-600 dark:text-emerald-400'
                            : isLate
                            ? 'bg-amber-50 dark:bg-amber-950/60 text-amber-600 dark:text-amber-400'
                            : 'bg-rose-50 dark:bg-rose-950/60 text-rose-600 dark:text-rose-400'
                        }`}>
                          {isPresent ? (
                            <Check className="w-4 h-4" strokeWidth={2.5} />
                          ) : isLate ? (
                            <Clock className="w-4 h-4" strokeWidth={2.5} />
                          ) : (
                            <X className="w-4 h-4" strokeWidth={2.5} />
                          )}
                        </div>

                        <div className="min-w-0">
                          <p className="text-xs sm:text-sm font-semibold text-slate-900 dark:text-white truncate">
                            {formattedDate}
                          </p>
                          <p className="text-[10px] text-slate-400 dark:text-slate-500 truncate font-medium">
                            {record.batch_name}
                          </p>
                        </div>
                      </div>

                      <span className={`px-2.5 py-0.5 rounded-md text-[10px] font-bold uppercase tracking-wider shrink-0 ${
                        isPresent
                          ? 'bg-emerald-50 text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300 border border-emerald-200/50 dark:border-emerald-900/40'
                          : isLate
                          ? 'bg-amber-50 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300 border border-amber-200/50 dark:border-amber-900/40'
                          : 'bg-rose-50 text-rose-700 dark:bg-rose-950/60 dark:text-rose-300 border border-rose-200/50 dark:border-rose-900/40'
                      }`}>
                        {record.status}
                      </span>
                    </m.div>
                  )
                })}
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  )
}

