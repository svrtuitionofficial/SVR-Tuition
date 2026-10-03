import { formatDisplayDateIST } from '@/lib/date-utils'

/**
 * "Just now" / "5m ago" / "3h ago" / "Yesterday" / "12 Mar" / "12 Mar 2025".
 * Port of the Flutter app's `formatRelativeTime` (lib/lib/date_utils.dart).
 */
export function formatRelativeTime(dateInput: string | number | Date | null | undefined): string {
  const d = dateInput ? new Date(dateInput) : new Date(0)
  const time = Number.isNaN(d.getTime()) ? 0 : d.getTime()
  const diff = Date.now() - time
  const m = Math.floor(diff / 60000)
  if (m < 1) return 'Just now'
  if (m < 60) return `${m}m ago`
  const h = Math.floor(m / 60)
  if (h < 24) return `${h}h ago`
  const days = Math.floor(h / 24)
  if (days === 1) return 'Yesterday'
  const sameYear = new Date(time).getFullYear() === new Date().getFullYear()
  return formatDisplayDateIST(new Date(time), sameYear ? { day: 'numeric', month: 'short' } : { day: 'numeric', month: 'short', year: 'numeric' })
}
