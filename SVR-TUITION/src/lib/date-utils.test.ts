import { describe, expect, it } from 'vitest'
import {
  parsePaidAt,
  formatDateIST,
  getTodayIST,
  getYesterdayIST,
  getTomorrowIST,
  getDaysAgoIST,
  getStartOfMonthIST,
  getEndOfMonthIST,
  getStartOfWeekIST,
  getISTDateParts,
  formatDisplayDateIST,
  isValidDateString,
  IST_TIMEZONE,
} from './date-utils'

describe('IST Date Utilities (P1-1)', () => {
  it('correctly maps UTC late-evening timestamp to next day in IST', () => {
    // 2026-08-29 at 20:00:00 UTC is 2026-08-30 01:30:00 AM IST (+05:30)
    const lateUtc = new Date('2026-08-29T20:00:00.000Z')
    expect(formatDateIST(lateUtc)).toBe('2026-08-30')

    const parts = getISTDateParts(lateUtc)
    expect(parts.year).toBe(2026)
    expect(parts.month).toBe(8)
    expect(parts.day).toBe(30)
    expect(parts.hour).toBe(1)
    expect(parts.minute).toBe(30)
  })

  it('correctly maps UTC early-morning timestamp to current day in IST', () => {
    // 2026-08-29 at 01:00:00 UTC is 2026-08-29 06:30:00 AM IST
    const earlyUtc = new Date('2026-08-29T01:00:00.000Z')
    expect(formatDateIST(earlyUtc)).toBe('2026-08-29')
  })

  it('preserves clean YYYY-MM-DD input without shift', () => {
    expect(formatDateIST('2026-08-29')).toBe('2026-08-29')
    expect(formatDateIST('2026-01-01')).toBe('2026-01-01')
  })

  it('returns valid today IST string', () => {
    const today = getTodayIST()
    expect(today).toMatch(/^\d{4}-\d{2}-\d{2}$/)
    expect(isValidDateString(today)).toBe(true)
  })

  it('calculates yesterday, tomorrow, and days ago accurately', () => {
    const base = new Date('2026-08-15T12:00:00.000Z') // Independence Day in IST
    expect(getYesterdayIST(base)).toBe('2026-08-14')
    expect(getTomorrowIST(base)).toBe('2026-08-16')
    expect(getDaysAgoIST(10, base)).toBe('2026-08-05')
    expect(getDaysAgoIST(30, base)).toBe('2026-07-16')
  })

  it('calculates month boundaries correctly', () => {
    const august = new Date('2026-08-15T12:00:00.000Z')
    expect(getStartOfMonthIST(august)).toBe('2026-08-01')
    expect(getEndOfMonthIST(august)).toBe('2026-08-31')

    const februaryLeap = new Date('2024-02-10T12:00:00.000Z')
    expect(getStartOfMonthIST(februaryLeap)).toBe('2024-02-01')
    expect(getEndOfMonthIST(februaryLeap)).toBe('2024-02-29')

    const februaryNonLeap = new Date('2025-02-10T12:00:00.000Z')
    expect(getEndOfMonthIST(februaryNonLeap)).toBe('2025-02-28')
  })

  it('calculates start of week (Monday) correctly', () => {
    // 2026-08-29 is a Saturday
    const saturday = new Date('2026-08-29T12:00:00.000Z')
    expect(getStartOfWeekIST(saturday)).toBe('2026-08-24') // Monday

    // 2026-08-30 is a Sunday
    const sunday = new Date('2026-08-30T12:00:00.000Z')
    expect(getStartOfWeekIST(sunday)).toBe('2026-08-24') // Monday

    // 2026-08-24 is already Monday
    const monday = new Date('2026-08-24T12:00:00.000Z')
    expect(getStartOfWeekIST(monday)).toBe('2026-08-24')
  })

  it('formats display dates in en-IN / IST', () => {
    const d = new Date('2026-08-29T12:00:00.000Z')
    const display = formatDisplayDateIST(d, { day: 'numeric', month: 'short', year: 'numeric' })
    expect(display).toMatch(/29.*Aug.*2026/)
  })

  it('validates date strings reliably', () => {
    expect(isValidDateString('2026-08-29')).toBe(true)
    expect(isValidDateString('2024-02-29')).toBe(true)
    expect(isValidDateString('2025-02-29')).toBe(false) // Not a leap year
    expect(isValidDateString('invalid')).toBe(false)
    expect(isValidDateString('')).toBe(false)
    expect(isValidDateString(null)).toBe(false)
  })

  it('parses a payment date from YYYY-MM-DD or a full ISO timestamp', () => {
    // date-only is pinned to noon IST so the stored day cannot drift
    expect(parsePaidAt('2026-08-29')).toBe('2026-08-29T06:30:00.000Z')
    // full ISO (what the mobile apps send) is kept as-is
    expect(parsePaidAt('2026-08-29T09:10:11.000Z')).toBe('2026-08-29T09:10:11.000Z')
    expect(parsePaidAt('')).toBeNull()
    expect(parsePaidAt('not-a-date')).toBeNull()
    expect(parsePaidAt(null)).toBeNull()
    expect(parsePaidAt(new Date(Date.now() + 86_400_000).toISOString())).toBeNull() // future
  })
})
