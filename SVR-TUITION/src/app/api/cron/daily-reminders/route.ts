import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sendPushBatch, type PushPayload } from '@/lib/send-push'
import { getTodayIST, getTomorrowIST } from '@/lib/date-utils'
import { acquireCronLock, claimItems, deadlineFor, fetchAllByKey, logCronSummary } from '@/lib/cron'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

const JOB = 'daily-reminders'
/** Deliveries per claim -> insert -> push round. */
const CHUNK = 200

/**
 * Daily Reminders Cron Job
 *
 * Runs daily at 7:00 PM IST (13:30 UTC) to notify students about:
 * 1. Homework due tomorrow
 * 2. Exams scheduled for tomorrow
 *
 * Vercel cron schedule: "30 13 * * *"
 */

function isAuthorizedCronRequest(request: NextRequest): boolean {
  const secret = process.env.CRON_SECRET

  if (!secret) {
    // Allow local manual testing when CRON_SECRET is not configured
    return process.env.NODE_ENV !== 'production'
  }

  const authorizationHeader = request.headers.get('authorization')
  const bearerToken = authorizationHeader?.startsWith('Bearer ')
    ? authorizationHeader.slice('Bearer '.length)
    : null

  const alternateSecret = request.headers.get('x-cron-secret')

  return bearerToken === secret || alternateSecret === secret
}

interface ReminderItem {
  type: 'homework' | 'test'
  title: string
  subject: string
  batchId: string
  batchName: string
}

