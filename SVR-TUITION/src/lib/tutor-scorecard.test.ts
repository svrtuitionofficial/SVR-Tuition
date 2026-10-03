import { describe, expect, it } from 'vitest'
import {
  aggregateScorecard,
  dueDays,
  periodDates,
  scheduleWeekdays,
  scoreBand,
  scoreTutor,
  tutorCompliance,
  tutorOpenDoubts,
  tutorParts,
} from '@/lib/tutor-scorecard'

describe('scoreTutor', () => {
  it('perfect tutor scores 100, nothing scores null', () => {
    expect(scoreTutor({ compliance: 1, gradingHours: 10, responseHours: 1, marksPct: 100 }).score).toBe(100)
    expect(scoreTutor().score).toBeNull()
  })

  it('missing parts are re-weighted, not counted as zero', () => {
    expect(scoreTutor({ compliance: 0.5 }).score).toBe(50)
    expect(scoreTutor({ compliance: 1, marksPct: 50 }).score).toBe(Math.round((47.5 / 55) * 100))
  })

  it('grading blends turnaround and backlog', () => {
    expect(scoreTutor({ gradingHours: 168, toGrade: 20 }).grading).toBe(0)
    expect(scoreTutor({ toGrade: 10 }).grading).toBe(0.5)
    expect(scoreTutor({ gradingHours: 24 }).grading).toBe(1)
  })

  it('bands', () => {
    expect(scoreBand(80)).toBe('good')
    expect(scoreBand(79)).toBe('fair')
    expect(scoreBand(59)).toBe('low')
    expect(scoreBand(null)).toBe('none')
  })
})

describe('class days', () => {
  it('schedule weekdays parse long and short names', () => {
    expect(scheduleWeekdays({ days: ['monday', 'Wed', 'x'] })).toEqual(new Set([1, 3]))
    expect(scheduleWeekdays(null).size).toBe(0)
  })

  it('scheduled days before today, today only once marked', () => {
    const period = periodDates('2026-10-04', 7)
    expect(period[0]).toBe('2026-09-28')
    const due = dueDays({ weekdays: new Set([1, 3, 7]), marked: new Set(), centreDays: new Set(), period, today: '2026-10-04' })
    expect(due).toEqual(new Set(['2026-09-28', '2026-09-30']))
    expect(dueDays({ weekdays: new Set([7]), marked: new Set(['2026-10-04']), centreDays: new Set(), period, today: '2026-10-04' })).toEqual(
      new Set(['2026-10-04'])
    )
  })

  it('no schedule: centre days on weekdays the batch met', () => {
    const due = dueDays({
      weekdays: new Set(),
      marked: new Set(['2026-09-28']),
      centreDays: new Set(['2026-09-28', '2026-09-29', '2026-10-05']),
      period: [],
      today: '2026-10-06',
    })
    expect(due).toEqual(new Set(['2026-09-28', '2026-10-05']))
  })
})

describe('aggregateScorecard', () => {
  it('ranks by score, inactive last; medians from timestamps', () => {
    const out = aggregateScorecard({
      today: '2026-10-04',
      days: 7,
      tutors: [
        { id: 't1', full_name: 'Asha', email: 'a@x', is_active: true },
        { id: 't2', full_name: 'Bala', email: 'b@x', is_active: true },
        { id: 't3', full_name: 'Chitra', email: 'c@x', is_active: false },
      ],
      batchTutors: [
        { batch_id: 'b1', tutor_id: 't1' },
        { batch_id: 'b2', tutor_id: 't2' },
      ],
      batches: [
        { id: 'b1', name: 'Maths', schedule: { days: ['monday', 'wednesday'] } },
        { id: 'b2', name: 'Science', schedule: { days: ['monday', 'wednesday'] } },
      ],
      enrollments: [
        { batch_id: 'b1', student_id: 's1' },
        { batch_id: 'b2', student_id: 's2' },
      ],
      attendance: [
        { batch_id: 'b1', date: '2026-09-28', marked_by: 't1', created_at: '2026-09-28T10:00:00Z' },
        { batch_id: 'b1', date: '2026-09-30', marked_by: 't1', created_at: '2026-09-30T10:00:00Z' },
        { batch_id: 'b2', date: '2026-09-28', marked_by: 't2', created_at: '2026-09-28T10:00:00Z' },
      ],
      graded: [
        { by: 't1', submitted_at: '2026-09-28T00:00:00Z', at: '2026-09-28T10:00:00Z' },
        { by: 't1', submitted_at: '2026-09-28T00:00:00Z', at: '2026-09-28T20:00:00Z' },
      ],
      doubts: [{ batch_id: 'b2', status: 'open', created_at: '2026-09-29T00:00:00Z', first_response_at: null }],
      exams: [{ batch_id: 'b1', total_marks: 50, marks: [{ score: 40 }, { score: 30 }] }],
    })
    expect(out.map((t) => t.id)).toEqual(['t1', 't2', 't3'])
    const asha = out[0]
    expect(tutorCompliance(asha)).toBe(1)
    expect(asha.gradingHours).toBe(15)
    expect(asha.marksPct).toBe(70)
    expect(tutorCompliance(out[1])).toBe(0.5)
    expect(tutorOpenDoubts(out[1])).toBe(1)
    expect(tutorParts(asha).score).not.toBeNull()
  })
})
