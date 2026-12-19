/**
 * Server-side push notification delivery (Web Push with VAPID for browsers, Expo Push API for the native apps,
 * which relays to FCM / APNs).
 *
 * Built for bulk sends: subscriptions and notification prefs are loaded 200 users per query, Expo messages go out
 * 100 per request through a small pool, Web Push through a bounded pool, 429/5xx are retried with backoff and
 * device tokens reported as gone are pruned in bulk.
 */

import webpush from 'web-push'
import { createAdminClient } from '@/lib/supabase/admin'
import { categoryFor, shouldPush } from '@/lib/notification-prefs'
import { runPool, withBackoff } from '@/lib/cron'
import { isStagingPushBlocked } from '@/lib/staging-guard'

// Configure VAPID details
const VAPID_PUBLIC_KEY = process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY || ''
const LEGACY_VAPID_PRIVATE_KEY = process.env.NEXT_PRIVATE_VAPID_PUBLIC_KEY || ''
const VAPID_PRIVATE_KEY = process.env.VAPID_PRIVATE_KEY || LEGACY_VAPID_PRIVATE_KEY || ''
// A fixed mailbox: deriving it from NEXT_PUBLIC_APP_URL produced "admin@localhost" when that env was misconfigured.
const VAPID_SUBJECT = `mailto:${process.env.GMAIL_USER || 'svr.tuition.official@gmail.com'}`

let vapidConfigured = false
let warnedLegacyKeyName = false

function ensureVapidConfigured() {
  if (vapidConfigured) return true

  if (!VAPID_PUBLIC_KEY || !VAPID_PRIVATE_KEY) {
    console.error('VAPID keys not configured. Set NEXT_PUBLIC_VAPID_PUBLIC_KEY and VAPID_PRIVATE_KEY.')
    return false
  }

  if (!process.env.VAPID_PRIVATE_KEY && LEGACY_VAPID_PRIVATE_KEY && !warnedLegacyKeyName) {
    console.warn('Using NEXT_PRIVATE_VAPID_PUBLIC_KEY as fallback for VAPID_PRIVATE_KEY. Rename this env var to VAPID_PRIVATE_KEY to avoid confusion.')
    warnedLegacyKeyName = true
  }

  try {
    webpush.setVapidDetails(VAPID_SUBJECT, VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY)
    vapidConfigured = true
    return true
  } catch (error) {
    console.error('Failed to configure VAPID:', error)
    return false
  }
}

export interface PushPayload {
  title: string
  body: string
  url?: string
  data?: {
    url?: string
    [key: string]: unknown
  }
  tag?: string
  icon?: string
  badge?: string
  requireInteraction?: boolean
  renotify?: boolean
  actions?: Array<{ action: string; title: string }>
}

interface PushResult {
  userId: string
  success: boolean
  error?: string
  /** Skipped because of the recipient's notification settings (not a delivery failure). */
  suppressed?: boolean
}

function normalizePayload(payload: PushPayload): PushPayload {
  const fallbackUrl = payload.url || (typeof payload.data?.url === 'string' ? payload.data.url : undefined)
  return fallbackUrl ? { ...payload, url: fallbackUrl } : payload
}

/**
 * Native app devices register an Expo push token through /api/push/subscribe using
 * endpoint `https://exp.host/--/api/v2/push/send#<ExponentPushToken>` and
 * `p256dh = <ExponentPushToken>`. Those rows are delivered via the Expo Push API
 * instead of Web Push.
 */
export const EXPO_PUSH_ENDPOINT = 'https://exp.host/--/api/v2/push/send'

export function isExpoPushSubscription(endpoint: string): boolean {
  return endpoint.startsWith(EXPO_PUSH_ENDPOINT)
}

type Sub = { user_id: string; endpoint: string; p256dh: string; auth: string }
type Outcome = { success: boolean; error?: string; expired?: boolean }
type ExpoMessage = ReturnType<typeof expoMessage>
type Db = any

