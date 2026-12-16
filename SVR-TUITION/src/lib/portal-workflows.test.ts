import { describe, expect, it } from 'vitest'
import { attendanceDateRange } from './attendance-dates'
import { applyMessageUpdate, toChatMessage } from './chat-thread'
import { buildDailyTuitionTimingEvents } from './calendar-events'
import { formatLastSeenLabel } from './use-last-seen'
import { validateFile } from './file-validation'
import { buildSubmissionEvaluationUpdate } from './submission-evaluation'

describe('multi-day attendance dates', () => {
  it('includes both endpoints across a month boundary', () => {
    expect(attendanceDateRange('2026-11-30', '2026-12-02', '2026-12-16')).toEqual([
      '2026-11-30',
      '2026-12-01',
      '2026-12-02',
    ])
  })

  it('skips Sundays when skipSundays is enabled', () => {
    // 2026-12-12 is Saturday, 2026-12-13 is Sunday, 2026-12-14 is Monday
    expect(
      attendanceDateRange('2026-12-12', '2026-12-14', '2026-12-16', { skipSundays: true })
    ).toEqual(['2026-12-12', '2026-12-14'])
  })

  it('rejects future, invalid, reversed and excessive ranges', () => {
    for (const [start, end] of [
      ['2026-12-16', '2026-12-17'],
      ['2026-02-30', '2026-03-01'],
      ['2026-12-02', '2026-12-01'],
      ['2026-10-01', '2026-12-01'],
    ]) {
      expect(() => attendanceDateRange(start, end, '2026-12-16')).toThrow()
    }
  })
})

describe('chat message edits and last seen formatting', () => {
  it('updates a received edited message without losing delivery state', () => {
    const message = toChatMessage({
      id: 'm',
      text: 'Before',
      is_read: true,
      delivered_at: '2026-12-16T10:00:00Z',
    })
    expect(
      applyMessageUpdate(message, { text: 'After', edited_at: '2026-12-16T10:01:00Z' })
    ).toMatchObject({
      text: 'After',
      edited_at: '2026-12-16T10:01:00Z',
      is_read: true,
      delivered_at: message.delivered_at,
    })
  })

  it('formats last seen labels cleanly and ignores invalid dates', () => {
    const now = new Date(2026, 11, 16, 18, 0, 0)
    const todayIso = new Date(2026, 11, 16, 14, 30, 0).toISOString()
    const yesterdayIso = new Date(2026, 11, 15, 9, 15, 0).toISOString()
    expect(formatLastSeenLabel(todayIso, now)).toMatch(/^Last seen today at /)
    expect(formatLastSeenLabel(yesterdayIso, now)).toMatch(/^Last seen yesterday at /)
    expect(formatLastSeenLabel('not-a-date', now)).toBeNull()
    expect(formatLastSeenLabel(null, now)).toBeNull()
  })
})

describe('daily tuition subjects in calendar events', () => {
  it('includes subjects and notes in calendar events but excludes holiday lessons', () => {
    const timing = {
      id: 't',
      date: '2026-12-16',
      morning_active: true,
      morning_start_time: '06:00',
      morning_subject: 'Maths',
      morning_notes: 'Fractions',
    }
    expect(buildDailyTuitionTimingEvents([timing])[0].description).toBe('Maths · Fractions')
    const holiday = buildDailyTuitionTimingEvents([{ ...timing, is_holiday: true }])
    expect(holiday).toHaveLength(1)
    expect(holiday[0].category).toBe('Holiday')
  })

  it('leaves description undefined when neither subject nor notes is set', () => {
    const events = buildDailyTuitionTimingEvents([
      {
        id: 't2',
        date: '2026-12-16',
        morning_active: true,
        morning_start_time: '06:00',
        morning_subject: null,
        morning_notes: null,
      },
    ])
    expect(events[0].description).toBeUndefined()
  })
})

describe('corrected submission files & evaluation payload', () => {
  it('accepts PDF, text and other non-executable files while blocking executables', () => {
    const pdf = new File(['%PDF'], 'checked.pdf', { type: 'application/pdf' })
    const txt = new File(['Good work'], 'notes.txt', { type: 'text/plain' })
    const zip = new File(['PK'], 'bundle.zip', { type: 'application/zip' })
    const exe = new File(['MZ'], 'bad.exe', { type: 'application/octet-stream' })

    expect(validateFile(pdf, 'corrected_submission').valid).toBe(true)
    expect(validateFile(txt, 'corrected_submission').valid).toBe(true)
    expect(validateFile(zip, 'corrected_submission').valid).toBe(true)
    expect(validateFile(exe, 'corrected_submission').valid).toBe(false)
  })

  it('allows saving corrected file or text feedback even before assigning a grade', () => {
    const fileOnly = buildSubmissionEvaluationUpdate({
      grade: '',
      feedback: '  ',
      correctedFileUrl: 'https://example.com/checked.pdf',
      correctedFileName: 'checked.pdf',
      gradedBy: 'tutor-1',
      gradedAt: '2026-12-16T12:00:00Z',
    })
    expect(fileOnly.ok).toBe(true)
    if (fileOnly.ok) {
      expect(fileOnly.patch).toMatchObject({
        grade: null,
        feedback: null,
        corrected_file_url: 'https://example.com/checked.pdf',
        corrected_file_name: 'checked.pdf',
      })
    }

    const empty = buildSubmissionEvaluationUpdate({
      grade: ' ',
      feedback: '',
      correctedFileUrl: null,
      correctedFileName: 'stale.pdf',
      gradedBy: 'tutor-1',
    })
    expect(empty.ok).toBe(false)
  })
})
