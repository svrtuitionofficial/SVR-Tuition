/**
 * Comprehensive Date & Calendar Utility for Asia/Kolkata (IST) Timezone Semantics.
 * 
 * Used across Student, Tutor, Parent, and Admin dashboards, attendance systems,
 * tuition timings, homework deadlines, test schedules, and database queries.
 */

export const IST_TIMEZONE = 'Asia/Kolkata'
const ISO_DATE_REGEX = /^\d{4}-\d{2}-\d{2}$/

/**
 * Helper to ensure a safe Date object.
 * Returns null if the input cannot be parsed into a valid Date.
 */
function toDate(input?: Date | string | number | null): Date | null {
  if (input === null || input === undefined || input === '') {
    return new Date()
  }

  if (input instanceof Date) {
    return Number.isNaN(input.getTime()) ? null : input
  }

  if (typeof input === 'string') {
    // If it is already a pure YYYY-MM-DD calendar date string,
    // construct with T12:00:00Z (midday UTC) to avoid any edge boundary shifts across any timezone.
    if (ISO_DATE_REGEX.test(input)) {
      const parsed = new Date(`${input}T12:00:00.000Z`)
      return Number.isNaN(parsed.getTime()) ? null : parsed
    }
    const parsed = new Date(input)
    return Number.isNaN(parsed.getTime()) ? null : parsed
  }

  if (typeof input === 'number') {
    const parsed = new Date(input)
    return Number.isNaN(parsed.getTime()) ? null : parsed
  }

  return null
}

/**
 * Extracts numeric components of a date in the Asia/Kolkata (IST) timezone.
 */
export function getISTDateParts(dateInput?: Date | string | number | null): {
  year: number
  month: number // 1 to 12
  day: number
  hour: number // 0 to 23
  minute: number
  second: number
} {
  const d = toDate(dateInput) || new Date()
  
  const formatter = new Intl.DateTimeFormat('en-US', {
    timeZone: IST_TIMEZONE,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hour12: false,
  })

  const parts = formatter.formatToParts(d)
  const partMap: Record<string, string> = {}
  for (const part of parts) {
    if (part.type !== 'literal') {
      partMap[part.type] = part.value
    }
  }

  return {
    year: Number(partMap.year || d.getUTCFullYear()),
    month: Number(partMap.month || (d.getUTCMonth() + 1)),
    day: Number(partMap.day || d.getUTCDate()),
    hour: Number(partMap.hour === '24' ? '00' : partMap.hour || 0),
    minute: Number(partMap.minute || 0),
    second: Number(partMap.second || 0),
  }
}

/**
 * Formats any Date or timestamp into a YYYY-MM-DD calendar date string in IST.
 * Returns empty string if the date is invalid.
 */
export function formatDateIST(dateInput?: Date | string | number | null): string {
  if (typeof dateInput === 'string' && ISO_DATE_REGEX.test(dateInput.trim())) {
    return dateInput.trim()
  }

  const d = toDate(dateInput)
  if (!d) return ''

  const { year, month, day } = getISTDateParts(d)
  return `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`
}

/**
 * Alias for formatDateIST.
 */
export function getCalendarDateIST(dateInput?: Date | string | number | null): string {
  return formatDateIST(dateInput)
}

/**
 * Returns today's calendar date in Asia/Kolkata (IST) timezone formatted as YYYY-MM-DD.
 */
export function getTodayIST(): string {
  return formatDateIST(new Date())
}

/**
 * Returns yesterday's date in IST formatted as YYYY-MM-DD.
 */
export function getYesterdayIST(baseDate?: Date | string | number | null): string {
  return addDaysIST(-1, baseDate)
}

/**
 * Returns tomorrow's date in IST formatted as YYYY-MM-DD.
 */
export function getTomorrowIST(baseDate?: Date | string | number | null): string {
  return addDaysIST(1, baseDate)
}

/**
 * Returns the date `days` ago in IST formatted as YYYY-MM-DD.
 */
