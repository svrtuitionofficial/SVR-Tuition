import { describe, expect, it } from 'vitest'
import {
  computeExamStats,
  examResultCategory,
  filterResults,
  getSubjectMeta,
  groupHeader,
  parseGradeValue,
  resultShareText,
  sortGroupKeys,
  type ResultItem,
} from './results-data'

function r(id: string, percentage: number | null, extra: Partial<ResultItem> = {}): ResultItem {
  return {
    id,
    category: 'tuition',
    source: 'exam',
    title: `Exam ${id}`,
    date: '2026-03-01',
    remarks: null,
    score: percentage,
    totalMarks: 100,
    percentage,
    rawGrade: null,
    marksheetUrl: null,
    marksheetFileName: null,
    ...extra,
  }
}

describe('parseGradeValue', () => {
  it('parses fractions and plain numbers', () => {
    expect(parseGradeValue('46/60')).toEqual({ score: 46, total: 60, percentage: (46 / 60) * 100 })
    expect(parseGradeValue(' 82 ')).toEqual({ score: 82, total: 100, percentage: 82 })
    expect(parseGradeValue('A+')).toBeNull()
    expect(parseGradeValue('5/0')).toBeNull()
    expect(parseGradeValue('')).toBeNull()
  })
})

describe('examResultCategory', () => {
  it('routes auto-graded quizzes to the quiz filter', () => {
    expect(examResultCategory('tuition', 'Auto-graded online quiz')).toBe('quiz')
    expect(examResultCategory('school', null)).toBe('school')
    expect(examResultCategory(null, 'Good')).toBe('tuition')
  })
})

describe('computeExamStats', () => {
  it('returns zeros when nothing is numeric', () => {
    expect(computeExamStats([r('a', null, { rawGrade: 'A' })])).toMatchObject({ totalExams: 1, numericResultCount: 0, recentTrend: null, averageScore: 0 })
  })
  it('computes average, pass rate and the recent-vs-older trend', () => {
    const stats = computeExamStats([r('a', 90), r('b', 80), r('c', 70), r('d', 30), r('e', 50)])
    expect(stats.averageScore).toBe(64)
    expect(stats.passCount).toBe(4)
    expect(stats.failCount).toBe(1)
    expect(stats.highestScore).toBe(90)
    expect(stats.lowestScore).toBe(30)
    expect(stats.recentTrend).toBe(40) // (90+80+70)/3 − (30+50)/2
  })
  it('falls back to latest-vs-average when there are fewer than 4 numeric results', () => {
    expect(computeExamStats([r('a', 80), r('b', 60)]).recentTrend).toBe(10)
  })
})

describe('grouping + filtering', () => {
  it('sorts date keys newest first with unscheduled last', () => {
    expect(sortGroupKeys(['unscheduled', '2026-01-01', '2026-03-01'])).toEqual(['2026-03-01', '2026-01-01', 'unscheduled'])
  })
  it('formats the section header', () => {
    const now = new Date(2026, 2, 14)
    expect(groupHeader('2026-03-14', now)).toBe('TODAY • MAR 14, 2026')
    expect(groupHeader('2026-03-13', now)).toBe('YESTERDAY • MAR 13, 2026')
    expect(groupHeader('2026-03-09', now)).toBe('MONDAY • MAR 9, 2026')
    expect(groupHeader('unscheduled', now)).toBe('UNSCHEDULED')
  })
  it('filters by category and search across title/batch/remarks', () => {
    const items = [r('a', 50, { category: 'quiz', remarks: 'Auto-graded online quiz' }), r('b', 50, { batchName: 'Class 10' })]
    expect(filterResults(items, 'quiz', '').map((x) => x.id)).toEqual(['a'])
    expect(filterResults(items, 'all', 'class 10').map((x) => x.id)).toEqual(['b'])
  })
})

describe('subject meta + share text', () => {
  it('guesses the subject from the title', () => {
    expect(getSubjectMeta('Physics Unit Test').label).toBe('Science')
    expect(getSubjectMeta('Algebra').label).toBe('Maths')
    expect(getSubjectMeta('').label).toBe('Academic')
  })
  it('builds a share summary', () => {
    const text = resultShareText(r('a', 75, { batchName: 'Class 10', remarks: 'Well done' }))
    expect(text).toContain('My Tuition Exam result: Exam a')
    expect(text).toContain('Score: 75/100 (75%)')
    expect(text).toContain('Feedback: Well done')
  })
})
