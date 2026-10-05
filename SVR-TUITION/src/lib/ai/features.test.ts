import { describe, expect, it } from 'vitest'
import { buildReportCard, type RawReportInput } from '@/lib/report-card/data'
import { buildAnswerTurns, checkAnswerFeedback } from './answer-feedback'
import { checkToolChoice, daysToBirthday, shiftDate, TOOLS, validateParams } from './ask-data'
import { checkGrading } from './grading'
import { checkPaper, readPaperSpec, specTotal } from './paper'
import { buildRemarkTurns, checkRemarks, computeStats } from './remarks'
import { checkWeekly } from './weekly-report'

const IMG = { mediaType: 'image/jpeg' as const, data: 'AA==' }

describe('answer feedback', () => {
  it('clamps marks to the given maximum and rounds to half marks', () => {
    const r = checkAnswerFeedback({ estimatedMarks: 4.3, maxMarks: 3, verdict: 'Good', tips: ['x'], whatWasGood: 'not a list' }, 5)
    expect(r).toEqual({
      ok: true,
      value: expect.objectContaining({ estimatedMarks: 4.5, maxMarks: 5, verdict: 'Good', whatWasGood: [], tips: ['x'], readable: true }),
    })
    expect(checkAnswerFeedback({ estimatedMarks: 9, maxMarks: 4, verdict: 'ok' }, null)).toMatchObject({ ok: true, value: { estimatedMarks: 4, maxMarks: 4 } })
    expect(checkAnswerFeedback({ estimatedMarks: 'x', verdict: 'ok' }, 5).ok).toBe(false)
    expect(checkAnswerFeedback({ estimatedMarks: 1, maxMarks: 5 }, null).ok).toBe(false)
  })

  it('sends one photo per turn and ends on the text turn', () => {
    const turns = buildAnswerTurns({ subject: 'Maths', chapter: '', question: 'Solve x^2=4', maxMarks: 3, questionImage: IMG, answerImages: [IMG, IMG] })
    expect(turns).toHaveLength(4)
    expect(turns.slice(0, 3).every((t) => t.image)).toBe(true)
    expect(turns[3].image).toBeUndefined()
    expect(turns[3].text).toContain('Maximum marks: 3')
  })
})

describe('paper generator', () => {
  const body = { subject: 'Science', chapters: ['Light'], mix: [{ type: 'mcq', count: 2, marks: 1 }, { type: 'short', count: 1, marks: 3 }, { type: 'mcq', count: 9, marks: 9 }], difficulty: { easy: 1, medium: 1, hard: 2 } }

  it('validates the request and computes the total', () => {
    const spec = readPaperSpec(body)
    expect(spec.ok).toBe(true)
    if (!spec.ok) return
    expect(spec.value.mix).toHaveLength(2) // duplicate type dropped
    expect(specTotal(spec.value)).toBe(5)
    expect(spec.value.difficulty).toEqual({ easy: 25, medium: 25, hard: 50 })
    expect(readPaperSpec({ ...body, chapters: [] }).ok).toBe(false)
    expect(readPaperSpec({ ...body, mix: [{ type: 'essay', count: 1, marks: 1 }] }).ok).toBe(false)
  })

  it('forces requested marks, drops extras and rejects broken MCQs', () => {
    const spec = readPaperSpec(body)
    if (!spec.ok) throw new Error('spec')
    const mcq = (q: string) => ({ q, options: ['a', 'b', 'c', 'd'], answerIndex: 2, marks: 5 })
    const raw = {
      title: 'Light test',
      sections: [
        { type: 'mcq', questions: [mcq('one'), mcq('two'), mcq('three')] },
        { type: 'short', title: 'B', questions: [{ q: 'Define refraction', answer: 'Bending of light', marks: 1, scheme: ['1 mark def'] }] },
      ],
    }
    const paper = checkPaper(raw, spec.value)
    expect(paper.ok).toBe(true)
    if (!paper.ok) return
    expect(paper.value.sections[0].questions).toHaveLength(2)
    expect(paper.value.sections[0].questions[0]).toMatchObject({ marks: 1, answerIndex: 2, answer: 'c' })
    expect(paper.value.sections[1].questions[0].marks).toBe(3)
    const broken = { sections: [{ type: 'mcq', questions: [{ q: 'x', options: ['a', 'b'] }] }, raw.sections[1]] }
    expect(checkPaper(broken, spec.value)).toMatchObject({ ok: false })
  })
})

describe('grading', () => {
  it('recomputes the total and clamps each question', () => {
    const r = checkGrading(
      { questions: [{ label: 'Q1', awarded: 7, max: 5, reason: 'ok' }, { awarded: 2.3, max: 3 }, { label: 'bad' }], total: 99, confidence: 'high' },
      20
    )
    expect(r).toMatchObject({ ok: true, value: { total: 7.5, maxTotal: 20, confidence: 'high' } })
    if (r.ok) expect(r.value.questions.map((q) => [q.label, q.awarded])).toEqual([['Q1', 5], ['Q2', 2.5]])
    expect(checkGrading({ questions: [] }, 10).ok).toBe(false)
  })
})

