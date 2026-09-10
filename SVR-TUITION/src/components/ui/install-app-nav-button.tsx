'use client'

import { useState, useEffect } from 'react'
import { Download } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { toast } from 'sonner'

interface BeforeInstallPromptEvent extends Event {
  prompt: () => Promise<void>
  userChoice: Promise<{ outcome: 'accepted' | 'dismissed'; platform: string }>
}

function isAppOrStandaloneMode(): boolean {
  if (typeof window === 'undefined') return true

  try {
    if (localStorage.getItem('svr_pwa_is_installed') === 'true') {
      return true
    }

    const ua = (window.navigator.userAgent || '').toLowerCase()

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
    return true
  }

  return false
}

function isAppleMobile() {
  if (typeof window === 'undefined') return false
  return /iphone|ipad|ipod/i.test(window.navigator.userAgent)
}

export function InstallAppNavButton() {
  const [deferredPrompt, setDeferredPrompt] = useState<BeforeInstallPromptEvent | null>(null)
  const [isInstalled, setIsInstalled] = useState(true) // assume installed until mounted
  const [isIOS, setIsIOS] = useState(false)

  useEffect(() => {
    if (typeof window === 'undefined') return

    const inApp = isAppOrStandaloneMode()
    setIsInstalled(inApp)
    setIsIOS(isAppleMobile())

    if (inApp) return

    // Catch the globally stored prompt if it fired before React hydration
    if ((window as any).deferredPWAInstallPrompt) {
      setDeferredPrompt((window as any).deferredPWAInstallPrompt)
    }

    const onBeforeInstallPrompt = (event: Event) => {
      if (isAppOrStandaloneMode()) return
      event.preventDefault()
      const promptEvent = event as BeforeInstallPromptEvent
      ;(window as any).deferredPWAInstallPrompt = promptEvent
      setDeferredPrompt(promptEvent)
    }

    const onAppInstalled = () => {
      setDeferredPrompt(null)
      setIsInstalled(true)
      try {
        localStorage.setItem('svr_pwa_is_installed', 'true')
      } catch {}
    }

    window.addEventListener('beforeinstallprompt', onBeforeInstallPrompt as EventListener)
    window.addEventListener('appinstalled', onAppInstalled)

    return () => {
      window.removeEventListener('beforeinstallprompt', onBeforeInstallPrompt as EventListener)
      window.removeEventListener('appinstalled', onAppInstalled)
    }
  }, [])

  if (isInstalled) return null

  async function handleInstall() {
    if (deferredPrompt) {
      await deferredPrompt.prompt()
      const choice = await deferredPrompt.userChoice
      if (choice.outcome === 'accepted') {
        setDeferredPrompt(null)
        setIsInstalled(true)
        try {
          localStorage.setItem('svr_pwa_is_installed', 'true')
        } catch {}
      }
      return
    }
    
    if (isIOS) {
       toast.info('Tap the Share icon and select "Add to Home Screen" to install.')
    } else {
       toast.info('Open your browser menu (the three dots) and select "Install app" to install.')
    }
  }

  return (
    <Button 
      variant="outline" 
      size="sm" 
      onClick={handleInstall}
      className="flex items-center gap-2 rounded-xl border-blue-200 dark:border-blue-800 hover:bg-blue-50 dark:hover:bg-blue-900/50 text-blue-700 dark:text-blue-300 px-2 sm:px-3"
      title="Download App"
    >
      <Download className="h-4 w-4" />
      <span className="hidden sm:inline">Download App</span>
    </Button>
  )
}
