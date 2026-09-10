import React from 'react'
import { Screen } from '../../components/ui'
import { CalendarAgenda } from '../../components/calendar/CalendarAgenda'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { addMinutes, buildBatchScheduleEvents, combineDateAndTime, type CalendarEventItem } from '../../lib/calendar-events'
import { getTodayIST } from '../../lib/date-utils'
import type { TutorScreenProps } from '../../navigation/types'
import type { Batch } from '../../types/database'

export default function CalendarScreen(_props: TutorScreenProps<'TutorCalendar'>) {
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<CalendarEventItem[]>(async () => {
    const today = getTodayIST()
    const { data: links, error: linkErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
    if (linkErr) throw linkErr
    const batchIds = (links || []).map((r) => r.batch_id)
    if (batchIds.length === 0) return []
    const [batchesResult, examsResult, homeworkResult, testPapersResult] = await Promise.all([
      supabase.from('batches').select('id, name, subject, schedule').in('id', batchIds).eq('is_active', true),
      supabase.from('exams').select('id, name, description, batch_id, category, exam_date, start_time, end_time').in('batch_id', batchIds).gte('exam_date', today).order('exam_date', { ascending: true }),
      supabase.from('homework').select('id, title, description, due_date, batch_id').in('batch_id', batchIds).not('due_date', 'is', null).gte('due_date', today).order('due_date', { ascending: true }),
      supabase.from('test_papers').select('id, title, description, test_date, batch_id').eq('uploaded_by', uid).gte('test_date', today).order('test_date', { ascending: true }),
    ])
    const batches = (batchesResult.data || []) as Pick<Batch, 'id' | 'name' | 'subject' | 'schedule'>[]
    const batchMap = new Map(batches.map((b) => [b.id, b]))
    const scheduleEvents = buildBatchScheduleEvents(batches, { daysAhead: 45, category: 'Class' })
    const examEvents: CalendarEventItem[] = (examsResult.data || []).map((exam) => {
      const batch = batchMap.get(exam.batch_id)
      const start = combineDateAndTime(exam.exam_date, exam.start_time || '09:00')
      const end = exam.end_time ? combineDateAndTime(exam.exam_date, exam.end_time) : addMinutes(start, 90)
      return { id: `exam-${exam.id}`, title: exam.name, description: [batch?.name, exam.description].filter(Boolean).join(' • '), start, end, category: exam.category === 'school' ? 'School Exam' : 'Exam' }
    })
    const homeworkEvents: CalendarEventItem[] = (homeworkResult.data || []).filter((h) => h.due_date).map((h) => {
      const dueStart = new Date(h.due_date as string).toISOString()
      const batch = batchMap.get(h.batch_id)
      return { id: `homework-${h.id}`, title: `Homework Due: ${h.title}`, description: [batch?.name, h.description].filter(Boolean).join(' • '), start: dueStart, end: addMinutes(dueStart, 60), category: 'Homework' }
    })
    const testPaperEvents: CalendarEventItem[] = (testPapersResult.data || []).map((paper) => {
      const start = combineDateAndTime(paper.test_date, '08:00')
      const batch = paper.batch_id ? batchMap.get(paper.batch_id) : null
      return { id: `paper-${paper.id}`, title: `Test Paper: ${paper.title}`, description: [batch?.name, paper.description].filter(Boolean).join(' • '), start, end: addMinutes(start, 60), category: 'Test Paper' }
    })
    return [...scheduleEvents, ...examEvents, ...homeworkEvents, ...testPaperEvents].sort((a, b) => new Date(a.start).getTime() - new Date(b.start).getTime())
  }, { cacheKey: `tutor-calendar:${uid}`, deps: [uid] })

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <CalendarAgenda title="Teaching Calendar" subtitle="Track classes, exams, homework deadlines, and test paper schedules" events={data || []} fileName="tutor-calendar" loading={loading && !data} error={error} onRetry={refetch} />
    </Screen>
  )
}
