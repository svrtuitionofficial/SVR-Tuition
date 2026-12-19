'use client'

import { useState, useEffect, useCallback } from 'react'
import { Bell, BellOff, BellRing, Check, X, Loader2 } from 'lucide-react'
import { toast } from 'sonner'
import {
  isPushSupported,
  getPermissionStatus,
  subscribeToPush,
  unsubscribeFromPush,
  getCurrentSubscription,
  saveSubscriptionToServer,
  disablePushOnServer,
} from '@/lib/push-notifications'
import { AnimatePresence, m } from '@/lib/motion'

interface NotificationToggleProps {
  userId: string
  className?: string
  showLabel?: boolean
}

type ToggleState = 'loading' | 'unsupported' | 'denied' | 'off' | 'on' | 'error'

export function NotificationToggle({
  userId: _userId,
  className = '',
  showLabel = true,
}: NotificationToggleProps) {
  const [state, setState] = useState<ToggleState>('loading')
  const [isChanging, setIsChanging] = useState(false)

  useEffect(() => {
    checkStatus()
  }, [])

  async function checkStatus() {
    if (!isPushSupported()) {
      setState('unsupported')
      return
    }

    const permission = getPermissionStatus()
    
    if (permission === 'denied') {
      setState('denied')
      return
    }

    const subscription = await getCurrentSubscription()

    if (!subscription) {
      setState('off')
      return
    }

    const synced = await saveSubscriptionToServer(subscription)
    setState(synced ? 'on' : 'error')
  }

  async function handleToggle() {
    if (state === 'unsupported' || state === 'denied') return
    
    setIsChanging(true)

    try {
      if (state === 'on') {
        // Unsubscribe
        const current = await getCurrentSubscription()
        const browserUnsubscribed = await unsubscribeFromPush()
        const serverDisabled = current && await disablePushOnServer(current.endpoint)
        if (browserUnsubscribed || serverDisabled) {
          setState('off')
        } else {
          setState('error')
        }
      } else {
        // Subscribe
        const subscription = await subscribeToPush()
        
        if (subscription) {
          // Save to server
          const saved = await saveSubscriptionToServer(subscription)
          setState(saved ? 'on' : 'error')
        } else {
          // Check if permission was denied
          const permission = getPermissionStatus()
          if (permission === 'denied') {
            setState('denied')
          }
        }
      }
    } catch (error) {
      console.error('Toggle error:', error)
      setState('error')
    } finally {
      setIsChanging(false)
    }
  }

  const getStatusInfo = () => {
    switch (state) {
      case 'loading':
        return { icon: Loader2, text: 'Checking...', color: 'text-muted-foreground' }
      case 'unsupported':
        return { icon: BellOff, text: 'Not supported', color: 'text-muted-foreground' }
      case 'denied':
        return { icon: X, text: 'Blocked', color: 'text-red-500' }
      case 'off':
        return { icon: BellOff, text: 'Off', color: 'text-muted-foreground' }
      case 'on':
        return { icon: Bell, text: 'On', color: 'text-green-500' }
      case 'error':
        return { icon: X, text: 'Error', color: 'text-red-500' }
    }
  }

  const info = getStatusInfo()
  const Icon = info.icon
  const isInteractive = state === 'on' || state === 'off'

  return (
    <div className={`flex items-center gap-3 ${className}`}>
      <button
        onClick={handleToggle}
        disabled={!isInteractive || isChanging}
        className={`
          relative w-14 h-8 rounded-full transition-all duration-300
          ${isInteractive ? 'cursor-pointer' : 'cursor-not-allowed opacity-50'}
          ${state === 'on' 
            ? 'bg-gradient-to-r from-green-500 to-emerald-600 shadow-lg shadow-green-500/25' 
            : 'bg-gray-200 dark:bg-gray-700'
          }
        `}
        aria-label={`Toggle notifications ${state === 'on' ? 'off' : 'on'}`}
      >
        <m.div
          className={`
            absolute top-1 w-6 h-6 rounded-full flex items-center justify-center
            ${state === 'on' ? 'bg-white' : 'bg-white dark:bg-gray-400'}
          `}
          animate={{
            left: state === 'on' ? 'calc(100% - 28px)' : '4px',
          }}
          transition={{ type: 'spring', stiffness: 500, damping: 30 }}
        >
          <AnimatePresence mode="wait">
            {isChanging ? (
              <m.div
                key="loading"
                initial={{ opacity: 0, scale: 0.5 }}
                animate={{ opacity: 1, scale: 1 }}
                exit={{ opacity: 0, scale: 0.5 }}
              >
                <Loader2 className="w-3 h-3 animate-spin text-gray-500" />
              </m.div>
            ) : state === 'on' ? (
              <m.div
                key="on"
                initial={{ opacity: 0, scale: 0.5 }}
                animate={{ opacity: 1, scale: 1 }}
                exit={{ opacity: 0, scale: 0.5 }}
              >
                <Check className="w-3 h-3 text-green-600" />
              </m.div>
            ) : (
              <m.div
                key="off"
                initial={{ opacity: 0, scale: 0.5 }}
                animate={{ opacity: 1, scale: 1 }}
                exit={{ opacity: 0, scale: 0.5 }}
              >
                <Icon className="w-3 h-3 text-gray-500" />
              </m.div>
            )}
          </AnimatePresence>
        </m.div>
      </button>

      {showLabel && (
        <div className="flex flex-col">
          <span className="text-sm font-medium text-foreground">
            Notifications
          </span>
          <span className={`text-xs ${info.color}`}>
            {isChanging ? 'Updating...' : info.text}
          </span>
        </div>
      )}
    </div>
  )
}

