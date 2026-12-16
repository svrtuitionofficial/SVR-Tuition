import { createAdminClient } from '@/lib/supabase/admin'
import { sendPushBatch } from '@/lib/send-push'

export async function dispatchAssignmentPush() {
  const db: any = createAdminClient()
  if (!db) throw new Error('Service unavailable')
  const { data, error } = await db.rpc('claim_assignment_push')
  if (error) throw error
  const jobs = data as { id: string; user_id: string; title: string; message: string; link: string; kind: string; attempts: number }[] || []
  let delivered = 0
  const results = await sendPushBatch(jobs.map(job => ({ userId: job.user_id, payload: { title: job.title, body: job.message, url: job.link, tag: `assignment-${job.id}`, data: { type: job.kind } } })))
  await Promise.all(jobs.map(async (job, index) => {
    const result = results[index]
    const done = result?.success || result?.suppressed || /no.*subscription/i.test(result?.error || '')
    const { error: updateError } = await db.from('assignment_push_queue').update(done
      ? { delivered_at: new Date().toISOString(), last_error: null }
      : { available_at: new Date(Date.now() + Math.min(3600, 30 * 2 ** job.attempts) * 1000).toISOString(), last_error: result?.error || 'Push delivery failed' }
    ).eq('id', job.id)
    if (updateError) throw updateError
    if (done) delivered++
  }))
  return { claimed: jobs.length, delivered }
}
