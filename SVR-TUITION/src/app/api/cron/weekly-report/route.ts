import { NextRequest, NextResponse } from 'next/server'
import { aiProviders } from '@/lib/ai-providers'
import { publicAppUrl } from '@/lib/app-url'
import { acquireCronLock, claimItems, deadlineFor, logCronSummary, releaseItems } from '@/lib/cron'
import { isAuthorizedCronRequest } from '@/lib/cron-auth'
import { getStartOfWeekIST, getTodayIST } from '@/lib/date-utils'
import { dedupeRecipients, isPaymentReminderMailerConfigured, sendNoticeEmail } from '@/lib/gmail-reminders'
import { runPool } from '@/lib/pool'
import { sendPushToUsers } from '@/lib/send-push'
import { createAdminClient } from '@/lib/supabase/admin'
import { askAiJson } from '@/lib/ai/json'
import { logUsage } from '@/lib/ai/kit'
import { checkWeekly, gatherWeek, reportText, WEEKLY_SYSTEM, weeklyTurns } from '@/lib/ai/weekly-report'
import type { Db } from '@/lib/ai/ask-data'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * Weekly AI business report to every active admin: in-app notification, push and email.
 * Vercel cron "0 4 * * 1" (Monday 09:30 IST). One delivery per admin per week (cron_sent_items claims), so a retry
 * or a manual run the same week does not resend. Works without an AI provider (numbers only).
 */
export async function GET(request: NextRequest) {
  const started = Date.now()
  if (!isAuthorizedCronRequest(request)) return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
  const admin = createAdminClient()
  if (!admin) return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  const db = admin as unknown as Db
  const today = getTodayIST()
  const week = getStartOfWeekIST()
  let claimedIds: string[] = []
  const lock = await acquireCronLock(db, 'weekly-report', today, maxDuration + 10)
  if (!lock) return NextResponse.json(logCronSummary('weekly-report', started, { skipped: true, reason: 'Another run is in progress' }))
  try {
    const { data: admins } = await db.from('profiles').select('id, email').eq('role', 'admin').eq('is_active', true).limit(50)
    const list = (admins ?? []) as Array<{ id: string; email: string | null }>
    const claimed = await claimItems(db, 'weekly-report', week, list.map((a) => a.id))
    const targets = list.filter((a) => claimed.has(a.id))
    claimedIds = targets.map((a) => a.id)
    if (!targets.length) {
      const summary = { skipped: true, reason: 'Already sent this week' }
      await lock.release(summary)
      return NextResponse.json(logCronSummary('weekly-report', started, summary))
    }

    const numbers = await gatherWeek(db, today)
    const providers = aiProviders(process.env)
    let ai: { summary: string; actions: string[] } | null = null
    if (providers.length) {
      const result = await askAiJson(providers, WEEKLY_SYSTEM, weeklyTurns(numbers), checkWeekly, { deadline: deadlineFor(started, maxDuration, 25_000), maxTokens: 1500 })
      await logUsage(db, { userId: targets[0].id, feature: 'weekly_report', result })
      if ('value' in result) ai = result.value
    }
    const title = `Weekly report: ${numbers.from} to ${numbers.to}`
    const message = reportText(numbers, ai)
    const now = new Date().toISOString()
    claimedIds = [] // from here on something is delivered: a failure must not resend
    const { error: insertError } = await db.from('notifications').insert(
      targets.map((a) => ({ user_id: a.id, sender_id: null, sender_name: 'SVR Tuition', title, message: message.slice(0, 2000), type: 'system', priority: 'normal', link: '/admin', read: false, created_at: now }))
    )
    if (insertError) console.error('[weekly-report] notification insert failed:', insertError.message)
    const push = await sendPushToUsers(
      targets.map((a) => a.id),
      { title, body: ai?.summary.slice(0, 180) ?? `${numbers.admissions} admissions, ${numbers.pendingApprovals} payments to approve`, url: '/admin', tag: `weekly-report-${today}` }
    ).catch(() => ({ sent: 0 }))
    let emailed = 0
    if (isPaymentReminderMailerConfigured()) {
      const appUrl = publicAppUrl()
      await runPool(dedupeRecipients(targets.map((a) => a.email)), 3, async (to) => {
        try {
          await sendNoticeEmail({ to, subject: title, text: message, appUrl: `${appUrl}/admin` })
          emailed++
        } catch (error) {
          console.warn('[weekly-report] email failed:', error instanceof Error ? error.message : error)
        }
      })
    }
    const summary = { admins: targets.length, ai: !!ai, notified: insertError ? 0 : targets.length, pushSent: push.sent, emailed }
    await lock.release(summary)
    return NextResponse.json(logCronSummary('weekly-report', started, summary))
  } catch (error) {
    await releaseItems(db, 'weekly-report', week, claimedIds)
    await lock.release({ success: false })
    const message = error instanceof Error ? error.message : 'Unexpected error'
    logCronSummary('weekly-report', started, { success: false, error: message })
    return NextResponse.json({ success: false, error: message }, { status: 500 })
  }
}
