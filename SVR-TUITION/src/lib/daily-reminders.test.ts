import { describe, expect, it } from 'vitest'
import { buildStudentReminder, pendingFor } from '@/lib/daily-reminders'

const hw = (id: string, student_id: string | null = null) => ({ id, title: `HW ${id}`, batch_id: 'b1', student_id })

describe('daily reminders', () => {
  it('skips homework the student already submitted and homework assigned to someone else', () => {
    const items = [hw('h1'), hw('h2'), hw('h3', 's2')]
    expect(pendingFor(items, 's1', new Set(['h1:s1'])).map((i) => i.id)).toEqual(['h2'])
    expect(pendingFor(items, 's2', new Set(['h1:s1'])).map((i) => i.id)).toEqual(['h1', 'h2', 'h3'])
  })

  it('morning: homework due today only; nothing when all submitted', () => {
    expect(buildStudentReminder('morning', [], [{ subject: 'Maths', title: 'Test 1' }])).toBeNull()
    expect(buildStudentReminder('morning', [{ subject: 'Maths', title: 'Sheet 3' }], [])).toMatchObject({ title: '⏰ Homework due today', url: '/student/homework' })
    expect(buildStudentReminder('morning', [{ subject: 'Maths', title: 'A' }, { subject: 'Maths', title: 'B' }], [])?.title).toBe('⏰ 2 homework due today')
  })

  it('evening: keeps the old homework and test messages', () => {
    expect(buildStudentReminder('evening', [], [])).toBeNull()
    expect(buildStudentReminder('evening', [{ subject: 'Maths', title: 'Sheet 3' }], [])?.title).toBe('📝 Homework Due Tomorrow')
    expect(buildStudentReminder('evening', [], [{ subject: 'Maths', title: 'Unit 2' }])).toMatchObject({ title: '📋 Test Tomorrow', url: '/student/test-papers' })
    expect(buildStudentReminder('evening', [{ subject: 'Maths', title: 'A' }], [{ subject: 'Maths', title: 'B' }])?.title).toBe('📚 Tomorrow: Homework & Test Reminders')
  })
})
