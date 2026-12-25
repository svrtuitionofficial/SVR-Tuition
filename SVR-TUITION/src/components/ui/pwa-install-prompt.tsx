'use client'

import { useEffect, useMemo, useState } from 'react'
import { usePathname } from 'next/navigation'
import { Download, Smartphone, X } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { isStaging } from '@/lib/staging-guard'

interface BeforeInstallPromptEvent extends Event {
  prompt: () => Promise<void>
  userChoice: Promise<{ outcome: 'accepted' | 'dismissed'; platform: string }>
}

const DISMISS_STORAGE_KEY = 'svr_pwa_install_dismissed_until'
const INSTALLED_STORAGE_KEY = 'svr_pwa_is_installed'
const DISMISS_COOLDOWN_DAYS = 14

/**
 * Bulletproof check for:
 * 1. Native Android WebView (AndroidBridge, SVRTuition UA, wv token, Version/4.0)
 * 2. Standalone PWA display mode (window matchMedia standalone/fullscreen/minimal-ui)
 * 3. iOS standalone mode (navigator.standalone)
 * 4. TWA / Trusted Web Activity (android-app:// referrer)
 * 5. Explicitly recorded install state
 */
function isAppOrStandaloneMode(): boolean {
  if (typeof window === 'undefined') return true

  try {
    // 1. Check if user previously completed installation
    if (localStorage.getItem(INSTALLED_STORAGE_KEY) === 'true') {
      return true
    }

    const ua = (window.navigator.userAgent || '').toLowerCase()

    // 2. Native Android / iOS WebView checks
    const isNativeBridge = Boolean((window as any).AndroidBridge) ||
      Boolean((window as any).ReactNativeWebView) ||
      Boolean((window as any).webkit?.messageHandlers?.AndroidBridge)

    const isNativeUa =
      ua.includes('svrtuition') ||
      ua.includes('svrtuitionnative') ||
      ua.includes('; wv') ||
      ua.includes('version/4.0') ||
      (ua.includes('android') && ua.includes('version/') && !ua.includes('chrome/'))

    const isReferrerNative = document.referrer.startsWith('android-app://')

    if (isNativeBridge || isNativeUa || isReferrerNative) {
      return true
    }

    // 3. Standalone PWA Display Mode checks
    const isStandaloneDisplay =
      window.matchMedia('(display-mode: standalone)').matches ||
      window.matchMedia('(display-mode: fullscreen)').matches ||
      window.matchMedia('(display-mode: minimal-ui)').matches ||
      window.matchMedia('(display-mode: window-controls-overlay)').matches

    const iosNavigator = window.navigator as Navigator & { standalone?: boolean }
    const isIosStandalone = iosNavigator.standalone === true

    if (isStandaloneDisplay || isIosStandalone) {
      return true
    }
  } catch {
    // Fail safe to true to avoid annoying banner in unknown environments
    return true
  }

  return false
}

function isDismissedActive(): boolean {
  if (typeof window === 'undefined') return true
  try {
    const dismissedUntil = localStorage.getItem(DISMISS_STORAGE_KEY)
    if (!dismissedUntil) return false
    const expiry = Number(dismissedUntil)
    return Number.isFinite(expiry) && Date.now() < expiry
  } catch {
    return false
  }
}

function setDismissedInStorage() {
  if (typeof window === 'undefined') return
  try {
    const expiry = Date.now() + DISMISS_COOLDOWN_DAYS * 24 * 60 * 60 * 1000
    localStorage.setItem(DISMISS_STORAGE_KEY, expiry.toString())
  } catch {
    // Ignore storage restrictions
  }
}

function setInstalledInStorage() {
  if (typeof window === 'undefined') return
  try {
    localStorage.setItem(INSTALLED_STORAGE_KEY, 'true')
  } catch {
    // Ignore storage restrictions
  }
}

function isAppleMobileBrowser(): boolean {
  if (typeof window === 'undefined') return false
  const ua = window.navigator.userAgent.toLowerCase()
  const isApple = /iphone|ipad|ipod/i.test(ua)
    || (window.navigator.platform === 'MacIntel' && window.navigator.maxTouchPoints > 1)
  // Only target Mobile Safari (not Chrome on iOS or in-app browser like Instagram / WhatsApp)
  const isSafari = ua.includes('safari') && !ua.includes('crios') && !ua.includes('fxios') && !ua.includes('instagram') && !ua.includes('fbav')
  return isApple && isSafari
}

