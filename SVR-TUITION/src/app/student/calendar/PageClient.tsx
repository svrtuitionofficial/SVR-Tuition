'use client'

import { useEffect, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Batch, TuitionTiming } from '@/types/database'
import { CalendarAgenda } from '@/components/ui/calendar-agenda'
import {
  addMinutes,
  buildBatchScheduleEvents,
  buildDailyTuitionTimingEvents,
  CalendarEventItem,
  combineDateAndTime,
} from '@/lib/calendar-events'
import { getTodayIST } from '@/lib/date-utils'
import { buildSharedWorkDoneEvents, type SharedWorkDoneEntry } from '@/lib/work-done'

interface StudentExamRow {
  id: string
  name: string
  description: string | null
  batch_id: string
  category: string | null
  exam_date: string
  start_time: string | null
  end_time: string | null
}

interface StudentHomeworkRow {
  id: string
  title: string
  description: string | null
  due_date: string | null
  batch_id: string
}

interface StudentTestPaperRow {
  id: string
  title: string
  description: string | null
  test_date: string
  batch_id: string | null
}

export default function StudentCalendarPage() {
  const [supabase] = useState(() => createClient())
  const [events, setEvents] = useState<CalendarEventItem[]>([])
  const [loading, setLoading] = useState(true)
  const [loadFailed, setLoadFailed] = useState(false)
  const [month, setMonth] = useState(() => getTodayIST().slice(0, 7))

  useEffect(() => {
    let isMounted = true

    async function loadEvents() {
      const { data: authData } = await supabase.auth.getUser()
      const user = authData.user

      if (!user || !isMounted) {
        if (isMounted) setLoading(false)
        return
      }

      const monthStart = month + '-01'
      const [year, monthNumber] = month.split('-').map(Number)
      const nextMonth = new Date(Date.UTC(year, monthNumber, 1)).toISOString().slice(0, 10)


      const { data: enrollments, error: enrollmentError } = await supabase
        .from('enrollments')
        .select('batch_id')
        .eq('student_id', user.id)
        .eq('is_active', true)

      if (enrollmentError) throw enrollmentError
      const batchIds = (enrollments ?? []).map((row: { batch_id: string }) => row.batch_id)

      const [batchesResult, examsResult, homeworkResult, batchPapersResult, directPapersResult, quizzesResult, workDoneResult] =
        await Promise.all([
          batchIds.length ? supabase
            .from('batches')
            .select('id, name, subject, schedule')
            .in('id', batchIds)
            .eq('is_active', true) : { data: [], error: null },
          batchIds.length ? supabase
            .from('exams')
            .select('id, name, description, batch_id, category, exam_date, start_time, end_time')
            .in('batch_id', batchIds)
            .gte('exam_date', monthStart)
            .lt('exam_date', nextMonth)
            .order('exam_date', { ascending: true }) : { data: [], error: null },
          supabase
            .from('homework')
            .select('id, title, description, due_date, batch_id')
            .not('due_date', 'is', null)
            .gte('due_date', monthStart)
            .lt('due_date', nextMonth)
            .order('due_date', { ascending: true }),
          batchIds.length ? supabase
            .from('test_papers')
            .select('id, title, description, test_date, batch_id')
            .in('batch_id', batchIds)
            .gte('test_date', monthStart)
            .lt('test_date', nextMonth)
            .order('test_date', { ascending: true }) : { data: [], error: null },
          supabase
            .from('test_papers')
            .select('id, title, description, test_date, batch_id')
            .eq('student_id', user.id)
            .gte('test_date', monthStart)
            .lt('test_date', nextMonth)
            .order('test_date', { ascending: true }),
          supabase.rpc('student_quizzes')
            .select('id, title, batch_name, created_at')
            .gte('created_at', monthStart + 'T00:00:00+05:30')
            .lt('created_at', nextMonth + 'T00:00:00+05:30'),
          supabase.rpc('get_shared_work_done', {
            p_month_start: monthStart,
            p_month_end: new Date(Date.UTC(year, monthNumber, 0)).toISOString().slice(0, 10),
            p_student_id: null,
          }),
        ])

      if (!isMounted) return

      const eventError = examsResult.error ?? homeworkResult.error ?? batchPapersResult.error ?? directPapersResult.error
      if (eventError) throw eventError
      const batches = (batchesResult.data || []) as Pick<Batch, 'id' | 'name' | 'subject' | 'schedule'>[]
      const batchMap = new Map(batches.map((batch) => [batch.id, batch]))

      const timingsBase = supabase.from('tuition_timings').select('*').gte('date', monthStart).lt('date', nextMonth)
      const { data: timings, error: timingsError } = await (batchIds.length > 0 ? timingsBase.or(`batch_id.is.null,batch_id.in.(${batchIds.join(',')})`) : timingsBase.is('batch_id', null))
      if (timingsError) console.error('Schedule could not be loaded', timingsError.message)
      const timingEvents = buildDailyTuitionTimingEvents((timings || []).map((t: TuitionTiming) => ({ ...t, batch_name: batches.find(b => b.id === t.batch_id)?.name })))
      const scheduleEvents = buildBatchScheduleEvents(batches, {
        daysAhead: 45,
        category: 'Class',
      }).filter(event => event.start.startsWith(month))

      const examEvents: CalendarEventItem[] = ((examsResult.data || []) as StudentExamRow[]).map((exam) => {
        const batch = batchMap.get(exam.batch_id)
        const start = combineDateAndTime(exam.exam_date, exam.start_time || '09:00')
        const end = exam.end_time
          ? combineDateAndTime(exam.exam_date, exam.end_time)
          : addMinutes(start, 90)

        return {
          id: `exam-${exam.id}`,
          title: exam.name,
          description: [batch?.name, exam.description].filter(Boolean).join(' • '),
          start,
          end,
          category: exam.category === 'school' ? 'School Exam' : 'Exam',
        }
      })

      const homeworkEvents: CalendarEventItem[] = ((homeworkResult.data || []) as StudentHomeworkRow[])
        .filter((homework) => homework.due_date)
        .map((homework) => {
          const dueStart = new Date(homework.due_date as string).toISOString()
          const batch = batchMap.get(homework.batch_id)

          return {
            id: `homework-${homework.id}`,
            title: `Homework Due: ${homework.title}`,
            description: [batch?.name, homework.description].filter(Boolean).join(' • '),
            start: dueStart,
            end: addMinutes(dueStart, 60),
            category: 'Homework',
          }
        })

      const testPaperMap = new Map<string, StudentTestPaperRow>()

      ;[...(batchPapersResult.data || []), ...(directPapersResult.data || [])].forEach((paper) => {
        const typedPaper = paper as StudentTestPaperRow
        testPaperMap.set(typedPaper.id, typedPaper)
      })

      const testPaperEvents: CalendarEventItem[] = Array.from(testPaperMap.values()).map((paper) => {
        const start = combineDateAndTime(paper.test_date, '08:00')
        const batch = paper.batch_id ? batchMap.get(paper.batch_id) : null

        return {
          id: `paper-${paper.id}`,
          title: `Test Paper: ${paper.title}`,
          description: [batch?.name, paper.description].filter(Boolean).join(' • '),
          start,
          end: addMinutes(start, 60),
          category: 'Test Paper',
        }
      })

      const quizzes = (quizzesResult.data ?? []) as { id: string; title: string; batch_name: string; created_at: string }[]
      const quizEvents = quizzes.map(quiz => ({
        id: `quiz-${quiz.id}`,
        title: quiz.title,
        description: [quiz.batch_name, 'Quiz creation date'].filter(Boolean).join(' • '),
        start: quiz.created_at,
        category: 'Quiz',
      }))
      const workDoneEvents = workDoneResult.error ? [] : buildSharedWorkDoneEvents((workDoneResult.data ?? []) as SharedWorkDoneEntry[])
      const allEvents = [...scheduleEvents, ...timingEvents, ...examEvents, ...homeworkEvents, ...testPaperEvents, ...quizEvents, ...workDoneEvents].sort(
        (a, b) => new Date(a.start).getTime() - new Date(b.start).getTime()
      )

      if (!isMounted) return
      setLoadFailed(false)
      setEvents(allEvents)
      setLoading(false)
    }

    const refresh = () => { if (document.visibilityState === 'visible') void loadEvents().catch(() => { if (isMounted) { setLoadFailed(true); setLoading(false) } }) }
    refresh()
    document.addEventListener('visibilitychange', refresh)
    const channel = supabase
      .channel('student-calendar-timings')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'tuition_timings' }, refresh)
      .subscribe()
    return () => {
      document.removeEventListener('visibilitychange', refresh)
      void supabase.removeChannel(channel)
      isMounted = false
    }
  }, [month, supabase])

  const selectMonth = (next: string) => {
    if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(next) || next === month) return
    setLoading(true)
    setEvents([])
    setMonth(next)
  }
  const moveMonth = (offset: number) => {
    const [year, monthNumber] = month.split('-').map(Number)
    selectMonth(new Date(Date.UTC(year, monthNumber - 1 + offset, 1)).toISOString().slice(0, 7))
  }

  return (
    <div className="space-y-4">
      <label className="flex flex-wrap items-center gap-3 text-sm font-medium">
        Calendar month
        <input
          className="rounded-md border border-input bg-background px-3 py-2"
          aria-label="Calendar month"
          type="month"
          value={month}
          onChange={event => selectMonth(event.target.value)}
        />
      </label>
      <div className="flex flex-wrap gap-3">
        <a href="/api/student/study-pack" download className="rounded-md border px-3 py-2 text-sm">Download offline study pack</a>
        <button type="button" className="rounded-md border px-3 py-2 text-sm" onClick={() => moveMonth(-1)}>Previous month</button>
        <button type="button" className="rounded-md border px-3 py-2 text-sm" onClick={() => moveMonth(1)}>Next month</button>
      </div>
      {loading ? <p role="status">Loading calendar…</p> : loadFailed ? (
        <p role="status">Calendar events are temporarily unavailable. Try again when you have a connection.</p>
      ) : (
        <CalendarAgenda
          title="Academic Calendar"
          subtitle="Browse classes, school and tuition exams, homework deadlines, test papers, and quizzes"
          events={events}
          fileName={`student-calendar-${month}`}
        />
      )}
    </div>
  )
}
