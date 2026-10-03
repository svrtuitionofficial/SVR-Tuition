import { describe, expect, it } from 'vitest'
import {
  dunningFromJson,
  dunningSummary,
  duesReminderText,
  familyPhone,
  fetchAllRows,
  filterForExport,
  paymentReminderText,
  paymentsCsv,
  reminderSummary,
  studentLabel,
  type AdminStudent,
} from '@/lib/payments-admin'
import { computeStudentDues } from '@/lib/tuition-dues'
import type { PaymentRow } from '@/lib/payments-common'

const student: AdminStudent = { id: 's1', full_name: 'Asha Rao', email: 'asha@example.com', phone: '9111111111', father_phone: '', mother_phone: '9222222222' }

const pay = (p: Partial<PaymentRow>): PaymentRow => ({ id: 'p1', student_id: 's1', amount: 150000, status: 'pending', month: 10, year: 2026, created_at: '2026-10-01T00:00:00Z', ...p })

describe('payments-admin helpers', () => {
  it('pages through PostgREST 1000-row caps until a short page', async () => {
    const calls: [number, number][] = []
    const rows = await fetchAllRows<number>(async (from, to) => {
      calls.push([from, to])
      const size = from === 0 ? 3 : 1
      return { data: Array.from({ length: size }, (_, i) => from + i), error: null }
    }, 3)
    expect(rows).toEqual([0, 1, 2, 3])
    expect(calls).toEqual([
      [0, 2],
      [3, 5],
    ])
    await expect(fetchAllRows(async () => ({ data: null, error: { message: 'boom' } }))).rejects.toThrow('boom')
  })

  it('prefers the parents’ phone numbers and the full name', () => {
    expect(familyPhone(student)).toBe('9222222222')
    expect(familyPhone({ ...student, mother_phone: null })).toBe('9111111111')
    expect(familyPhone({ ...student, mother_phone: null, phone: null })).toBeNull()
    expect(studentLabel(student)).toBe('Asha Rao')
    expect(studentLabel({ ...student, full_name: '' })).toBe('asha@example.com')
  })

  it('merges dunning settings over the defaults', () => {
    expect(dunningFromJson(null)).toEqual({ enabled: true, beforeDue: true, dueDay: true, overdueWeekly: true, lastRunDate: null })
    expect(dunningFromJson({ enabled: false, lastRunDate: '2026-10-02' })).toMatchObject({ enabled: false, dueDay: true, lastRunDate: '2026-10-02' })
  })

  it('summarises dunning and reminder-email runs', () => {
    expect(dunningSummary({ skipped: true, reason: 'Fee reminders already ran today.' })).toBe('Fee reminders already ran today.')
    expect(dunningSummary({ studentsReminded: 4, stages: { upcoming: 1, due: 2, overdue: 1 }, notifications: 8, pushSent: 6, stoppedEarly: true, remaining: 3 })).toBe(
      'Reminded 4 student(s)\n1 upcoming · 2 due today · 1 overdue\n8 alerts, 6 push delivered\n3 left (time limit) — run again'
    )

    expect(reminderSummary({ skipped: true })).toEqual({ text: 'No unpaid students found for reminders', ok: true })
    expect(reminderSummary({ sentEmails: 0, failures: [{ reason: 'SMTP down' }] })).toEqual({ text: 'No reminder emails were accepted by the mail server. SMTP down', ok: false })
    expect(reminderSummary({ sentEmails: 3, failedEmails: 1, remindersMarked: 4 })).toEqual({ text: 'Partial: 3 accepted, 1 failed, 4 record(s) covered.', ok: true })
    expect(reminderSummary({ sentEmails: 5, remindersMarked: 5, stoppedForLimit: true, remaining: 2 })).toEqual({
      text: '5 email(s) sent for 5 unpaid record(s).\n2 left (mail limit) — the 11th/12th runs resume them',
      ok: true,
    })
  })

  it('writes WhatsApp reminders quoting the configured UPI account', () => {
    const account = { id: 'x', label: 'X', upiId: 'svr@ybl', phone: '9', merchantName: 'SVR Tuition' }
    const text = paymentReminderText(pay({}), student, account)
    expect(text).toContain('₹1,500 for Asha Rao (October 2026) is pending')
    expect(text).toContain('to svr@ybl (SVR Tuition)')
    expect(text).toContain('upi://pay?pa=svr%40ybl')

    const dues = computeStudentDues('2020-01-01T00:00:00Z', [], 2026)
    const bulk = duesReminderText({ student, payments: [], dues }, account)
    expect(bulk).toContain('is pending for: ')
    expect(bulk).toContain(`(Total: ₹${(dues.totalDuePaise / 100).toLocaleString('en-IN')})`)
    expect(bulk).toContain('Or open SVR Tuition app → Fee Status → Pay.')
  })

  it('exports the filtered rows as CSV', () => {
    const rows = [pay({ id: 'a', status: 'paid', month: 9, description: 'Sep, "fee"' }), pay({ id: 'b', status: 'pending', month: 10 })]
    expect(filterForExport(rows, 'paid', null, null).map((r) => r.id)).toEqual(['a'])
    expect(filterForExport(rows, null, 10, 2026).map((r) => r.id)).toEqual(['b'])
    const csv = paymentsCsv(rows, new Map([[student.id, student]]))
    const lines = csv.split('\n')
    expect(lines[0]).toBe('Student,Email,Amount,Status,Description,Due Date,Paid Date,Created')
    expect(lines[1]).toContain('Asha Rao,asha@example.com,₹1500.00,Paid,"Sep, ""fee"""')
    expect(lines[2]).toContain('Fee for 10/2026')
  })
})
