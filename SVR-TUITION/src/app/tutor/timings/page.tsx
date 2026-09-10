import { getCurrentUser } from '@/app/auth/actions'
import { createClient } from '@/lib/supabase/server'
import { redirect } from 'next/navigation'
import { DailyTimingsWorkspace } from '@/components/timings/DailyTimingsWorkspace'
import { BatchOption } from '@/types/timings'

export const metadata = {
  title: 'Daily Tuition Timings | SVR Tuition Tutor',
  description: 'Enter and manage daily morning and evening tuition session timings for any day of the month.',
}

export default async function TutorTuitionTimingsPage() {
  const user = await getCurrentUser()
  const supabase = await createClient()

  if (!supabase || !user || !['admin', 'tutor'].includes(user.role)) {
    redirect('/login')
  }

  // Fetch tutor's assigned batches
  const { data: batchTutors } = await supabase
    .from('batch_tutors')
    .select('batch_id, batches:batch_id(id, name, subject, is_active)')
    .eq('tutor_id', user.id)

  const batches: BatchOption[] = (batchTutors || [])
    .map((bt: any) => {
      const b = Array.isArray(bt.batches) ? bt.batches[0] : bt.batches
      if (!b || !b.is_active) return null
      return {
        id: b.id,
        name: b.name,
        subject: b.subject,
      }
    })
    .filter((b): b is BatchOption => Boolean(b))

  return (
    <div className="space-y-6 pb-12">
      <DailyTimingsWorkspace role="tutor" batches={batches} />
    </div>
  )
}
