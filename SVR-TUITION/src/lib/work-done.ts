import { addMinutes, type CalendarEventItem, combineDateAndTime } from '@/lib/calendar-events'
import { formatTimeRange } from '@/types/timings'

export type WorkDoneScope = 'batch' | 'student'

export type WorkDoneBulkMode = 'single' | 'weekdays' | 'mon-fri' | 'saturdays' | 'all-month'

export interface WorkDonePrivacyFlags {
  show_to_student: boolean
  show_subject: boolean
  show_timing: boolean
  show_topic: boolean
  show_portions: boolean
  show_pages: boolean
  show_tutor: boolean
  show_notes: boolean
}

export interface SharedWorkDoneEntry {
  id: string
  scope_type: WorkDoneScope
  batch_id: string | null
  batch_name: string | null
  student_id: string | null
  entry_date: string
  start_time: string | null
  end_time: string | null
  subject: string | null
  topic: string | null
  portions_completed: string | null
  pages_completed: string | null
  notes: string | null
  tutor_name: string | null
  updated_at: string
}

export interface WorkDoneDraft extends WorkDonePrivacyFlags {
  scope_type: WorkDoneScope
  batch_id: string | null
  student_id: string | null
  entry_date: string
  start_time: string
  end_time: string
  subject: string
  topic: string
  portions_completed: string
  pages_completed: string
  notes: string
  tutor_id: string | null
}

export interface WorkDonePrivacyFieldMeta {
  key: Exclude<keyof WorkDonePrivacyFlags, 'show_to_student'>
  label: string
  shortLabel: string
}

export const WORK_DONE_PRIVACY_FIELDS: readonly WorkDonePrivacyFieldMeta[] = [
  { key: 'show_subject', label: 'Subject', shortLabel: 'Subject' },
  { key: 'show_timing', label: 'Timing', shortLabel: 'Time' },
  { key: 'show_topic', label: 'Topic / Chapter', shortLabel: 'Topic' },
  { key: 'show_portions', label: 'Portions Completed', shortLabel: 'Portions' },
  { key: 'show_pages', label: 'Page Numbers', shortLabel: 'Pages' },
  { key: 'show_tutor', label: 'Tutor Name', shortLabel: 'Tutor' },
  { key: 'show_notes', label: 'Notes / Remarks', shortLabel: 'Notes' },
] as const

export const DEFAULT_WORK_DONE_PRIVACY: WorkDonePrivacyFlags = {
  show_to_student: false,
  show_subject: true,
  show_timing: true,
  show_topic: true,
  show_portions: true,
  show_pages: true,
  show_tutor: true,
  show_notes: false,
}

export const COMMON_SUBJECTS: readonly string[] = [
  'Mathematics',
  'Science',
  'Physics',
  'Chemistry',
  'Biology',
  'English',
  'Social Science',
  'Tamil',
  'Hindi',
  'Computer Science',
] as const

export const TOTAL_PRIVACY_FIELDS = WORK_DONE_PRIVACY_FIELDS.length

export function hasAnyVisibleField(flags: Omit<WorkDonePrivacyFlags, 'show_to_student'>): boolean {
  return WORK_DONE_PRIVACY_FIELDS.some(({ key }) => Boolean(flags[key]))
}

export function countVisibleFields(flags: Omit<WorkDonePrivacyFlags, 'show_to_student'>): number {
  return WORK_DONE_PRIVACY_FIELDS.reduce((count, { key }) => count + (flags[key] ? 1 : 0), 0)
}

export function validateWorkDoneDraft(draft: WorkDoneDraft): Record<string, string> {
  const errors: Record<string, string> = {}
  if (draft.scope_type === 'batch' && !draft.batch_id) {
    errors.batch_id = 'Select a batch'
  }
  if (draft.scope_type === 'student' && !draft.student_id) {
    errors.student_id = 'Select a student'
  }
  if (!/^\d{4}-\d{2}-\d{2}$/.test(draft.entry_date)) {
    errors.entry_date = 'Pick a valid date'
  }
  if (!draft.subject.trim()) {
    errors.subject = 'Subject is required'
  } else if (draft.subject.trim().length > 120) {
    errors.subject = 'Subject must be 120 characters or fewer'
  }
  const start = draft.start_time.trim()
  const end = draft.end_time.trim()
  if (start && !/^[0-2][0-9]:[0-5][0-9]$/.test(start)) {
    errors.start_time = 'Invalid start time'
  }
  if (end && !/^[0-2][0-9]:[0-5][0-9]$/.test(end)) {
    errors.end_time = 'Invalid end time'
  }
  if (start && end && end <= start) {
    errors.end_time = 'End time must be after start time'
  }
  if (draft.show_to_student && !hasAnyVisibleField(draft)) {
    errors.privacy = 'Select at least one field to share with students'
  }
  return errors
}

