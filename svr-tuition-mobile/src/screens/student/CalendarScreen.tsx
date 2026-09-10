import React from 'react'
import { Reveal, Screen } from '../../components/ui'
import { CalendarAgenda } from '../../components/calendar/CalendarAgenda'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { getTodayIST } from '../../lib/date-utils'
import { addMinutes, buildBatchScheduleEvents, combineDateAndTime, type CalendarEventItem } from '../../lib/calendar-events'
import type { StudentScreenProps } from '../../navigation/types'

async function loadEvents(uid: string): Promise<CalendarEventItem[]> {
  const today = getTodayIST()
  const { data: enr, error } = await supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true)
  if (error) throw error
  const batchIds = (enr ?? []).map((e) => e.batch_id)
  const none = Promise.resolve({ data: [] as never[] })
  const [batches, exams, homework, batchPapers, ownPapers] = await Promise.all([
    batchIds.length ? supabase.from('batches').select('id, name, subject, schedule').in('id', batchIds).eq('is_active', true) : none,
    batchIds.length ? supabase.from('exams').select('id, name, description, batch_id, category, exam_date, start_time, end_time').in('batch_id', batchIds).gte('exam_date', today).order('exam_date', { ascending: true }) : none,
    batchIds.length ? supabase.from('homework').select('id, title, description, due_date, batch_id').in('batch_id', batchIds).not('due_date', 'is', null).gte('due_date', today).order('due_date', { ascending: true }) : none,
    batchIds.length ? supabase.from('test_papers').select('id, title, description, test_date, batch_id').in('batch_id', batchIds).gte('test_date', today).order('test_date', { ascending: true }) : none,
    supabase.from('test_papers').select('id, title, description, test_date, batch_id').eq('student_id', uid).gte('test_date', today).order('test_date', { ascending: true }),
  ])
  const batchList = (batches.data ?? []) as { id: string; name: string; subject: string | null; schedule: unknown }[]
  const bn = new Map(batchList.map((b) => [b.id, b.name]))
  const events: CalendarEventItem[] = buildBatchScheduleEvents(batchList, { daysAhead: 45, category: 'Class' })
  for (const e of (exams.data ?? []) as { id: string; name: string; description: string | null; batch_id: string; category: string | null; exam_date: string; start_time: string | null; end_time: string | null }[]) {
    const start = combineDateAndTime(e.exam_date, e.start_time || '09:00')
    events.push({ id: `exam-${e.id}`, title: e.name, description: [bn.get(e.batch_id), e.description].filter(Boolean).join(' • ') || undefined, start, end: e.end_time ? combineDateAndTime(e.exam_date, e.end_time) : addMinutes(start, 90), category: e.category === 'school' ? 'School Exam' : 'Exam' })
  }
  for (const h of (homework.data ?? []) as { id: string; title: string; description: string | null; due_date: string; batch_id: string }[]) {
    const start = combineDateAndTime(h.due_date, '09:00')
    events.push({ id: `homework-${h.id}`, title: `Homework Due: ${h.title}`, description: [bn.get(h.batch_id), h.description].filter(Boolean).join(' • ') || undefined, start, end: addMinutes(start, 60), category: 'Homework' })
  }
  const seen = new Set<string>()
  for (const p of [...(batchPapers.data ?? []), ...(ownPapers.data ?? [])] as { id: string; title: string; description: string | null; test_date: string; batch_id: string | null }[]) {
    if (seen.has(p.id)) continue
    seen.add(p.id)
    const start = combineDateAndTime(p.test_date, '08:00')
    events.push({ id: `paper-${p.id}`, title: `Test Paper: ${p.title}`, description: [p.batch_id ? bn.get(p.batch_id) : null, p.description].filter(Boolean).join(' • ') || undefined, start, end: addMinutes(start, 60), category: 'Test Paper' })
  }
  return events.sort((a, b) => new Date(a.start).getTime() - new Date(b.start).getTime())
}

export default function CalendarScreen(_: StudentScreenProps<'StudentCalendar'>) {
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData(() => loadEvents(uid), { cacheKey: `student-calendar:${uid}`, deps: [uid] })
  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <Reveal delay={0}>
        <CalendarAgenda title="Academic Calendar" subtitle="Track classes, exams, homework deadlines, and test papers" events={data ?? []} fileName="student-calendar" loading={loading} error={error} onRetry={refetch} />
      </Reveal>
    </Screen>
  )
}
