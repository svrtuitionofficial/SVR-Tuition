'use client'

import { useEffect, useState } from 'react'
import dynamic from 'next/dynamic'
import { createClient } from '@/lib/supabase/client'
import { Batch, TuitionTiming } from '@/types/database'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import {
  addMinutes,
  buildBatchScheduleEvents,
  buildDailyTuitionTimingEvents,
  CalendarEventItem,
  combineDateAndTime,
} from '@/lib/calendar-events'
import { getTodayIST } from '@/lib/date-utils'
import { buildSharedWorkDoneEvents, type SharedWorkDoneEntry } from '@/lib/work-done'

interface ParentExamRow {
  id: string
  name: string
  description: string | null
  batch_id: string
  category: string | null
  exam_date: string
  start_time: string | null
  end_time: string | null
}

interface ParentHomeworkRow {
  id: string
  title: string
  description: string | null
  due_date: string | null
  batch_id: string
}

interface ParentTestPaperRow {
  id: string
  title: string
  description: string | null
  test_date: string
  batch_id: string | null
  student_id: string | null
}

interface ParentPaymentRow {
  id: string
  student_id: string
  description: string | null
  due_date: string | null
  amount: number
  status: string
}

const CalendarAgenda = dynamic(
  () => import('@/components/ui/calendar-agenda').then((mod) => mod.CalendarAgenda),
  { ssr: false }
)

