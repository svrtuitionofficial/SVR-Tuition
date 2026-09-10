import { TuitionTiming, Batch } from './database'

export interface TimingPreset {
  label: string
  startTime: string
  endTime: string
}

export const MORNING_PRESETS: TimingPreset[] = [
  { label: '06:00 AM – 08:00 AM', startTime: '06:00', endTime: '08:00' },
  { label: '06:30 AM – 08:30 AM', startTime: '06:30', endTime: '08:30' },
  { label: '07:00 AM – 08:30 AM', startTime: '07:00', endTime: '08:30' },
  { label: '07:00 AM – 09:00 AM', startTime: '07:00', endTime: '09:00' },
]

export const EVENING_PRESETS: TimingPreset[] = [
  { label: '05:00 PM – 07:00 PM', startTime: '17:00', endTime: '19:00' },
  { label: '05:30 PM – 08:30 PM', startTime: '17:30', endTime: '20:30' },
  { label: '06:00 PM – 08:30 PM', startTime: '18:00', endTime: '20:30' },
  { label: '06:30 PM – 09:00 PM', startTime: '18:30', endTime: '21:00' },
]

export interface BatchOption {
  id: string
  name: string
  subject: string
  student_count?: number
}

export interface DayTimingData {
  date: string // YYYY-MM-DD
  dayNumber: number
  dayName: string
  isToday: boolean
  isPast: boolean
  isWeekend: boolean
  timing?: TuitionTiming | null
}

export function formatTimeDisplay(timeStr: string | null | undefined): string {
  if (!timeStr) return '--:--'
  const match = timeStr.match(/^(\d{1,2}):(\d{2})/)
  if (!match) return timeStr

  let hour = parseInt(match[1], 10)
  const minute = match[2]
  const period = hour >= 12 ? 'PM' : 'AM'

  if (hour === 0) {
    hour = 12
  } else if (hour > 12) {
    hour -= 12
  }

  return `${hour}:${minute} ${period}`
}

export function formatTimeRange(
  startTime: string | null | undefined,
  endTime: string | null | undefined,
  fallback = 'Not scheduled'
): string {
  if (!startTime) return fallback
  if (!endTime) return formatTimeDisplay(startTime)
  return `${formatTimeDisplay(startTime)} – ${formatTimeDisplay(endTime)}`
}
