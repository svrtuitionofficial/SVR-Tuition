'use client'

import { AnimatePresence, domAnimation, LazyMotion, m, MotionConfig } from 'framer-motion'
import { createContext, useContext, useEffect, useState, ReactNode } from 'react'
import {
  initDevicePerformanceObserver,
  subscribeToDevicePerformance,
  getCachedDevicePerformance,
  DevicePerformanceState,
  PerfTier,
} from '@/lib/device-performance'

// Re-export motion primitives so app code can stay on the lazy-loaded path.
export { AnimatePresence, LazyMotion, domAnimation, m }

const DevicePerformanceContext = createContext<DevicePerformanceState>(getCachedDevicePerformance())

/**
 * Hook to access real-time device performance metrics and adaptive tier.
 */
export function useDevicePerformance(): DevicePerformanceState {
  return useContext(DevicePerformanceContext)
}

/**
 * Hook to check if user prefers reduced motion or device is in battery saver / lite tier.
 */
export function useReducedMotion(): boolean {
  const perf = useDevicePerformance()
  return perf.prefersReducedMotion || perf.tier === 'lite'
}

interface MotionProviderProps {
  children: ReactNode
}

/**
 * Provider that dynamically adjusts animation intensity, spring physics,
 * and backdrop complexity based on device capabilities (CPU, RAM, Battery, Network).
 */
export function MotionProvider({ children }: MotionProviderProps) {
  const [perfState, setPerfState] = useState<DevicePerformanceState>(getCachedDevicePerformance())

  useEffect(() => {
    // Start observing battery, CPU, RAM, and FPS drops
    const cleanupObserver = initDevicePerformanceObserver()
    const unsubscribe = subscribeToDevicePerformance((state) => {
      setPerfState(state)
    })

    return () => {
      unsubscribe()
      cleanupObserver()
    }
  }, [])

  // In lite tier or reduced motion, disable or clamp motion duration
  const motionMode = perfState.prefersReducedMotion || perfState.tier === 'lite' ? 'always' : 'never'

  return (
    <DevicePerformanceContext.Provider value={perfState}>
      <MotionConfig reducedMotion={motionMode}>
        <LazyMotion features={domAnimation} strict>
          {children}
        </LazyMotion>
      </MotionConfig>
    </DevicePerformanceContext.Provider>
  )
}

/**
 * Helper to get animation variants that dynamically adjust based on phone condition.
 * 6GB+ devices unlock 120Hz spring physics and subtle scale transitions.
 */
export function getMotionVariants(tierOrReduced: boolean | PerfTier = 'ultra') {
  const isReduced = typeof tierOrReduced === 'boolean' ? tierOrReduced : tierOrReduced === 'lite'

  if (isReduced) {
    return {
      initial: { opacity: 0 },
      animate: { opacity: 1 },
      exit: { opacity: 0 },
      transition: { duration: 0.15, ease: 'linear' },
    }
  }

  if (tierOrReduced === 'lite') {
    return {
      initial: { opacity: 0 },
      animate: { opacity: 1 },
      exit: { opacity: 0 },
      transition: { duration: 0.15, ease: 'linear' },
    }
  }

  if (tierOrReduced === 'balanced') {
    return {
      initial: { opacity: 0, y: 6 },
      animate: { opacity: 1, y: 0 },
      exit: { opacity: 0, y: -6 },
      transition: { duration: 0.2, ease: [0.16, 1, 0.3, 1] },
    }
  }

  if (tierOrReduced === 'high') {
    return {
      initial: { opacity: 0, y: 10 },
      animate: { opacity: 1, y: 0 },
      exit: { opacity: 0, y: -10 },
      transition: { duration: 0.26, ease: [0.16, 1, 0.3, 1] },
    }
  }

  // Ultra Tier: 6GB+ RAM / 120Hz Fluid AMOLED / Pro devices
  return {
    initial: { opacity: 0, y: 12, scale: 0.985 },
    animate: { opacity: 1, y: 0, scale: 1 },
    exit: { opacity: 0, y: -8, scale: 0.985 },
    transition: { type: 'spring', stiffness: 420, damping: 30, mass: 0.85 },
  }
}

/**
 * Helper to get transition props that scale dynamically with device performance.
 */
export function getTransition(tierOrReduced: boolean | PerfTier = 'ultra', defaultDuration = 0.28) {
  const isReduced = typeof tierOrReduced === 'boolean' ? tierOrReduced : tierOrReduced === 'lite'

  if (isReduced) {
    return { duration: 0 }
  }

  if (tierOrReduced === 'balanced') {
    return { duration: Math.min(defaultDuration, 0.2), ease: [0.16, 1, 0.3, 1] }
  }

  if (tierOrReduced === 'high') {
    return { duration: defaultDuration, ease: [0.16, 1, 0.3, 1] }
  }

  // Ultra: 120Hz Spring response
  return { type: 'spring', stiffness: 420, damping: 30, mass: 0.85 }
}

