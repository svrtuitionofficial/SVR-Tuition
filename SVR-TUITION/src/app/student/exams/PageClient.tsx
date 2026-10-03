'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { Card, CardContent } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { Calendar, Clock, BookOpen, School, RefreshCw, AlertCircle } from 'lucide-react'
import { getTodayIST } from '@/lib/date-utils'
import { examCountdown, formatTime12h } from '@/lib/exam-countdown'
import { cn } from '@/lib/utils'
import { Batch, Exam } from '@/types/database'

type ExamCategory = 'tuition' | 'school'
type ExamWithBatch = Exam & { batch?: Batch }

/** Upcoming can run long (school + tuition for a whole year): page it inside the scroll column. */
const PAGE_SIZE = 20

const COUNTDOWN_TONE = {
  today: 'text-orange-600',
  tomorrow: 'text-amber-600',
  soon: 'text-red-600',
  later: 'text-gray-500',
} as const

function formatExamDate(ymd: string, opts: Intl.DateTimeFormatOptions) {
  const d = new Date(`${ymd}T00:00:00`)
  return Number.isNaN(d.getTime()) ? ymd : d.toLocaleDateString('en-US', opts)
}

export default function StudentExamsPage() {
  const supabase = useMemo(() => createClient(), [])
  const [exams, setExams] = useState<ExamWithBatch[]>([])
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [filterCategory, setFilterCategory] = useState<ExamCategory | 'all'>('all')
  const [visible, setVisible] = useState(PAGE_SIZE)

  const fetchData = useCallback(async () => {
    try {
      const {
        data: { user },
      } = await supabase.auth.getUser()
      if (!user) {
        setLoading(false)
        return
      }

      const cacheKey = `offline:student-exams:${user.id}`
      const cached = await readOfflineCache<{ exams: ExamWithBatch[] }>(cacheKey)
      if (cached?.exams?.length) {
        setExams(cached.exams)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      const { data: enrollments, error: enrollError } = await supabase.from('enrollments').select('batch_id').eq('student_id', user.id).eq('is_active', true)
      if (enrollError) throw enrollError

      if (!enrollments || enrollments.length === 0) {
        setExams([])
        setError(null)
        return
      }

      const batchIds = enrollments.map((e: { batch_id: string }) => e.batch_id)
      const [{ data: batchesData, error: batchError }, { data: examsData, error: examError }] = await Promise.all([
        supabase.from('batches').select('*').in('id', batchIds),
        supabase.from('exams').select('*').in('batch_id', batchIds).order('exam_date', { ascending: true }),
      ])
      if (batchError) throw batchError
      if (examError) throw examError

      const batchMap = new Map((batchesData || []).map((b: Batch) => [b.id, b]))
      const examsWithBatch = (examsData || []).map((exam: Exam) => ({ ...exam, batch: batchMap.get(exam.batch_id) }))
      setExams(examsWithBatch)
      setError(null)
      await writeOfflineCache(cacheKey, { exams: examsWithBatch }, 20 * 60 * 1000)
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not load exams')
    } finally {
      setLoading(false)
      setRefreshing(false)
    }
  }, [supabase])

  useEffect(() => {
    void fetchData()
  }, [fetchData])

  useOnlineSync(fetchData)

  const today = getTodayIST()

  const { upcoming, past } = useMemo(() => {
    const list = filterCategory === 'all' ? exams : exams.filter((e) => (e.category || 'tuition') === filterCategory)
    const upcomingAll = list.filter((e) => e.exam_date >= today)
    // Past: newest first, capped at 10.
    const pastAll = list.filter((e) => e.exam_date < today).sort((a, b) => b.exam_date.localeCompare(a.exam_date)).slice(0, 10)
    return { upcoming: upcomingAll, past: pastAll }
  }, [exams, filterCategory, today])

  useEffect(() => {
    setVisible(PAGE_SIZE)
  }, [filterCategory])

  const shownUpcoming = upcoming.slice(0, visible)
  const remaining = Math.max(0, upcoming.length - visible)

  if (loading && exams.length === 0) {
    return (
      <div className="flex items-center justify-center min-h-100">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-indigo-600"></div>
      </div>
    )
  }

  return (
    <div className="space-y-6">
      <div className="flex items-start justify-between gap-3">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Exam Timetable</h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1">View upcoming and past exams for your enrolled batches</p>
        </div>
        <Button
          variant="outline"
          size="icon-sm"
          className="rounded-xl shrink-0"
          onClick={() => {
            setRefreshing(true)
            void fetchData()
          }}
          aria-label="Refresh exams"
          title="Refresh"
        >
          <RefreshCw className={cn('w-4 h-4', refreshing && 'animate-spin')} />
        </Button>
      </div>

      {/* Filter */}
      <div className="flex flex-wrap gap-2" role="tablist" aria-label="Exam category">
        {(
          [
            { v: 'all', label: 'All Exams', Icon: null },
            { v: 'tuition', label: 'Tuition Exams', Icon: BookOpen },
            { v: 'school', label: 'School Exams', Icon: School },
          ] as Array<{ v: ExamCategory | 'all'; label: string; Icon: typeof BookOpen | null }>
        ).map((f) => (
          <Button
            key={f.v}
            size="sm"
            variant="outline"
            role="tab"
            aria-selected={filterCategory === f.v}
            onClick={() => setFilterCategory(f.v)}
            className={
              filterCategory === f.v
                ? 'bg-indigo-600 text-white border-transparent hover:bg-indigo-600/90'
                : 'bg-gray-100 dark:bg-gray-800 text-gray-600 dark:text-gray-400 hover:bg-gray-200 dark:hover:bg-gray-700'
            }
          >
            {f.Icon && <f.Icon className="h-4 w-4" />}
            {f.label}
          </Button>
        ))}
      </div>

      {error && exams.length === 0 ? (
        <Card>
          <CardContent className="text-center py-12 space-y-2">
            <AlertCircle className="h-8 w-8 mx-auto text-rose-500" />
            <p className="font-semibold text-gray-900 dark:text-white">Could not load exams</p>
            <p className="text-sm text-gray-500">{error}</p>
            <Button variant="outline" size="sm" className="rounded-xl" onClick={() => void fetchData()}>
              Try again
            </Button>
          </CardContent>
        </Card>
      ) : exams.length === 0 ? (
        <Card>
          <CardContent className="text-center py-12">
            <Calendar className="h-12 w-12 mx-auto mb-4 text-gray-400" />
            <p className="text-gray-500">No exams scheduled for your batches</p>
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-8">
          {/* Upcoming Exams */}
          <div>
            <h2 className="text-xl font-semibold text-gray-900 dark:text-white mb-4 flex items-center gap-2">
              <Calendar className="h-5 w-5 text-indigo-600" />
              Upcoming Exams ({upcoming.length})
            </h2>
            {upcoming.length === 0 ? (
              <Card>
                <CardContent className="text-center py-8">
                  <p className="text-gray-500">No upcoming exams</p>
                </CardContent>
              </Card>
            ) : (
              <>
                <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                  {shownUpcoming.map((exam) => {
                    const cd = examCountdown(exam.exam_date, today)
                    const isToday = exam.exam_date === today
                    const school = exam.category === 'school'

                    return (
                      <Card key={exam.id} className={cn(isToday && 'border-2 border-orange-500')}>
                        <CardContent className="p-4">
                          <div className="flex items-start justify-between gap-3">
                            <div className="flex items-start gap-3 min-w-0">
                              <div className={cn('p-2 rounded-lg shrink-0', school ? 'bg-green-100 dark:bg-green-900/30' : 'bg-indigo-100 dark:bg-indigo-900/30')}>
                                {school ? <School className="h-5 w-5 text-green-600 dark:text-green-400" /> : <BookOpen className="h-5 w-5 text-indigo-600 dark:text-indigo-400" />}
                              </div>
                              <div className="min-w-0">
                                <h3 className="font-semibold text-gray-900 dark:text-white">{exam.name}</h3>
                                {exam.batch && (
                                  <p className="text-sm text-indigo-600 dark:text-indigo-400">
                                    {exam.batch.name} - {exam.batch.subject}
                                  </p>
                                )}
                                <div className="flex items-center gap-3 text-sm text-gray-500 mt-2 flex-wrap">
                                  <span className="flex items-center gap-1">
                                    <Calendar className="h-3.5 w-3.5" />
                                    {formatExamDate(exam.exam_date, { weekday: 'short', month: 'short', day: 'numeric', year: 'numeric' })}
                                  </span>
                                  {exam.start_time && (
                                    <span className="flex items-center gap-1">
                                      <Clock className="h-3.5 w-3.5" />
                                      {formatTime12h(exam.start_time)} - {formatTime12h(exam.end_time)}
                                    </span>
                                  )}
                                </div>
                                <p className="text-sm text-gray-500 mt-1">Total Marks: {exam.total_marks}</p>
                              </div>
                            </div>
                            <div className="text-right shrink-0">
                              <span className={cn('px-2 py-1 text-xs font-medium rounded-full', school ? 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400' : 'bg-indigo-100 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-400')}>
                                {school ? 'School' : 'Tuition'}
                              </span>
                              <p className={cn('text-sm mt-2 font-bold', COUNTDOWN_TONE[cd.tone])}>{cd.label}</p>
                            </div>
                          </div>
                        </CardContent>
                      </Card>
                    )
                  })}
                </div>
                {remaining > 0 && (
                  <Button variant="outline" className="w-full mt-4 rounded-xl" onClick={() => setVisible((v) => v + PAGE_SIZE)}>
                    Show more ({Math.min(remaining, PAGE_SIZE)} of {remaining} remaining)
                  </Button>
                )}
              </>
            )}
          </div>

          {/* Past Exams */}
          <div>
            <h2 className="text-xl font-semibold text-gray-900 dark:text-white mb-4 flex items-center gap-2">
              <Clock className="h-5 w-5 text-gray-500" />
              Past Exams ({past.length})
            </h2>
            {past.length === 0 ? (
              <p className="text-sm text-gray-500">No past exams</p>
            ) : (
              <Card>
                <CardContent className="p-0">
                  <div className="divide-y divide-gray-200 dark:divide-gray-700">
                    {past.map((exam) => (
                      <div key={exam.id} className="p-4 flex items-center justify-between gap-3">
                        <div className="flex items-center gap-3 min-w-0">
                          <div className={cn('p-1.5 rounded-lg shrink-0', exam.category === 'school' ? 'bg-green-100 dark:bg-green-900/30' : 'bg-indigo-100 dark:bg-indigo-900/30')}>
                            {exam.category === 'school' ? <School className="h-4 w-4 text-green-600 dark:text-green-400" /> : <BookOpen className="h-4 w-4 text-indigo-600 dark:text-indigo-400" />}
                          </div>
                          <div className="min-w-0">
                            <h4 className="font-medium text-gray-900 dark:text-white">{exam.name}</h4>
                            <p className="text-sm text-gray-500">
                              {exam.batch?.name} • {formatExamDate(exam.exam_date, { month: 'short', day: 'numeric', year: 'numeric' })}
                            </p>
                          </div>
                        </div>
                        <span className="text-sm text-gray-500 shrink-0">{exam.total_marks} marks</span>
                      </div>
                    ))}
                  </div>
                </CardContent>
              </Card>
            )}
          </div>
        </div>
      )}
    </div>
  )
}
