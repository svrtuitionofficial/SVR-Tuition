import { describe, expect, it } from 'vitest'
import {
  buildCapacityGrid,
  capacityBatchFromRow,
  capacityHourLabel,
  capacityTotals,
  gridAt,
  parseScheduleDay,
  parseScheduleStartHour,
  rankCapacity,
} from '@/lib/batch-capacity'

function b(id: string, opts: { schedule?: unknown; capacity?: number | null; enrolled?: number } = {}) {
  const { schedule, capacity = 30, enrolled = 0 } = opts
  return capacityBatchFromRow({ id, name: id, subject: 'Maths', capacity, schedule }, enrolled)
}

describe('batch capacity', () => {
  it('parses days in any common spelling', () => {
    expect(['monday', 'Mon', 'TUE', ' sunday ', 'wed.'].map(parseScheduleDay)).toEqual([0, 0, 1, 6, 2])
    expect(parseScheduleDay('xyz')).toBeNull()
    expect(parseScheduleDay('mo')).toBeNull()
    expect(parseScheduleDay(null)).toBeNull()
  })

  it('parses the start hour of a schedule time', () => {
    expect(parseScheduleStartHour('16:00-17:30')).toBe(16)
    expect(parseScheduleStartHour('7:30 - 9:00')).toBe(7)
    expect(parseScheduleStartHour('4:30 PM - 6 PM')).toBe(16)
    expect(parseScheduleStartHour('4pm')).toBe(16)
    expect(parseScheduleStartHour('12 am')).toBe(0)
    expect(parseScheduleStartHour('12:15 p.m.')).toBe(12)
    expect(parseScheduleStartHour('Batch 2 at 18:00')).toBe(18)
    expect(parseScheduleStartHour('evening')).toBeNull()
    expect(parseScheduleStartHour('25:00')).toBeNull()
    expect(parseScheduleStartHour('')).toBeNull()
    expect(parseScheduleStartHour(42)).toBeNull()
  })

  it('hour labels', () => {
    expect([0, 9, 12, 16, null].map(capacityHourLabel)).toEqual(['12 AM', '9 AM', '12 PM', '4 PM', 'Unscheduled'])
  })

  it('capacity defaults to 30 when missing or non-positive', () => {
    expect(b('a', { capacity: null }).capacity).toBe(30)
    expect(b('a', { capacity: 0 }).capacity).toBe(30)
    expect(b('a', { capacity: 12 }).capacity).toBe(12)
  })

  it('buckets batches by hour x weekday, Unscheduled last, no-day batches aside', () => {
    const batches = [
      b('a', { schedule: { days: ['monday', 'wednesday'], time: '16:00-17:30' }, enrolled: 27 }),
      b('b', { schedule: { days: ['monday'], time: '16:45-18:00' }, capacity: 20, enrolled: 5 }),
      b('c', { schedule: { days: ['friday'], time: '7:00-8:00' }, enrolled: 3 }),
      b('d', { schedule: { days: ['saturday'], time: 'after school' }, enrolled: 10 }),
      b('e', { schedule: { days: [], time: '' }, enrolled: 1 }),
      b('f', { enrolled: 2 }),
    ]
    const g = buildCapacityGrid(batches)
    expect(g.rows).toEqual([7, 16, null])
    expect(gridAt(g, 16, 0).map((x) => x.id)).toEqual(['a', 'b'])
    expect(gridAt(g, 16, 2).map((x) => x.id)).toEqual(['a'])
    expect(gridAt(g, 7, 4).map((x) => x.id)).toEqual(['c'])
    expect(gridAt(g, null, 5).map((x) => x.id)).toEqual(['d'])
    expect(gridAt(g, 16, 6)).toEqual([])
    expect(g.unplaced.map((x) => x.id)).toEqual(['e', 'f'])
    const t = capacityTotals(gridAt(g, 16, 0))
    expect([t.enrolled, t.capacity]).toEqual([32, 50])
    expect(t.fill).toBeCloseTo(0.64, 9)
    expect(capacityTotals([]).fill).toBe(0)
  })

  it('ranks over 90% (fullest first) and under 40% (emptiest first)', () => {
    const r = rankCapacity([b('full', { enrolled: 30 }), b('over', { enrolled: 33 }), b('mid', { enrolled: 15 }), b('low', { enrolled: 11 }), b('empty')])
    expect(r.over.map((x) => x.id)).toEqual(['over', 'full'])
    expect(r.under.map((x) => x.id)).toEqual(['empty', 'low'])
  })
})
