'use client'

import dynamic from 'next/dynamic'
import { useActivityHeartbeat } from '@/lib/use-last-seen'
import { usePathname } from 'next/navigation'
import React, { createContext, useContext, useEffect, useMemo, useRef, useState } from 'react'
import { Menu, X, Bell } from 'lucide-react'
import { cn } from '@/lib/utils'
import { NavItem } from '@/components/ui/SidebarNav'
import PushNotificationProvider from '@/components/ui/PushNotificationProvider'
import { OfflineStatusBanner } from '@/components/ui/OfflineStatusBanner'
import { HeaderNotificationBell } from '@/components/ui/HeaderNotificationBell'
import { ThemeToggle } from '@/components/ui/ThemeToggle'
import { createClient } from '@/lib/supabase/client'
import { logAuthRefreshFailure, markClientMetric } from '@/lib/perf-metrics'
import { flushOfflineQueue } from '@/lib/offline-queue'

const BottomNav = dynamic(
  () => import('@/components/ui/BottomNav').then((mod) => mod.BottomNav),
  { ssr: false }
)

const ReceiptModal = dynamic(
  () => import('@/components/ui/ReceiptModal').then((mod) => mod.ReceiptModal),
  { ssr: false }
)

const SESSION_REFRESH_WINDOW_MS = 5 * 60 * 1000
const SESSION_REFRESH_COOLDOWN_MS = 30 * 1000
const SESSION_REFRESH_MAX_RETRIES = 3
const SESSION_REFRESH_RETRY_BASE_MS = 750
const SESSION_REFRESH_RETRY_MAX_MS = 6000

interface AppShellContextType {
  mobileOpen: boolean
  setMobileOpen: (open: boolean) => void
  toggleMobile: () => void
}

const AppShellContext = createContext<AppShellContextType | undefined>(undefined)

export function useAppShell() {
  const context = useContext(AppShellContext)
  if (!context) throw new Error('useAppShell must be used within AppShell')
  return context
}

interface AppShellProps {
  children: React.ReactNode
  sidebar: React.ReactElement<{ onClose?: () => void }>
  role?: 'admin' | 'tutor' | 'student' | 'parent'
  navItems?: NavItem[]
  className?: string
}

