import { describe, expect, it } from 'vitest'
import { buildReportCard, formatMinutes, gradeFor, isNotFutureMonth, lateArrivalsLabel, monthRange, previousMonthIST, summarizeFee, type RawReportInput } from './data'
import { buildReportCardPdf, pdfSafe } from './pdf'

const base: RawReportInput = {
  student: { id: 's1', full_name: 'Ravi Kumar', email: 'ravi@gmail.com' },
  month: 9,
  year: 2026,
  batchNames: ['Class 10 Maths'],
  attendance: [],
  exams: [],
  marks: [],
  quizExamIds: [],
  quizSubmissions: [],
  testPapers: [],
  testSubmissions: [],
  homework: [],
  homeworkSubmissions: [],
  payments: [],
}

describe('report card aggregation', () => {
  it('counts late as attended', () => {
    const d = buildReportCard({
      ...base,
      attendance: [{ status: 'present' }, { status: 'present' }, { status: 'late' }, { status: 'absent' }, { status: 'absent' }, { status: 'present' }],
    })
    expect(d.attendance).toEqual({ present: 3, late: 1, absent: 2, total: 6, percent: 67, lateMinutes: 0 })
    expect(d.summary).toContain('Late arrivals: 1')
  })

  it('totals late minutes for the month and labels them', () => {
    const d = buildReportCard({
      ...base,
      attendance: [
        { status: 'late', late_minutes: 30 },
        { status: 'late', late_minutes: 70 },
        { status: 'late', late_minutes: null },
        { status: 'present', late_minutes: 15 }, // stale minutes on a non-late row are ignored
      ],
    })
    expect(d.attendance).toMatchObject({ late: 3, lateMinutes: 100 })
    expect(lateArrivalsLabel(d.attendance)).toBe('3 (1 h 40 min)')
    expect(d.summary).toContain('Late arrivals: 3 (1 h 40 min)')
    expect(formatMinutes(45)).toBe('45 min')
    expect(formatMinutes(120)).toBe('2 h')
    expect(buildReportCard({ ...base, attendance: [{ status: 'present' }] }).summary).not.toContain('Late')
  })

  it('scores exams with class averages, skips quiz-backed exams and keeps tutor remarks', () => {
    const d = buildReportCard({
      ...base,
      exams: [
        { id: 'e2', name: 'Unit test 2', exam_date: '2026-09-20', total_marks: 50 },
        { id: 'e1', name: 'Unit test 1', exam_date: '2026-09-05', total_marks: 100 },
        { id: 'q1', name: 'Quiz', exam_date: '2026-09-10', total_marks: 10 },
      ],
      marks: [
        { exam_id: 'e1', student_id: 's1', score: 80, remarks: 'Good work' },
        { exam_id: 'e1', student_id: 's2', score: 60, remarks: null },
        { exam_id: 'e2', student_id: 's2', score: 40, remarks: null },
        { exam_id: 'q1', student_id: 's1', score: 9, remarks: 'Auto-graded online quiz' },
      ],
      quizExamIds: ['q1'],
      quizSubmissions: [
        { score: 9, max_score: 10 },
        { score: 7, max_score: 10 },
      ],
    })
    expect(d.assessments.map((a) => a.name)).toEqual(['Unit test 1', 'Unit test 2'])
    expect(d.assessments[0]).toMatchObject({ score: 80, percent: 80, classAverage: 70, grade: 'A' })
    // Not marked: no percent, but the class average still shows.
    expect(d.assessments[1]).toMatchObject({ score: null, percent: null, classAverage: 80, grade: '-' })
    expect(d.averagePercent).toBe(80)
    expect(d.quizzes).toEqual({ attempted: 2, averagePercent: 80 })
    expect(d.remarks).toEqual(['Good work'])
    expect(d.overallPercent).toBe(80)
    expect(d.grade).toBe('A')
  })

  it('falls back to the quiz average when there are no exams', () => {
    const d = buildReportCard({ ...base, quizSubmissions: [{ score: 19, max_score: 20 }] })
    expect(d.overallPercent).toBe(95)
    expect(d.grade).toBe('A+')
  })

  it('counts homework submitted and on time, and test papers submitted / graded', () => {
    const d = buildReportCard({
      ...base,
      homework: [
        { id: 'h1', due_date: '2026-09-10T18:29:59Z' },
        { id: 'h2', due_date: '2026-09-15T18:29:59Z' },
        { id: 'h3', due_date: '2026-09-25T18:29:59Z' },
      ],
      homeworkSubmissions: [
        { homework_id: 'h1', submitted_at: '2026-09-09T10:00:00Z' },
        { homework_id: 'h2', submitted_at: '2026-09-17T10:00:00Z' },
        { homework_id: 'other', submitted_at: '2026-09-01T10:00:00Z' },
      ],
      testPapers: [{ id: 't1' }, { id: 't2' }],
      testSubmissions: [
        { test_paper_id: 't1', grade: 'A', graded_at: '2026-09-12T00:00:00Z' },
        { test_paper_id: 't2', grade: null, graded_at: null },
      ],
    })
    expect(d.homework).toEqual({ assigned: 3, submitted: 2, onTime: 1 })
    expect(d.testPapers).toEqual({ assigned: 2, submitted: 2, graded: 1 })
  })

  it('reports fee status paid > pending > due with the method', () => {
    expect(summarizeFee([])).toMatchObject({ status: 'due', label: 'Due' })
    expect(summarizeFee([{ status: 'failed', amount: 100, payment_method: 'upi', paid_at: null }]).status).toBe('due')
    expect(summarizeFee([{ status: 'pending', amount: 150000, payment_method: 'gpay', paid_at: null }])).toMatchObject({ status: 'pending', method: 'GPay' })
    expect(
      summarizeFee([
        { status: 'pending', amount: 150000, payment_method: 'gpay', paid_at: null },
        { status: 'paid', amount: 150000, payment_method: 'cash', paid_at: '2026-09-03T00:00:00Z' },
      ])
    ).toMatchObject({ status: 'paid', label: 'Paid', method: 'Cash', amountPaise: 150000 })
  })

  it('builds a one-line summary', () => {
    const d = buildReportCard({ ...base, attendance: [{ status: 'present' }], payments: [{ status: 'paid', amount: 1, payment_method: 'upi', paid_at: null }] })
    expect(d.summary).toBe('Attendance 100% | Fee: Paid')
  })

  it('grades on the same bands as the app', () => {
    expect([gradeFor(95), gradeFor(90), gradeFor(80), gradeFor(60), gradeFor(40), gradeFor(39), gradeFor(null)]).toEqual(['A+', 'A+', 'A', 'B', 'C', 'D', '-'])
  })
})

