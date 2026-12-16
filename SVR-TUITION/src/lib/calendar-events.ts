import { formatDateIST } from '@/lib/date-utils'

export interface CalendarEventItem {
  id: string
  title: string
  description?: string
  start: string
  end?: string
  location?: string
  category?: string
}

interface TimeParts {
  hour: number
  minute: number
}

interface BatchScheduleLike {
  id: string
  name: string
  subject?: string | null
  schedule: unknown
}

interface BuildBatchScheduleOptions {
  daysAhead?: number
  defaultDurationMinutes?: number
  category?: string
}

const WEEKDAY_INDEX: Record<string, number> = {
  sunday: 0,
  monday: 1,
  tuesday: 2,
  wednesday: 3,
  thursday: 4,
  friday: 5,
  saturday: 6,
}

function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value))
}

function parseTime(text: string | undefined | null): TimeParts | null {
  if (!text) return null

  const match = text.match(/(\d{1,2}):(\d{2})/)
  if (!match) return null

  const hour = clamp(parseInt(match[1], 10), 0, 23)
  const minute = clamp(parseInt(match[2], 10), 0, 59)

  return { hour, minute }
}

function parseTimeRange(text: string | undefined | null): { start: TimeParts; end: TimeParts | null } | null {
  if (!text) return null

  const matches = [...text.matchAll(/(\d{1,2}):(\d{2})/g)]
  if (matches.length === 0) return null

  const start = {
    hour: clamp(parseInt(matches[0][1], 10), 0, 23),
    minute: clamp(parseInt(matches[0][2], 10), 0, 59),
  }

  const end = matches.length > 1
    ? {
        hour: clamp(parseInt(matches[1][1], 10), 0, 23),
        minute: clamp(parseInt(matches[1][2], 10), 0, 59),
      }
    : null

  return { start, end }
}

function isScheduleObject(value: unknown): value is { days?: unknown; time?: unknown } {
  return typeof value === 'object' && value !== null
}

export function addMinutes(dateIso: string, minutes: number): string {
  const date = new Date(dateIso)
  if (Number.isNaN(date.getTime())) return dateIso
  return new Date(date.getTime() + minutes * 60 * 1000).toISOString()
}

export function combineDateAndTime(dateInput: string, timeInput?: string | null, fallbackTime = '09:00'): string {
  const date = new Date(dateInput)
  if (Number.isNaN(date.getTime())) return new Date().toISOString()

  const time = parseTime(timeInput) || parseTime(fallbackTime) || { hour: 9, minute: 0 }
  date.setHours(time.hour, time.minute, 0, 0)

  return date.toISOString()
}

export function buildBatchScheduleEvents(
  batches: BatchScheduleLike[],
  options: BuildBatchScheduleOptions = {}
): CalendarEventItem[] {
  const daysAhead = options.daysAhead ?? 30
  const defaultDurationMinutes = options.defaultDurationMinutes ?? 90
  const category = options.category ?? 'Class'

  const startDate = new Date()
  startDate.setHours(0, 0, 0, 0)

  const events: CalendarEventItem[] = []

  for (const batch of batches) {
    if (!isScheduleObject(batch.schedule)) continue

    const daysValue = Array.isArray(batch.schedule.days) ? batch.schedule.days : []
    const dayIndexes = daysValue
      .map((day) => WEEKDAY_INDEX[String(day).toLowerCase()])
      .filter((day): day is number => Number.isInteger(day) && day >= 0 && day <= 6)

    if (dayIndexes.length === 0) continue

    const parsedRange = parseTimeRange(typeof batch.schedule.time === 'string' ? batch.schedule.time : undefined)
    const startTime = parsedRange?.start || { hour: 9, minute: 0 }

    for (let offset = 0; offset < daysAhead; offset += 1) {
      const dayDate = new Date(startDate)
      dayDate.setDate(startDate.getDate() + offset)

      if (!dayIndexes.includes(dayDate.getDay())) continue

      const eventStartDate = new Date(dayDate)
      eventStartDate.setHours(startTime.hour, startTime.minute, 0, 0)

      const eventEndDate = new Date(dayDate)
      if (parsedRange?.end) {
        eventEndDate.setHours(parsedRange.end.hour, parsedRange.end.minute, 0, 0)
      } else {
        eventEndDate.setTime(eventStartDate.getTime() + defaultDurationMinutes * 60 * 1000)
      }

      const dateKey = formatDateIST(dayDate)
      events.push({
        id: `batch-${batch.id}-${dateKey}`,
        title: `${batch.name} Class`,
        description: batch.subject || undefined,
        start: eventStartDate.toISOString(),
        end: eventEndDate.toISOString(),
        category,
      })
    }
  }

  return events.sort((a, b) => new Date(a.start).getTime() - new Date(b.start).getTime())
}

