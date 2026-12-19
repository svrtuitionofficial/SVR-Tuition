/**
 * Push Notifications System for SVR Tuition
 * Uses Web Push API (free) with service worker
 */

import { toast } from 'sonner'
import { isStaging, isStagingPushBlocked } from '@/lib/staging-guard'

// VAPID keys would be generated once and stored in env
// Generate with: npx web-push generate-vapid-keys
const VAPID_PUBLIC_KEY = process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY || ''

const SW_UPDATE_KEY = 'svr-sw-update-prompted'
let swReloadListenerRegistered = false

function promptForServiceWorkerUpdate(registration: ServiceWorkerRegistration) {
  if (typeof window === 'undefined') return
  
  // Check if we've already prompted for this specific update cycle
  if (localStorage.getItem(SW_UPDATE_KEY) === 'true') return

  const activateUpdate = () => {
    if (!('serviceWorker' in navigator)) return

    if (!swReloadListenerRegistered) {
      swReloadListenerRegistered = true
      navigator.serviceWorker.addEventListener('controllerchange', () => {
        // Clear the flag after successful update/reload
        localStorage.removeItem(SW_UPDATE_KEY)
        window.location.reload()
      })
    }

    if (registration.waiting) {
      registration.waiting.postMessage({ type: 'SKIP_WAITING' })
    }
  }

  // Set the flag before showing the toast to prevent double-prompts
  localStorage.setItem(SW_UPDATE_KEY, 'true')

  toast('Update available', {
    description: 'A newer version is ready. Refresh to apply the update.',
    action: {
      label: 'Refresh',
      onClick: activateUpdate,
    },
    duration: 10000,
  })
}

export function isLikelyValidVapidPublicKey(value: string): boolean {
  return value.length >= 80 && /^[A-Za-z0-9_-]+$/.test(value)
}

export interface PushNotification {
  title: string
  body: string
  icon?: string
  badge?: string
  tag?: string
  data?: {
    url?: string
    type?: 'attendance' | 'payment' | 'homework' | 'message' | 'announcement' | 'grade'
    [key: string]: unknown
  }
  actions?: Array<{
    action: string
    title: string
    icon?: string
  }>
  requireInteraction?: boolean
  silent?: boolean
  vibrate?: number[]
}

export interface SerializedPushSubscription {
  endpoint: string
  keys: {
    p256dh: string
    auth: string
  }
  expirationTime: number | null
}

/**
 * Check if push notifications are supported
 */
export function isPushSupported(): boolean {
  if (typeof window === 'undefined') return false
  return 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window
}

/**
 * Get current notification permission status
 */
export function getPermissionStatus(): NotificationPermission | 'unsupported' {
  if (!isPushSupported()) return 'unsupported'
  return Notification.permission
}

/**
 * Request notification permission from user
 */
export async function requestPermission(): Promise<NotificationPermission> {
  if (!isPushSupported()) {
    throw new Error('Push notifications not supported')
  }

  const permission = await Notification.requestPermission()
  return permission
}

/**
 * Register service worker if not already registered
 */
export async function registerServiceWorker(): Promise<ServiceWorkerRegistration | null> {
  if (typeof window === 'undefined' || !('serviceWorker' in navigator)) {
    return null
  }

  try {
    const swUrl = isStaging() ? '/sw.js?env=staging' : '/sw.js'
    const registration = await navigator.serviceWorker.register(swUrl, {
      scope: '/',
    })

    const maybePromptForUpdate = () => {
      if (!navigator.serviceWorker.controller) return
      if (registration.waiting) {
        promptForServiceWorkerUpdate(registration)
      }
    }

    maybePromptForUpdate()

    registration.addEventListener('updatefound', () => {
      // New version discovered, clear the prompt flag to allow notifying again
      if (typeof window !== 'undefined') {
        localStorage.removeItem(SW_UPDATE_KEY)
      }
      const installing = registration.installing
      if (!installing) return

      installing.addEventListener('statechange', () => {
        if (installing.state === 'installed') {
          maybePromptForUpdate()
        }
      })
    })
    
    console.log('Service Worker registered:', registration.scope)
    return registration
  } catch (error) {
    console.error('Service Worker registration failed:', error)
    return null
  }
}

/**
 * Subscribe to push notifications.
 * Throws descriptive errors so the caller can display them to the user.
 */
export async function subscribeToPush(): Promise<PushSubscription | null> {
  if (isStagingPushBlocked()) {
    console.info('[STAGING SANDBOX] Blocked browser Web Push subscription')
    return null
  }
  if (!isPushSupported()) {
    throw new Error('Push notifications are not supported in this browser.')
  }

  // Validate VAPID key before doing anything else
  if (!isLikelyValidVapidPublicKey(VAPID_PUBLIC_KEY)) {
    throw new Error('Push configuration error (VAPID key missing). Contact admin.')
  }

  // Ensure the service worker registration exists before waiting for readiness.
  // Permission must be requested in the tap handler before any awaited work (iOS).
  const permission = await requestPermission()
  if (permission !== 'granted') {
    console.log('Permission result:', permission)
    return null // caller checks permission status separately
  }

  await registerServiceWorker()

  // Wait for service worker to be fully ready (important on mobile!)
  let registration: ServiceWorkerRegistration
  try {
    registration = await navigator.serviceWorker.ready
  } catch (err) {
    throw new Error('Service worker not ready. Please reload the page and try again.')
  }

  try {
    // Check for existing subscription
    let subscription = await registration.pushManager.getSubscription()

    if (!subscription) {
      // Create new subscription
      const applicationServerKey = urlBase64ToUint8Array(VAPID_PUBLIC_KEY)
      subscription = await registration.pushManager.subscribe({
        userVisibleOnly: true,
        applicationServerKey,
      })
    }

    return subscription
  } catch (error) {
    const msg = error instanceof Error ? error.message : String(error)
    console.error('Push subscription failed:', msg)
    throw new Error(`Browser push subscription failed: ${msg}`)
  }
}

