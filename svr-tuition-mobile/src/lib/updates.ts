/**
 * OTA (expo-updates). The binary already applies any update downloaded on the previous launch
 * (`checkAutomatically: ON_LOAD`, `fallbackToCacheTimeout: 0`, so startup is never delayed).
 * This hook adds one more check when the app returns to the foreground after a long background,
 * downloads silently on Wi-Fi/any network, and lets the caller show "Restart to update".
 * No-op in dev and Expo Go.
 */
import { useEffect, useRef, useState } from 'react'
import { AppState } from 'react-native'
import * as Updates from 'expo-updates'
import { captureException } from './monitoring'

const MIN_CHECK_GAP_MS = 60 * 60 * 1000

export function useOtaUpdates() {
  const [ready, setReady] = useState(false)
  const lastCheck = useRef(0)

  useEffect(() => {
    if (__DEV__ || !Updates.isEnabled) return
    let cancelled = false
    const check = async () => {
      if (Date.now() - lastCheck.current < MIN_CHECK_GAP_MS) return
      lastCheck.current = Date.now()
      try {
        const r = await Updates.checkForUpdateAsync()
        if (!r.isAvailable || cancelled) return
        await Updates.fetchUpdateAsync()
        if (!cancelled) setReady(true)
      } catch (e) {
        // Offline or update server unreachable: try again next foreground.
        captureException(e, { where: 'ota-check' })
      }
    }
    const sub = AppState.addEventListener('change', (s) => { if (s === 'active') check() })
    // ON_LOAD already checked at cold start; skip the immediate duplicate.
    lastCheck.current = Date.now()
    return () => { cancelled = true; sub.remove() }
  }, [])

  return { ready, restart: () => Updates.reloadAsync().catch(() => {}) }
}
