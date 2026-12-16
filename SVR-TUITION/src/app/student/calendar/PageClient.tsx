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

  useEffect(() => {
    let isMounted = true

    async function loadEvents() {
      const { data: authData } = await supabase.auth.getUser()
      const user = authData.user

      if (!user || !isMounted) {
        if (isMounted) setLoading(false)
        return
      }

      const todayDate = getTodayIST()

      const { data: enrollments } = await supabase
        .from('enrollments')
        .select('batch_id')
        .eq('student_id', user.id)
        .eq('is_active', true)

      if (!enrollments || enrollments.length === 0) {
        if (isMounted) {
          setEvents([])
          setLoading(false)
        }
        return
      }

      const batchIds = enrollments.map((row: { batch_id: string }) => row.batch_id)

      const [batchesResult, examsResult, homeworkResult, batchPapersResult, directPapersResult] =
        await Promise.all([
          supabase
            .from('batches')
            .select('id, name, subject, schedule')
            .in('id', batchIds)
            .eq('is_active', true),
          supabase
            .from('exams')
            .select('id, name, description, batch_id, category, exam_date, start_time, end_time')
            .in('batch_id', batchIds)
            .gte('exam_date', todayDate)
            .order('exam_date', { ascending: true }),
          supabase
            .from('homework')
            .select('id, title, description, due_date, batch_id')
            .in('batch_id', batchIds)
            .not('due_date', 'is', null)
            .gte('due_date', todayDate)
            .order('due_date', { ascending: true }),
          supabase
            .from('test_papers')
            .select('id, title, description, test_date, batch_id')
            .in('batch_id', batchIds)
            .gte('test_date', todayDate)
            .order('test_date', { ascending: true }),
          supabase
            .from('test_papers')
            .select('id, title, description, test_date, batch_id')
            .eq('student_id', user.id)
            .gte('test_date', todayDate)
            .order('test_date', { ascending: true }),
        ])

      if (!isMounted) return

      const batches = (batchesResult.data || []) as Pick<Batch, 'id' | 'name' | 'subject' | 'schedule'>[]
      const batchMap = new Map(batches.map((batch) => [batch.id, batch]))

      const maxDate = new Date(Date.now() + 45 * 86400000).toISOString().slice(0, 10)
      const timingsBase = supabase.from('tuition_timings').select('*').gte('date', todayDate).lte('date', maxDate)
      const { data: timings, error: timingsError } = await (batchIds.length > 0 ? timingsBase.or(`batch_id.is.null,batch_id.in.(${batchIds.join(',')})`) : timingsBase.is('batch_id', null))
      if (timingsError) console.error('Schedule could not be loaded', timingsError.message)
      const timingEvents = buildDailyTuitionTimingEvents((timings || []).map((t: TuitionTiming) => ({ ...t, batch_name: batches.find(b => b.id === t.batch_id)?.name })))
      const scheduleEvents = buildBatchScheduleEvents(batches, {
        daysAhead: 45,
        category: 'Class',
      })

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

      const allEvents = [...scheduleEvents, ...timingEvents, ...examEvents, ...homeworkEvents, ...testPaperEvents].sort(
        (a, b) => new Date(a.start).getTime() - new Date(b.start).getTime()
      )

      setEvents(allEvents)
      setLoading(false)
    }

    const refresh = () => { if (document.visibilityState === 'visible') void loadEvents().catch(() => { if (isMounted) setLoading(false) }) }
    refresh()
    document.addEventListener('visibilitychange', refresh)
    const timer = setInterval(refresh, 60000)
    const channel = supabase
      .channel('student-calendar-timings')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'tuition_timings' }, refresh)
      .subscribe()
    return () => {
      document.removeEventListener('visibilitychange', refresh)
      clearInterval(timer)
      void supabase.removeChannel(channel)
      isMounted = false
    }
  }, [supabase])

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-[300px]">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-indigo-600"></div>
      </div>
    )
  }

  return (
    <CalendarAgenda
      title="Academic Calendar"
      subtitle="Track classes, exams, homework deadlines, and test papers"
      events={events}
      fileName="student-calendar"
    />
  )
}
