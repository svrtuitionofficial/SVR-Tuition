/**
 * Batch capacity heatmap: pure schedule parsing / bucketing (port of Flutter lib/screens/admin/capacity_screen.dart).
 */

export const capacityDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'] as const
const dayKeys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']

/** `batches.capacity` default (schema: `capacity INTEGER DEFAULT 30`); also used for null / non-positive values. */
export const defaultBatchCapacity = 30

/** 'monday' / 'Mon' / 'TUE' → 0..6 (Mon = 0); anything else → null. */
export function parseScheduleDay(v: unknown): number | null {
  const s = v === null || v === undefined ? '' : String(v).trim().toLowerCase()
  if (s.length < 3) return null
  const i = dayKeys.indexOf(s.slice(0, 3))
  return i === -1 ? null : i
}

const timeRe = /(\d{1,2})(?::(\d{2}))?\s*(?:([ap])\.?\s*m\b\.?)?/gi

/**
 * Start hour (0..23) of a schedule time such as '16:00-17:30', '4:30 PM - 6 PM' or '4pm'. A bare number
 * without ':' or am/pm is not a time; unparseable → null (the "Unscheduled" row).
 */
export function parseScheduleStartHour(time: unknown): number | null {
  if (typeof time !== 'string') return null
  for (const m of time.matchAll(timeRe)) {
    const meridiem = m[3]?.toLowerCase()
    if (m[2] === undefined && meridiem === undefined) continue
    let h = parseInt(m[1], 10)
    if (m[2] !== undefined && parseInt(m[2], 10) > 59) return null
    if (meridiem !== undefined) {
      if (h < 1 || h > 12) return null
      h = (h % 12) + (meridiem === 'p' ? 12 : 0)
    }
    return h <= 23 ? h : null
  }
  return null
}

/** Row label: 16 → '4 PM', 0 → '12 AM', null → 'Unscheduled'. */
export function capacityHourLabel(h: number | null): string {
  if (h === null) return 'Unscheduled'
  return `${h % 12 === 0 ? 12 : h % 12} ${h < 12 ? 'AM' : 'PM'}`
}

export interface CapacityBatch {
  id: string
  name: string
  subject: string
  capacity: number
  enrolled: number
  /** Mon = 0 … Sun = 6, sorted, unique. */
  days: number[]
  /** Start hour bucket; null when the schedule time cannot be parsed. */
  hour: number | null
}

export function capacityFill(b: CapacityBatch): number {
  return b.enrolled / b.capacity
}

/** A `batches` row (`schedule` jsonb `{days: [...], time: '16:00-17:30'}`) plus its active enrollment count. */
export function capacityBatchFromRow(row: Record<string, unknown>, enrolled: number): CapacityBatch {
  const s = row.schedule
  const schedule = s && typeof s === 'object' && !Array.isArray(s) ? (s as Record<string, unknown>) : null
  const rawDays = schedule && Array.isArray(schedule.days) ? (schedule.days as unknown[]) : []
  const days = [...new Set(rawDays.map(parseScheduleDay).filter((d): d is number => d !== null))].sort((a, b) => a - b)
  const cap = typeof row.capacity === 'number' ? Math.trunc(row.capacity) : null
  return {
    id: typeof row.id === 'string' ? row.id : '',
    name: typeof row.name === 'string' ? row.name : '',
    subject: typeof row.subject === 'string' ? row.subject : '',
    capacity: cap === null || cap <= 0 ? defaultBatchCapacity : cap,
    enrolled,
    days,
    hour: schedule ? parseScheduleStartHour(schedule.time) : null,
  }
}

export interface CapacityTotals {
  enrolled: number
  capacity: number
  fill: number
}

/** Seats summed over a group of batches (a heatmap cell, the whole centre). */
export function capacityTotals(batches: Iterable<CapacityBatch>): CapacityTotals {
  let e = 0
  let c = 0
  for (const b of batches) {
    e += b.enrolled
    c += b.capacity
  }
  return { enrolled: e, capacity: c, fill: c === 0 ? 0 : e / c }
}

export function cellKey(hour: number | null, day: number): string {
  return `${hour === null ? 'x' : hour}|${day}`
}

export interface CapacityGrid {
  /** Hour rows ascending, then null ('Unscheduled') when any batch has days but no parseable time. */
  rows: Array<number | null>
  /** cellKey(hour, day) → batches meeting then. */
  cells: Map<string, CapacityBatch[]>
  /** Batches with no class days at all: they cannot sit in a day column. */
  unplaced: CapacityBatch[]
}

export function gridAt(grid: CapacityGrid, hour: number | null, day: number): CapacityBatch[] {
  return grid.cells.get(cellKey(hour, day)) ?? []
}

export function buildCapacityGrid(batches: CapacityBatch[]): CapacityGrid {
  const cells = new Map<string, CapacityBatch[]>()
  const unplaced: CapacityBatch[] = []
  const hours = new Set<number>()
  let hasUnscheduled = false
  for (const b of batches) {
    if (b.days.length === 0) {
      unplaced.push(b)
      continue
    }
    if (b.hour === null) hasUnscheduled = true
    else hours.add(b.hour)
    for (const d of b.days) {
      const k = cellKey(b.hour, d)
      const list = cells.get(k)
      if (list) list.push(b)
      else cells.set(k, [b])
    }
  }
  const rows: Array<number | null> = [...hours].sort((a, b) => a - b)
  if (hasUnscheduled) rows.push(null)
  return { rows, cells, unplaced }
}

/** 'Over 90% full' (fullest first) and 'Under 40% full' (emptiest first). */
export function rankCapacity(batches: CapacityBatch[]): { over: CapacityBatch[]; under: CapacityBatch[] } {
  return {
    over: batches.filter((b) => capacityFill(b) >= 0.9).sort((a, b) => capacityFill(b) - capacityFill(a)),
    under: batches.filter((b) => capacityFill(b) < 0.4).sort((a, b) => capacityFill(a) - capacityFill(b)),
  }
}

/** Heat tone by fill: blue (<40 %), emerald, amber (≥75 %), red (≥90 %). */
export type CapacityTone = 'red' | 'amber' | 'emerald' | 'blue'

export function capacityTone(fill: number): CapacityTone {
  return fill >= 0.9 ? 'red' : fill >= 0.75 ? 'amber' : fill >= 0.4 ? 'emerald' : 'blue'
}

export function formatPct(f: number): string {
  return `${Math.round(f * 100)}%`
}
