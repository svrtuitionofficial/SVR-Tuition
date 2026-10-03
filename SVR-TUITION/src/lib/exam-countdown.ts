/**
 * Exam timetable countdown (port of `screens/student/exams_screen.dart#_countdown`).
 * Both inputs are `YYYY-MM-DD` calendar dates (exam_date, today in IST) so the label is a whole-day
 * difference, not "23 hours left" at 1 am.
 */

export type ExamCountdown = { label: string; tone: 'today' | 'tomorrow' | 'soon' | 'later' }

function dayMs(ymd: string): number {
  const t = new Date(`${ymd}T00:00:00Z`).getTime()
  return Number.isNaN(t) ? Date.now() : t
}

export function examCountdown(examDate: string, today: string): ExamCountdown {
  const diff = Math.round((dayMs(examDate) - dayMs(today)) / 86400000)
  if (diff <= 0) return { label: 'Today!', tone: 'today' }
  if (diff === 1) return { label: 'Tomorrow', tone: 'tomorrow' }
  return { label: `${diff} days left`, tone: diff <= 3 ? 'soon' : 'later' }
}

/** "17:30" / "17:30:00" → "05:30 PM"; falls back to the raw text when it is not a clock time. */
export function formatTime12h(time: string | null | undefined): string {
  if (!time) return ''
  const parts = time.split(':')
  const h = Number(parts[0])
  if (!Number.isFinite(h)) return time
  const m = parts.length > 1 ? Number(parts[1]) : 0
  const suffix = h >= 12 ? 'PM' : 'AM'
  const hour12 = h % 12 === 0 ? 12 : h % 12
  return `${String(hour12).padStart(2, '0')}:${String(Number.isFinite(m) ? m : 0).padStart(2, '0')} ${suffix}`
}

/** Student attendance summary: rate counts late as attended; no sessions = 0 (not 100). */
export function attendanceRate(stats: { total: number; present: number; late: number }): number {
  return stats.total === 0 ? 0 : Math.round(((stats.present + stats.late) / stats.total) * 100)
}