const EXPO_BATCH = 100 // Expo Push API maximum per request
const EXPO_CONCURRENCY = 4
const WEB_CONCURRENCY = 10

/**
 * Android channel the app created for this push (lib/lib/push.dart pushChannelFor mirrors it), so pushes shown
 * natively while the app is closed land in the right channel. Unknown kinds stay on 'default'.
 */
export function pushChannelId(payload: PushPayload): string {
  const kind = `${payload.data?.type ?? ''} ${payload.tag ?? ''}`.toLowerCase().replace(/_/g, '-')
  const url = String(payload.url ?? payload.data?.url ?? '').toLowerCase()
  if (/\b(attendance|late|absent)\b/.test(kind) || url.includes('/attendance')) return 'attendance'
  if (/\b(chat|message)\b/.test(kind) || url.includes('/chat')) return 'chat'
  if (/\b(fee|fees|payment|dunning)\b/.test(kind) || url.includes('/payments') || url.includes('/fees')) return 'fees'
  if (/\b(homework|test|quiz|marks|result|exam|doubt|report-card)\b/.test(kind) || /\/(homework|test-papers|quizzes|results|exams|doubts)/.test(url)) return 'academic'
  if (/\b(announcement|broadcast|notice)\b/.test(kind)) return 'announcements'
  return 'default'
}

function expoMessage(token: string, payload: PushPayload) {
  return {
    to: token,
    title: payload.title,
    body: payload.body,
    sound: 'default',
    priority: payload.requireInteraction ? 'high' : 'default',
    channelId: pushChannelId(payload),
    data: { ...(payload.data ?? {}), url: payload.url ?? payload.data?.url, tag: payload.tag },
  }
}

type ExpoTicket = { status?: string; message?: string; details?: { error?: string } }

/** One Expo request for up to 100 messages; tickets come back in request order. Retries 429/5xx. */
async function sendExpoBatch(messages: ExpoMessage[]): Promise<Outcome[]> {
  if (isStagingPushBlocked()) {
    return messages.map(() => ({ success: false, error: 'Suppressed in staging sandbox' }))
  }
  try {
    const tickets = await withBackoff(
      async () => {
        const response = await fetch(EXPO_PUSH_ENDPOINT, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
          body: JSON.stringify(messages),
        })
        if (response.status === 429 || response.status >= 500) {
          throw Object.assign(new Error(`Expo push failed (${response.status})`), { status: response.status })
        }
        const body = (await response.json().catch(() => null)) as { data?: ExpoTicket[] } | null
        if (!response.ok || !Array.isArray(body?.data)) throw new Error(`Expo push failed (${response.status})`)
        return body.data
      },
      { retries: 2 }
    )
    return messages.map((_, i) => {
      const ticket = tickets[i]
      if (ticket?.status === 'ok') return { success: true }
      return { success: false, error: ticket?.message || 'Expo push failed', expired: ticket?.details?.error === 'DeviceNotRegistered' }
    })
  } catch (error) {
    const message = error instanceof Error ? error.message : 'Expo push request failed'
    return messages.map(() => ({ success: false, error: message }))
  }
}

const webPushRetryable = (e: unknown) => {
  const code = (e as { statusCode?: number })?.statusCode
  return code === 429 || (typeof code === 'number' && code >= 500)
}

async function sendWebPush(sub: Sub, payload: PushPayload): Promise<Outcome> {
  if (isStagingPushBlocked()) return { success: false, error: 'Suppressed in staging sandbox' }
  if (!ensureVapidConfigured()) return { success: false, error: 'VAPID not configured' }
  try {
    await withBackoff(
      () =>
        webpush.sendNotification({ endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth } }, JSON.stringify(payload), {
          TTL: 60 * 60, // 1 hour time-to-live
          urgency: 'normal',
        }),
      { retries: 2, isRetryable: webPushRetryable }
    )
    return { success: true }
  } catch (error: unknown) {
    const statusCode = (error as { statusCode?: number })?.statusCode
    // 404 or 410: the subscription on this device is expired.
    if (statusCode === 404 || statusCode === 410) return { success: false, error: 'Subscription expired (cleaned up)', expired: true }
    const message = error instanceof Error ? error.message : 'Unknown push error'
    console.error(`Push failed for user ${sub.user_id} on device endpoint:`, message)
    return { success: false, error: message }
  }
}

