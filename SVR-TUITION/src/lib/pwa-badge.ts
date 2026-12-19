/**
 * Syncs the installed PWA icon badge using the Web App Badging API.
 * Silently no-ops on browsers that do not support badging or when it is blocked.
 */
export interface BadgingNavigator {
  setAppBadge?: (contents?: number) => Promise<void>
  clearAppBadge?: () => Promise<void>
}

export async function syncAppBadge(count: number, nav?: BadgingNavigator | null): Promise<void> {
  const target = nav === undefined ? (typeof navigator !== 'undefined' ? (navigator as BadgingNavigator) : null) : nav
  if (!target) return

  const safeCount = Number.isFinite(count) ? Math.max(0, Math.floor(count)) : 0
  try {
    if (safeCount > 0) {
      await target.setAppBadge?.(safeCount)
    } else {
      await target.clearAppBadge?.()
    }
  } catch {
    // Badging API may throw when permission is denied or outside an installed context.
  }
}
