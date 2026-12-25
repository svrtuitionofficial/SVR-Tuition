import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/server'
import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { Users, Calendar, ClipboardCheck, CalendarCheck2 } from 'lucide-react'
import { Batch } from '@/types/database'
import Link from 'next/link'
import { BatchMessageDialog } from './BatchMessageDialog'

interface BatchWithDetails extends Batch {
  student_count: number
}

export default async function TutorBatchesPage() {
  const user = await getCurrentUser()
  const supabase = await createClient()

  if (!supabase || !user) {
    redirect('/login')
  }

  // Fetch tutor's assigned batch IDs
  const { data: batchTutors } = await supabase
    .from('batch_tutors')
    .select('batch_id, is_primary')
    .eq('tutor_id', user.id)

  if (!batchTutors || batchTutors.length === 0) {
    return (
      <div className="space-y-6">
        <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-cyan-50 via-white to-sky-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
          <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-cyan-500/10 blur-3xl" />
          <div className="absolute -left-8 -bottom-8 h-32 w-32 rounded-full bg-blue-500/10 blur-3xl" />
          <div className="relative">
            <h1 className="text-3xl font-bold tracking-tight text-gray-900 dark:text-white">My Batches</h1>
            <p className="mt-1 text-gray-500 dark:text-gray-400">
              Batches assigned to you for teaching
            </p>
          </div>
        </section>
        <Card>
          <CardContent className="text-center py-12">
            <Calendar className="h-12 w-12 mx-auto mb-4 text-gray-400" />
            <p className="text-gray-500">No batches assigned yet</p>
            <p className="text-sm text-gray-400 mt-1">
              Contact admin to get assigned to batches
            </p>
          </CardContent>
        </Card>
      </div>
    )
  }

  // Fetch batch details
  const batchIds = batchTutors.map((bt: { batch_id: string; is_primary: boolean }) => bt.batch_id)
  const { data: batchesData } = await supabase
    .from('batches')
    .select('*')
    .in('id', batchIds)

  const batches: BatchWithDetails[] = await Promise.all(
    (batchesData || []).map(async (batch: Batch) => {
      const { count } = await supabase
        .from('enrollments')
        .select('id', { count: 'exact' })
        .eq('batch_id', batch.id)
        .eq('is_active', true)

      return {
        ...batch,
        student_count: count || 0,
      }
    })
  )

  return (
    <div className="space-y-6">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-cyan-50 via-white to-sky-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-cyan-500/10 blur-3xl" />
        <div className="absolute -left-8 -bottom-8 h-32 w-32 rounded-full bg-blue-500/10 blur-3xl" />
        <div className="relative">
          <h1 className="text-3xl font-bold tracking-tight text-gray-900 dark:text-white">My Batches</h1>
          <p className="mt-1 text-gray-500 dark:text-gray-400">
            Batches assigned to you for teaching
          </p>
        </div>
      </section>

      <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
        {batches.map((batch) => {
          const schedule = batch.schedule as { days?: string[]; time?: string } || {}
          return (
            <Card key={batch.id}>
              <CardHeader className="pb-2">
                <CardTitle className="text-lg">{batch.name}</CardTitle>
              </CardHeader>
              <CardContent className="space-y-3">
                <p className="text-sm font-medium text-indigo-600 dark:text-indigo-400">
                  {batch.subject}
                </p>
                {batch.description && (
                  <p className="text-sm text-gray-500 dark:text-gray-400 line-clamp-2">
                    {batch.description}
                  </p>
                )}
                <div className="flex items-center gap-4 text-sm text-gray-500">
                  <span className="flex items-center gap-1">
                    <Users className="h-4 w-4" />
                    {batch.student_count} students
                  </span>
                </div>
                {schedule.days && schedule.days.length > 0 && (
                  <p className="text-xs text-gray-500">
                    {schedule.days.map((d: string) => d.charAt(0).toUpperCase() + d.slice(1)).join(', ')} • {schedule.time || 'Time TBD'}
                  </p>
                )}
                <div className="flex flex-col gap-2 pt-2">
                  <Button asChild variant="outline" className="w-full justify-center">
                    <Link href={`/tutor/work-done?batchId=${batch.id}`}>
                      <CalendarCheck2 className="h-4 w-4 text-sky-600" />
                      Schedule &amp; Work Done
                    </Link>
                  </Button>
                  <Button asChild variant="outline" className="w-full justify-center">
                    <Link href={`/tutor/attendance?batch=${batch.id}`}>
                      <ClipboardCheck className="h-4 w-4" />
                      Mark Attendance
                    </Link>
                  </Button>
                  <BatchMessageDialog batchId={batch.id} batchName={batch.name} />
                  <p className="text-[10px] text-center text-muted-foreground opacity-50 italic">Batch ID: {batch.id.slice(0, 8)}</p>
                </div>
              </CardContent>
            </Card>
          )
        })}
      </div>
    </div>
  )
}
