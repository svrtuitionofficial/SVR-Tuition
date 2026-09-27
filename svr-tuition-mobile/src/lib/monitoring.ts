/**
 * Crash + error reporting. No-op when EXPO_PUBLIC_SENTRY_DSN is empty, so dev builds and forks
 * run exactly as before. Native crash capture is on by default; JS errors flow through
 * `captureException` from the ErrorBoundary and the few catch blocks that would otherwise swallow.
 */
import * as Sentry from '@sentry/react-native'
import * as Updates from 'expo-updates'
import { deviceTier } from './device-tier'

const dsn = process.env.EXPO_PUBLIC_SENTRY_DSN ?? ''
export const monitoringEnabled = dsn.startsWith('https://')

export function initMonitoring() {
  if (!monitoringEnabled) return
  Sentry.init({
    dsn,
    enabled: !__DEV__,
    // 20% of sessions is enough to spot slow screens without paying for every phone's traces.
    tracesSampleRate: 0.2,
    // Never ship request bodies / headers: student and payment data live in them.
    sendDefaultPii: false,
    maxBreadcrumbs: deviceTier === 'low' ? 30 : 100,
    beforeBreadcrumb(crumb) {
      // console.* breadcrumbs can carry user-entered text; keep navigation/http/ui only.
      return crumb.category === 'console' ? null : crumb
    },
  })
  Sentry.setTag('device.tier', deviceTier)
  Sentry.setTag('ota.update', Updates.isEmbeddedLaunch ? 'embedded' : (Updates.updateId ?? 'unknown'))
  Sentry.setTag('ota.channel', Updates.channel ?? 'none')
}

export function captureException(e: unknown, context?: Record<string, unknown>) {
  if (!monitoringEnabled) return
  Sentry.captureException(e, context ? { extra: context } : undefined)
}

/** Identify the account (id + role only, never name/email) so crashes group per role. */
export function setMonitoringUser(user: { id: string; role: string } | null) {
  if (!monitoringEnabled) return
  Sentry.setUser(user ? { id: user.id } : null)
  Sentry.setTag('user.role', user?.role ?? 'anonymous')
}

/** Wraps the root component for touch/navigation breadcrumbs and native crash context. Identity when disabled. */
export const wrapRoot = (App: React.ComponentType<Record<string, unknown>>): React.ComponentType<Record<string, unknown>> =>
  monitoringEnabled ? Sentry.wrap(App) : App