export function buildDailyTuitionTimingEvents(
  timings: Array<{
    id: string
    date: string
    morning_start_time?: string | null
    morning_end_time?: string | null
    morning_active?: boolean
    morning_subject?: string | null
    morning_notes?: string | null
    evening_start_time?: string | null
    evening_end_time?: string | null
    evening_active?: boolean
    evening_subject?: string | null
    evening_notes?: string | null
    is_holiday?: boolean
    holiday_reason?: string | null
    batch_name?: string | null
  }>
): CalendarEventItem[] {
  const events: CalendarEventItem[] = []

  for (const t of timings) {
    if (t.is_holiday) {
      const start = combineDateAndTime(t.date, '08:00')
      events.push({
        id: `holiday-${t.id || t.date}`,
        title: `🏖️ Holiday: ${t.holiday_reason || 'Tuition Closed'}`,
        description: t.batch_name ? `Batch: ${t.batch_name}` : 'Center-Wide Holiday',
        start,
        end: addMinutes(start, 60),
        category: 'Holiday',
      })
      continue
    }

    if (t.morning_active && t.morning_start_time) {
      const start = combineDateAndTime(t.date, t.morning_start_time)
      const end = t.morning_end_time
        ? combineDateAndTime(t.date, t.morning_end_time)
        : addMinutes(start, 120)

      events.push({
        id: `timing-morning-${t.id || t.date}`,
        title: `☀️ Morning Tuition: ${t.batch_name || 'All Batches'}`,
        description: [t.morning_subject, t.morning_notes].filter(Boolean).join(' · ') || undefined,
        start,
        end,
        category: 'Morning Tuition',
      })
    }

    if (t.evening_active && t.evening_start_time) {
      const start = combineDateAndTime(t.date, t.evening_start_time)
      const end = t.evening_end_time
        ? combineDateAndTime(t.date, t.evening_end_time)
        : addMinutes(start, 180)

      events.push({
        id: `timing-evening-${t.id || t.date}`,
        title: `🌙 Evening Tuition: ${t.batch_name || 'All Batches'}`,
        description: [t.evening_subject, t.evening_notes].filter(Boolean).join(' · ') || undefined,
        start,
        end,
        category: 'Evening Tuition',
      })
    }
  }

  return events.sort((a, b) => new Date(a.start).getTime() - new Date(b.start).getTime())
}

function toUtcIcsDate(dateIso: string): string {
  return new Date(dateIso).toISOString().replace(/[-:]/g, '').replace('.000', '')
}

function normalizeEnd(start: string, end?: string): string {
  if (end) return end

  const startDate = new Date(start)
  const fallbackEnd = new Date(startDate.getTime() + 60 * 60 * 1000)
  return fallbackEnd.toISOString()
}

function escapeIcs(value: string): string {
  return value
    .replace(/\\/g, '\\\\')
    .replace(/;/g, '\\;')
    .replace(/,/g, '\\,')
    .replace(/\n/g, '\\n')
}

export function buildIcs(events: CalendarEventItem[]): string {
  const lines = ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//SVR Tuition//Calendar//EN', 'CALSCALE:GREGORIAN']

  for (const event of events) {
    const uid = `${event.id}@svrtuition`
    const dtStart = toUtcIcsDate(event.start)
    const dtEnd = toUtcIcsDate(normalizeEnd(event.start, event.end))

    lines.push('BEGIN:VEVENT')
    lines.push(`UID:${uid}`)
    lines.push(`DTSTAMP:${toUtcIcsDate(new Date().toISOString())}`)
    lines.push(`DTSTART:${dtStart}`)
    lines.push(`DTEND:${dtEnd}`)
    lines.push(`SUMMARY:${escapeIcs(event.title)}`)

    if (event.description) {
      lines.push(`DESCRIPTION:${escapeIcs(event.description)}`)
    }

    if (event.location) {
      lines.push(`LOCATION:${escapeIcs(event.location)}`)
    }

    lines.push('END:VEVENT')
  }

  lines.push('END:VCALENDAR')
  return `${lines.join('\r\n')}\r\n`
}

export function downloadIcs(events: CalendarEventItem[], fileName: string): void {
  if (typeof window === 'undefined') return

  const content = buildIcs(events)
  const blob = new Blob([content], { type: 'text/calendar;charset=utf-8' })
  const url = URL.createObjectURL(blob)

  const anchor = document.createElement('a')
  anchor.href = url
  anchor.download = fileName.endsWith('.ics') ? fileName : `${fileName}.ics`
  document.body.appendChild(anchor)
  anchor.click()
  document.body.removeChild(anchor)

  URL.revokeObjectURL(url)
}

export function getGoogleCalendarLink(event: CalendarEventItem): string {
  const start = toUtcIcsDate(event.start)
  const end = toUtcIcsDate(normalizeEnd(event.start, event.end))

  const params = new URLSearchParams({
    action: 'TEMPLATE',
    text: event.title,
    dates: `${start}/${end}`,
    details: event.description || '',
    location: event.location || '',
  })

  return `https://calendar.google.com/calendar/render?${params.toString()}`
}