/** Subscriptions of [userIds], 200 ids per query (one round trip per 200 users instead of one per user). */
async function loadSubscriptions(adminClient: Db, userIds: string[]): Promise<Map<string, Sub[]>> {
  const byUser = new Map<string, Sub[]>()
  for (let i = 0; i < userIds.length; i += 200) {
    const { data, error } = await adminClient
      .from('push_subscriptions')
      .select('user_id, endpoint, p256dh, auth')
      .in('user_id', userIds.slice(i, i + 200))
    if (error) {
      console.error('Push subscription lookup failed:', error.message)
      continue
    }
    for (const sub of (data || []) as Sub[]) {
      if (!sub.endpoint || !sub.p256dh || !sub.auth) continue
      byUser.set(sub.user_id, [...(byUser.get(sub.user_id) || []), sub])
    }
  }
  return byUser
}

async function deliverMany(messages: Array<{ userId: string; payload: PushPayload }>): Promise<PushResult[]> {
  if (messages.length === 0) return []
  if (isStagingPushBlocked()) {
    console.info(`[STAGING SANDBOX] Suppressed outbound push batch (${messages.length} recipient(s))`)
    return messages.map(({ userId }) => ({ userId, success: false, suppressed: true, error: 'Suppressed in staging sandbox' }))
  }
  const adminClient = createAdminClient() as Db
  if (!adminClient) return messages.map(({ userId }) => ({ userId, success: false, error: 'Admin client unavailable' }))

  const subs = await loadSubscriptions(adminClient, [...new Set(messages.map((m) => m.userId))])
  const outcomes: Outcome[][] = messages.map(() => [])
  const expo: Array<{ msg: number; endpoint: string; body: ExpoMessage }> = []
  const web: Array<{ msg: number; sub: Sub; payload: PushPayload }> = []
  messages.forEach(({ userId, payload }, msg) => {
    const normalized = normalizePayload(payload)
    for (const sub of subs.get(userId) || []) {
      if (isExpoPushSubscription(sub.endpoint)) expo.push({ msg, endpoint: sub.endpoint, body: expoMessage(sub.p256dh, normalized) })
      else web.push({ msg, sub, payload: normalized })
    }
  })

  const expired: string[] = []
  const expoChunks = Array.from({ length: Math.ceil(expo.length / EXPO_BATCH) }, (_, i) => expo.slice(i * EXPO_BATCH, (i + 1) * EXPO_BATCH))
  await Promise.all([
    runPool(expoChunks, EXPO_CONCURRENCY, async (chunk) => {
      const results = await sendExpoBatch(chunk.map((c) => c.body))
      chunk.forEach((c, i) => {
        outcomes[c.msg].push(results[i])
        if (results[i].expired) expired.push(c.endpoint)
      })
    }),
    runPool(web, WEB_CONCURRENCY, async (w) => {
      const result = await sendWebPush(w.sub, w.payload)
      outcomes[w.msg].push(result)
      if (result.expired) expired.push(w.sub.endpoint)
    }),
  ])

  // Prune device tokens the providers reported as gone (one statement per 200).
  const gone = [...new Set(expired)]
  for (let i = 0; i < gone.length; i += 200) {
    const { error } = await adminClient.from('push_subscriptions').delete().in('endpoint', gone.slice(i, i + 200))
    if (error) console.error('Pruning expired push subscriptions failed:', error.message)
  }

  return messages.map(({ userId }, msg) => {
    if (!(subs.get(userId) || []).length) return { userId, success: false, error: 'No push subscription found' }
    const results = outcomes[msg]
    const anySuccess = results.some((r) => r.success)
    return { userId, success: anySuccess, error: anySuccess ? undefined : results[0]?.error || 'Push delivery failed' }
  })
}

