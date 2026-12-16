'use client'

import { useEffect, useState, useCallback } from 'react'
import { usePathname } from 'next/navigation'
import { toast } from 'sonner'
import { BellRing, Sparkles, X } from 'lucide-react'
import {
  isPushSupported,
  getPermissionStatus,
  subscribeToPush,
  registerServiceWorker,
  getCurrentSubscription,
  saveSubscriptionToServer,
} from '@/lib/push-notifications'

const PUSH_SUBSCRIBED_KEY = 'svr-push-subscribed'
const PUSH_SESSION_DISMISSED_KEY = 'svr-push-session-dismissed'
const PUSH_DISMISSED_AT_KEY = 'svr-push-dismissed-at'
const COOLDOWN_24H_MS = 24 * 60 * 60 * 1000

function isOffline() {
  return typeof navigator !== 'undefined' && !navigator.onLine
}

/**
 * PushNotificationProvider
 *
 * Clean and simple:
 * - When signed in, if notifications are not yet allowed, asks: [Allow] or [Don't Allow]
 * - If [Allow]: turns on notifications immediately and syncs with server.
 * - If [Don't Allow]: leaves the user alone and asks again on next login or after 24 hours.
 * - If already allowed: silently syncs in the background with zero popups.
 */
export function PushNotificationProvider({ userId: _userId }: { userId?: string }) {
  const [needsInstall, setNeedsInstall] = useState(false)
  const [showPrompt, setShowPrompt] = useState(false)
  const [isSubscribing, setIsSubscribing] = useState(false)
  const pathname = usePathname()

  const checkAndPrompt = useCallback(async () => {
    // Do not show on login/signup pages or when offline
    if (pathname === '/login' || pathname === '/signup') {
      setShowPrompt(false)
      return
    }

    if (isOffline()) {
      setShowPrompt(false)
      return
    }

    // Check session & 24h cooldown helper
    const isDismissed = () => {
      if (typeof window === 'undefined') return false
      if (sessionStorage.getItem(PUSH_SESSION_DISMISSED_KEY) === 'true') return true
      const dismissedAt = localStorage.getItem(PUSH_DISMISSED_AT_KEY)
      if (dismissedAt) {
        const elapsed = Date.now() - parseInt(dismissedAt, 10)
        if (elapsed < COOLDOWN_24H_MS) return true
      }
      return false
    }

    // iOS Safari requires Add to Home Screen (standalone) for Web Push (iOS 16.4+)
    const ios = /iPad|iPhone|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1)
    const standalone = window.matchMedia('(display-mode: standalone)').matches || (navigator as Navigator & { standalone?: boolean }).standalone
    if (ios && !standalone) {
      setNeedsInstall(true)
      setShowPrompt(!isDismissed())
      return
    }
    setNeedsInstall(false)
    if (!isPushSupported()) return

    const permission = getPermissionStatus()

    // 1. If already allowed -> silently sync in background, no UI
    if (permission === 'granted') {
      setShowPrompt(false)
      try {
        const existing = await getCurrentSubscription()
        if (existing) {
          await saveSubscriptionToServer(existing)
          localStorage.setItem(PUSH_SUBSCRIBED_KEY, 'true')
        } else {
          const sub = await subscribeToPush()
          if (sub) {
            await saveSubscriptionToServer(sub)
            localStorage.setItem(PUSH_SUBSCRIBED_KEY, 'true')
          }
        }
      } catch (err) {
        console.warn('Background push sync failed:', err)
      }
      return
    }

    // 2. Respect dismissal cooldown
    if (isDismissed()) {
      setShowPrompt(false)
      return
    }

    // 3. User hasn't allowed notifications yet -> show prompt
    setTimeout(() => {
      setShowPrompt(true)
    }, 1000)
  }, [pathname])

  useEffect(() => {
    void (async () => {
      await registerServiceWorker()
      await checkAndPrompt()
    })()

    const handleOnline = () => {
      void checkAndPrompt()
    }

    const handleOffline = () => {
      setShowPrompt(false)
      setIsSubscribing(false)
    }

    window.addEventListener('online', handleOnline)
    window.addEventListener('offline', handleOffline)

    return () => {
      window.removeEventListener('online', handleOnline)
      window.removeEventListener('offline', handleOffline)
    }
  }, [checkAndPrompt])

  const handleAllow = useCallback(async () => {
    if (isOffline()) {
      setShowPrompt(false)
      return
    }

    setIsSubscribing(true)
    try {
      // Trigger native/browser permission request
      const subscription = await subscribeToPush()

      if (subscription) {
        // Save to server
        await saveSubscriptionToServer(subscription)
        localStorage.setItem(PUSH_SUBSCRIBED_KEY, 'true')
        setShowPrompt(false)

        // Welcome notification
        if ('serviceWorker' in navigator) {
          const reg = await navigator.serviceWorker.ready
          reg.showNotification('SVR Tuition', {
            body: '🎉 Notifications enabled! You will receive updates for homework, exams, and attendance.',
            icon: '/icon-192.png',
            badge: '/badge-72.png',
            tag: 'subscription-success',
          })
        }
      } else {
        // Closed or not granted -> dismiss for now
        setShowPrompt(false)
        if (typeof window !== 'undefined') {
          sessionStorage.setItem(PUSH_SESSION_DISMISSED_KEY, 'true')
          localStorage.setItem(PUSH_DISMISSED_AT_KEY, Date.now().toString())
        }
      }
    } catch (err) {
      console.warn('Notification permission request error:', err)
      setShowPrompt(false)
    } finally {
      setIsSubscribing(false)
    }
  }, [])

  const handleNotAllow = useCallback(() => {
    setShowPrompt(false)
    if (typeof window !== 'undefined') {
      sessionStorage.setItem(PUSH_SESSION_DISMISSED_KEY, 'true')
      localStorage.setItem(PUSH_DISMISSED_AT_KEY, Date.now().toString())
    }
  }, [])

  if (!showPrompt) return null

  return (
    <div className="fixed inset-x-4 bottom-6 z-[70] mx-auto max-w-lg animate-in fade-in slide-in-from-bottom-6 duration-300 md:inset-x-auto md:bottom-8 md:right-8 md:max-w-md">
      <div className="relative overflow-hidden rounded-3xl border border-indigo-200/80 bg-white/95 p-5 shadow-2xl backdrop-blur-xl dark:border-indigo-800/60 dark:bg-slate-900/95">
        {/* Decorative background glow */}
        <div className="absolute -right-10 -top-10 h-32 w-32 rounded-full bg-indigo-500/10 blur-2xl" />

        <div className="relative flex items-start gap-4">
          <div className="flex h-12 w-12 shrink-0 items-center justify-center rounded-2xl bg-gradient-to-br from-indigo-500 to-purple-600 shadow-md shadow-indigo-500/25 text-white">
            <BellRing className="h-6 w-6 animate-pulse" />
          </div>

          <div className="flex-1 min-w-0 pr-6">
            <div className="flex items-center gap-1.5">
              <Sparkles className="h-4 w-4 text-indigo-600 dark:text-indigo-400" />
              <h3 className="text-sm font-bold text-slate-900 dark:text-white">
                {needsInstall ? 'Install for notifications' : 'Enable Notifications'}
              </h3>
            </div>

            <p className="mt-1.5 text-xs leading-relaxed text-slate-600 dark:text-slate-300">
              {needsInstall ? 'On iPhone or iPad (iOS 16.4+), use Share → Add to Home Screen. Open the installed app, then tap Allow to receive quiz and homework alerts.' : 'Get updates for quizzes, homework, attendance, and announcements, even when the app is closed.'}
            </p>

            <div className="mt-4 flex items-center gap-2.5">
              <button
                type="button"
                onClick={handleAllow}
                disabled={isSubscribing || needsInstall}
                className="flex-1 rounded-xl bg-gradient-to-r from-indigo-600 to-purple-600 px-4 py-2.5 text-xs font-bold text-white shadow-md shadow-indigo-500/20 transition-all hover:opacity-95 active:scale-95 disabled:opacity-50"
              >
                {needsInstall ? 'Install first' : isSubscribing ? 'Enabling...' : 'Allow'}
              </button>

              <button
                type="button"
                onClick={handleNotAllow}
                className="rounded-xl border border-slate-200 bg-slate-100 px-4 py-2.5 text-xs font-semibold text-slate-700 transition-all hover:bg-slate-200 active:scale-95 dark:border-slate-800 dark:bg-slate-800 dark:text-slate-300 dark:hover:bg-slate-700"
              >
                Don&apos;t Allow
              </button>
            </div>
          </div>

          <button
            type="button"
            onClick={handleNotAllow}
            aria-label="Close"
            className="absolute right-0 top-0 rounded-full p-1 text-slate-400 transition-colors hover:bg-slate-100 hover:text-slate-600 dark:hover:bg-slate-800 dark:hover:text-slate-200"
          >
            <X className="h-4 w-4" />
          </button>
        </div>
      </div>
    </div>
  )
}

export default PushNotificationProvider