describe('month helpers', () => {
  it('bounds a month in IST', () => {
    expect(monthRange(2, 2028)).toEqual({
      startDate: '2028-02-01',
      endDate: '2028-02-29',
      startTs: '2028-02-01T00:00:00+05:30',
      endTs: '2028-03-01T00:00:00+05:30',
    })
    expect(monthRange(12, 2026).endTs).toBe('2027-01-01T00:00:00+05:30')
  })

  it('takes the previous month in IST, across the year boundary', () => {
    // 31 Dec 2026 20:00 UTC is already 1 Jan 2027 in India.
    expect(previousMonthIST(new Date('2026-12-31T20:00:00Z'))).toEqual({ month: 12, year: 2026 })
    expect(previousMonthIST(new Date('2026-12-31T10:00:00Z'))).toEqual({ month: 11, year: 2026 })
  })

  it('rejects future months', () => {
    const now = new Date('2026-09-27T10:00:00Z')
    expect(isNotFutureMonth(9, 2026, now)).toBe(true)
    expect(isNotFutureMonth(10, 2026, now)).toBe(false)
  })
})

describe('report card PDF', () => {
  it('replaces characters the standard fonts cannot draw', () => {
    expect(pdfSafe('₹500 – ரவி')).toBe('Rs.500 – ???')
  })

  it('renders a PDF even with non-Latin names and many rows', async () => {
    const d = buildReportCard({
      ...base,
      student: { id: 's1', full_name: 'ரவி Kumar', email: null },
      exams: Array.from({ length: 60 }, (_, i) => ({ id: `e${i}`, name: `Weekly test ${i + 1}`, exam_date: '2026-09-05', total_marks: 25 })),
      marks: [{ exam_id: 'e0', student_id: 's1', score: 20, remarks: 'Consistent effort — keep practising algebra' }],
    })
    const bytes = await buildReportCardPdf(d)
    expect(Buffer.from(bytes.slice(0, 5)).toString()).toBe('%PDF-')
  })
})