/**
 * Unsubscribe from push notifications
 */
export async function unsubscribeFromPush(): Promise<boolean> {
  if (!isPushSupported()) return false

  try {
    const registration = await navigator.serviceWorker.ready
    const subscription = await registration.pushManager.getSubscription()
    
    if (subscription) {
      await subscription.unsubscribe()
      return true
    }
    
    return false
  } catch (error) {
    console.error('Unsubscribe failed:', error)
    return false
  }
}

/**
 * Get current push subscription
 */
export async function getCurrentSubscription(): Promise<PushSubscription | null> {
  if (!isPushSupported()) return null

  try {
    const registration = await navigator.serviceWorker.ready
    return await registration.pushManager.getSubscription()
  } catch (error) {
    console.error('Error getting subscription:', error)
    return null
  }
}

function registerEndpoint(subscription: PushSubscription) {
  return fetch('/api/push/subscribe', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ subscription: serializePushSubscription(subscription), enabled: true }),
  })
}

// Multiple mounted controls may sync the same browser concurrently.
const renewals = new Map<string, Promise<boolean>>()

async function renewEndpoint(subscription: PushSubscription): Promise<boolean> {
  const { pushManager } = await navigator.serviceWorker.ready
  const current = await pushManager.getSubscription()
  if (!current) return false
  if (current.endpoint !== subscription.endpoint) return (await registerEndpoint(current)).ok
  const options = current.options
  if (!options.applicationServerKey || !await current.unsubscribe()) return false
  const replacement = await pushManager.subscribe({
    userVisibleOnly: true,
    applicationServerKey: options.applicationServerKey,
  })
  return (await registerEndpoint(replacement)).ok
}

export async function saveSubscriptionToServer(subscription: PushSubscription): Promise<boolean> {
  try {
    const response = await registerEndpoint(subscription)
    if (response.status !== 409) return response.ok
    if ((await response.json()).code !== 'renew_subscription') return false
    let renewal = renewals.get(subscription.endpoint)
    if (!renewal) {
      renewal = renewEndpoint(subscription).finally(() => renewals.delete(subscription.endpoint))
      renewals.set(subscription.endpoint, renewal)
    }
    return await renewal
  } catch {
    return false
  }
}

/**
 * Remove push subscription from server for the current user.
 */
export async function disablePushOnServer(endpoint?: string): Promise<boolean> {
  try {
    const response = await fetch('/api/push/subscribe', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ enabled: false, subscription: endpoint ? { endpoint } : undefined }),
    })

    return response.ok
  } catch (error) {
    console.error('Error disabling server subscription:', error)
    return false
  }
}

/**
 * Check whether the server currently has an active subscription for this user.
 */
export async function getServerPushStatus(): Promise<boolean | null> {
  try {
    const response = await fetch('/api/push/subscribe', {
      method: 'GET',
      headers: {
        'Cache-Control': 'no-store',
      },
    })

    if (!response.ok) {
      return null
    }

    const data = await response.json() as { enabled?: boolean }
    return Boolean(data.enabled)
  } catch (error) {
    console.error('Error checking server subscription:', error)
    return null
  }
}

/**
 * Show a local notification (doesn't require server)
 */
export async function showLocalNotification(notification: PushNotification): Promise<boolean> {
  if (!isPushSupported()) return false
  
  if (Notification.permission !== 'granted') {
    const permission = await requestPermission()
    if (permission !== 'granted') return false
  }

  try {
    const registration = await navigator.serviceWorker.ready
    const options: NotificationOptions = {
      body: notification.body,
      icon: notification.icon || '/icon-192.png',
      badge: notification.badge || '/badge-72.png',
      tag: notification.tag,
      data: notification.data,
      requireInteraction: notification.requireInteraction || false,
      silent: notification.silent || false,
    }

    if (notification.actions && notification.actions.length > 0) {
      ;(options as any).actions = notification.actions
    }

    if (notification.vibrate && notification.vibrate.length > 0) {
      ;(options as NotificationOptions & { vibrate: number[] }).vibrate = notification.vibrate
    }

    await registration.showNotification(notification.title, options)

    return true
  } catch (error) {
    console.error('Show notification failed:', error)
    return false
  }
}

/**
 * Serialize push subscription for storage
 */
export function serializePushSubscription(subscription: PushSubscription): SerializedPushSubscription {
  return {
    endpoint: subscription.endpoint,
    keys: {
      p256dh: btoa(String.fromCharCode.apply(null, Array.from(new Uint8Array(subscription.getKey('p256dh')!)))),
      auth: btoa(String.fromCharCode.apply(null, Array.from(new Uint8Array(subscription.getKey('auth')!))))
    },
    expirationTime: subscription.expirationTime
  }
}

/**
 * Convert base64 string to Uint8Array
 */
function urlBase64ToUint8Array(base64String: string): Uint8Array<ArrayBuffer> {
  const padding = '='.repeat((4 - base64String.length % 4) % 4)
  const base64 = (base64String + padding)
    .replace(/-/g, '+')
    .replace(/_/g, '/')

  const rawData = window.atob(base64)
  const outputArray = new Uint8Array(new ArrayBuffer(rawData.length))

  for (let i = 0; i < rawData.length; ++i) {
    outputArray[i] = rawData.charCodeAt(i)
  }

  return outputArray
}
