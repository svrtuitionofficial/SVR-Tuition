import React, { useState } from 'react'
import { Screen } from '../../components/ui'
import { CalendarAgenda } from '../../components/calendar/CalendarAgenda'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { getTodayIST } from '../../lib/date-utils'
import { addMinutes, buildBatchScheduleEvents, combineDateAndTime, type CalendarEventItem } from '../../lib/calendar-events'
import { useLinkedStudents } from './hooks/useLinkedStudents'
import { StudentSelector } from './components/StudentSelector'
import type { ParentTabProps } from '../../navigation/types'
import type { Profile } from '../../types/database'

/** Event plus the children it concerns (drives the local student filter; not rendered). */
type FamilyEvent = CalendarEventItem & { studentIds: string[] }

type ExamRow = { id: string; name: string; description: string | null; batch_id: string; category: string | null; exam_date: string; start_time: string | null; end_time: string | null }
type HomeworkRow = { id: string; title: string; description: string | null; due_date: string; batch_id: string }
type PaperRow = { id: string; title: string; description: string | null; test_date: string; batch_id: string | null; student_id: string | null }
type PaymentRow = { id: string; student_id: string; description: string | null; due_date: string; amount: number; status: string }

async function loadEvents(students: Profile[]): Promise<FamilyEvent[]> {
  const studentIds = students.map((s) => s.id)
  if (!studentIds.length) return []
  const today = getTodayIST()
  const nameById = new Map(students.map((s) => [s.id, s.full_name || 'Student']))
  const { data: enrollments, error } = await supabase.from('enrollments').select('student_id, batch_id').in('student_id', studentIds).eq('is_active', true)
  if (error) throw error
  const batchIds = [...new Set((enrollments ?? []).map((e) => e.batch_id))]
  const none = Promise.resolve({ data: [] as never[] })
  const [batches, exams, homework, batchPapers, directPapers, payments] = await Promise.all([
    batchIds.length ? supabase.from('batches').select('id, name, subject, schedule').in('id', batchIds).eq('is_active', true) : none,
    batchIds.length ? supabase.from('exams').select('id, name, description, batch_id, category, exam_date, start_time, end_time').in('batch_id', batchIds).gte('exam_date', today).order('exam_date', { ascending: true }) : none,
    batchIds.length ? supabase.from('homework').select('id, title, description, due_date, batch_id').in('batch_id', batchIds).not('due_date', 'is', null).gte('due_date', today).order('due_date', { ascending: true }) : none,
    batchIds.length ? supabase.from('test_papers').select('id, title, description, test_date, batch_id, student_id').in('batch_id', batchIds).gte('test_date', today).order('test_date', { ascending: true }) : none,
    supabase.from('test_papers').select('id, title, description, test_date, batch_id, student_id').in('student_id', studentIds).gte('test_date', today).order('test_date', { ascending: true }),
    supabase.from('payments').select('id, student_id, description, due_date, amount, status').in('student_id', studentIds).eq('status', 'pending').not('due_date', 'is', null).order('due_date', { ascending: true }),
  ])

  const batchList = (batches.data ?? []) as { id: string; name: string; subject: string | null; schedule: unknown }[]
  const batchMap = new Map(batchList.map((b) => [b.id, b]))
  const batchStudents = new Map<string, string[]>()
  for (const e of enrollments ?? []) (batchStudents.get(e.batch_id) ?? batchStudents.set(e.batch_id, []).get(e.batch_id)!).push(e.student_id)
  const audience = (batchId: string) => { const ids = batchStudents.get(batchId) ?? []; const names = [...new Set(ids.map((id) => nameById.get(id)).filter(Boolean))]; return names.length ? `Students: ${names.join(', ')}` : null }
  const join = (parts: (string | null | undefined)[]) => parts.filter(Boolean).join(' • ') || undefined
  const batchByName = new Map(batchList.map((b) => [b.name, b.id]))

  const events: FamilyEvent[] = buildBatchScheduleEvents(batchList, { daysAhead: 45, category: 'Class' }).map((ev) => {
    const batchId = batchByName.get(ev.title.endsWith(' Class') ? ev.title.slice(0, -6) : ev.title)
    return { ...ev, description: join([ev.description, batchId ? audience(batchId) : null]), studentIds: batchId ? batchStudents.get(batchId) ?? [] : [] }
  })
  for (const e of (exams.data ?? []) as ExamRow[]) {
    const start = combineDateAndTime(e.exam_date, e.start_time || '09:00')
    events.push({ id: `exam-${e.id}`, title: e.name, description: join([batchMap.get(e.batch_id)?.name, audience(e.batch_id), e.description]), start, end: e.end_time ? combineDateAndTime(e.exam_date, e.end_time) : addMinutes(start, 90), category: e.category === 'school' ? 'School Exam' : 'Exam', studentIds: batchStudents.get(e.batch_id) ?? [] })
  }
  for (const h of (homework.data ?? []) as HomeworkRow[]) {
    const start = new Date(h.due_date).toISOString()
    events.push({ id: `homework-${h.id}`, title: `Homework Due: ${h.title}`, description: join([batchMap.get(h.batch_id)?.name, audience(h.batch_id), h.description]), start, end: addMinutes(start, 60), category: 'Homework', studentIds: batchStudents.get(h.batch_id) ?? [] })
  }
  const papers = new Map<string, PaperRow>()
  for (const p of [...(batchPapers.data ?? []), ...(directPapers.data ?? [])] as PaperRow[]) papers.set(p.id, p)
  for (const p of papers.values()) {
    const start = combineDateAndTime(p.test_date, '08:00')
    const direct = p.student_id ? nameById.get(p.student_id) : null
    events.push({ id: `paper-${p.id}`, title: `Test Paper: ${p.title}`, description: join([p.batch_id ? batchMap.get(p.batch_id)?.name : null, direct ? `Student: ${direct}` : null, p.batch_id ? audience(p.batch_id) : null, p.description]), start, end: addMinutes(start, 60), category: 'Test Paper', studentIds: [...(p.batch_id ? batchStudents.get(p.batch_id) ?? [] : []), ...(p.student_id ? [p.student_id] : [])] })
  }
  for (const p of (payments.data ?? []) as PaymentRow[]) {
    const start = combineDateAndTime(p.due_date, '10:00')
    events.push({ id: `payment-${p.id}`, title: `Fee Due: ${nameById.get(p.student_id) || 'Student'}`, description: [p.description || 'Monthly tuition fee', `Amount: INR ${(p.amount / 100).toLocaleString('en-IN')}`].join(' • '), start, end: addMinutes(start, 30), category: 'Fee Due', studentIds: [p.student_id] })
  }
  return events.sort((a, b) => new Date(a.start).getTime() - new Date(b.start).getTime())
}

export default function CalendarScreen(_: ParentTabProps<'ParentCalendar'>) {
  const ls = useLinkedStudents()
  const idsKey = ls.students.map((s) => s.id).join(',')
  const q = useAsyncData(() => loadEvents(ls.students), { cacheKey: `parent-calendar:${ls.uid}`, deps: [idsKey], enabled: ls.students.length > 0 })
  const [filter, setFilter] = useState('all')
  const events = (q.data ?? []).filter((e) => filter === 'all' || e.studentIds.includes(filter))
  const loading = (ls.loading && !ls.students.length) || (q.loading && !q.data)
  const refresh = async () => { await Promise.all([ls.refresh(), q.refresh()]) }
  return (
    <Screen refreshing={ls.refreshing || q.refreshing} onRefresh={refresh}>
      <StudentSelector students={ls.students} value={filter} onChange={setFilter} allLabel="All" />
      <CalendarAgenda title="Family Calendar" subtitle="Track your child's classes, exams, homework, and pending fee due dates" events={events} fileName="parent-calendar" loading={loading} error={ls.error ?? q.error} onRetry={() => { ls.refetch(); q.refetch() }} />
    </Screen>
  )
}