export function getDaysAgoIST(days: number, baseDate?: Date | string | number | null): string {
  return addDaysIST(-days, baseDate)
}

/**
 * Adds (or subtracts) days relative to a base date in IST and returns YYYY-MM-DD.
 */
export function addDaysIST(days: number, baseDate?: Date | string | number | null): string {
  const d = toDate(baseDate) || new Date()
  // 1 day = 86400000 ms
  const shifted = new Date(d.getTime() + days * 86400000)
  return formatDateIST(shifted)
}

/**
 * Returns the start of the week (Monday) in IST as YYYY-MM-DD.
 */
export function getStartOfWeekIST(baseDate?: Date | string | number | null): string {
  const d = toDate(baseDate) || new Date()
  const { year, month, day } = getISTDateParts(d)
  
  // Construct noon UTC Date for the day to avoid boundary shifts
  const istDate = new Date(Date.UTC(year, month - 1, day, 12, 0, 0))
  const dayOfWeek = istDate.getUTCDay() // 0 is Sunday, 1 is Monday ...
  const diffToMonday = dayOfWeek === 0 ? -6 : 1 - dayOfWeek

  const monday = new Date(istDate.getTime() + diffToMonday * 86400000)
  return formatDateIST(monday)
}

/**
 * Returns the start of the month (1st of month) in IST as YYYY-MM-DD.
 */
export function getStartOfMonthIST(baseDate?: Date | string | number | null): string {
  const d = toDate(baseDate) || new Date()
  const { year, month } = getISTDateParts(d)
  return `${year}-${String(month).padStart(2, '0')}-01`
}

/**
 * Returns the last day of the month in IST as YYYY-MM-DD.
 */
export function getEndOfMonthIST(baseDate?: Date | string | number | null): string {
  const d = toDate(baseDate) || new Date()
  const { year, month } = getISTDateParts(d)
  // Day 0 of next month is the last day of the current month
  const lastDay = new Date(year, month, 0).getDate()
  return `${year}-${String(month).padStart(2, '0')}-${String(lastDay).padStart(2, '0')}`
}

/**
 * Formats a Date/timestamp into a localized human-readable string in Asia/Kolkata.
 * Example outputs: "Saturday, 29 Aug 2026", "29 Aug 2026", etc.
 */
export function formatDisplayDateIST(
  dateInput?: Date | string | number | null,
  options: Intl.DateTimeFormatOptions = {
    day: 'numeric',
    month: 'short',
    year: 'numeric',
  }
): string {
  const d = toDate(dateInput)
  if (!d) return ''

  return new Intl.DateTimeFormat('en-IN', {
    timeZone: IST_TIMEZONE,
    ...options,
  }).format(d)
}

/**
 * Validates whether a string is in valid YYYY-MM-DD calendar format.
 */
export function isValidDateString(value: unknown): value is string {
  if (typeof value !== 'string') return false
  if (!ISO_DATE_REGEX.test(value)) return false

  const [y, m, d] = value.split('-').map(Number)
  if (m < 1 || m > 12) return false
  if (d < 1 || d > 31) return false

  const date = new Date(Date.UTC(y, m - 1, d))
  return (
    date.getUTCFullYear() === y &&
    date.getUTCMonth() === m - 1 &&
    date.getUTCDate() === d
  )
}

/**
 * Normalises a payment collection date. Accepts `YYYY-MM-DD` (pinned to noon IST so the stored day
 * cannot drift across a timezone boundary) or a full ISO timestamp, which is what the mobile apps
 * send. Returns null when the value is missing, unparseable or in the future.
 */
export function parsePaidAt(raw: unknown): string | null {
  const input = typeof raw === 'string' ? raw.trim() : ''
  if (!input) return null

  const date = ISO_DATE_REGEX.test(input) ? new Date(`${input}T12:00:00+05:30`) : new Date(input)
  if (Number.isNaN(date.getTime()) || date.getTime() > Date.now()) return null

  return date.toISOString()
}
