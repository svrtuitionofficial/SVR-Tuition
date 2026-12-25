import { Suspense } from 'react'
import { redirect } from 'next/navigation'
import { getCurrentUser } from '@/app/auth/actions'
import { createClient } from '@/lib/supabase/server'
import { WorkDoneWorkspace } from '@/components/work-done/WorkDoneWorkspace'
import type { WorkDoneBatchOption, WorkDonePersonOption } from '@/components/work-done/WorkDoneEntryDialog'

export const metadata = {
  title: 'Schedule & Work Done | SVR Tuition Tutor',
  description: 'Log subjects, timings, portions completed, and page numbers for your batches and students with privacy controls.',
}

export default async function TutorWorkDonePage() {
  const user = await getCurrentUser()
  const supabase = await createClient()

  if (!supabase || !user || !['admin', 'tutor'].includes(user.role)) {
    redirect('/login')
  }

  const { data: batchTutors } = await supabase
    .from('batch_tutors')
    .select('batch_id, batches:batch_id(id, name, subject, is_active)')
    .eq('tutor_id', user.id)

  const batches: WorkDoneBatchOption[] = (batchTutors || [])
    .map((bt: { batches: unknown }) => {
      const b = (Array.isArray(bt.batches) ? bt.batches[0] : bt.batches) as {
        id: string
        name: string
        subject: string
        is_active: boolean
      } | null
      if (!b || !b.is_active) return null
      return { id: b.id, name: b.name, subject: b.subject }
    })
    .filter((b): b is WorkDoneBatchOption => Boolean(b))

  const batchIds = batches.map((b) => b.id)

  let students: WorkDonePersonOption[] = []
  let tutors: WorkDonePersonOption[] = [
    { id: user.id, name: user.full_name || user.email, email: user.email },
  ]

  if (batchIds.length > 0) {
    const [{ data: enrollments }, { data: coTutors }] = await Promise.all([
      supabase
        .from('enrollments')
        .select('student_id, batch_id, profiles:student_id(id, full_name, email, is_active)')
        .in('batch_id', batchIds)
        .eq('is_active', true),
      supabase
        .from('batch_tutors')
        .select('tutor_id, profiles:tutor_id(id, full_name, email, is_active)')
        .in('batch_id', batchIds),
    ])

    const studentMap = new Map<string, WorkDonePersonOption>()
    for (const row of enrollments || []) {
      const p = (Array.isArray(row.profiles) ? row.profiles[0] : row.profiles) as {
        id: string
        full_name: string | null
        email: string
        is_active: boolean
      } | null
      if (!p || !p.is_active) continue
      const existing = studentMap.get(p.id)
      if (existing) {
        existing.batchIds = [...(existing.batchIds ?? []), row.batch_id]
      } else {
        studentMap.set(p.id, {
          id: p.id,
          name: p.full_name || p.email,
          email: p.email,
          batchIds: [row.batch_id],
        })
      }
    }
    students = Array.from(studentMap.values()).sort((a, b) => a.name.localeCompare(b.name))

    const tutorMap = new Map<string, WorkDonePersonOption>(tutors.map((t) => [t.id, t]))
    for (const row of coTutors || []) {
      const p = (Array.isArray(row.profiles) ? row.profiles[0] : row.profiles) as {
        id: string
        full_name: string | null
        email: string
        is_active: boolean
      } | null
      if (!p || !p.is_active) continue
      if (!tutorMap.has(p.id)) {
        tutorMap.set(p.id, { id: p.id, name: p.full_name || p.email, email: p.email })
      }
    }
    tutors = Array.from(tutorMap.values()).sort((a, b) => a.name.localeCompare(b.name))
  }

  return (
    <Suspense fallback={<div className="py-12 text-center text-sm text-muted-foreground">Loading schedule…</div>}>
      <WorkDoneWorkspace
        role="tutor"
        currentUserId={user.id}
        batches={batches}
        students={students}
        tutors={tutors}
      />
    </Suspense>
  )
}