describe('remarks', () => {
  it('computes attendance, averages, trend and homework per student', () => {
    const [a, b] = computeStats({
      students: [{ id: 'a', name: 'A' }, { id: 'b', name: 'B' }],
      attendance: [{ student_id: 'a', status: 'present' }, { student_id: 'a', status: 'late' }, { student_id: 'a', status: 'absent' }, { student_id: 'a', status: 'present' }],
      exams: [{ id: 'now', total_marks: 50, previous: false }, { id: 'old', total_marks: 100, previous: true }],
      marks: [{ exam_id: 'now', student_id: 'a', score: 40 }, { exam_id: 'old', student_id: 'a', score: 60 }, { exam_id: 'old', student_id: 'b', score: 50 }],
      homework: [{ id: 'h1', student_id: null }, { id: 'h2', student_id: 'b' }],
      submissions: [{ homework_id: 'h1', student_id: 'a' }, { homework_id: 'h1', student_id: 'a' }],
    })
    expect(a).toMatchObject({ attendancePercent: 75, averagePercent: 80, previousAveragePercent: 60, trend: 'up', homeworkDone: 1, homeworkTotal: 1 })
    expect(b).toMatchObject({ attendancePercent: null, averagePercent: null, trend: null, homeworkDone: 0, homeworkTotal: 2 })
  })

  it('keeps names out of the prompt and maps S-numbers back', () => {
    const stats = computeStats({ students: [{ id: 'a', name: 'Ravi Kumar' }], attendance: [], exams: [], marks: [], homework: [], submissions: [] })
    expect(buildRemarkTurns(stats, 'Maths')[0].text).not.toContain('Ravi')
    const r = checkRemarks({ remarks: [{ key: 'S1', remark: 'Good' }, { key: 'S9', remark: 'x' }] }, 1)
    expect(r.ok && [...r.value]).toEqual([[0, 'Good']])
    expect(checkRemarks({ remarks: [] }, 5).ok).toBe(false)
  })
})

describe('ask your data', () => {
  const today = '2026-10-06'
  it('applies defaults and rejects out-of-range or unknown params', () => {
    expect(validateParams('low_attendance', {}, today)).toEqual({ ok: true, value: { tool: 'low_attendance', params: { below: 75, days: 30 } } })
    expect(validateParams('unpaid_students', { month: '9' }, today)).toEqual({ ok: true, value: { tool: 'unpaid_students', params: { month: 9, year: 2026 } } })
    expect(validateParams('low_attendance', { below: 500 }, today).ok).toBe(false)
    expect(validateParams('low_attendance', { days: 2.5 }, today).ok).toBe(false)
    expect(validateParams('fees_collected', { period: 'YEAR' }, today).ok).toBe(false)
    expect(validateParams('fees_collected', { period: 'Week' }, today)).toMatchObject({ ok: true, value: { params: { period: 'week' } } })
    expect(validateParams('drop_table', {}, today).ok).toBe(false)
    expect(validateParams('performers', { batch: '  Class 10 ' }, today)).toMatchObject({ ok: true, value: { params: { batch: 'Class 10', order: 'top' } } })
  })

  it('accepts "no tool" with a reply', () => {
    expect(checkToolChoice({ tool: null, reply: 'I can only answer data questions.' }, today)).toEqual({ ok: true, value: { tool: null, reply: 'I can only answer data questions.' } })
    expect(checkToolChoice('x', today).ok).toBe(false)
  })

  it('has ~15 tools, each with a description', () => {
    expect(Object.keys(TOOLS).length).toBe(15)
    expect(Object.values(TOOLS).every((t) => t.description.length > 10)).toBe(true)
  })

  it('does IST calendar maths', () => {
    expect(shiftDate('2026-03-01', -1)).toBe('2026-02-28')
    expect(daysToBirthday('2010-10-06', today)).toBe(0)
    expect(daysToBirthday('2010-10-10', today)).toBe(4)
    expect(daysToBirthday('2010-01-01', today)).toBe(87)
    expect(daysToBirthday('2012-02-29', '2027-02-27')).toBe(1)
    expect(daysToBirthday(null, today)).toBeNull()
  })
})

describe('weekly report', () => {
  it('needs a summary and exactly 3 actions', () => {
    expect(checkWeekly({ summary: 'Good week', actions: ['a', 'b', 'c', 'd'] })).toEqual({ ok: true, value: { summary: 'Good week', actions: ['a', 'b', 'c'] } })
    expect(checkWeekly({ summary: 'x', actions: ['a'] }).ok).toBe(false)
  })
})

describe('report card remarks', () => {
  const base: RawReportInput = {
    student: { id: 's1', full_name: 'Ravi', email: null },
    month: 9,
    year: 2026,
    batchNames: [],
    attendance: [],
    exams: [{ id: 'e1', name: 'Unit test', exam_date: '2026-09-10', total_marks: 50 }],
    marks: [{ exam_id: 'e1', student_id: 's1', score: 40, remarks: 'Good work' }],
    quizExamIds: [],
    quizSubmissions: [],
    testPapers: [],
    testSubmissions: [],
    homework: [],
    homeworkSubmissions: [],
    payments: [],
  }
  it('puts approved month remarks first and dedupes', () => {
    expect(buildReportCard({ ...base, approvedRemarks: [' Consistent effort. ', 'Good work'] }).remarks).toEqual(['Consistent effort.', 'Good work'])
    expect(buildReportCard(base).remarks).toEqual(['Good work'])
  })
})
