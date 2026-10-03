/**
 * Money / period formatting shared by the fee screens (port of formatRupees + monthNames from the
 * Flutter app's lib/date_utils.dart).
 */

export const MONTH_NAMES = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
] as const

/** Paise → "₹1,500" (Indian grouping). `decimals` keeps two fraction digits. */
export function formatRupees(paise: number | null | undefined, decimals = false): string {
  const rupees = (paise ?? 0) / 100
  const formatted = new Intl.NumberFormat('en-IN', {
    minimumFractionDigits: decimals ? 2 : 0,
    maximumFractionDigits: decimals ? 2 : 0,
  }).format(rupees)
  return `₹${formatted}`
}

/** 'gpay' → "GPay", 'cash' → "Cash", ''/'upi' → "UPI" (Flutter paymentMethodLabel). */
export function paymentMethodLabel(method: unknown): string {
  const m = typeof method === 'string' ? method.trim().toLowerCase() : ''
  switch (m) {
    case 'gpay':
      return 'GPay'
    case 'cash':
      return 'Cash'
    case 'upi':
    case '':
      return 'UPI'
    case 'offline':
      return 'Offline'
    default:
      return m[0].toUpperCase() + m.slice(1)
  }
}

/** "September 2026" for a month/year pair; just the year when the month is missing. */
export function formatFeePeriod(month: number | null | undefined, year: number | null | undefined): string {
  if (month && month >= 1 && month <= 12) return `${MONTH_NAMES[month - 1]} ${year ?? ''}`.trim()
  return `${year ?? ''}`
}

/** "Just now" / "5m ago" / "3h ago" / "Yesterday" / "12 Mar" / "12 Mar 2025" (Flutter formatRelativeTime). */
export function formatRelativeTime(input: string | number | Date | null | undefined): string {
  const d = input instanceof Date ? input : new Date(input ?? 0)
  if (Number.isNaN(d.getTime())) return ''
  const diffMin = Math.floor((Date.now() - d.getTime()) / 60000)
  if (diffMin < 1) return 'Just now'
  if (diffMin < 60) return `${diffMin}m ago`
  const h = Math.floor(diffMin / 60)
  if (h < 24) return `${h}h ago`
  const days = Math.floor(h / 24)
  if (days === 1) return 'Yesterday'
  const sameYear = d.getFullYear() === new Date().getFullYear()
  return new Intl.DateTimeFormat('en-IN', {
    timeZone: 'Asia/Kolkata',
    day: 'numeric',
    month: 'short',
    ...(sameYear ? {} : { year: 'numeric' }),
  }).format(d)
}
