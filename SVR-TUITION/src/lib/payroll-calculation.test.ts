import { expect, it } from 'vitest'
import { calculatePayroll, type PayRule } from './payroll-calculation'

it('counts each register once and preserves whole paise when splitting a fixed salary', () => {
  const base: PayRule = { id: 'monthly', tutor_id: 'tutor', batch_id: null, type: 'fixed_monthly', rate: 10001, effective_from: '2026-08-01', notes: null }
  const { lines } = calculatePayroll({
    rules: [base, { ...base, id: 'hourly', batch_id: 'a', type: 'per_hour', rate: 6000 }],
    registers: [{ tutor_id: 'tutor', batch_id: 'a', date: '2026-10-03' }, { tutor_id: 'tutor', batch_id: 'a', date: '2026-10-03' }, { tutor_id: 'tutor', batch_id: 'b', date: '2026-10-08' }],
    batches: [{ id: 'a', name: 'Maths', schedule: { time: '17:00-18:30' } }, { id: 'b', name: 'Science', schedule: null }],
    assignments: [{ tutor_id: 'tutor', batch_id: 'a' }, { tutor_id: 'tutor', batch_id: 'b' }],
    enrollments: [], timings: [], tutors: [{ id: 'tutor' }], monthEnd: '2026-10-31',
  })
  expect(lines).toHaveLength(1)
  expect(lines[0]).toMatchObject({ classes: 2, minutes: 150, base_amount: 19001, batch_share: { a: 14001, b: 5000 } })
})
