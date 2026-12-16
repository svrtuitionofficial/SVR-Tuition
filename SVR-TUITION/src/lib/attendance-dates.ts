import { isValidDateString } from './date-utils'

export function attendanceDateRange(
  start: string,
  end: string,
  today: string,
  options?: { skipSundays?: boolean }
): string[] {
  if (!isValidDateString(start) || !isValidDateString(end) || end < start || end > today) {
    throw new Error('Choose valid dates up to today, with the end on or after the start.')
  }
  const dates: string[] = []
  const cursor = new Date(`${start}T00:00:00Z`)
  while (cursor.toISOString().slice(0, 10) <= end) {
    const iso = cursor.toISOString().slice(0, 10)
    if (!options?.skipSundays || cursor.getUTCDay() !== 0) {
      dates.push(iso)
    }
    if (dates.length > 31) throw new Error('Select at most 31 days per save.')
    cursor.setUTCDate(cursor.getUTCDate() + 1)
  }
  if (dates.length === 0) {
    throw new Error('All dates in that range were Sundays.')
  }
  return dates
}
