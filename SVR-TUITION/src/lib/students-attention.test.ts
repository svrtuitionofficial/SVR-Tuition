import { describe, expect, it } from 'vitest'
import { absentStreakOf, assessAttention, filterAttentionStudents, marksTrendOf, rankNeedsAttention, type AttentionStudent } from './students-attention'

const s = (id: string, o: { name?: string; risk?: number; batches?: string[]; phone?: string } = {}): AttentionStudent => ({
  id,
  fullName: o.name ?? id,
  email: `${id}@x.in`,
  risk: o.risk ?? 0,
  batchIds: o.batches ?? [],
  parentPhone: o.phone ?? null,
  attendancePct: null,
  fee: null,
  reasons: [],
})

describe('students-attention (mirrors test/tutor_students_attention_test.dart)', () => {
  it('absentStreakOf counts leading absences only', () => {
    expect(absentStreakOf(['absent', 'absent', 'present', 'absent'])).toBe(2)
    expect(absentStreakOf(['present', 'absent'])).toBe(0)
    expect(absentStreakOf([])).toBe(0)
  })

  it('marksTrendOf compares latest vs previous window (max 3)', () => {
    expect(marksTrendOf([80])).toBeNull()
    expect(marksTrendOf([60, 80])).toBe(-20)
    expect(marksTrendOf([50, 50, 50, 90, 90, 90, 10])).toBe(-40)
  })

  it('assessAttention weights signals and reuses churn reasons', () => {
    const calm = assessAttention({ attendancePct: 92 })
    expect(calm.score).toBe(0)
    expect(calm.reasons).toEqual([])

    const hot = assessAttention({ attendancePct: 40, absentStreak: 3, marksDelta: -18, feeDue: true, churn: { homework: '2 homework missed in a row' } })
    expect(hot.reasons).toEqual(['3 absences in a row', 'Attendance 40%', 'Marks ↓ 18%', '2 homework missed in a row', 'Fee due'])
    expect(hot.score).toBe(3 + 3 + 2 + 2 + 1)

    // Churn's richer attendance / overdue copy replaces the plain rate and "Fee due".
    const churned = assessAttention({ attendancePct: 60, feeDue: true, churn: { attendance: 'Attendance 40% (was 90%)', fees: 'Fee overdue 20 days' } })
    expect(churned.reasons).toEqual(['Attendance 40% (was 90%)', 'Fee overdue 20 days'])
  })

  it('rankNeedsAttention drops zero-risk and sorts by risk then name', () => {
    const ranked = rankNeedsAttention([s('a', { name: 'Zed', risk: 2 }), s('b', { risk: 0 }), s('c', { name: 'Amy', risk: 2 }), s('d', { risk: 7 })])
    expect(ranked.map((x) => x.id)).toEqual(['d', 'c', 'a'])
  })

  it('filterAttentionStudents matches name, phone digits and batch', () => {
    const list = [s('a', { name: 'Ravi', batches: ['b1'], phone: '+91 98765 43210' }), s('b', { name: 'Meena', batches: ['b2'] })]
    expect(filterAttentionStudents(list, { query: 'mee' }).map((x) => x.id)).toEqual(['b'])
    expect(filterAttentionStudents(list, { query: '4321' }).map((x) => x.id)).toEqual(['a'])
    expect(filterAttentionStudents(list, { batchId: 'b2' }).map((x) => x.id)).toEqual(['b'])
    expect(filterAttentionStudents(list, { query: '43' })).toEqual([])
  })
})
