import { describe, expect, it } from 'vitest'
import {
  ageBucketOf,
  ageOverdue,
  budgetLines,
  entryFromRow,
  feeFromPayment,
  feeMonths,
  financeCsv,
  istUtcBounds,
  lastSixMonths,
  mergedLedger,
  monthsTouching,
  nextReminderRuns,
  paiseToInput,
  parseRupeesToPaise,
  rangeLabel,
  resolvePeriod,
  rupees,
  summarizeFinance,
  wholeMonths,
} from './finance-math'

// Mirrors /home/user/SVR-Flutter-/test/finance_cockpit_math_test.dart.
describe('finance maths', () => {
  it('periods resolve like the web (IST dates, Indian FY, swapped custom range)', () => {
    expect(resolvePeriod('thisMonth', '2026-10-03')).toEqual({ start: '2026-10-01', end: '2026-10-31' })
    expect(resolvePeriod('lastMonth', '2026-01-15')).toEqual({ start: '2025-12-01', end: '2025-12-31' })
    expect(resolvePeriod('thisQuarter', '2026-11-20')).toEqual({ start: '2026-10-01', end: '2026-12-31' })
    expect(resolvePeriod('thisFy', '2026-02-01')).toEqual({ start: '2025-04-01', end: '2026-03-31' })
    expect(resolvePeriod('custom', '2026-10-03', { start: '2026-09-18', end: '2026-09-03' })).toEqual({ start: '2026-09-03', end: '2026-09-18' })
    expect(resolvePeriod('custom', '2026-10-03', null)).toEqual({ start: '2026-10-01', end: '2026-10-31' })
    expect(wholeMonths({ start: '2026-04-01', end: '2027-03-31' })).toBe(12)
    expect(wholeMonths({ start: '2026-09-03', end: '2026-09-18' })).toBeNull()
    expect(rangeLabel({ start: '2026-09-01', end: '2026-09-30' })).toBe('September 2026')
    expect(rangeLabel({ start: '2026-04-01', end: '2027-03-31' })).toBe('Apr 2026 – Mar 2027')
    expect(rangeLabel({ start: '2026-09-03', end: '2026-09-18' })).toBe('3 Sep 2026 – 18 Sep 2026')
    expect(istUtcBounds({ start: '2026-09-01', end: '2026-09-30' })).toEqual(['2026-08-31T18:30:00.000Z', '2026-09-30T18:30:00.000Z'])
    expect(monthsTouching({ start: '2026-11-15', end: '2027-01-02' })).toEqual([
      [2026, 11],
      [2026, 12],
      [2027, 1],
    ])
    expect(lastSixMonths('2026-03-10')[0]).toEqual([2025, 10])
    expect(lastSixMonths('2026-03-10')).toHaveLength(6)
  })

  it('summary, budgets and ledger follow the web finance maths', () => {
    const r = { start: '2026-09-01', end: '2026-09-30' }
    const fees = [
      feeFromPayment({ id: 'a', student_id: 's1', amount: 150000, status: 'paid', payment_method: 'cash', paid_at: '2026-09-10T05:00:00Z' })!,
      feeFromPayment({ id: 'b', student_id: 's2', amount: 100000, status: 'paid', payment_method: 'gpay', paid_at: '2026-08-31T19:00:00Z' })!, // 1 Sep IST
    ]
    expect(feeFromPayment({ id: 'c', amount: 0, status: 'paid', paid_at: '2026-09-01' }), '₹0 waiver is not income').toBeNull()
    expect(feeFromPayment({ id: 'd', amount: 500, status: 'pending', paid_at: '2026-09-01' })).toBeNull()
    const entries = [
      entryFromRow('expense', { id: 'e1', category: 'rent', title: 'Rent', amount: 800000, expense_date: '2026-09-05', payment_method: 'bank' }),
      entryFromRow('income', { id: 'i1', category: 'exam_fee', title: 'Mock exam', amount: 20000, income_date: '2026-09-07', payment_method: 'cash' }),
    ]
    const s = summarizeFinance(fees, entries, r)
    expect([s.feeIncome, s.otherIncome, s.expenses, s.cashIn, s.onlineIn, s.onlineOut]).toEqual([250000, 20000, 800000, 170000, 100000, 800000])
    const lines = budgetLines(s.byCategory, { rent: 700000, salary: 100000 }, { start: '2026-09-01', end: '2026-09-15' })
    expect(lines[0]).toEqual({ category: 'rent', spent: 800000, budget: 350000 })
    const ledger = mergedLedger(fees, entries, r, { s1: 'Priya' })
    expect(ledger.map((t) => t.id)).toEqual(['fee-a', 'income-i1', 'expense-e1', 'fee-b'])
    expect(ledger[0].title).toBe('Priya')
    const csv = financeCsv(r, fees, entries, { s1: 'Priya' }, {})
    expect(csv).toContain('Net profit,-5300,')
    expect(csv).toContain('2026-09-10,Fee,Tuition fee,Priya,Cash,1500,,,,')
    expect(rupees(125050)).toBe('₹1,250.50')
    expect(rupees(1234567800)).toBe('₹1,23,45,678')
  })

  it("expected uses each active student's last paid fee from their join month; waivers excluded", () => {
    const students = [
      { id: 's1', created_at: '2026-01-05T00:00:00Z' },
      { id: 's2', created_at: '2026-09-20T00:00:00Z' }, // joins in September
    ]
    const paid = [
      { student_id: 's1', amount: 120000, month: 8, year: 2026, created_at: '2026-08-02T00:00:00Z' },
      { student_id: 's1', amount: 150000, month: 9, year: 2026, created_at: '2026-09-02T00:00:00Z' },
      { student_id: 's2', amount: 0, month: 9, year: 2026, waived_at: '2026-09-21T00:00:00Z', created_at: '2026-09-21T00:00:00Z' },
      { student_id: 'gone', amount: 90000, month: 8, year: 2026, created_at: '2026-08-03T00:00:00Z' },
    ]
    const m = feeMonths(
      [
        [2026, 8],
        [2026, 9],
        [2026, 10],
      ],
      students,
      paid
    )
    expect(m[0]).toEqual({ year: 2026, month: 8, expected: 150000, collected: 210000 })
    expect(m[1], 's2 is waived for September').toEqual({ year: 2026, month: 9, expected: 150000, collected: 150000 })
    expect(m[2], 's2 has never paid: ₹1,000 default').toEqual({ year: 2026, month: 10, expected: 250000, collected: 0 })
  })

  it('overdue ageing buckets by days past due (due_date, else the 10th)', () => {
    const rows = [
      { id: '1', student_id: 's1', amount: 1000, status: 'pending', due_date: '2026-10-02' }, // 1 day
      { id: '2', student_id: 's1', amount: 2000, status: 'pending', month: 8, year: 2026 }, // due 10 Aug: 54 days
      { id: '3', student_id: 's2', amount: 4000, status: 'pending', due_date: '2026-07-01' }, // 94 days
      { id: '4', student_id: 's3', amount: 8000, status: 'pending', due_date: '2026-10-03' }, // due today: not overdue
      { id: '5', student_id: 's4', amount: 9000, status: 'paid', due_date: '2026-01-01' },
    ]
    const b = ageOverdue(rows, '2026-10-03')
    expect(b.map((x) => [x.count, x.amount])).toEqual([
      [1, 1000],
      [1, 2000],
      [1, 4000],
    ])
    // s1 is listed once, in the bucket of their oldest overdue payment, with both amounts.
    expect(b[1].students).toEqual([{ studentId: 's1', amount: 3000, payments: 2, maxDays: 54 }])
    expect(b[0].students).toEqual([])
    expect(ageBucketOf(rows[3], '2026-10-03')).toBeNull()
    expect(ageBucketOf(rows[2], '2026-10-03')).toBe(2)
  })

  it('next automatic runs follow the vercel.json crons in IST', () => {
    // 2026-10-03 08:00 IST
    let n = nextReminderRuns(new Date(Date.UTC(2026, 9, 3, 2, 30)))
    expect(n.dunning.getTime()).toBe(Date.UTC(2026, 9, 3, 9))
    expect(n.emails.getTime()).toBe(Date.UTC(2026, 9, 10, 8, 30))
    // Already ran today / after 9 am → tomorrow; emails after the 10th → next month.
    n = nextReminderRuns(new Date(Date.UTC(2026, 9, 3, 2, 30)), '2026-10-03')
    expect(n.dunning.getTime()).toBe(Date.UTC(2026, 9, 4, 9))
    n = nextReminderRuns(new Date(Date.UTC(2026, 11, 31, 18, 0))) // 31 Dec 23:30 IST: rolls over the year
    expect(n.dunning.getTime()).toBe(Date.UTC(2027, 0, 1, 9))
    expect(nextReminderRuns(new Date(Date.UTC(2026, 11, 11))).emails.getTime()).toBe(Date.UTC(2027, 0, 10, 8, 30))
  })

  it('rupee input parsing', () => {
    expect(parseRupeesToPaise('₹1,250.5')).toBe(125050)
    expect(parseRupeesToPaise('12.345')).toBeNull()
    expect(parseRupeesToPaise('')).toBeNull()
    expect(paiseToInput(125050)).toBe('1250.5')
    expect(paiseToInput(80000)).toBe('800')
  })
})
