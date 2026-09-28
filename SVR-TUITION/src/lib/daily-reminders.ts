import { sendPushBatch, type PushPayload } from '@/lib/send-push'
import { getTodayIST, getTomorrowIST } from '@/lib/date-utils'
import { acquireCronLock, claimItems, deadlineFor, fetchAllByKey, logCronSummary } from '@/lib/cron'

type Db = any

/**
 * evening (7:00 PM IST): homework due tomorrow that the student has not submitted yet, plus tomorrow's tests.
 * morning (8:00 AM IST): homework due today that the student has not submitted yet.
 */
export type ReminderSlot = 'evening' | 'morning'

/** Deliveries per claim -> insert -> push round. */
const CHUNK = 200

type Item = { id: string; title: string; batch_id: string; student_id: string | null }
type Named = { subject: string; title: string }

export type StudentReminder = { title: string; body: string; url: string; type: 'homework' | 'test' }

/** The notification one student gets for one batch, or null when nothing is left for them. Pure, for tests. */
export function buildStudentReminder(slot: ReminderSlot, homework: Named[], tests: Named[]): StudentReminder | null {
  const hwList = homework.map((h) => `• ${h.subject}: ${h.title}`).join('\n')
  if (slot === 'morning') {
    if (!homework.length) return null
    return homework.length === 1
      ? { title: '⏰ Homework due today', body: `${homework[0].subject}: ${homework[0].title}. Submit it before the end of the day!`, url: '/student/homework', type: 'homework' }
      : { title: `⏰ ${homework.length} homework due today`, body: hwList, url: '/student/homework', type: 'homework' }
  }
  const testList = tests.map((t) => `• ${t.subject}: ${t.title}`).join('\n')
  if (homework.length && tests.length) {
    return { title: '📚 Tomorrow: Homework & Test Reminders', body: `Homework due:\n${hwList}\n\nTests:\n${testList}`, url: '/student/homework', type: 'test' }
  }
  if (homework.length) {
    return homework.length === 1
      ? { title: '📝 Homework Due Tomorrow', body: `${homework[0].subject}: ${homework[0].title}. Don't forget to submit!`, url: '/student/homework', type: 'homework' }
      : { title: `📝 ${homework.length} Homework Due Tomorrow`, body: hwList, url: '/student/homework', type: 'homework' }
  }
  if (tests.length) {
    return tests.length === 1
      ? { title: '📋 Test Tomorrow', body: `${tests[0].subject}: ${tests[0].title}. Good luck!`, url: '/student/test-papers', type: 'test' }
      : { title: `📋 ${tests.length} Tests Tomorrow`, body: testList, url: '/student/test-papers', type: 'test' }
  }
  return null
}

/** Items of a batch meant for [studentId] (batch-wide, or assigned to them) that they have not submitted. */
export function pendingFor<T extends Item>(items: T[], studentId: string, submitted: Set<string> = new Set()): T[] {
  return items.filter((i) => (!i.student_id || i.student_id === studentId) && !submitted.has(`${i.id}:${studentId}`))
}

