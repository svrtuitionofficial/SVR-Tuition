import { describe, expect, it } from 'vitest'
import { attemptStatus, minutesLeft, quizResultsCsv, summarizeQuiz, toCsv, type TutorQuizOverviewRow } from './quiz-overview'

const quiz = { duration_minutes: 10, max_score: 20 }
const now = Date.parse('2026-10-03T10:00:00Z')
const row = (p: Partial<TutorQuizOverviewRow>): TutorQuizOverviewRow => ({ quiz_id: 'q', student_id: 's', student_name: 'S', started_at: null, submitted_at: null, score: null, timed_out: false, ...p })

describe('attemptStatus', () => {
  it('classifies every state', () => {
    expect(attemptStatus(row({}), quiz, now)).toBe('pending')
    expect(attemptStatus(row({ started_at: '2026-10-03T09:55:00Z' }), quiz, now)).toBe('in_progress')
    expect(attemptStatus(row({ started_at: '2026-10-03T09:30:00Z' }), quiz, now)).toBe('expired')
    expect(attemptStatus(row({ started_at: '2026-10-03T09:30:00Z', submitted_at: '2026-10-03T09:40:00Z', score: 12 }), quiz, now)).toBe('done')
    expect(attemptStatus(row({ started_at: '2026-10-03T09:30:00Z', submitted_at: '2026-10-03T09:41:00Z', score: 4, timed_out: true }), quiz, now)).toBe('timed_out')
  })
})

describe('summarizeQuiz', () => {
  it('counts states and averages submitted scores as a percent', () => {
    const rows = [
      row({ student_id: 'a', submitted_at: 'x', score: 20 }),
      row({ student_id: 'b', submitted_at: 'x', score: 10, timed_out: true }),
      row({ student_id: 'c', started_at: '2026-10-03T09:58:00Z' }),
      row({ student_id: 'd', started_at: '2026-10-03T09:00:00Z' }),
      row({ student_id: 'e' }),
    ]
    expect(summarizeQuiz(rows, quiz, now)).toEqual({ total: 5, done: 2, timedOut: 2, inProgress: 1, pending: 1, avg: 75 })
    expect(summarizeQuiz([], quiz, now).avg).toBeNull()
  })
})

describe('csv', () => {
  it('quotes cells with commas and reports status labels', () => {
    expect(toCsv(['a', 'b'], [['x,y', 1], ['"q"', null]])).toBe('a,b\n"x,y",1\n"""q""",')
    const csv = quizResultsCsv(quiz, [row({ student_name: 'Asha', submitted_at: 'x', score: 15 }), row({ student_name: 'Bala' })], now)
    expect(csv).toBe('Student,Score,Max Score,Percentage,Status\nAsha,15,20,75%,Submitted\nBala,,20,,Not attempted')
  })

  it('minutesLeft never goes negative', () => {
    expect(minutesLeft('2026-10-03T09:55:30Z', 10, now)).toBe(6)
    expect(minutesLeft('2026-10-03T09:00:00Z', 10, now)).toBe(0)
  })
})
