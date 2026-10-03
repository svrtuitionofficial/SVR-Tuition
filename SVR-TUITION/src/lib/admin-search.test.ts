import { describe, expect, it } from 'vitest'
import {
  amountPaise,
  batchSearchOr,
  groupResults,
  ilikeTerm,
  paymentRefOr,
  paymentTermIsRef,
  profileSearchOr,
  pushRecent,
  searchGroupLimit,
  searchKinds,
  searchKindsFor,
  studentSubtitle,
} from './admin-search'

// Mirrors /home/user/SVR-Flutter-/test/admin_search_helpers_test.dart.
describe('admin search helpers', () => {
  it('ilikeTerm drops PostgREST or() grammar and wildcards, collapses spaces', () => {
    expect(ilikeTerm('  ravi,(kumar)  %*"x\\y:z  ')).toBe('ravi kumar x y z')
    expect(ilikeTerm('john_doe')).toBe('john_doe')
  })

  it('or filters escape _ and list the right columns', () => {
    expect(batchSearchOr('a_b')).toBe('name.ilike.%a\\_b%,subject.ilike.%a\\_b%')
    expect(profileSearchOr('tutors', 'ra')).toBe('full_name.ilike.%ra%,email.ilike.%ra%,phone.ilike.%ra%')
    expect(profileSearchOr('students', 'ra')).toContain('mother_phone.ilike.%ra%')
    expect(profileSearchOr('student', 'ra')).toContain('father_name.ilike.%ra%')
  })

  it('amounts and payment refs', () => {
    expect(amountPaise('1500')).toBe(150000)
    expect(amountPaise(ilikeTerm('₹1,500.50'))).toBe(150050)
    expect(amountPaise('Rs 200')).toBe(20000)
    expect(amountPaise('UPI123')).toBeNull()
    expect(paymentRefOr('1500')).toBe('reference_id.ilike.%1500%,transaction_id.ilike.%1500%,amount.eq.150000')
    expect(paymentRefOr('UPI12')).not.toContain('amount')
    expect(paymentTermIsRef('ravi')).toBe(false)
    expect(paymentTermIsRef('T2309')).toBe(true)
  })

  it('pushRecent dedupes case-insensitively, caps at 8, ignores short terms', () => {
    const list = Array.from({ length: 8 }, (_, i) => `term${i}`)
    expect(pushRecent(list, 'TERM3')).toEqual(['TERM3', 'term0', 'term1', 'term2', 'term4', 'term5', 'term6', 'term7'])
    expect(pushRecent(list, 'a')).toBe(list)
    expect(pushRecent([], 'x'.repeat(60))[0]).toHaveLength(40)
  })

  it('studentSubtitle explains a parent match', () => {
    const s = { full_name: 'Asha', email: 'asha@x.com', phone: null, father_name: 'Ravi', father_phone: '999', mother_phone: '888' }
    expect(studentSubtitle(s, 'ravi')).toBe('Father · Ravi · 999')
    expect(studentSubtitle(s, 'asha')).toBe('asha@x.com · 999')
  })

  it('searchKindsFor hides groups outside the sub-admin scope', () => {
    expect(searchKindsFor(null)).toEqual(searchKinds)
    expect(searchKindsFor(new Set(['finance']))).toEqual(['payments'])
    expect(searchKindsFor(new Set(['people']))).toEqual(['students', 'tutors', 'parents'])
    expect(searchKindsFor(new Set())).toEqual([])
  })

  it('groupResults caps, flags hasMore, orders by kind, drops empty/failed groups', () => {
    const students = Array.from({ length: 6 }, (_, i) => ({ id: `s${i}`, full_name: `S${i}`, email: `s${i}@x.com`, is_active: i !== 0 }))
    const groups = groupResults(
      {
        batches: [{ id: 'b1', name: 'Maths 10', subject: null, is_active: true }],
        students,
        tutors: [],
        parents: null,
        payments: [{ id: 'p1', amount: 150000, status: 'paid', month: 3, year: 2025, reference_id: 'UPI99', student: { full_name: 'Asha', email: 'asha@x.com' } }],
      },
      '99'
    )
    expect(groups.map((g) => g.kind)).toEqual(['students', 'batches', 'payments'])
    expect(groups[0].hits).toHaveLength(searchGroupLimit)
    expect(groups[0].hasMore).toBe(true)
    expect(groups[0].hits[0].active).toBe(false)
    expect(groups[0].hits[0].href).toBe('/admin/students?q=s0%40x.com')
    expect(groups[1].hits[0].href).toBe('/admin/batches/b1/enrollments')
    expect(groups[1].hits[0].subtitle).toBe('Batch')
    const pay = groups[2].hits[0]
    expect(pay.title).toBe('Asha')
    expect(pay.subtitle).toContain('Mar 2025')
    expect(pay.subtitle).toContain('Ref UPI99')
    expect(pay.subtitle).toContain('₹1,500')
    expect(pay.href).toBe('/admin/payments?q=asha%40x.com')
  })
})
