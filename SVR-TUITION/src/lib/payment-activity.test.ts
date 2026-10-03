import { describe, expect, it } from 'vitest'
import { auditEntry, auditKeyset, entryHasDiff, formatRupees, legacyEntries, parseAuditAction, type People } from '@/lib/payment-activity'

describe('payment activity log', () => {
  const people: People = new Map([
    ['a', { name: 'Admin One', role: 'admin' }],
    ['s', { name: 'Student', role: 'student' }],
  ])
  const row = {
    id: 'p1',
    student_id: 's',
    amount: 150000,
    status: 'paid',
    payment_method: 'cash',
    month: 9,
    year: 2026,
    paid_by: 'a',
    verified_by: 'a',
    created_at: '2026-09-01T10:00:00Z',
    verified_at: '2026-09-01T10:00:30Z',
  }

  it('legacy: recorder verifying in the same breath shows once', () => {
    const items = legacyEntries([row], null, people)
    expect(items.map((e) => e.action)).toEqual(['recorded'])
    expect(items[0].actorRole).toBe('admin')
    expect(items[0].studentName).toBe('Student')
  })

  it('legacy: later approval shows as its own entry; filters narrow', () => {
    const later = { ...row, verified_at: '2026-09-02T10:00:00Z' }
    expect(legacyEntries([later], null, people).map((e) => e.action)).toEqual(['approved', 'recorded'])
    expect(legacyEntries([later], 'approved', people).map((e) => e.id)).toEqual(['v-p1'])
    expect(legacyEntries([later], 'rejected', people)).toEqual([])
  })

  it('audit rows: unknown action → edited, null actor → System, diff detection', () => {
    const e = auditEntry({ id: 'x', action: 'weird', actor_id: null, amount: 100, old_amount: 50, created_at: '2026-09-01T00:00:00Z' }, people)
    expect(e.action).toBe('edited')
    expect(e.actorName).toBe('System')
    expect(entryHasDiff(e)).toBe(true)
    expect(parseAuditAction('status_changed')).toBe('status_changed')
    expect(auditKeyset('T', 'i')).toBe('created_at.lt."T",and(created_at.eq."T",id.lt.i)')
  })

  it('formats rupees from paise', () => {
    expect(formatRupees(150000)).toBe('₹1,500')
    expect(formatRupees(150050)).toBe('₹1,500.50')
  })
})