export function PwaInstallPrompt() {
  const pathname = usePathname()
  const [deferredPrompt, setDeferredPrompt] = useState<BeforeInstallPromptEvent | null>(null)
  const [isAppMode, setIsAppMode] = useState(true) // Default true to prevent any flash
  const [isDismissed, setIsDismissed] = useState(true)
  const [showHelp, setShowHelp] = useState(false)
  const [isEligibleIOS, setIsEligibleIOS] = useState(false)

  useEffect(() => {
    if (typeof window === 'undefined') return

    const inApp = isAppOrStandaloneMode()
    const dismissed = isDismissedActive()

    setIsAppMode(inApp)
    setIsDismissed(dismissed)
    setIsEligibleIOS(isAppleMobileBrowser())

    // Always register the service worker even when running standalone/TWA or after prompt dismissal.
    if ('serviceWorker' in navigator) {
      const swUrl = isStaging() ? '/sw.js?env=staging' : '/sw.js'
      navigator.serviceWorker.register(swUrl, { scope: '/' }).catch(() => {
        // SW registration handled gracefully
      })
    }

    // If already in app or dismissed, no need to listen for install prompt
    if (inApp || dismissed) {
      return
    }

    // Catch early captured prompt if available
    if ((window as any).deferredPWAInstallPrompt) {
      setDeferredPrompt((window as any).deferredPWAInstallPrompt)
    }

    const onBeforeInstallPrompt = (event: Event) => {
      // If we are in native WebView or standalone PWA, never capture or show
      if (isAppOrStandaloneMode()) {
        return
      }

      event.preventDefault()
      const promptEvent = event as BeforeInstallPromptEvent
      ;(window as any).deferredPWAInstallPrompt = promptEvent
      setDeferredPrompt(promptEvent)
    }

    const onAppInstalled = () => {
      setDeferredPrompt(null)
      setShowHelp(false)
      setIsAppMode(true)
      setInstalledInStorage()
    }

    window.addEventListener('beforeinstallprompt', onBeforeInstallPrompt as EventListener)
    window.addEventListener('appinstalled', onAppInstalled)

    return () => {
      window.removeEventListener('beforeinstallprompt', onBeforeInstallPrompt as EventListener)
      window.removeEventListener('appinstalled', onAppInstalled)
    }
  }, [])

  const canRenderInstallCard = useMemo(() => {
    if (isAppMode || isDismissed) return false
    // Only render if we have a valid browser install prompt event (or eligible Safari on iOS)
    return Boolean(deferredPrompt) || isEligibleIOS
  }, [deferredPrompt, isAppMode, isDismissed, isEligibleIOS])

  const handleDismiss = () => {
    setIsDismissed(true)
    setDismissedInStorage()
  }

  const handleInstall = async () => {
    if (deferredPrompt) {
      await deferredPrompt.prompt()
      const choice = await deferredPrompt.userChoice

      if (choice.outcome === 'accepted') {
        setInstalledInStorage()
        setDeferredPrompt(null)
        setIsAppMode(true)
      } else {
        handleDismiss()
      }
      return
    }

    setShowHelp(true)
  }

  if (!canRenderInstallCard || /^\/(student|parent|tutor|admin)(?:\/|$)/.test(pathname ?? '')) {
    return null
  }

  return (
    <div className="fixed bottom-[calc(env(safe-area-inset-bottom)+1rem)] right-[calc(env(safe-area-inset-right)+1rem)] z-[90] max-w-[calc(100vw-2rem)] sm:max-w-sm">
      <div className="glass rounded-2xl border border-white/30 p-3 shadow-2xl bg-white/95 dark:bg-slate-900/95 backdrop-blur-xl">
        <div className="flex items-start justify-between gap-2">
          <div>
            <p className="text-sm font-semibold text-foreground">Install SVR Tuition App</p>
            <p className="text-xs text-muted-foreground">Faster launch and app-like experience.</p>
          </div>
          <Button
            type="button"
            size="icon-xs"
            variant="ghost"
            className="mt-0.5 text-slate-400 hover:text-slate-700 dark:hover:text-slate-200"
            onClick={handleDismiss}
            aria-label="Dismiss install prompt"
          >
            <X className="h-3.5 w-3.5" />
          </Button>
        </div>

        <div className="mt-3 flex items-center gap-2">
          <Button type="button" size="sm" className="btn-gradient rounded-xl" onClick={handleInstall}>
            <Download className="h-4 w-4 mr-1.5" />
            {isEligibleIOS && !deferredPrompt ? 'Add to Home Screen' : 'Install app'}
          </Button>
          {!deferredPrompt && (
            <span className="inline-flex items-center gap-1.5 text-xs text-muted-foreground">
              <Smartphone className="h-3.5 w-3.5" />
              Use browser install menu
            </span>
          )}
        </div>

        {showHelp && !deferredPrompt && (
          <p className="mt-3 rounded-lg bg-slate-100 dark:bg-slate-800 px-3 py-2 text-xs text-muted-foreground">
            {isEligibleIOS
              ? 'On iPhone/iPad: tap Share, then select Add to Home Screen.'
              : 'Open your browser menu and choose Install app or Add to Home Screen.'}
          </p>
        )}
      </div>
    </div>
  )
}

export default PwaInstallPrompt
