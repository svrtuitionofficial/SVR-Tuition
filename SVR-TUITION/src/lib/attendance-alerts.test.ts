import { describe, expect, it } from 'vitest'
import { absenceAlertBody, absenceText, absentAlertKey } from './attendance-alerts'

describe('attendance alerts', () => {
  it('builds the parent message with the display date', () => {
    expect(absenceText({ full_name: 'Asha Rao' }, '2026-10-03', 'Class 8 Maths')).toBe(
      'Dear Parent, Asha Rao was marked absent today (3 Oct 2026) for Class 8 Maths at SVR Tuition. Please reach out if this is unexpected.'
    )
    expect(absenceText({ full_name: '  ' }, '2026-10-03', 'X')).toContain('your ward was marked absent')
  })

  it('targets the family and links to attendance', () => {
    expect(absenceAlertBody({ id: 's1', full_name: 'A', email: 'a@x.com' }, '2026-10-03', 'B')).toMatchObject({ recipients: 'family:s1', type: 'class', priority: 'high', link: '/student/attendance' })
    expect(absentAlertKey('b', '2026-10-03')).toBe('absent-alerts:b:2026-10-03')
  })
})