export default function ParentCalendarPage() {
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

      const cacheKey = `offline:parent-calendar:${user.id}`
      const cached = await readOfflineCache<CalendarEventItem[]>(cacheKey)
      if (cached && cached.length > 0) {
        setEvents(cached)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      const todayDate = getTodayIST()

      const { data: links } = await supabase
        .from('parent_student')
        .select('student_id')
        .eq('parent_id', user.id)

      const studentIds = (links || []).map((link: { student_id: string }) => link.student_id)
      if (studentIds.length === 0) {
        if (isMounted) {
          setEvents([])
          setLoading(false)
        }
        return
      }

      const [{ data: students }, { data: enrollments }] = await Promise.all([
        supabase.from('profiles').select('id, full_name').in('id', studentIds),
        supabase
          .from('enrollments')
          .select('student_id, batch_id')
          .in('student_id', studentIds)
          .eq('is_active', true),
      ])

      if (!isMounted) return

      const studentNameById = new Map<string, string>(
        (students || []).map((student: { id: string; full_name: string | null }) => [
          student.id,
          student.full_name || 'Student',
        ])
      )

      const batchIds = Array.from(new Set((enrollments || []).map((row: { batch_id: string }) => row.batch_id)))

      const emptyResult = Promise.resolve({ data: [] as any[] })

      const [batchesResult, examsResult, homeworkResult, batchPapersResult, directPapersResult, paymentsResult] =
        await Promise.all([
          batchIds.length > 0
            ? supabase
                .from('batches')
                .select('id, name, subject, schedule')
                .in('id', batchIds)
                .eq('is_active', true)
            : emptyResult,
          batchIds.length > 0
            ? supabase
                .from('exams')
                .select('id, name, description, batch_id, category, exam_date, start_time, end_time')
                .in('batch_id', batchIds)
                .gte('exam_date', todayDate)
                .order('exam_date', { ascending: true })
            : emptyResult,
          batchIds.length > 0
            ? supabase
                .from('homework')
                .select('id, title, description, due_date, batch_id')
                .in('batch_id', batchIds)
                .not('due_date', 'is', null)
                .gte('due_date', todayDate)
                .order('due_date', { ascending: true })
            : emptyResult,
          batchIds.length > 0
            ? supabase
                .from('test_papers')
                .select('id, title, description, test_date, batch_id, student_id')
                .in('batch_id', batchIds)
                .gte('test_date', todayDate)
                .order('test_date', { ascending: true })
            : emptyResult,
          supabase
            .from('test_papers')
            .select('id, title, description, test_date, batch_id, student_id')
            .in('student_id', studentIds)
            .gte('test_date', todayDate)
            .order('test_date', { ascending: true }),
          supabase
            .from('payments')
            .select('id, student_id, description, due_date, amount, status')
            .in('student_id', studentIds)
            .eq('status', 'pending')
            .not('due_date', 'is', null)
            .order('due_date', { ascending: true }),
        ])

      if (!isMounted) return

      const batches = (batchesResult.data || []) as Pick<Batch, 'id' | 'name' | 'subject' | 'schedule'>[]
      const batchMap = new Map(batches.map((batch) => [batch.id, batch]))

      const batchStudentNames = new Map<string, string[]>()
      ;(enrollments || []).forEach((row: { student_id: string; batch_id: string }) => {
        const name = studentNameById.get(row.student_id) || null
        if (!name) return

        const currentNames = batchStudentNames.get(row.batch_id) || []
        if (!currentNames.includes(name)) {
          batchStudentNames.set(row.batch_id, [...currentNames, name])
        }
      })

      const scheduleAudienceByName = new Map<string, string>(
        batches
          .map((batch) => {
            const audience = batchStudentNames.get(batch.id)
            if (!audience || audience.length === 0) return null
            return [batch.name, audience.join(', ')] as const
          })
          .filter(Boolean) as Array<readonly [string, string]>
      )

      const maxDate = new Date(Date.now() + 45 * 86400000).toISOString().slice(0, 10)
      const timingsBase = supabase.from('tuition_timings').select('*').gte('date', todayDate).lte('date', maxDate)
      const [{ data: timings, error: timingsError }, workDoneResponses] = await Promise.all([
        batchIds.length > 0 ? timingsBase.or(`batch_id.is.null,batch_id.in.(${batchIds.join(',')})`) : timingsBase.is('batch_id', null),
        Promise.all(
          studentIds.map((sid: string) =>
            supabase.rpc('get_shared_work_done', {
              p_month_start: todayDate,
              p_month_end: maxDate,
              p_student_id: sid,
            })
          )
        ),
      ])
      if (timingsError) console.error('Schedule could not be loaded', timingsError.message)
      const timingEvents = buildDailyTuitionTimingEvents((timings || []).map((t: TuitionTiming) => ({ ...t, batch_name: batches.find(b => b.id === t.batch_id)?.name })))
      const seenWorkDone = new Map<string, SharedWorkDoneEntry>()
      for (const res of workDoneResponses) {
        if (res.error) continue
        for (const item of (res.data || []) as SharedWorkDoneEntry[]) {
          seenWorkDone.set(item.id, item)
        }
      }
      const workDoneEvents = buildSharedWorkDoneEvents(Array.from(seenWorkDone.values()))
      const scheduleEvents = buildBatchScheduleEvents(batches, {
        daysAhead: 45,
        category: 'Class',
      }).map((event) => {
        const batchName = event.title.endsWith(' Class') ? event.title.slice(0, -6) : event.title
        const audience = scheduleAudienceByName.get(batchName)

        return {
          ...event,
          description: [event.description, audience ? `Students: ${audience}` : null]
            .filter(Boolean)
            .join(' • '),
        }
      })

      const examEvents: CalendarEventItem[] = ((examsResult.data || []) as ParentExamRow[]).map((exam) => {
        const batch = batchMap.get(exam.batch_id)
        const audience = batchStudentNames.get(exam.batch_id)
        const start = combineDateAndTime(exam.exam_date, exam.start_time || '09:00')
        const end = exam.end_time
          ? combineDateAndTime(exam.exam_date, exam.end_time)
          : addMinutes(start, 90)

        return {
          id: `exam-${exam.id}`,
          title: exam.name,
          description: [
            batch?.name,
            audience ? `Students: ${audience.join(', ')}` : null,
            exam.description,
          ]
            .filter(Boolean)
            .join(' • '),
          start,
          end,
          category: exam.category === 'school' ? 'School Exam' : 'Exam',
        }
      })

      const homeworkEvents: CalendarEventItem[] = ((homeworkResult.data || []) as ParentHomeworkRow[])
        .filter((homework) => homework.due_date)
        .map((homework) => {
          const dueStart = new Date(homework.due_date as string).toISOString()
          const batch = batchMap.get(homework.batch_id)
          const audience = batchStudentNames.get(homework.batch_id)

          return {
            id: `homework-${homework.id}`,
            title: `Homework Due: ${homework.title}`,
            description: [
              batch?.name,
              audience ? `Students: ${audience.join(', ')}` : null,
              homework.description,
            ]
              .filter(Boolean)
              .join(' • '),
            start: dueStart,
            end: addMinutes(dueStart, 60),
            category: 'Homework',
          }
        })

      const testPaperMap = new Map<string, ParentTestPaperRow>()
      ;[...(batchPapersResult.data || []), ...(directPapersResult.data || [])].forEach((paper) => {
        const typedPaper = paper as ParentTestPaperRow
        testPaperMap.set(typedPaper.id, typedPaper)
      })

      const testPaperEvents: CalendarEventItem[] = Array.from(testPaperMap.values()).map((paper) => {
        const start = combineDateAndTime(paper.test_date, '08:00')
        const batch = paper.batch_id ? batchMap.get(paper.batch_id) : null
        const batchAudience = paper.batch_id ? batchStudentNames.get(paper.batch_id) : null
        const directAudience = paper.student_id ? studentNameById.get(paper.student_id) : null

        return {
          id: `paper-${paper.id}`,
          title: `Test Paper: ${paper.title}`,
          description: [
            batch?.name,
            directAudience ? `Student: ${directAudience}` : null,
            batchAudience ? `Students: ${batchAudience.join(', ')}` : null,
            paper.description,
          ]
            .filter(Boolean)
            .join(' • '),
          start,
          end: addMinutes(start, 60),
          category: 'Test Paper',
        }
      })

      const paymentEvents: CalendarEventItem[] = ((paymentsResult.data || []) as ParentPaymentRow[])
        .filter((payment) => payment.due_date)
        .map((payment) => {
          const start = combineDateAndTime(payment.due_date as string, '10:00')
          const studentName = studentNameById.get(payment.student_id) || 'Student'

          return {
            id: `payment-${payment.id}`,
            title: `Fee Due: ${studentName}`,
            description: [
              payment.description || 'Monthly tuition fee',
              `Amount: INR ${(payment.amount / 100).toLocaleString('en-IN')}`,
            ].join(' • '),
            start,
            end: addMinutes(start, 30),
            category: 'Fee Due',
          }
        })

      const allEvents = [
        ...scheduleEvents, ...timingEvents, ...workDoneEvents,
        ...examEvents,
        ...homeworkEvents,
        ...testPaperEvents,
        ...paymentEvents,
      ].sort((a, b) => new Date(a.start).getTime() - new Date(b.start).getTime())

      setEvents(allEvents)
      await writeOfflineCache(cacheKey, allEvents, 20 * 60 * 1000)
      setLoading(false)
    }

    const refresh = () => { if (document.visibilityState === 'visible') void loadEvents().catch(() => { if (isMounted) setLoading(false) }) }
    refresh()
    document.addEventListener('visibilitychange', refresh)
    const timer = setInterval(refresh, 60000)
    const channel = supabase
      .channel('parent-calendar-timings')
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
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-amber-500"></div>
      </div>
    )
  }

  return (
    <CalendarAgenda
      title="Family Calendar"
      subtitle="Track your child&apos;s classes, exams, homework, and pending fee due dates"
      events={events}
      fileName="parent-calendar"
    />
  )
}