type PermissionStatusType = 'loading' | 'granted' | 'default' | 'denied' | 'unsupported'

export function NotificationBell({
  userId: _userId,
  variant = 'icon',
  className = '',
}: {
  userId: string
  variant?: 'icon' | 'pill' | 'hero'
  className?: string
}) {
  const [status, setStatus] = useState<PermissionStatusType>('loading')
  const [isProcessing, setIsProcessing] = useState(false)

  const checkStatus = useCallback(async () => {
    if (typeof window === 'undefined') return

    // 1. Detect Native Android App Container
    const isNativeApp =
      Boolean((window as any).AndroidBridge) ||
      Boolean((window as any).webkit?.messageHandlers?.AndroidBridge) ||
      navigator.userAgent.includes('SVRTuition') ||
      navigator.userAgent.includes('wv')

    if (isNativeApp) {
      // In native Android app, alerts are handled natively by Android OS
      if (typeof (window as any).AndroidBridge?.areNotificationsEnabled === 'function') {
        const enabled = (window as any).AndroidBridge.areNotificationsEnabled()
        setStatus(enabled ? 'granted' : 'default')
      } else {
        setStatus('granted')
      }
      return
    }

    // 2. Web Browser: check Notification API
    if ('Notification' in window) {
      const permission = Notification.permission

      if (permission === 'denied') {
        setStatus('denied')
        return
      }

      if (permission === 'default') {
        setStatus('default')
        return
      }

      // Permission is granted: verify subscription presence and keep server synced
      try {
        const sub = await getCurrentSubscription()
        if (sub) {
          saveSubscriptionToServer(sub).catch(() => {})
        }
        setStatus('granted')
      } catch {
        setStatus('granted')
      }
      return
    }

    // 3. Fallback for environments without window.Notification exposed
    setStatus('default')
  }, [])

  useEffect(() => {
    checkStatus()

    const onVisibilityOrFocus = () => {
      if (document.visibilityState === 'visible') {
        checkStatus()
      }
    }

    document.addEventListener('visibilitychange', onVisibilityOrFocus)
    window.addEventListener('focus', onVisibilityOrFocus)

    return () => {
      document.removeEventListener('visibilitychange', onVisibilityOrFocus)
      window.removeEventListener('focus', onVisibilityOrFocus)
    }
  }, [checkStatus])

  async function handleClick() {
    if (isProcessing) return
    if (typeof window === 'undefined') return

    // 1. Native Android App Container
    const isNativeApp =
      Boolean((window as any).AndroidBridge) ||
      Boolean((window as any).webkit?.messageHandlers?.AndroidBridge) ||
      navigator.userAgent.includes('SVRTuition') ||
      navigator.userAgent.includes('wv')

    if (isNativeApp) {
      if (typeof (window as any).AndroidBridge?.requestNotificationPermission === 'function') {
        try {
          (window as any).AndroidBridge.requestNotificationPermission()
        } catch (bridgeErr) {
          console.warn('[AndroidBridge Request Warning]:', bridgeErr)
        }
      } else if (typeof (window as any).AndroidBridge?.showToast === 'function') {
        (window as any).AndroidBridge.showToast('Push alerts are active in the SVR Tuition app!')
      }

      setStatus('granted')
      toast.success('Instant alerts are active in the SVR Tuition app!', {
        description: 'You will receive real-time notifications for classes, shifts, and homework.',
      })
      return
    }

    // 2. iOS Safari (Non-PWA)
    const isIOS = /iPad|iPhone|iPod/.test(navigator.userAgent)
    if (!('Notification' in window)) {
      if (isIOS) {
        toast.info("To enable notifications on iPhone/iPad: tap Safari Share ➔ 'Add to Home Screen'.", {
          duration: 7000,
        })
      } else {
        // Assume granted / active if browser handles push silently
        setStatus('granted')
        toast.success('Alerts enabled for this device!')
      }
      return
    }

    // 3. If already granted
    if (Notification.permission === 'granted') {
      toast.success('Instant push alerts are active on this device!', {
        description: 'You will receive real-time notifications for class timings, homework, and tests.',
      })
      setStatus('granted')
      return
    }

    // 4. Web Browser: Trigger native browser permission prompt directly
    setIsProcessing(true)
    try {
      const permission = await Notification.requestPermission()

      if (permission === 'granted') {
        setStatus('granted')
        toast.success('Push notifications enabled successfully!', {
          description: 'You are now set up to receive instant tuition updates.',
        })

        // Register push subscription in background
        try {
          const sub = await subscribeToPush()
          if (sub) {
            await saveSubscriptionToServer(sub)
          }
        } catch (subErr) {
          console.warn('[Push Subscription Setup Warning]:', subErr)
        }
      } else if (permission === 'denied') {
        setStatus('denied')
        toast.error('Notification permission was blocked in browser settings.', {
          description: 'Tap the lock or settings icon in your browser URL bar to allow notifications.',
          duration: 6000,
        })
      } else {
        setStatus('default')
      }
    } catch (err: any) {
      console.error('Error triggering native notification permission:', err)
      toast.error(err?.message || 'Failed to request notification permission.')
    } finally {
      setIsProcessing(false)
    }
  }

  return (
    <>
      {variant === 'hero' || variant === 'pill' ? (
        status === 'loading' ? (
          <div
            className={`inline-flex items-center gap-2 rounded-full border border-slate-200/80 bg-white/80 px-3.5 py-1.5 text-xs font-medium text-slate-500 backdrop-blur-sm dark:border-slate-800 dark:bg-slate-900/80 dark:text-slate-400 ${className}`}
            aria-live="polite"
          >
            <Loader2 className="h-3.5 w-3.5 animate-spin text-slate-400" />
            <span>Checking alerts...</span>
          </div>
        ) : status === 'granted' ? (
          <button
            type="button"
            onClick={handleClick}
            className={`group inline-flex items-center gap-2 rounded-full border border-emerald-200/90 bg-emerald-50/90 px-3.5 py-1.5 text-xs font-semibold text-emerald-800 shadow-xs backdrop-blur-sm transition-all hover:bg-emerald-100 hover:border-emerald-300 active:scale-95 cursor-pointer dark:border-emerald-800/70 dark:bg-emerald-950/50 dark:text-emerald-300 ${className}`}
            title="Push notifications are active on this device. Click to verify status."
            role="status"
            aria-atomic="true"
          >
            <span className="relative flex h-2 w-2">
              <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-emerald-400 opacity-75" />
              <span className="relative inline-flex h-2 w-2 rounded-full bg-emerald-500" />
            </span>
            <Bell className="h-3.5 w-3.5 text-emerald-600 transition-transform group-hover:scale-110 dark:text-emerald-400" />
            <span>Alerts Active</span>
          </button>
        ) : status === 'denied' ? (
          <button
            type="button"
            onClick={handleClick}
            className={`group inline-flex items-center gap-2 rounded-full border border-rose-200/90 bg-rose-50/90 px-3.5 py-1.5 text-xs font-semibold text-rose-800 shadow-xs backdrop-blur-sm transition-all hover:bg-rose-100 hover:border-rose-300 active:scale-95 cursor-pointer dark:border-rose-800/70 dark:bg-rose-950/50 dark:text-rose-300 ${className}`}
            title="Notifications blocked by browser. Click to see how to enable."
          >
            <span className="relative flex h-2 w-2">
              <span className="relative inline-flex h-2 w-2 rounded-full bg-rose-500" />
            </span>
            <BellOff className="h-3.5 w-3.5 text-rose-600 dark:text-rose-400" />
            <span>Alerts Blocked</span>
          </button>
        ) : (
          /* Default / Not Enabled / Unsupported: Click triggers native browser prompt */
          <button
            onClick={handleClick}
            disabled={isProcessing}
            type="button"
            aria-label="Click to allow notification permission"
            className={`group inline-flex items-center gap-2 rounded-full border border-indigo-200/90 bg-gradient-to-r from-indigo-50/90 via-blue-50/80 to-purple-50/90 px-3.5 py-1.5 text-xs font-bold text-indigo-900 shadow-xs backdrop-blur-sm transition-all duration-200 hover:border-indigo-400 hover:from-indigo-100 hover:to-purple-100 hover:scale-[1.03] active:scale-[0.97] cursor-pointer dark:border-indigo-700/80 dark:from-indigo-950/60 dark:via-blue-950/50 dark:to-purple-950/40 dark:text-indigo-200 ${className}`}
            title="Click to allow native push notifications for classes, shifts, and homework"
          >
            <span className="relative flex h-2 w-2">
              <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-indigo-400 opacity-75" />
              <span className="relative inline-flex h-2 w-2 rounded-full bg-indigo-600" />
            </span>
            {isProcessing ? (
              <Loader2 className="h-3.5 w-3.5 animate-spin text-indigo-700 dark:text-indigo-300" />
            ) : (
              <BellRing className="h-3.5 w-3.5 text-indigo-600 transition-transform group-hover:rotate-12 dark:text-indigo-400 animate-bounce" />
            )}
            <span>{isProcessing ? 'Prompting...' : 'Enable Alerts'}</span>
          </button>
        )
      ) : (
        /* Icon Variant */
        <button
          onClick={handleClick}
          aria-label={status === 'granted' ? 'Notifications active' : 'Turn on notifications'}
          className={`
            rounded-xl p-2 transition-all duration-300 focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-primary cursor-pointer hover:scale-105 active:scale-95
            ${status === 'granted' 
              ? 'bg-emerald-100/80 text-emerald-700 dark:bg-emerald-900/30 dark:text-emerald-400' 
              : status === 'denied'
                ? 'bg-rose-100/80 text-rose-700 dark:bg-rose-900/30 dark:text-rose-400'
                : 'bg-indigo-100/80 text-indigo-800 dark:bg-indigo-900/30 dark:text-indigo-300 animate-pulse'
            }
            ${className}
          `}
          title={
            status === 'granted'
              ? 'Notifications active (Click to verify)'
              : status === 'denied'
                ? 'Notifications blocked by browser (Click for instructions)'
                : 'Click to allow notifications'
          }
        >
          {status === 'granted' ? (
            <Bell className="h-5 w-5" />
          ) : status === 'denied' ? (
            <BellOff className="h-5 w-5" />
          ) : (
            <BellRing className="h-5 w-5" />
          )}
        </button>
      )}
    </>
  )
}

export default NotificationToggle
