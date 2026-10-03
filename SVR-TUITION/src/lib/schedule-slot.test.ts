import { describe, expect, it } from 'vitest'
import { classStates, orderBySchedule, parseScheduleSlot } from './schedule-slot'

// Mirrors the Flutter test/tutor_day_timeline_test.dart cases.
const m = (h: number, min = 0) => h * 60 + min

describe('parseScheduleSlot', () => {
  it('parses schedule times to minutes since midnight', () => {
    expect(parseScheduleSlot('5:00 PM')).toEqual({ start: m(17), end: null })
    expect(parseScheduleSlot('17:00')).toEqual({ start: m(17), end: null })
    expect(parseScheduleSlot('5-6 PM')).toEqual({ start: m(17), end: m(18) })
    expect(parseScheduleSlot('4:30 PM - 5:30 PM')).toEqual({ start: m(16, 30), end: m(17, 30) })
    expect(parseScheduleSlot('6:00 AM – 7:30 AM')).toEqual({ start: m(6), end: m(7, 30) })
    expect(parseScheduleSlot('11-1 PM')).toEqual({ start: m(11), end: m(13) })
    expect(parseScheduleSlot('11 AM - 1')).toEqual({ start: m(11), end: m(13) })
    expect(parseScheduleSlot('12 AM')).toEqual({ start: 0, end: null })
    expect(parseScheduleSlot('7.15 p.m.')).toEqual({ start: m(19, 15), end: null })
  })

  it('returns null for unparseable times', () => {
    for (const s of ['Time TBD', '', 'Evenings', '5-6', '13 PM', '25:00', '5:75 PM']) {
      expect(parseScheduleSlot(s), s).toBeNull()
    }
  })
})

describe('orderBySchedule', () => {
  it('sorts by start time, TBD last in original order', () => {
    const order = orderBySchedule(['TBD-a', '5:00 PM', 'TBD-b', '7:30 AM', '17:30'], (s) => s).map((r) => r.item)
    expect(order).toEqual(['7:30 AM', '5:00 PM', '17:30', 'TBD-a', 'TBD-b'])
  })
})

describe('classStates', () => {
  const slots = [
    { start: m(9), end: m(10) },
    { start: m(16), end: null },
    { start: m(17), end: m(18) },
    { start: m(19), end: null },
    null,
  ]
  it('follows IST now; only the first upcoming class is next', () => {
    expect(classStates(slots, m(16, 30))).toEqual(['done', 'now', 'next', 'later', 'tbd'])
    expect(classStates(slots, m(17))).toEqual(['done', 'done', 'now', 'next', 'tbd'])
    expect(classStates(slots, m(23))).toEqual(['done', 'done', 'done', 'done', 'tbd'])
  })
})