export async function runDailyReminders(adminClient: Db, slot: ReminderSlot, maxDuration: number) {
  const started = Date.now()
  const deadlineAt = deadlineFor(started, maxDuration)
  const job = slot === 'morning' ? 'daily-reminders-morning' : 'daily-reminders'
  const day = slot === 'morning' ? getTodayIST() : getTomorrowIST()

  // Overlap guard: a slow run and a Vercel retry never both send (claims below make re-runs idempotent too).
  const lock = await acquireCronLock(adminClient, job, day, maxDuration + 10)
  if (!lock) return logCronSummary(job, started, { success: true, skipped: true, reason: 'Another run is in progress', day })

  try {
    // homework.due_date is stored as TIMESTAMPTZ like "2026-04-24T23:59:59.000Z"
    const { data: rawHomework, error: hwError } = await adminClient
      .from('homework')
      .select('id, title, batch_id, student_id')
      .gte('due_date', `${day}T00:00:00.000Z`)
      .lte('due_date', `${day}T23:59:59.999Z`)
    if (hwError) console.error('Error fetching homework:', hwError)
    const homework = (rawHomework || []) as Item[]

    // test_papers.test_date is a DATE; tests are announced the evening before only.
    let tests: Item[] = []
    if (slot === 'evening') {
      const { data: rawTests, error: testError } = await adminClient.from('test_papers').select('id, title, batch_id, student_id').eq('test_date', day)
      if (testError) console.error('Error fetching test papers:', testError)
      tests = (rawTests || []) as Item[]
    }

    const batchIds = [...new Set([...homework, ...tests].map((i) => i.batch_id).filter(Boolean))]
    if (!batchIds.length) {
      const summary = logCronSummary(job, started, { success: true, day, homeworkCount: 0, testCount: 0, notificationsSent: 0 })
      await lock.release({ ...summary })
      return summary
    }

    const batchMap = new Map<string, { id: string; name: string; subject: string }>()
    const { data: batches } = await adminClient.from('batches').select('id, name, subject').in('id', batchIds)
    for (const b of (batches || []) as Array<{ id: string; name: string; subject: string }>) batchMap.set(b.id, b)

    // Enrolled students of every relevant batch (keyset pages, 100 batch ids per query).
    const studentsByBatch = new Map<string, Set<string>>()
    for (let i = 0; i < batchIds.length; i += 100) {
      const ids = batchIds.slice(i, i + 100)
      try {
        const enrollments = await fetchAllByKey<{ id: string; batch_id: string; student_id: string }>((after, size) => {
          let q = adminClient.from('enrollments').select('id, batch_id, student_id').in('batch_id', ids).eq('is_active', true)
          if (after) q = q.gt('id', after)
          return q.order('id', { ascending: true }).limit(size)
        }, 'id')
        for (const e of enrollments) studentsByBatch.set(e.batch_id, (studentsByBatch.get(e.batch_id) || new Set<string>()).add(e.student_id))
      } catch (enrollError) {
        console.error('Error fetching enrollments:', enrollError)
      }
    }

    // Who already submitted: they are not reminded. A failed read reminds everyone (the old behaviour).
    const submitted = new Set<string>()
    const hwIds = homework.map((h) => h.id)
    for (let i = 0; i < hwIds.length; i += 100) {
      const ids = hwIds.slice(i, i + 100)
      try {
        const rows = await fetchAllByKey<{ id: string; homework_id: string; student_id: string }>((after, size) => {
          let q = adminClient.from('homework_submissions').select('id, homework_id, student_id').in('homework_id', ids)
          if (after) q = q.gt('id', after)
          return q.order('id', { ascending: true }).limit(size)
        }, 'id')
        for (const s of rows) submitted.add(`${s.homework_id}:${s.student_id}`)
      } catch (subError) {
        console.error('Error fetching submissions:', subError)
      }
    }

    type Delivery = { key: string; studentId: string; payload: PushPayload; type: string }
    const deliveries: Delivery[] = []
    let skippedSubmitted = 0
    for (const batchId of batchIds) {
      const batch = batchMap.get(batchId)
      const students = studentsByBatch.get(batchId)
      if (!batch || !students?.size) continue
      const batchHw = homework.filter((h) => h.batch_id === batchId)
      const batchTests = tests.filter((t) => t.batch_id === batchId)
      for (const studentId of students) {
        const hw = pendingFor(batchHw, studentId, submitted)
        skippedSubmitted += pendingFor(batchHw, studentId).length - hw.length
        const msg = buildStudentReminder(
          slot,
          hw.map((h) => ({ subject: batch.subject, title: h.title })),
          pendingFor(batchTests, studentId).map((t) => ({ subject: batch.subject, title: t.title }))
        )
        if (!msg) continue
        deliveries.push({
          key: `${batchId}:${studentId}`,
          studentId,
          type: msg.type,
          payload: {
            title: msg.title,
            body: msg.body,
            url: msg.url,
            tag: `${job}-${day}`,
            requireInteraction: true,
            renotify: false,
            actions: [
              { action: 'open', title: 'View Details' },
              { action: 'dismiss', title: 'Dismiss' },
            ],
          },
        })
      }
    }

    // Chunks: claim (idempotency marker) -> in-app rows -> push. Stops before maxDuration; a retry skips what was sent.
    let sent = 0
    let failed = 0
    let inAppCreated = 0
    let alreadySent = 0
    let processed = 0
    for (let i = 0; i < deliveries.length; i += CHUNK) {
      if (Date.now() >= deadlineAt) break
      const part = deliveries.slice(i, i + CHUNK)
      processed += part.length
      const claimed = await claimItems(adminClient, job, day, part.map((d) => d.key))
      const mine = part.filter((d) => claimed.has(d.key))
      alreadySent += part.length - mine.length
      if (!mine.length) continue

      const createdAt = new Date().toISOString()
      const { error: insertError } = await adminClient.from('notifications').insert(
        mine.map((d) => ({
          user_id: d.studentId,
          sender_id: null,
          sender_name: 'SVR Tuition',
          title: d.payload.title,
          message: d.payload.body,
          type: d.type,
          priority: 'high',
          link: d.payload.url,
          read: false,
          created_at: createdAt,
        }))
      )
      if (insertError) console.error('Error creating notification records:', insertError)
      else inAppCreated += mine.length

      const results = await sendPushBatch(mine.map((d) => ({ userId: d.studentId, payload: d.payload })))
      for (const r of results) {
        if (r.success) sent++
        else failed++
      }
    }

    const summary = logCronSummary(job, started, {
      success: true,
      slot,
      day,
      homeworkCount: homework.length,
      testCount: tests.length,
      skippedAlreadySubmitted: skippedSubmitted,
      notificationsSent: sent,
      notificationsFailed: failed,
      inAppNotificationsCreated: inAppCreated,
      alreadySent,
      remaining: deliveries.length - processed,
    })
    await lock.release({ ...summary })
    return summary
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Unexpected error'
    await lock.release({ success: false, error: message })
    throw error
  }
}
