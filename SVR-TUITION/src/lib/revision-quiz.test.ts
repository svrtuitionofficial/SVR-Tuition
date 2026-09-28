import { describe, expect, it } from 'vitest'
import {
  dueRun,
  isMissed,
  latestRun,
  pickRevisionQuestions,
  revisionTitle,
  weekStartIST,
  weeklyExamId,
  windowQuizzes,
  type SourceQuiz,
  type SourceSubmission,
} from './revision-quiz'

const q = (prompt: string, correctIndex = 0) => ({ prompt, options: ['a', 'b', 'c'], correctIndex, points: 3 })
const quiz = (id: string, questions: unknown[], created_at = '2026-09-24T05:00:00Z', student_ids: string[] | null = null): SourceQuiz => ({
  id,
  questions,
  student_ids,
  created_at,
})
const sub = (quiz_id: string, answers: unknown[], student_id = 'S1', submitted_at: string | null = '2026-09-24T06:00:00Z'): SourceSubmission => ({
  quiz_id,
  student_id,
  answers,
  submitted_at,
})
const fixedRand = () => 0.42

describe('schedule maths (IST)', () => {
  // Sunday 27 Sep 2026 10:00 IST = 04:30 UTC
  const sundayRun = new Date('2026-09-27T04:30:00Z')

  it('finds the latest slot at or before now', () => {
    expect(latestRun(0, '10:00', new Date('2026-09-27T04:30:00Z'))).toEqual(sundayRun)
    expect(latestRun(0, '10:00', new Date('2026-09-29T12:00:00Z'))).toEqual(sundayRun)
    // Sunday 09:59 IST: still last week's slot
    expect(latestRun(0, '10:00', new Date('2026-09-27T04:29:00Z'))).toEqual(new Date('2026-09-20T04:30:00Z'))
    // Saturday 23:30 UTC is already Sunday 05:00 IST
    expect(latestRun(0, '04:00', new Date('2026-09-26T23:30:00Z'))).toEqual(new Date('2026-09-26T22:30:00Z'))
    expect(latestRun(0, '25:00', sundayRun)).toBeNull()
    expect(latestRun(7, '10:00', sundayRun)).toBeNull()
  })

  it('only runs enabled schedules for slots after the last save', () => {
    const base = { weekday: 0, time_ist: '10:00', enabled: true, updated_at: '2026-09-21T00:00:00Z' }
    const now = new Date('2026-09-27T05:00:00Z')
    expect(dueRun(base, now)).toEqual(sundayRun)
    expect(dueRun({ ...base, enabled: false }, now)).toBeNull()
    expect(dueRun({ ...base, updated_at: '2026-09-27T04:45:00Z' }, now)).toBeNull()
  })

  it('keys the week by its IST Monday and titles by the run date', () => {
    expect(weekStartIST(sundayRun)).toBe('2026-09-21')
    expect(weekStartIST(new Date('2026-09-28T04:30:00Z'))).toBe('2026-09-28')
    expect(weekStartIST(new Date('2026-09-27T20:00:00Z'))).toBe('2026-09-28') // Mon 01:30 IST
    expect(revisionTitle(sundayRun)).toBe('Weekly Revision · 27 Sep')
  })

  it('makes one stable exam id per batch-week', () => {
    const id = weeklyExamId('b1', '2026-09-21')
    expect(id).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/)
    expect(weeklyExamId('b1', '2026-09-21')).toBe(id)
    expect(weeklyExamId('b1', '2026-09-28')).not.toBe(id)
  })

  it('uses the past week, else the past 30 days', () => {
    const run = new Date('2026-09-27T04:30:00Z')
    const week = { created_at: '2026-09-25T00:00:00Z' }
    const old = { created_at: '2026-09-05T00:00:00Z' }
    const after = { created_at: '2026-09-27T05:00:00Z' }
    expect(windowQuizzes([week, old, after], run)).toEqual([week])
    expect(windowQuizzes([old, after], run)).toEqual([old])
    expect(windowQuizzes([{ created_at: '2026-08-01T00:00:00Z' }], run)).toEqual([])
  })
})

describe('question selection', () => {
  it('treats wrong, skipped and unsubmitted as missed (text compare like the grader)', () => {
    const question = q('x', 1)
    expect(isMissed(question, 0, sub('A', [1]))).toBe(false)
    expect(isMissed(question, 0, sub('A', ['1']))).toBe(false)
    expect(isMissed(question, 0, sub('A', [2]))).toBe(true)
    expect(isMissed(question, 0, sub('A', [null]))).toBe(true)
    expect(isMissed(question, 0, sub('A', []))).toBe(true)
    expect(isMissed(question, 0, sub('A', [1], 'S1', null))).toBe(true)
    expect(isMissed(question, 0, undefined)).toBe(true)
  })

  it('puts missed questions first, then fills with the rest', () => {
    const quizzes = [quiz('A', [q('p1'), q('p2'), q('p3'), q('p4')])]
    const subs = [sub('A', [0, 1, 0, null])] // p2 wrong, p4 skipped
    const two = pickRevisionQuestions(quizzes, subs, 'S1', 2, fixedRand).map(x => x.prompt).sort()
    expect(two).toEqual(['p2', 'p4'])
    const three = pickRevisionQuestions(quizzes, subs, 'S1', 3, fixedRand)
    expect(three).toHaveLength(3)
    expect(three.map(x => x.prompt)).toEqual(expect.arrayContaining(['p2', 'p4']))
    expect(three.every(x => x.points === 1)).toBe(true)
  })

  it('with no mistakes still returns random past-week questions', () => {
    const quizzes = [quiz('A', [q('p1'), q('p2'), q('p3')])]
    const picked = pickRevisionQuestions(quizzes, [sub('A', [0, 0, 0])], 'S1', 2, fixedRand)
    expect(picked).toHaveLength(2)
  })

  it('skips quizzes assigned to other students, invalid questions and duplicate prompts', () => {
    const quizzes = [
      quiz('A', [q('same'), { prompt: '', options: ['a', 'b'], correctIndex: 0 }, { prompt: 'bad key', options: ['a', 'b'], correctIndex: 5 }]),
      quiz('B', [q('Same ')]),
      quiz('C', [q('private')], undefined, ['S2']),
    ]
    const picked = pickRevisionQuestions(quizzes, [], 'S1', 10, fixedRand)
    expect(picked.map(x => x.prompt.trim().toLowerCase())).toEqual(['same'])
  })

  it('keeps explanations and never leaks other fields', () => {
    const quizzes = [quiz('A', [{ ...q('p1'), explanation: 'because', extra: 1 }])]
    const [only] = pickRevisionQuestions(quizzes, [], 'S1', 5, fixedRand)
    expect(only).toEqual({ prompt: 'p1', options: ['a', 'b', 'c'], correctIndex: 0, points: 1, explanation: 'because' })
  })
})
