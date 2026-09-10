'use client'

import { useEffect, useState } from 'react'
import Image from 'next/image'
import { usePathname } from 'next/navigation'
import { AnimatePresence, m, useReducedMotion } from '@/lib/motion'

const SPLASH_KEY = 'svr-open-splash-seen'

export function AppOpeningSplash() {
  const [isVisible, setIsVisible] = useState(false)
  const prefersReducedMotion = useReducedMotion()
  const pathname = usePathname()

  const shouldSkipSplash = pathname === '/login' || pathname === '/signup'

  useEffect(() => {
    if (typeof window === 'undefined') return
    if (shouldSkipSplash) return

    const splashShown = sessionStorage.getItem(SPLASH_KEY) === '1'
    if (splashShown) return

    const isSmallScreen = window.matchMedia('(max-width: 640px)').matches
    if (isSmallScreen) {
      sessionStorage.setItem(SPLASH_KEY, '1')
      return
    }

    const splashDurationMs = prefersReducedMotion ? 450 : 1450

    sessionStorage.setItem(SPLASH_KEY, '1')
    setIsVisible(true)

    const timer = window.setTimeout(() => {
      setIsVisible(false)
    }, splashDurationMs)

    return () => window.clearTimeout(timer)
  }, [prefersReducedMotion, shouldSkipSplash])

  if (shouldSkipSplash) {
    return null
  }

  return (
    <AnimatePresence>
      {isVisible && (
        <m.div
          initial={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          transition={{ duration: prefersReducedMotion ? 0 : 0.35, ease: 'easeOut' }}
          className="fixed inset-0 z-[100] flex items-center justify-center bg-black"
          aria-label="Opening splash screen"
        >
          <m.div
            initial={prefersReducedMotion ? { opacity: 0 } : { opacity: 0, scale: 0.82, y: 10 }}
            animate={prefersReducedMotion ? { opacity: 1 } : { opacity: 1, scale: 1, y: 0 }}
            transition={{ duration: prefersReducedMotion ? 0 : 0.65, ease: [0.16, 1, 0.3, 1] }}
            className="relative"
          >
            <m.div
              initial={{ opacity: 0 }}
              animate={{ opacity: 0.38 }}
              transition={{ duration: prefersReducedMotion ? 0 : 0.8, ease: 'easeOut' }}
              className="absolute inset-0 rounded-[2.5rem] bg-cyan-400 blur-xl sm:blur-2xl"
            />
            <Image
              src="/svr-logo.jpeg"
              alt="SVR Tuition logo"
              width={180}
              height={180}
              priority
              sizes="(max-width: 640px) 128px, 180px"
              className="relative w-[clamp(112px,32vw,180px)] h-auto rounded-[2.25rem] sm:rounded-[2.5rem] border border-white/30 shadow-2xl"
            />
          </m.div>
        </m.div>
      )}
    </AnimatePresence>
  )
}