/**
 * Expands a bulk repeat choice into YYYY-MM-DD strings within the specified month (0-indexed month0).
 * selectedWeekdays uses JS Date.getDay() values (0 = Sun ... 6 = Sat).
 */
export function expandBulkDates(
  year: number,
  month0: number,
  anchorDate: string,
  bulkMode: WorkDoneBulkMode,
  selectedWeekdays: readonly number[] = []
): string[] {
  if (bulkMode === 'single') {
    return anchorDate ? [anchorDate] : []
  }

  const totalDays = new Date(Date.UTC(year, month0 + 1, 0)).getUTCDate()
  const weekdaySet = new Set(selectedWeekdays)
  const out: string[] = []
  const mm = String(month0 + 1).padStart(2, '0')

  for (let day = 1; day <= totalDays; day += 1) {
    const dow = new Date(Date.UTC(year, month0, day)).getUTCDay()
    const dd = String(day).padStart(2, '0')
    const dateStr = `${year}-${mm}-${dd}`

    if (bulkMode === 'all-month') {
      out.push(dateStr)
    } else if (bulkMode === 'mon-fri' && dow >= 1 && dow <= 5) {
      out.push(dateStr)
    } else if (bulkMode === 'saturdays' && dow === 6) {
      out.push(dateStr)
    } else if (bulkMode === 'weekdays' && weekdaySet.has(dow)) {
      out.push(dateStr)
    }
  }

  return out
}

export function formatWorkDoneTimeRange(startTime: string | null | undefined, endTime: string | null | undefined): string {
  if (!startTime) return ''
  return formatTimeRange(startTime, endTime, '')
}

/**
 * Builds a concise human-readable preview of what a student sees for an entry.
 * Only non-null (or checked) fields are included.
 */
export function formatWorkDoneSummary(entry: {
  subject?: string | null
  start_time?: string | null
  end_time?: string | null
  topic?: string | null
  portions_completed?: string | null
  pages_completed?: string | null
  tutor_name?: string | null
  notes?: string | null
}): string {
  const parts: string[] = []
  if (entry.subject?.trim()) parts.push(entry.subject.trim())
  const time = formatWorkDoneTimeRange(entry.start_time, entry.end_time)
  if (time) parts.push(time)
  if (entry.topic?.trim()) parts.push(entry.topic.trim())
  if (entry.portions_completed?.trim()) parts.push(entry.portions_completed.trim())
  if (entry.pages_completed?.trim()) parts.push(`p. ${entry.pages_completed.trim()}`)
  if (entry.tutor_name?.trim()) parts.push(entry.tutor_name.trim())
  if (entry.notes?.trim()) parts.push(entry.notes.trim())
  return parts.join(' • ')
}

export function buildSharedWorkDonePreview(draft: WorkDoneDraft, tutorName?: string | null): string {
  if (!draft.show_to_student) return 'Hidden from students and parents'
  const summary = formatWorkDoneSummary({
    subject: draft.show_subject ? draft.subject : null,
    start_time: draft.show_timing ? draft.start_time || null : null,
    end_time: draft.show_timing ? draft.end_time || null : null,
    topic: draft.show_topic ? draft.topic : null,
    portions_completed: draft.show_portions ? draft.portions_completed : null,
    pages_completed: draft.show_pages ? draft.pages_completed : null,
    tutor_name: draft.show_tutor ? tutorName : null,
    notes: draft.show_notes ? draft.notes : null,
  })
  return summary || 'Shared (no visible details filled in yet)'
}

export function buildSharedWorkDoneEvents(entries: readonly SharedWorkDoneEntry[]): CalendarEventItem[] {
  return entries
    .map((entry) => {
      const start = combineDateAndTime(entry.entry_date, entry.start_time || '09:00')
      const end = entry.end_time ? combineDateAndTime(entry.entry_date, entry.end_time) : addMinutes(start, 60)

      const title = entry.subject?.trim()
        ? entry.topic?.trim()
          ? `${entry.subject.trim()}: ${entry.topic.trim()}`
          : entry.subject.trim()
        : entry.topic?.trim()
          ? entry.topic.trim()
          : 'Class Update'

      const descParts: string[] = []
      if (entry.scope_type === 'student') descParts.push('Personal Session')
      else if (entry.batch_name?.trim()) descParts.push(entry.batch_name.trim())
      if (entry.portions_completed?.trim()) descParts.push(`Portions: ${entry.portions_completed.trim()}`)
      if (entry.pages_completed?.trim()) descParts.push(`Pages: ${entry.pages_completed.trim()}`)
      if (entry.tutor_name?.trim()) descParts.push(`Tutor: ${entry.tutor_name.trim()}`)
      if (entry.notes?.trim()) descParts.push(entry.notes.trim())

      return {
        id: `work-done-${entry.id}`,
        title,
        description: descParts.length > 0 ? descParts.join(' • ') : undefined,
        start,
        end,
        category: 'Work Done',
      }
    })
    .sort((a, b) => new Date(a.start).getTime() - new Date(b.start).getTime())
}
