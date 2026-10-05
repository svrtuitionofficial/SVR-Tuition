import { describe, expect, it } from 'vitest'
import { PDFDocument } from 'pdf-lib'
import { buildReportCardPdf, pdfSafe, reportNumber, toneFor } from './pdf'
import type { ReportCardData } from './data'

const card: ReportCardData = {
  studentId: '1a2b3c4d-1111-4111-8111-111111111111',
  studentName: 'Ravi Kumar',
  studentEmail: 'ravi@example.com',
  month: 9,
  year: 2026,
  monthLabel: 'September 2026',
  batchNames: ['Class 10 Maths'],
  attendance: { present: 18, late: 3, absent: 2, total: 23, percent: 91, lateMinutes: 100 },
  assessments: [{ name: 'Unit Test 1', date: '2026-09-04', score: 46, total: 50, percent: 92, classAverage: 71, grade: 'A+' }],
  averagePercent: 92,
  testPapers: { assigned: 1, submitted: 1, graded: 1 },
  homework: { assigned: 4, submitted: 3, onTime: 3 },
  quizzes: { attempted: 0, averagePercent: null },
  fee: { status: 'paid', label: 'Paid', amountPaise: 150000, method: 'UPI', paidAt: '2026-09-05T10:00:00Z' },
  remarks: ['Good progress'],
  overallPercent: 92,
  grade: 'A+',
  summary: 'Great month.',
}

describe('report card pdf', () => {
  it('fits a typical month on one A4 page', async () => {
    const doc = await PDFDocument.load(await buildReportCardPdf(card))
    expect(doc.getPageCount()).toBe(1)
    expect(doc.getTitle()).toContain('Ravi Kumar')
  })

  it('flows long assessment lists and empty months without throwing', async () => {
    const many = { ...card, assessments: Array.from({ length: 40 }, (_, i) => ({ ...card.assessments[0], name: `Test ${i + 1}` })) }
    expect((await PDFDocument.load(await buildReportCardPdf(many))).getPageCount()).toBeGreaterThan(1)
    const empty = {
      ...card,
      studentName: 'தமிழ் Name ₹',
      attendance: { present: 0, late: 0, absent: 0, total: 0, percent: null, lateMinutes: 0 },
      assessments: [],
      remarks: [],
      overallPercent: null,
      grade: '-',
    }
    expect((await PDFDocument.load(await buildReportCardPdf(empty))).getPageCount()).toBe(1)
  })

  it('formats helpers', () => {
    expect(reportNumber(card)).toBe('RC-202609-1A2B3C')
    expect(pdfSafe('₹100 தமிழ்')).toBe('Rs.100 ?????')
    expect([toneFor(90), toneFor(65), toneFor(45), toneFor(10), toneFor(null)]).toEqual(['good', 'info', 'warn', 'bad', 'none'])
  })
})
