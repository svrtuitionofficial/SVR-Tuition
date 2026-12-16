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

interface TutorExamRow {
  id: string
  name: string
  description: string | null
  batch_id: string
  category: string | null
  exam_date: string
  start_time: string | null
  end_time: string | null
}

interface TutorHomeworkRow {
  id: string
  title: string
  description: string | null
  due_date: string | null
  batch_id: string
}

interface TutorTestPaperRow {
  id: string
  title: string
  description: string | null
  test_date: string
  batch_id: string | null
}

export default function TutorCalendarPage() {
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

      const { data: batchTutorRows } = await supabase
        .from('batch_tutors')
        .select('batch_id')
        .eq('tutor_id', user.id)

      if (!batchTutorRows || batchTutorRows.length === 0) {
        if (isMounted) {
          setEvents([])
          setLoading(false)
        }
        return
      }

      const batchIds = batchTutorRows.map((row: { batch_id: string }) => row.batch_id)

      const [batchesResult, examsResult, homeworkResult, testPapersResult, timingsResult] = await Promise.all([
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
          .eq('uploaded_by', user.id)
          .gte('test_date', todayDate)
          .order('test_date', { ascending: true }),
        supabase
          .from('tuition_timings')
          .select('*')
          .gte('date', todayDate)
          .lte('date', new Date(Date.now() + 45 * 86400000).toISOString().slice(0, 10))
          .or(`batch_id.is.null,batch_id.in.(${batchIds.join(',')})`),
      ])

      if (!isMounted) return

      const batches = (batchesResult.data || []) as Pick<Batch, 'id' | 'name' | 'subject' | 'schedule'>[]
      const batchMap = new Map(batches.map((batch) => [batch.id, batch]))

      const scheduleEvents = buildBatchScheduleEvents(batches, {
        daysAhead: 45,
        category: 'Class',
      })

      const examEvents: CalendarEventItem[] = ((examsResult.data || []) as TutorExamRow[]).map((exam) => {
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

      const homeworkEvents: CalendarEventItem[] = ((homeworkResult.data || []) as TutorHomeworkRow[])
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

      const testPaperEvents: CalendarEventItem[] = ((testPapersResult.data || []) as TutorTestPaperRow[]).map(
        (paper) => {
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
        }
      )

      const timingEvents = buildDailyTuitionTimingEvents(
        ((timingsResult.data || []) as TuitionTiming[]).map((t) => ({
          ...t,
          batch_name: t.batch_id ? batchMap.get(t.batch_id)?.name : undefined,
        }))
      )

      const allEvents = [...scheduleEvents, ...timingEvents, ...examEvents, ...homeworkEvents, ...testPaperEvents].sort(
        (a, b) => new Date(a.start).getTime() - new Date(b.start).getTime()
      )

      setEvents(allEvents)
      setLoading(false)
    }

    loadEvents()

    return () => {
      isMounted = false
    }
  }, [supabase])

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-[300px]">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-emerald-600"></div>
      </div>
    )
  }

  return (
    <CalendarAgenda
      title="Teaching Calendar"
      subtitle="Track classes, exams, homework deadlines, and test paper schedules"
      events={events}
      fileName="tutor-calendar"
    />
  )
}
