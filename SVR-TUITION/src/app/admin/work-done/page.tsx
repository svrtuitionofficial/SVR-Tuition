import { Suspense } from 'react'
import { redirect } from 'next/navigation'
import { getCurrentUser } from '@/app/auth/actions'
import { createClient } from '@/lib/supabase/server'
import { WorkDoneWorkspace } from '@/components/work-done/WorkDoneWorkspace'
import type { WorkDoneBatchOption, WorkDonePersonOption } from '@/components/work-done/WorkDoneEntryDialog'

export const metadata = {
  title: 'Schedule & Work Done | SVR Tuition Admin',
  description: 'Manage daily and monthly batch or student schedules, portions completed, page numbers, and student visibility.',
}

export default async function AdminWorkDonePage() {
  const user = await getCurrentUser()
  const supabase = await createClient()

  if (!supabase || !user || user.role !== 'admin') {
    redirect('/login')
  }

  const [{ data: batchesData }, { data: studentsData }, { data: tutorsData }] = await Promise.all([
    supabase
      .from('batches')
      .select('id, name, subject')
      .eq('is_active', true)
      .order('name', { ascending: true }),
    supabase
      .from('profiles')
      .select('id, full_name, email')
      .eq('role', 'student')
      .eq('is_active', true)
      .order('full_name', { ascending: true }),
    supabase
      .from('profiles')
      .select('id, full_name, email')
      .in('role', ['tutor', 'admin'])
      .eq('is_active', true)
      .order('full_name', { ascending: true }),
  ])

  const batches: WorkDoneBatchOption[] = (batchesData || []).map((b) => ({
    id: b.id,
    name: b.name,
    subject: b.subject,
  }))
  const students: WorkDonePersonOption[] = (studentsData || []).map((s) => ({
    id: s.id,
    name: s.full_name || s.email,
    email: s.email,
  }))
  const tutors: WorkDonePersonOption[] = (tutorsData || []).map((t) => ({
    id: t.id,
    name: t.full_name || t.email,
    email: t.email,
  }))

  return (
    <Suspense fallback={<div className="py-12 text-center text-sm text-muted-foreground">Loading schedule…</div>}>
      <WorkDoneWorkspace
        role="admin"
        currentUserId={user.id}
        batches={batches}
        students={students}
        tutors={tutors}
      />
    </Suspense>
  )
}
