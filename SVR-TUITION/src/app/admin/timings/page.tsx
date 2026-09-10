import { getCurrentUser } from '@/app/auth/actions'
import { createClient } from '@/lib/supabase/server'
import { redirect } from 'next/navigation'
import { DailyTimingsWorkspace } from '@/components/timings/DailyTimingsWorkspace'
import { BatchOption } from '@/types/timings'

export const metadata = {
  title: 'Tuition Timings Management | SVR Tuition Admin',
  description: 'Manage daily morning and evening tuition session timings for any day of the month.',
}

export default async function AdminTuitionTimingsPage() {
  const user = await getCurrentUser()
  const supabase = await createClient()

  if (!supabase || !user || user.role !== 'admin') {
    redirect('/login')
  }

  // Fetch active batches with student count for batch selector
  const { data: batchesData } = await supabase
    .from('batches')
    .select('id, name, subject, capacity, is_active')
    .eq('is_active', true)
    .order('name', { ascending: true })

  const batches: BatchOption[] = (batchesData || []).map((b) => ({
    id: b.id,
    name: b.name,
    subject: b.subject,
  }))

  return (
    <div className="space-y-6 pb-12">
      <DailyTimingsWorkspace role="admin" batches={batches} />
    </div>
  )
}
