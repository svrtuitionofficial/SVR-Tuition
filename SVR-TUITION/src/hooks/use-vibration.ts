'use client'

import { useCallback } from 'react'

/**
 * Custom hook to provide haptic feedback using the Web Vibration API.
 * This enhances the 'native' feel of the mobile application.
 */
export function useVibration() {
  const vibrate = useCallback((pattern: number | number[] = 10) => {
    if (typeof window !== 'undefined' && 'vibrate' in navigator) {
      try {
        navigator.vibrate(pattern)
      } catch (err) {
        // Silently fail if vibration isn't supported or allowed by the browser
        console.debug('Vibration failed:', err)
      }
    }
  }, [])

  const lightClick = useCallback(() => vibrate(10), [vibrate])
  const mediumClick = useCallback(() => vibrate(15), [vibrate])
  const heavyClick = useCallback(() => vibrate(25), [vibrate])
  const successPattern = useCallback(() => vibrate([10, 50, 10]), [vibrate])
  const errorPattern = useCallback(() => vibrate([20, 50, 20]), [vibrate])

  return {
    vibrate,
    lightClick,
    mediumClick,
    heavyClick,
    successPattern,
    errorPattern,
  }
}
