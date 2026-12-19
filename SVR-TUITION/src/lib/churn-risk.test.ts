import { describe, expect, it } from 'vitest'
import { computeChurnRisk, loadChurnRisk, type ChurnInputs } from './churn-risk'

const base = (over: Partial<ChurnInputs> = {}): ChurnInputs => ({
  ids: ['s1'],
  enrollments: [{ student_id: 's1', batch_id: 'b1' }],
  attendance: [],
  homework: [],
  submitted: new Set(),
  marks: [],
  payments: [],
  today: '2026-10-03',
  d21: '2026-09-12',
  ...over,
})

const att = (date: string, status: string, student_id = 's1') => ({ student_id, date, status })

describe('computeChurnRisk', () => {
  it('returns nothing for a student with no signals', () => {
    expect(computeChurnRisk(base())).toEqual([])
  })

  it('flags an attendance drop of more than 20 points vs the prior 3 weeks', () => {
    const rows = [
      att('2026-08-25', 'present'), att('2026-08-28', 'present'), att('2026-09-01', 'present'), att('2026-09-05', 'present'),
      att('2026-09-15', 'absent'), att('2026-09-20', 'present'), att('2026-09-25', 'absent'),
    ]
    const [r] = computeChurnRisk(base({ attendance: rows }))
    expect(r.flags).toEqual(['attendance'])
    expect(r.reasons).toEqual(['Attendance 33% (was 100%)'])
  })

  it('flags attendance under 50% in the last 3 weeks with 3+ classes', () => {
    const rows = [att('2026-09-15', 'absent'), att('2026-09-20', 'absent'), att('2026-09-25', 'present')]
    const [r] = computeChurnRisk(base({ attendance: rows }))
    expect(r.reasons).toEqual(['Attendance 33% last 3 weeks'])
  })

  it('flags 2+ most recent written homework not submitted, stopping at the first submission', () => {
    const homework = [
      { id: 'h1', batch_id: 'b1', student_id: null, due_date: '2026-09-20T10:00:00Z' },
      { id: 'h2', batch_id: 'b1', student_id: null, due_date: '2026-09-25T10:00:00Z' },
      { id: 'h3', batch_id: 'b1', student_id: 's1', due_date: '2026-09-28T10:00:00Z' },
    ]
    expect(computeChurnRisk(base({ homework, submitted: new Set(['h1:s1']) }))[0].reasons).toEqual(['2 homework missed in a row'])
    expect(computeChurnRisk(base({ homework, submitted: new Set(['h3:s1']) }))).toEqual([])
  })

  it('flags a latest test under 40% (object or array exam embed)', () => {
    expect(computeChurnRisk(base({ marks: [{ student_id: 's1', score: 12, exam: { total_marks: 50 } }] }))[0].reasons).toEqual(['Last test 24%'])
    expect(computeChurnRisk(base({ marks: [{ student_id: 's1', score: 12, exam: [{ total_marks: 50 }] }] }))[0].reasons).toEqual(['Last test 24%'])
    expect(computeChurnRisk(base({ marks: [{ student_id: 's1', score: 45, exam: { total_marks: 50 } }] }))).toEqual([])
  })

  it('flags a pending fee overdue by more than 15 days, deriving the due day from month/year', () => {
    expect(computeChurnRisk(base({ payments: [{ student_id: 's1', due_date: null, month: 9, year: 2026 }] }))[0].reasons).toEqual(['Fee overdue 23 days'])
    expect(computeChurnRisk(base({ payments: [{ student_id: 's1', due_date: '2026-09-25', month: 9, year: 2026 }] }))).toEqual([])
  })

  it('sorts students with more flags first', () => {
    const out = computeChurnRisk(
      base({
        ids: ['s1', 's2'],
        enrollments: [{ student_id: 's1', batch_id: 'b1' }, { student_id: 's2', batch_id: 'b1' }],
        marks: [{ student_id: 's1', score: 1, exam: { total_marks: 50 } }, { student_id: 's2', score: 1, exam: { total_marks: 50 } }],
        payments: [{ student_id: 's2', due_date: null, month: 8, year: 2026 }],
      })
    )
    expect(out.map((r) => r.studentId)).toEqual(['s2', 's1'])
  })
})

it('pages in stable order and limits submission reads to three concurrent chunks', async () => {
  let active = 0
  let peak = 0
  const sizes: number[] = []
  const client = {
    from(table: string) {
      let ids: string[] = []
      const order: string[] = []
      return {
        select() { return this },
        eq() { return this },
        gte() { return this },
        lte() { return this },
        in(_key: string, values: string[]) { ids = values; return this },
        order(key: string) { order.push(key); return this },
        async range() {
          expect(order.at(-1)).toBe('id')
          if (table === 'enrollments') return { data: [{ student_id: 's1', batch_id: 'b1' }] }
          if (table === 'homework') return { data: Array.from({ length: 601 }, (_, i) => ({
            id: String(i), batch_id: 'b1', due_date: String(1000 + i),
          })) }
          if (table === 'homework_submissions') {
            sizes.push(ids.length)
            peak = Math.max(peak, ++active)
            await Promise.resolve()
            active--
            if (ids.includes('600')) return { data: [{ student_id: 's1', homework_id: '600' }] }
          }
          return { data: [] }
        },
      }
    },
  }
  expect(await loadChurnRisk(client as unknown as Parameters<typeof loadChurnRisk>[0])).toEqual([])
  expect(sizes).toEqual([200, 200, 200, 1])
  expect(peak).toBe(3)
})
