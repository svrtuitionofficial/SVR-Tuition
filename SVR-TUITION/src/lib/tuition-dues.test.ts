import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { computeStudentDues, isExemptPaymentRecord, type DuesPaymentRow } from '@/lib/tuition-dues'

type Row = DuesPaymentRow & { id: string }

const row = (id: string, p: Partial<Row>): Row => ({ id, amount: 150000, status: 'paid', month: null, year: 2026, ...p })

describe('tuition-dues', () => {
  beforeEach(() => {
    vi.useFakeTimers()
    vi.setSystemTime(new Date(2026, 9, 3, 10, 0, 0)) // 3 Oct 2026, local time
  })
  afterEach(() => vi.useRealTimers())

  it('flags waived / zero-amount paid rows as exempt', () => {
    expect(isExemptPaymentRecord(row('a', { waived_at: '2026-01-01' }))).toBe(true)
    expect(isExemptPaymentRecord(row('b', { description: 'Fee Waived / Exempted for March 2026' }))).toBe(true)
    expect(isExemptPaymentRecord(row('c', { amount: 0, status: 'paid' }))).toBe(true)
    expect(isExemptPaymentRecord(row('d', { amount: 0, status: 'pending' }))).toBe(false)
    expect(isExemptPaymentRecord(row('e', { amount: 150000 }))).toBe(false)
    expect(isExemptPaymentRecord(null)).toBe(false)
  })

  it('builds the 12-month grid from the join date and payment rows', () => {
    // Newest first, as the screens load them.
    const payments: Row[] = [
      row('sep', { month: 9, status: 'pending', transaction_id: 'UTR123', amount: 150000 }),
      row('aug', { month: 8, amount: 150000 }),
      row('jul', { month: 7, amount: 120000 }), // older fee: the monthly rate comes from the latest paid row
      row('mar', { month: 3, amount: 0, status: 'paid', waived_at: '2026-06-01T00:00:00Z' }),
    ]
    const d = computeStudentDues('2026-06-15T00:00:00Z', payments, 2026)

    expect(d.monthlyFeePaise).toBe(150000)
    expect(d.months.map((m) => m.status)).toEqual([
      'not_enrolled', 'not_enrolled', 'exempt', 'not_enrolled', 'not_enrolled',
      'overdue', 'paid', 'paid', 'verifying', 'due', 'upcoming', 'upcoming',
    ])
    expect(d.months[2].amountPaise).toBe(0)
    expect(d.months[6].amountPaise).toBe(120000)
    expect(d.months[8].paymentRecord?.id).toBe('sep')
    expect(d.months[8].canPay).toBe(false)
    expect(d.months[5].label).toBe('June (Past Due)')
    expect(d.months[9].label).toBe('October (This Month)')
    expect(d.months[10].shortMonthName).toBe('NOV')

    expect(d.previousDuesPaise).toBe(150000) // June
    expect(d.currentMonthDuePaise).toBe(150000)
    expect(d.totalDuePaise).toBe(300000)
    expect(d.unpaidMonths.map((m) => m.month)).toEqual([6, 10])
    expect(d.oldestUnpaidMonth?.month).toBe(6)
    expect(d.currentMonthState?.month).toBe(10)
    expect(d.nextMonthState?.month).toBe(11)
    expect(d.advanceMonths.map((m) => m.month)).toEqual([11, 12])
    expect(d.totalPaidPaise).toBe(270000)
    expect(d.thisYearPaidPaise).toBe(270000)
    expect(d.availableYears).toEqual([2026, 2025])
  })

  it('treats every month as unpaid-from-January when there is no join date, and clears the balance when paid up', () => {
    const d = computeStudentDues(null, [], 2026)
    expect(d.monthlyFeePaise).toBe(100000)
    expect(d.unpaidMonths.length).toBe(10) // Jan–Oct
    expect(d.totalDuePaise).toBe(1000000)

    const paid = Array.from({ length: 10 }, (_, i) => row(`m${i + 1}`, { month: i + 1, amount: 100000 })).reverse()
    const cleared = computeStudentDues('2026-01-01T00:00:00Z', paid, 2026)
    expect(cleared.totalDuePaise).toBe(0)
    expect(cleared.unpaidMonths).toEqual([])
    expect(cleared.currentMonthState?.status).toBe('paid')
  })

  it('uses an explicit fee start over the join date and lists past years for the picker', () => {
    const d = computeStudentDues('2024-02-01T00:00:00Z', [row('x', { month: 1, year: 2024 })], 2026, undefined, { month: 8, year: 2026 })
    expect(d.months.slice(0, 7).every((m) => m.status === 'not_enrolled')).toBe(true)
    expect(d.months[7].status).toBe('overdue')
    expect(d.availableYears).toEqual([2026, 2025, 2024])

    const prev = computeStudentDues('2025-11-01T00:00:00Z', [], 2025)
    expect(prev.months.map((m) => m.status).filter((s) => s === 'overdue')).toHaveLength(2) // Nov, Dec 2025
    expect(prev.currentMonthState).toBeNull()
  })

  it('wraps the next-month advance into January after December', () => {
    vi.setSystemTime(new Date(2026, 11, 20))
    const d = computeStudentDues('2026-01-01T00:00:00Z', [], 2026)
    expect(d.nextMonthState).toBeNull() // January 2027 is not in the 2026 grid
    const next = computeStudentDues('2026-01-01T00:00:00Z', [], 2027)
    expect(next.nextMonthState?.month).toBe(1)
    expect(next.nextMonthState?.status).toBe('upcoming')
  })
})
