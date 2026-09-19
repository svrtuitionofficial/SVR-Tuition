import { useCallback, useEffect, useRef, useState } from 'react'

/**
 * Pull-to-refresh state tied to the refresh promise itself: the spinner shows from the pull until the
 * returned promise settles. Background revalidation (useAsyncData) stays silent. Re-pulls while a refresh
 * is in flight are ignored, so a pull never fires duplicate requests.
 */
export function usePullRefresh(onRefresh?: () => unknown, external = false) {
  const [pulling, setPulling] = useState(false)
  const inFlight = useRef(false)
  const mounted = useRef(true)
  useEffect(() => () => { mounted.current = false }, [])

  const handle = useCallback(async () => {
    if (!onRefresh || inFlight.current) return
    inFlight.current = true
    setPulling(true)
    try {
      await onRefresh()
    } catch {
      // Screens surface their own load errors; the spinner just has to stop.
    } finally {
      inFlight.current = false
      if (mounted.current) setPulling(false)
    }
  }, [onRefresh])

  return { refreshing: pulling || external, onRefresh: handle }
}
