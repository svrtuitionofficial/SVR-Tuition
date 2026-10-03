import { describe, expect, it } from 'vitest'
import { attendanceRate, examCountdown, formatTime12h } from './exam-countdown'

describe('examCountdown', () => {
  it('labels today, tomorrow, soon and later from calendar dates', () => {
    expect(examCountdown('2026-03-14', '2026-03-14')).toEqual({ label: 'Today!', tone: 'today' })
    expect(examCountdown('2026-03-13', '2026-03-14').label).toBe('Today!')
    expect(examCountdown('2026-03-15', '2026-03-14')).toEqual({ label: 'Tomorrow', tone: 'tomorrow' })
    expect(examCountdown('2026-03-17', '2026-03-14')).toEqual({ label: '3 days left', tone: 'soon' })
    expect(examCountdown('2026-03-24', '2026-03-14')).toEqual({ label: '10 days left', tone: 'later' })
  })
})

describe('formatTime12h', () => {
  it('formats 24h clock strings', () => {
    expect(formatTime12h('17:30')).toBe('05:30 PM')
    expect(formatTime12h('00:05:00')).toBe('12:05 AM')
    expect(formatTime12h('12:00')).toBe('12:00 PM')
    expect(formatTime12h('')).toBe('')
    expect(formatTime12h('Evening')).toBe('Evening')
  })
})

describe('attendanceRate', () => {
  it('counts late as attended and reports 0 with no sessions', () => {
    expect(attendanceRate({ total: 0, present: 0, late: 0 })).toBe(0)
    expect(attendanceRate({ total: 4, present: 2, late: 1 })).toBe(75)
  })
})
