/**
 * Server-side push notification delivery using web-push
 * 
 * This module handles sending actual push notifications to users' browsers/devices
 * via the Web Push protocol. It reads push subscriptions from the database and
 * uses the web-push library with VAPID keys to deliver payloads.
 */

import webpush from 'web-push'
import { createAdminClient } from '@/lib/supabase/admin'

// Configure VAPID details
const VAPID_PUBLIC_KEY = process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY || ''
const LEGACY_VAPID_PRIVATE_KEY = process.env.NEXT_PRIVATE_VAPID_PUBLIC_KEY || ''
const VAPID_PRIVATE_KEY = process.env.VAPID_PRIVATE_KEY || LEGACY_VAPID_PRIVATE_KEY || ''
const VAPID_SUBJECT = process.env.NEXT_PUBLIC_APP_URL
  ? `mailto:admin@${new URL(process.env.NEXT_PUBLIC_APP_URL).hostname}`
  : 'mailto:svr.tuition.official@gmail.com'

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
}

function normalizePayload(payload: PushPayload): PushPayload {
  const fallbackUrl = payload.url || (typeof payload.data?.url === 'string' ? payload.data.url : undefined)

  if (!fallbackUrl) {
    return payload
  }

  return {
    ...payload,
    url: fallbackUrl,
  }
}

/**
 * Send a push notification to a single user by their user ID.
 * Returns whether the push was successfully delivered.
 */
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

async function sendExpoPush(
  token: string,
  payload: PushPayload
): Promise<{ success: boolean; error?: string; expired?: boolean }> {
  try {
    const response = await fetch(EXPO_PUSH_ENDPOINT, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
      body: JSON.stringify({
        to: token,
        title: payload.title,
        body: payload.body,
        sound: 'default',
        priority: payload.requireInteraction ? 'high' : 'default',
        channelId: 'default',
        data: { ...(payload.data ?? {}), url: payload.url ?? payload.data?.url, tag: payload.tag },
      }),
    })
    const json = (await response.json().catch(() => null)) as { data?: { status?: string; message?: string; details?: { error?: string } } } | null
    const ticket = json?.data
    if (!response.ok || !ticket || ticket.status !== 'ok') {
      const detail = ticket?.details?.error
      return { success: false, error: ticket?.message || `Expo push failed (${response.status})`, expired: detail === 'DeviceNotRegistered' }
    }
    return { success: true }
  } catch (error) {
    return { success: false, error: error instanceof Error ? error.message : 'Expo push request failed' }
  }
}

export async function sendPushToUser(
  userId: string,
  payload: PushPayload
): Promise<PushResult> {
  const adminClient = createAdminClient()
  if (!adminClient) {
    return { userId, success: false, error: 'Admin client unavailable' }
  }

  // Fetch all push subscriptions for this user across their devices
  const { data: subData, error: fetchError } = await (adminClient as any)
    .from('push_subscriptions')
    .select('id, endpoint, p256dh, auth')
    .eq('user_id', userId)

  const subs = (subData || []) as Array<{ id?: string; endpoint: string; p256dh: string; auth: string }>

  if (fetchError || subs.length === 0) {
    return { userId, success: false, error: 'No push subscription found' }
  }

  const validSubs = subs.filter((sub) => sub.endpoint && sub.p256dh && sub.auth)
  if (validSubs.length === 0) {
    return { userId, success: false, error: 'Incomplete subscription data' }
  }

  const normalizedPayload = normalizePayload(payload)

  const results = await Promise.all(
    validSubs.map(async (sub) => {
      if (isExpoPushSubscription(sub.endpoint)) {
        const result = await sendExpoPush(sub.p256dh, normalizedPayload)
        if (result.expired) {
          await (adminClient as any).from('push_subscriptions').delete().eq('endpoint', sub.endpoint)
          return { success: false, error: 'Subscription expired (cleaned up)' }
        }
        return result
      }

      if (!ensureVapidConfigured()) {
        return { success: false, error: 'VAPID not configured' }
      }

      const pushSubscription: webpush.PushSubscription = {
        endpoint: sub.endpoint,
        keys: {
          p256dh: sub.p256dh,
          auth: sub.auth,
        },
      }

      try {
        await webpush.sendNotification(
          pushSubscription,
          JSON.stringify(normalizedPayload),
          {
            TTL: 60 * 60, // 1 hour time-to-live
            urgency: 'normal',
          }
        )
        return { success: true }
      } catch (error: unknown) {
        const statusCode = (error as { statusCode?: number })?.statusCode

        // 404 or 410 means the subscription on this specific device is expired — clean it up
        if (statusCode === 404 || statusCode === 410) {
          await (adminClient as any)
            .from('push_subscriptions')
            .delete()
            .eq('endpoint', sub.endpoint)

          return { success: false, error: 'Subscription expired (cleaned up)' }
        }

        const message = error instanceof Error ? error.message : 'Unknown push error'
        console.error(`Push failed for user ${userId} on device endpoint:`, message)
        return { success: false, error: message }
      }
    })
  )

  const anySuccess = results.some((r) => r.success)
  return {
    userId,
    success: anySuccess,
    error: anySuccess ? undefined : results[0]?.error || 'Push delivery failed',
  }
}

/**
 * Send a push notification to multiple users.
 * Processes all users in parallel with a concurrency limit.
 */
export async function sendPushToUsers(
  userIds: string[],
  payload: PushPayload
): Promise<{ sent: number; failed: number; results: PushResult[] }> {
  // VAPID is validated per web subscription inside sendPushToUser so that
  // Expo (native app) subscriptions still deliver when VAPID is not configured.

  // Process in batches of 10 to avoid overwhelming the push service
  const BATCH_SIZE = 10
  const allResults: PushResult[] = []

  for (let i = 0; i < userIds.length; i += BATCH_SIZE) {
    const batch = userIds.slice(i, i + BATCH_SIZE)
    const batchResults = await Promise.all(
      batch.map(userId => sendPushToUser(userId, payload))
    )
    allResults.push(...batchResults)
  }

  const sent = allResults.filter(r => r.success).length
  const failed = allResults.filter(r => !r.success).length

  return { sent, failed, results: allResults }
}
