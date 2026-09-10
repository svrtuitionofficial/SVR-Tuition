import { NextRequest, NextResponse } from 'next/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { sendPushToUser, type PushPayload } from '@/lib/send-push'
import { getTodayIST, getTomorrowIST } from '@/lib/date-utils'

export const dynamic = 'force-dynamic'
export const maxDuration = 30 // Allow up to 30 seconds for processing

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
      return NextResponse.json({
        success: true,
        message: 'No reminders to send for tomorrow',
        tomorrow,
        homeworkCount: 0,
        testCount: 0,
        notificationsSent: 0,
      })
    }

    // 3. For each batch, find enrolled students and send notifications
    let totalNotificationsSent = 0
    let totalNotificationsFailed = 0
    const notificationRecords: Array<{
      user_id: string
      sender_id: null
      sender_name: string
      title: string
      message: string
      type: string
      priority: string
      read: boolean
      created_at: string
    }> = []

    for (const [batchId, items] of remindersByBatch) {
      // Get enrolled students for this batch
      const { data: enrollments, error: enrollError } = await adminClient
        .from('enrollments')
        .select('student_id')
        .eq('batch_id', batchId)
        .eq('is_active', true)

      if (enrollError || !enrollments?.length) {
        continue
      }

      const studentIds = new Set(
        (enrollments as Array<{ student_id: string }>).map(e => e.student_id)
      )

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

      // Send push to each enrolled student
      for (const studentId of studentIds) {
        // Check if this student has a specific homework assignment
        // that's different from batch-level ones
        const result = await sendPushToUser(studentId, payload)
        if (result.success) {
          totalNotificationsSent++
        } else {
          totalNotificationsFailed++
        }

        // Create in-app notification record
        notificationRecords.push({
          user_id: studentId,
          sender_id: null,
          sender_name: 'SVR Tuition',
          title,
          message: body,
          type: testReminders.length > 0 ? 'test' : 'homework',
          priority: 'high',
          read: false,
          created_at: new Date().toISOString(),
        })
      }
    }

    // 4. Bulk insert in-app notifications
    if (notificationRecords.length > 0) {
      const { error: insertError } = await adminClient
        .from('notifications')
        .insert(notificationRecords as any)

      if (insertError) {
        console.error('Error creating notification records:', insertError)
      }
    }

    return NextResponse.json({
      success: true,
      tomorrow,
      homeworkCount: (homeworkItems || []).length,
      testCount: (testItems || []).length,
      batchesProcessed: remindersByBatch.size,
      notificationsSent: totalNotificationsSent,
      notificationsFailed: totalNotificationsFailed,
      inAppNotificationsCreated: notificationRecords.length,
    })
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error'
    console.error('Daily reminders cron error:', message)
    return NextResponse.json(
      { success: false, error: message },
      { status: 500 }
    )
  }
}
