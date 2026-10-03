/**
 * Batch schedule time parsing for the tutor "Today" timeline.
 * Port of `screens/tutor/dashboard_screen.dart` (parseScheduleSlot / orderBySchedule / classStates),
 * mirrored by test/tutor_day_timeline_test.dart in the Flutter app.
 */

/** Minutes since midnight; `end` is null when the schedule names only a start. */
export type ScheduleSlot = { start: number; end: number | null }

export type ClassState = 'done' | 'now' | 'next' | 'later' | 'tbd'

// A clock time: "5", "5:30", "17.00", optionally followed by am/pm ("5 PM", "4:30p.m.").
const CLOCK_RE = /(?<!\d)(\d{1,2})(?:[:.](\d{2}))?(?!\d)\s*(?:([ap])\.?m\b\.?)?/gi

/**
 * Parses a batch schedule `time` ('5:00 PM', '17:00', '5-6 PM', '4:30 PM - 5:30 PM'). A meridiem written once
 * applies to both ends ('5-6 PM', '11-1 PM' = 11 am to 1 pm). Bare numbers with neither a colon nor am/pm
 * ('Time TBD', '5-6') are too ambiguous to place on a timeline and return null.
 */
export function parseScheduleSlot(text: string): ScheduleSlot | null {
  const ms = Array.from(text.matchAll(CLOCK_RE)).slice(0, 2)
  if (ms.length === 0 || !ms.some((m) => m[2] != null || m[3] != null)) return null
  const merOf = (m: RegExpMatchArray): number | null => (m[3] == null ? null : m[3].toLowerCase() === 'p' ? 12 : 0)
  const minutes = (m: RegExpMatchArray, mer: number | null): number | null => {
    const h = Number(m[1])
    const min = m[2] == null ? 0 : Number(m[2])
    if (min > 59) return null
    if (mer == null) return h > 23 ? null : h * 60 + min
    return h < 1 || h > 12 ? null : ((h % 12) + mer) * 60 + min
  }
  const a = merOf(ms[0])
  const b = ms.length > 1 ? merOf(ms[1]) : null
  let start = minutes(ms[0], a ?? b)
  if (start == null) return null
  if (ms.length === 1) return { start, end: null }
  let end = minutes(ms[1], b ?? a)
  if (end == null) return null
  // The borrowed meridiem was wrong when it puts the class backwards ('11-1 PM', '11 AM - 1').
  if (end <= start && a == null && b != null && start >= 720) start -= 720
  if (end <= start && b == null && a != null && end < 720) end += 720
  return { start, end: end > start ? end : null }
}

/** Stable order by start time; unparseable times keep their relative order at the end. */
export function orderBySchedule<T>(items: T[], timeOf: (item: T) => string): Array<{ item: T; slot: ScheduleSlot | null }> {
  const rows = items.map((item, index) => ({ item, slot: parseScheduleSlot(timeOf(item)), index }))
  rows.sort((x, y) => {
    if (x.slot == null && y.slot == null) return x.index - y.index
    if (x.slot == null) return 1
    if (y.slot == null) return -1
    return x.slot.start - y.slot.start || x.index - y.index
  })
  return rows.map(({ item, slot }) => ({ item, slot }))
}

/** A class without an end time runs `defaultMinutes`. Only the first upcoming class is "next". */
export function classStates(sortedSlots: Array<ScheduleSlot | null>, nowMinutes: number, defaultMinutes = 60): ClassState[] {
  let nextTaken = false
  const out: ClassState[] = []
  for (const s of sortedSlots) {
    if (s == null) {
      out.push('tbd')
    } else if (nowMinutes >= (s.end ?? s.start + defaultMinutes)) {
      out.push('done')
    } else if (nowMinutes >= s.start) {
      out.push('now')
    } else {
      out.push(nextTaken ? 'later' : 'next')
      nextTaken = true
    }
  }
  return out
}