export async function GET(request: NextRequest) {
  const started = Date.now()
  const deadlineAt = deadlineFor(started, maxDuration)
  let releaseLock: ((summary: Record<string, unknown>) => Promise<void>) | null = null
  try {
    if (!isAuthorizedCronRequest(request)) {
      return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
    }

    const adminClient = createAdminClient()
    if (!adminClient) {
      return NextResponse.json(
        { error: 'Admin client unavailable' },
        { status: 503 }
      )
    }

    const tomorrow = getTomorrowIST()
    // Overlap guard: a slow run and a Vercel retry never both send (claims below make re-runs idempotent too).
    const lock = await acquireCronLock(adminClient, JOB, tomorrow, maxDuration + 10)
    if (!lock) {
      return NextResponse.json(logCronSummary(JOB, started, { success: true, skipped: true, reason: 'Another run is in progress', tomorrow }))
    }
    releaseLock = lock.release

    const tomorrowStart = `${tomorrow}T00:00:00.000Z`
    const tomorrowEnd = `${tomorrow}T23:59:59.999Z`

    // 1. Find homework due tomorrow
    // homework.due_date is stored as TIMESTAMPTZ like "2026-04-24T23:59:59.000Z"
    const { data: rawHomework, error: hwError } = await adminClient
      .from('homework')
      .select('id, title, batch_id, student_id')
      .gte('due_date', tomorrowStart)
      .lte('due_date', tomorrowEnd)

    if (hwError) {
      console.error('Error fetching homework:', hwError)
    }

    const homeworkItems = (rawHomework || []) as Array<{
      id: string
      title: string
      batch_id: string
      student_id: string | null
    }>

    // 2. Find test papers scheduled for tomorrow
    // test_papers.test_date is stored as DATE (YYYY-MM-DD)
    const { data: rawTests, error: testError } = await adminClient
      .from('test_papers')
      .select('id, title, description, batch_id, student_id')
      .eq('test_date', tomorrow)

    if (testError) {
      console.error('Error fetching test papers:', testError)
    }

    const testItems = (rawTests || []) as Array<{
      id: string
      title: string
      description: string | null
      batch_id: string
      student_id: string | null
    }>

    // Collect unique batch IDs from both homework and tests
    const allBatchIds = [
      ...new Set([
        ...homeworkItems.map(h => h.batch_id),
        ...testItems.map(t => t.batch_id),
      ].filter(Boolean))
    ]

    // Fetch batch info for all relevant batches
    const batchMap = new Map<string, { id: string; name: string; subject: string }>()
    if (allBatchIds.length > 0) {
      const { data: batches } = await adminClient
        .from('batches')
        .select('id, name, subject')
        .in('id', allBatchIds)

      for (const b of (batches || []) as Array<{ id: string; name: string; subject: string }>) {
        batchMap.set(b.id, b)
      }
    }

    // Collect all reminder items grouped by batch
    const remindersByBatch = new Map<string, ReminderItem[]>()

    // Process homework
    for (const hw of homeworkItems) {
      const batch = batchMap.get(hw.batch_id)
      if (!batch) continue

      if (!remindersByBatch.has(batch.id)) {
        remindersByBatch.set(batch.id, [])
      }
      remindersByBatch.get(batch.id)!.push({
        type: 'homework',
        title: hw.title,
        subject: batch.subject,
        batchId: batch.id,
        batchName: batch.name,
      })
    }

    // Process test papers
    for (const test of testItems) {
      const batch = batchMap.get(test.batch_id)
      if (!batch) continue

      if (!remindersByBatch.has(batch.id)) {
        remindersByBatch.set(batch.id, [])
      }
      remindersByBatch.get(batch.id)!.push({
        type: 'test',
        title: test.title,
        subject: batch.subject,
        batchId: batch.id,
        batchName: batch.name,
      })
    }

    if (remindersByBatch.size === 0) {
      const summary = { success: true, message: 'No reminders to send for tomorrow', tomorrow, homeworkCount: 0, testCount: 0, notificationsSent: 0 }
      logCronSummary(JOB, started, summary)
      await releaseLock({ ...summary })
      return NextResponse.json(summary)
    }

    // 3. Enrolled students of every relevant batch in one pass (keyset pages, 100 batch ids per query), then one delivery per
    //    (batch, student): the same fan-out as before.
    const batchIdsWithReminders = [...remindersByBatch.keys()]
    const studentsByBatch = new Map<string, Set<string>>()
    for (let i = 0; i < batchIdsWithReminders.length; i += 100) {
      const ids = batchIdsWithReminders.slice(i, i + 100)
      try {
        const enrollments = await fetchAllByKey<{ id: string; batch_id: string; student_id: string }>((after, size) => {
          let q = adminClient.from('enrollments').select('id, batch_id, student_id').in('batch_id', ids).eq('is_active', true)
          if (after) q = q.gt('id', after)
          return q.order('id', { ascending: true }).limit(size)
        }, 'id')
        for (const e of enrollments) {
          studentsByBatch.set(e.batch_id, (studentsByBatch.get(e.batch_id) || new Set<string>()).add(e.student_id))
        }
      } catch (enrollError) {
        console.error('Error fetching enrollments:', enrollError)
      }
    }

    type Delivery = { key: string; studentId: string; payload: PushPayload; type: string }
    const deliveries: Delivery[] = []
    for (const [batchId, items] of remindersByBatch) {
      const studentIds = studentsByBatch.get(batchId)
      if (!studentIds?.size) continue

      // Build notification message for this batch
      const homeworkReminders = items.filter(i => i.type === 'homework')
      const testReminders = items.filter(i => i.type === 'test')

      let title = ''
      let body = ''

      if (homeworkReminders.length > 0 && testReminders.length > 0) {
        title = '📚 Tomorrow: Homework & Test Reminders'
        const hwList = homeworkReminders.map(h => `• ${h.subject}: ${h.title}`).join('\n')
        const testList = testReminders.map(t => `• ${t.subject}: ${t.title}`).join('\n')
        body = `Homework due:\n${hwList}\n\nTests:\n${testList}`
      } else if (homeworkReminders.length > 0) {
        if (homeworkReminders.length === 1) {
          const hw = homeworkReminders[0]
          title = `📝 Homework Due Tomorrow`
          body = `${hw.subject}: ${hw.title}. Don't forget to submit!`
        } else {
          title = `📝 ${homeworkReminders.length} Homework Due Tomorrow`
          body = homeworkReminders.map(h => `• ${h.subject}: ${h.title}`).join('\n')
        }
      } else if (testReminders.length > 0) {
        if (testReminders.length === 1) {
          const test = testReminders[0]
          title = `📋 Test Tomorrow`
          body = `${test.subject}: ${test.title}. Good luck!`
        } else {
          title = `📋 ${testReminders.length} Tests Tomorrow`
          body = testReminders.map(t => `• ${t.subject}: ${t.title}`).join('\n')
        }
      }

      if (!title || !body) continue

      const payload: PushPayload = {
        title,
        body,
        url: homeworkReminders.length > 0 ? '/student/homework' : '/student/test-papers',
        tag: `daily-reminder-${getTodayIST()}`,
        requireInteraction: true,
        renotify: false,
        actions: [
          { action: 'open', title: 'View Details' },
          { action: 'dismiss', title: 'Dismiss' },
        ],
      }
      const type = testReminders.length > 0 ? 'test' : 'homework'
      for (const studentId of studentIds) deliveries.push({ key: `${batchId}:${studentId}`, studentId, payload, type })
    }

    // 4. Chunks: claim (idempotency marker) -> in-app rows -> push. Stops ~10 s before maxDuration; the claims
    //    make a retry skip everything already delivered.
    let totalNotificationsSent = 0
    let totalNotificationsFailed = 0
    let inAppCreated = 0
    let alreadySent = 0
    let processed = 0
    for (let i = 0; i < deliveries.length; i += CHUNK) {
      if (Date.now() >= deadlineAt) break
      const part = deliveries.slice(i, i + CHUNK)
      processed += part.length
      const claimed = await claimItems(adminClient, JOB, tomorrow, part.map(d => d.key))
      const mine = part.filter(d => claimed.has(d.key))
      alreadySent += part.length - mine.length
      if (!mine.length) continue

      const createdAt = new Date().toISOString()
      const { error: insertError } = await adminClient.from('notifications').insert(
        mine.map(d => ({
          user_id: d.studentId,
          sender_id: null,
          sender_name: 'SVR Tuition',
          title: d.payload.title,
          message: d.payload.body,
          type: d.type,
          priority: 'high',
          read: false,
          created_at: createdAt,
        })) as any
      )
      if (insertError) console.error('Error creating notification records:', insertError)
      else inAppCreated += mine.length

      const results = await sendPushBatch(mine.map(d => ({ userId: d.studentId, payload: d.payload })))
      for (const r of results) {
        if (r.success) totalNotificationsSent++
        else totalNotificationsFailed++
      }
    }

    const summary = {
      success: true,
      tomorrow,
      homeworkCount: (homeworkItems || []).length,
      testCount: (testItems || []).length,
      batchesProcessed: remindersByBatch.size,
      notificationsSent: totalNotificationsSent,
      notificationsFailed: totalNotificationsFailed,
      inAppNotificationsCreated: inAppCreated,
      alreadySent,
      remaining: deliveries.length - processed,
    }
    logCronSummary(JOB, started, summary)
    await releaseLock({ ...summary })
    return NextResponse.json(summary)
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error'
    console.error('Daily reminders cron error:', message)
    logCronSummary(JOB, started, { success: false, error: message })
    await releaseLock?.({ success: false, error: message })
    return NextResponse.json(
      { success: false, error: message },
      { status: 500 }
    )
  }
}