export function AppShell({ 
  children, 
  sidebar, 
  role = 'student',
  navItems = [],
  className 
}: AppShellProps) {
  useActivityHeartbeat()
  const [mobileOpen, setMobileOpen] = useState(false)
  const [onlineRefreshVersion, setOnlineRefreshVersion] = useState(0)
  const supabase = useMemo(() => createClient(), [])
  const pathname = usePathname()
  const refreshStateRef = useRef({ lastAttemptAt: 0, inFlight: false })
  const retryStateRef = useRef({ attempts: 0 })
  const visibleMarkRef = useRef(false)
  const wasOfflineRef = useRef(false)
  const cachedRoutesRef = useRef(new Set<string>())

  useEffect(() => {
    if (typeof document === 'undefined') return

    markClientMetric('app_shell_mounted')

    const refreshSessionWithRetry = async (reason: string) => {
      retryStateRef.current.attempts = 0
      let lastError: unknown = null

      for (let attempt = 0; attempt < SESSION_REFRESH_MAX_RETRIES; attempt += 1) {
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          lastError = new Error('offline')
          break
        }

        const { error } = await supabase.auth.refreshSession()
        if (!error) {
          return null
        }

        lastError = error
        retryStateRef.current.attempts = attempt + 1

        if (attempt < SESSION_REFRESH_MAX_RETRIES - 1) {
          const delay = Math.min(
            SESSION_REFRESH_RETRY_BASE_MS * 2 ** attempt,
            SESSION_REFRESH_RETRY_MAX_MS
          )
          await new Promise((resolve) => setTimeout(resolve, delay))
        }
      }

      if (lastError) {
        logAuthRefreshFailure(lastError, {
          reason,
          attempts: retryStateRef.current.attempts,
        })
      }

      return lastError
    }

    const refreshIfNeeded = async (reason: string) => {
      if (document.visibilityState !== 'visible') return
      if (typeof navigator !== 'undefined' && !navigator.onLine) return

      const now = Date.now()
      if (refreshStateRef.current.inFlight) return
      if (now - refreshStateRef.current.lastAttemptAt < SESSION_REFRESH_COOLDOWN_MS) return

      refreshStateRef.current.inFlight = true
      refreshStateRef.current.lastAttemptAt = now

      try {
        const { data, error } = await supabase.auth.getSession()
        if (error || !data.session?.expires_at) return

        const expiresAtMs = data.session.expires_at * 1000
        if (expiresAtMs - now > SESSION_REFRESH_WINDOW_MS) return

        await refreshSessionWithRetry(reason)
      } finally {
        refreshStateRef.current.inFlight = false
      }
    }

    const handleVisibilityChange = () => {
      if (document.visibilityState === 'visible') {
        if (!visibleMarkRef.current) {
          visibleMarkRef.current = true
          markClientMetric('app_shell_visible')
        }

        void refreshIfNeeded('visibility')
      }
    }

    const handleOnline = () => {
      if (typeof supabase.auth.startAutoRefresh === 'function') {
        supabase.auth.startAutoRefresh()
      }
      void flushOfflineQueue()
      void refreshIfNeeded('online')
      window.dispatchEvent(new Event('svr:online-refresh'))
      if (wasOfflineRef.current) {
        wasOfflineRef.current = false
        setOnlineRefreshVersion((version) => version + 1)
      }
    }

    const handleOffline = () => {
      wasOfflineRef.current = true
      if (typeof supabase.auth.stopAutoRefresh === 'function') {
        supabase.auth.stopAutoRefresh()
      }
    }

    document.addEventListener('visibilitychange', handleVisibilityChange)
    window.addEventListener('online', handleOnline)
    window.addEventListener('offline', handleOffline)
    wasOfflineRef.current = typeof navigator !== 'undefined' && !navigator.onLine
    handleVisibilityChange()
    void flushOfflineQueue()

    return () => {
      document.removeEventListener('visibilitychange', handleVisibilityChange)
      window.removeEventListener('online', handleOnline)
      window.removeEventListener('offline', handleOffline)
    }
  }, [supabase])

  useEffect(() => {
    if (typeof window === 'undefined') return
    if (!navItems || navItems.length === 0) return

    const storageKey = `svr-shell-prefetch-${role}`

    const shouldPrefetch = () => {
      try {
        return sessionStorage.getItem(storageKey) !== 'true'
      } catch {
        return true
      }
    }

    const prefetchRoutes = async () => {
      if (!navigator.onLine) return
      if (!shouldPrefetch()) return
      const conn = (navigator as Navigator & { connection?: { saveData?: boolean; effectiveType?: string } }).connection
      if (conn?.saveData || conn?.effectiveType === '2g' || conn?.effectiveType === 'slow-2g') return

      const uniqueRoutes = Array.from(
        new Set(navItems.filter(item => item.prefetch !== false).map(item => item.href).filter(href => href && href.startsWith('/')))
      ).slice(0, 4)

      await Promise.allSettled(
        uniqueRoutes.map(async (href) => {
          try {
            await fetch(href, { credentials: 'include', priority: 'low' } as RequestInit)
          } catch (error) {
            console.warn('Prefetch failed for route', href, error)
          }
        })
      )

      try {
        sessionStorage.setItem(storageKey, 'true')
      } catch {
        // Ignore storage issues (private mode, etc.)
      }
    }

    const schedulePrefetch = () => {
      if (!navigator.onLine || !shouldPrefetch()) return

      if ('requestIdleCallback' in window) {
        const idleId = (window as Window & { requestIdleCallback: (cb: () => void) => number })
          .requestIdleCallback(() => {
            void prefetchRoutes()
          })
        return () => {
          ;(window as Window & { cancelIdleCallback: (id: number) => void })
            .cancelIdleCallback?.(idleId)
        }
      }

      const timeoutId = globalThis.setTimeout(() => {
        void prefetchRoutes()
      }, 1200)

      return () => globalThis.clearTimeout(timeoutId)
    }

    const cleanup = schedulePrefetch()
    const handleOnlinePrefetch = () => {
      schedulePrefetch()
    }

    window.addEventListener('online', handleOnlinePrefetch)

    return () => {
      window.removeEventListener('online', handleOnlinePrefetch)
      cleanup?.()
    }
  }, [navItems, role])

  useEffect(() => {
    if (typeof window === 'undefined' || !pathname) return
    if (!['/student', '/tutor', '/parent', '/admin'].some((prefix) => pathname === prefix || pathname.startsWith(`${prefix}/`))) {
      return
    }

    try {
      localStorage.setItem('svr-last-route', pathname)
    } catch {
      // Storage can fail in private browsing; the service worker cache still helps.
    }

    if ('serviceWorker' in navigator && !cachedRoutesRef.current.has(pathname)) {
      cachedRoutesRef.current.add(pathname)
      const sendRouteToWorker = (registration?: ServiceWorkerRegistration) => {
        const worker = navigator.serviceWorker.controller || registration?.active
        worker?.postMessage({ type: 'CACHE_CURRENT_ROUTE', url: pathname })
      }

      if (navigator.serviceWorker.controller) {
        sendRouteToWorker()
      } else {
        navigator.serviceWorker.ready.then(sendRouteToWorker).catch(() => {
          // Registration can be unavailable on unsupported browsers.
        })
      }
    }
  }, [pathname])

  const toggleMobile = () => setMobileOpen(!mobileOpen)

  // Role-specific ambient colors
  const roleStyles = {
    admin: 'from-blue-600/10 via-indigo-600/5 to-transparent',
    tutor: 'from-emerald-500/12 via-cyan-500/6 to-transparent',
    student: 'from-indigo-600/10 via-purple-600/5 to-transparent',
    parent: 'from-amber-600/10 via-orange-600/5 to-transparent',
  }

  // Respect OS motion settings without extra runtime JS.
  const floatAnimationClass = 'motion-safe:animate-float'

  return (
    <AppShellContext.Provider value={{ mobileOpen, setMobileOpen, toggleMobile }}>
      <div
        data-role={role}
        className={cn(
          "relative flex min-h-screen min-h-[100dvh] overflow-x-hidden bg-background selection:bg-primary/10",
          pathname?.endsWith('/chat')
            ? "h-screen h-[100dvh] overflow-hidden"
            : "lg:h-screen lg:h-[100dvh] lg:overflow-hidden",
          className
        )}
      >
        {/* Lightweight mobile ambient background */}
        <div className="fixed inset-0 pointer-events-none z-0 overflow-hidden lg:hidden" aria-hidden="true">
          <div className="absolute inset-0 bg-gradient-to-br from-background via-background to-primary/5" />
        </div>

        {/* Ambient Decorative Background (desktop/tablet) */}
        <div className="fixed inset-0 pointer-events-none z-0 overflow-hidden hidden lg:block" aria-hidden="true">
          <div className={cn("absolute -top-[10%] -right-[5%] w-[40%] h-[40%] rounded-full blur-[120px] opacity-40 bg-gradient-to-br", floatAnimationClass, roleStyles[role])} />
          <div className={cn("absolute top-[20%] -left-[5%] w-[35%] h-[35%] rounded-full blur-[100px] opacity-30 bg-gradient-to-tr", floatAnimationClass, roleStyles[role])} style={{ animationDelay: '2s' }} />
          <div className={cn("absolute -bottom-[10%] right-[15%] w-[45%] h-[45%] rounded-full blur-[130px] opacity-30 bg-gradient-to-t", floatAnimationClass, roleStyles[role])} style={{ animationDelay: '4s' }} />
          <div className="absolute inset-0 bg-[url('/grid.svg')] bg-center [mask-image:linear-gradient(180deg,white,rgba(255,255,255,0))] opacity-10" />
        </div>

        {/* Mobile Header */}
        <header className="lg:hidden fixed top-0 left-0 right-0 z-40 bg-white/90 dark:bg-slate-950/90 backdrop-blur-2xl pt-[env(safe-area-inset-top)] border-b border-slate-200/70 dark:border-slate-800/70 shadow-xs">
          <div className="flex h-14 items-center justify-between px-4">
            <button
              type="button"
              onClick={toggleMobile}
              className="p-2.5 rounded-2xl bg-slate-100/80 dark:bg-slate-800/80 text-slate-700 dark:text-slate-200 hover:bg-slate-200 dark:hover:bg-slate-700 transition-all duration-200 border border-slate-200/60 dark:border-slate-700/60 shadow-2xs active:scale-95 flex items-center justify-center"
              aria-label={mobileOpen ? "Close menu" : "Open menu"}
            >
              {mobileOpen ? <X size={18} /> : <Menu size={18} />}
            </button>

            {/* Center Brand Badge */}
            <div className="flex items-center gap-2">
              <span className="text-base font-black tracking-tight text-slate-900 dark:text-white">
                SVR <span className="text-indigo-600 dark:text-indigo-400 font-medium">Tuition</span>
              </span>
            </div>

            <div className="flex items-center gap-1.5">
              <ThemeToggle />
              <HeaderNotificationBell role={role} />
            </div>
          </div>
        </header>

        {/* Sidebar Holder - Full-Height Smooth Slide-over Sheet on Mobile, Static on Desktop */}
        <div className={cn(
          "fixed inset-y-0 left-0 z-[60] h-full max-w-[85vw] shadow-2xl transition-transform duration-300 ease-[cubic-bezier(0.16,1,0.3,1)] lg:static lg:inset-y-auto lg:h-full lg:max-w-none lg:shadow-none lg:translate-x-0 gpu-layer will-change-transform",
          mobileOpen ? "translate-x-0" : "-translate-x-full"
        )}>
          {React.cloneElement(sidebar, {
            onClose: () => setMobileOpen(false)
          })}
        </div>

        {/* Main Content Area */}
        <main className={cn(
          "relative z-10 flex-1 flex flex-col min-w-0",
          pathname?.endsWith('/chat') ? "h-screen h-[100dvh] overflow-hidden" : "lg:min-h-0"
        )}>
          <div className={cn(
            "w-full max-w-[1600px] mx-auto transition-all duration-300",
            pathname?.endsWith('/chat')
              ? "h-full flex flex-col p-2 pt-[calc(env(safe-area-inset-top)+3.75rem)] pb-[calc(env(safe-area-inset-bottom)+4.25rem)] lg:p-6 lg:pt-6 lg:pb-6 overflow-hidden"
              : cn(
                  "p-4 pt-[calc(env(safe-area-inset-top)+4.5rem)] lg:flex-1 lg:min-h-0 lg:p-8 lg:pt-8 lg:overflow-y-auto lg:scrollbar-hide",
                  navItems.length > 0 ? "pb-[calc(env(safe-area-inset-bottom)+5.5rem)] lg:pb-8" : "pb-8"
                )
          )}>
            <div className={cn(pathname?.endsWith('/chat') ? "h-full flex flex-col min-h-0 overflow-hidden" : "space-y-4")}>
              <OfflineStatusBanner />
              <div key={onlineRefreshVersion} className={cn(pathname?.endsWith('/chat') ? "h-full flex flex-col min-h-0 overflow-hidden" : "")}>{children}</div>
            </div>
          </div>
        </main>

        {/* Push Notification Service Worker Registration & Prompt */}
        <PushNotificationProvider />

        {/* Global Receipt Modal */}
        <ReceiptModal />

        {/* Mobile Navigation Bar */}
        {navItems.length > 0 && (
          <BottomNav items={navItems} role={role} />
        )}

        {/* Mobile Overlay with Frosted Blur */}
        <button
          type="button"
          onClick={() => setMobileOpen(false)}
          aria-label="Close navigation menu"
          tabIndex={mobileOpen ? 0 : -1}
          className={cn(
            'fixed inset-0 z-50 bg-slate-950/50 backdrop-blur-xs transition-opacity duration-300 lg:hidden',
            mobileOpen ? 'pointer-events-auto opacity-100' : 'pointer-events-none opacity-0'
          )}
        />
      </div>
    </AppShellContext.Provider>
  )
}
