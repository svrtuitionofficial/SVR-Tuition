import { afterEach, expect, it, vi } from 'vitest'
import { computeStudentDues } from './tuition-dues'
import { priceFee, type FeeSchedule } from './fee-schedule'

const schedule: FeeSchedule = {
  rules: { due_day: 10, grace_days: 5, join_cutoff_day: 15, late_fee_type: 'flat', late_fee_value: 5000, late_fee_recurring: false, late_fee_cap: null, installments_allowed: true },
  plans: [{ batch_id:'maths', monthly_fee:150000, effective_from:'2026-09-01' }],
  overrides: [{ custom_fee:null, discount_type:'percent', discount_value:10, label:'Sibling', valid_from:'2026-10-01', valid_to:null }],
  enrollments: [{ batch_id:'maths', enrolled_at:'2026-09-15T20:30:00Z', is_active:true }],
}

afterEach(() => vi.useRealTimers())

it('uses the IST admission cutoff and shows the balance after a verified installment', () => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date('2026-10-17T01:00:00Z'))
  expect(priceFee(schedule,2026,9,100000).basePaise).toBe(0)
  const dues = computeStudentDues('2026-09-15', [{ amount:50000, month:10, year:2026, status:'paid' }], 2026, undefined, undefined, schedule)
  expect(dues.currentMonthState).toMatchObject({
    status:'due', amountPaise:90000, canPay:true,
    breakdown:{ basePaise:150000, discountPaise:15000, lateFeePaise:5000, alreadyPaidPaise:50000 },
  })
})
