import { describe, expect, it } from 'vitest'
import {
  buildSharedWorkDoneEvents,
  buildSharedWorkDonePreview,
  countVisibleFields,
  DEFAULT_WORK_DONE_PRIVACY,
  expandBulkDates,
  formatWorkDoneSummary,
  hasAnyVisibleField,
  validateWorkDoneDraft,
  type WorkDoneDraft,
} from './work-done'

const baseDraft = (overrides: Partial<WorkDoneDraft> = {}): WorkDoneDraft => ({
  scope_type: 'batch',
  batch_id: 'batch-1',
  student_id: null,
  entry_date: '2026-04-10',
  start_time: '17:00',
  end_time: '18:00',
  subject: 'Science',
  topic: 'Photosynthesis',
  portions_completed: 'Completed light reaction',
  pages_completed: '45-52',
  notes: 'Ask Ravi to revise',
  tutor_id: 'tutor-1',
  ...DEFAULT_WORK_DONE_PRIVACY,
  ...overrides,
})

describe('work-done helpers', () => {
  it('defaults to hidden from students with notes turned off', () => {
    expect(DEFAULT_WORK_DONE_PRIVACY.show_to_student).toBe(false)
    expect(DEFAULT_WORK_DONE_PRIVACY.show_notes).toBe(false)
    expect(countVisibleFields(DEFAULT_WORK_DONE_PRIVACY)).toBe(6)
    expect(hasAnyVisibleField(DEFAULT_WORK_DONE_PRIVACY)).toBe(true)
  })

  it('validates scope, subject, time range, and privacy fields', () => {
    expect(validateWorkDoneDraft(baseDraft())).toEqual({})
    expect(validateWorkDoneDraft(baseDraft({ subject: '   ' })).subject).toBeTruthy()
    expect(validateWorkDoneDraft(baseDraft({ batch_id: null })).batch_id).toBeTruthy()
    expect(validateWorkDoneDraft(baseDraft({ scope_type: 'student', student_id: null })).student_id).toBeTruthy()
    expect(validateWorkDoneDraft(baseDraft({ start_time: '18:00', end_time: '17:00' })).end_time).toBeTruthy()
    expect(
      validateWorkDoneDraft(
        baseDraft({
          show_to_student: true,
          show_subject: false,
          show_timing: false,
          show_topic: false,
          show_portions: false,
          show_pages: false,
          show_tutor: false,
          show_notes: false,
        })
      ).privacy
    ).toBeTruthy()
  })

  it('expands bulk repeat dates accurately for a month', () => {
    expect(expandBulkDates(2026, 3, '2026-04-10', 'single')).toEqual(['2026-04-10'])
    expect(expandBulkDates(2026, 3, '2026-04-10', 'saturdays')).toEqual([
      '2026-04-04',
      '2026-04-11',
      '2026-04-18',
      '2026-04-25',
    ])
    expect(expandBulkDates(2026, 3, '2026-04-10', 'mon-fri')).toHaveLength(22)
    expect(expandBulkDates(2026, 3, '2026-04-10', 'all-month')).toHaveLength(30)
    // Mon (1) and Wed (3) in April 2026: 1,6,8,13,15,20,22,27,29 -> 9 days
    expect(expandBulkDates(2026, 3, '2026-04-01', 'weekdays', [1, 3])).toHaveLength(9)
  })

  it('builds redacted preview matching checked flags', () => {
    expect(buildSharedWorkDonePreview(baseDraft(), 'Meena')).toBe('Hidden from students and parents')

    const onlySubject = buildSharedWorkDonePreview(
      baseDraft({
        show_to_student: true,
        show_subject: true,
        show_timing: false,
        show_topic: false,
        show_portions: false,
        show_pages: false,
        show_tutor: false,
        show_notes: false,
      }),
      'Meena'
    )
    expect(onlySubject).toBe('Science')
    expect(onlySubject).not.toContain('45-52')
    expect(onlySubject).not.toContain('Ask Ravi')
    expect(onlySubject).not.toContain('Meena')
  })

  it('omits null fields in calendar events and summaries', () => {
    expect(formatWorkDoneSummary({ subject: 'Maths', pages_completed: null, notes: null })).toBe('Maths')

    const events = buildSharedWorkDoneEvents([
      {
        id: 'w1',
        scope_type: 'batch',
        batch_id: 'b1',
        batch_name: 'Class 8',
        student_id: null,
        entry_date: '2026-04-10',
        start_time: '17:00',
        end_time: '18:00',
        subject: 'Science',
        topic: null,
        portions_completed: null,
        pages_completed: '45-52',
        notes: null,
        tutor_name: null,
        updated_at: '2026-04-10T12:00:00Z',
      },
    ])
    expect(events).toHaveLength(1)
    expect(events[0].title).toBe('Science')
    expect(events[0].description).toBe('Class 8 • Pages: 45-52')
    expect(events[0].description).not.toContain('null')
    expect(events[0].category).toBe('Work Done')
  })
})
