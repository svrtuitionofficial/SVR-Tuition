import { describe, expect, it } from 'vitest'
import { formatTimeDisplay, formatTimeRange, MORNING_PRESETS, EVENING_PRESETS } from './timings'

describe('timings utilities', () => {
  it('formats 24-hour time to 12-hour AM/PM display', () => {
    expect(formatTimeDisplay('06:00')).toBe('6:00 AM')
    expect(formatTimeDisplay('06:30')).toBe('6:30 AM')
    expect(formatTimeDisplay('12:00')).toBe('12:00 PM')
    expect(formatTimeDisplay('17:30')).toBe('5:30 PM')
    expect(formatTimeDisplay('20:30')).toBe('8:30 PM')
    expect(formatTimeDisplay('00:00')).toBe('12:00 AM')
    expect(formatTimeDisplay(null)).toBe('--:--')
  })

  it('formats time range cleanly', () => {
    expect(formatTimeRange('06:00', '08:00')).toBe('6:00 AM – 8:00 AM')
    expect(formatTimeRange('17:30', '20:30')).toBe('5:30 PM – 8:30 PM')
    expect(formatTimeRange(null, null, 'No class')).toBe('No class')
  })

  it('contains valid presets', () => {
    expect(MORNING_PRESETS.length).toBeGreaterThan(0)
    expect(EVENING_PRESETS.length).toBeGreaterThan(0)
    expect(MORNING_PRESETS[0].startTime).toBe('06:00')
    expect(EVENING_PRESETS[0].startTime).toBe('17:00')
  })
})