const SUPPRESSED = 'Suppressed by notification settings'
let warnedPrefsUnavailable = false

/**
 * notification_prefs of [userIds] (200 ids per query), or null when unavailable (e.g. the column is not migrated
 * yet): then nobody is muted, so sending behaves exactly as before.
 */
async function loadPrefs(userIds: string[]): Promise<Map<string, unknown> | null> {
  const adminClient = createAdminClient() as Db
  if (userIds.length === 0 || !adminClient) return null
  const prefs = new Map<string, unknown>()
  try {
    for (let i = 0; i < userIds.length; i += 200) {
      const { data: rows, error } = await adminClient.from('profiles').select('id, notification_prefs').in('id', userIds.slice(i, i + 200))
      if (error) throw new Error(error.message)
      for (const row of (rows || []) as Array<{ id: string; notification_prefs: unknown }>) prefs.set(row.id, row.notification_prefs)
    }
  } catch (error) {
    if (!warnedPrefsUnavailable) {
      console.warn('Notification prefs unavailable, sending without them:', error instanceof Error ? error.message : error)
      warnedPrefsUnavailable = true
    }
    return null
  }
  return prefs
}

function pushCategory(payload: PushPayload) {
  const data = payload.data ?? {}
  const type = typeof data.type === 'string' ? data.type : payload.tag
  const priority = typeof data.priority === 'string' ? data.priority : undefined
  return categoryFor(type, payload.url ?? data.url, priority)
}

/**
 * Sends a (possibly different) payload per recipient in one pass. Recipients who muted the category (or are in
 * quiet hours) are skipped and reported as `suppressed`, not failed.
 */
export async function sendPushBatch(messages: Array<{ userId: string; payload: PushPayload }>): Promise<PushResult[]> {
  if (messages.length === 0) return []
  if (isStagingPushBlocked()) {
    console.info(`[STAGING SANDBOX] Suppressed outbound push batch (${messages.length} recipient(s))`)
    return messages.map(({ userId }) => ({ userId, success: false, suppressed: true, error: 'Suppressed in staging sandbox' }))
  }
  const needPrefs = messages.some((m) => pushCategory(m.payload) !== 'critical')
  const prefs = needPrefs ? await loadPrefs([...new Set(messages.map((m) => m.userId))]) : null
  const now = new Date()
  const results: PushResult[] = new Array(messages.length)
  const toSend: number[] = []
  messages.forEach((m, i) => {
    const category = pushCategory(m.payload)
    if (prefs && category !== 'critical' && !shouldPush(prefs.get(m.userId), category, now)) {
      results[i] = { userId: m.userId, success: false, suppressed: true, error: SUPPRESSED }
    } else {
      toSend.push(i)
    }
  })
  const delivered = await deliverMany(toSend.map((i) => messages[i]))
  toSend.forEach((i, k) => {
    results[i] = delivered[k]
  })
  return results
}

/** Send to one user unless their notification settings mute it. */
export async function sendPushToUser(userId: string, payload: PushPayload): Promise<PushResult> {
  const [result] = await sendPushBatch([{ userId, payload }])
  return result
}

/**
 * Send the same notification to many users.
 * Users who muted the category (or are in quiet hours) are skipped and counted in `suppressed`, not `failed`.
 */
export async function sendPushToUsers(
  userIds: string[],
  payload: PushPayload
): Promise<{ sent: number; failed: number; suppressed: number; results: PushResult[] }> {
  const allResults = await sendPushBatch([...new Set(userIds)].map((userId) => ({ userId, payload })))
  const sent = allResults.filter((r) => r.success).length
  const suppressed = allResults.filter((r) => r.suppressed).length
  const failed = allResults.length - sent - suppressed
  return { sent, failed, suppressed, results: allResults }
}
