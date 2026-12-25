import { describe, expect, it } from 'vitest'
import { canRoleAccessPath, getDashboardPathForRole, mapLegacyParentPath } from '@/lib/role-permissions'

describe('role-permissions', () => {
  it('returns dashboard paths for known roles (parent unified with student)', () => {
    expect(getDashboardPathForRole('admin')).toBe('/admin')
    expect(getDashboardPathForRole('tutor')).toBe('/tutor')
    expect(getDashboardPathForRole('student')).toBe('/student')
    expect(getDashboardPathForRole('parent')).toBe('/student')
  })

  it('falls back to login for unknown role', () => {
    expect(getDashboardPathForRole('guest')).toBe('/login')
  })

  it('enforces role route access', () => {
    expect(canRoleAccessPath('student', '/student/calendar')).toBe(true)
    expect(canRoleAccessPath('student', '/tutor/calendar')).toBe(false)
    expect(canRoleAccessPath('admin', '/tutor/calendar')).toBe(true)
    expect(canRoleAccessPath('parent', '/student/results')).toBe(true)
  })

  it('maps legacy /parent/* paths to /student/* preserving query strings', () => {
    expect(mapLegacyParentPath('/parent')).toBe('/student')
    expect(mapLegacyParentPath('/parent/')).toBe('/student')
    expect(mapLegacyParentPath('/parent/payments?pay=abc')).toBe('/student/payments?pay=abc')
    expect(mapLegacyParentPath('/parent/work-done')).toBe('/student/work-done')
    expect(mapLegacyParentPath('/parent/doubts/d1')).toBe('/student/doubts/d1')
    expect(mapLegacyParentPath('/parent/unknown')).toBe('/student')
    expect(mapLegacyParentPath('/student/calendar')).toBeNull()
  })

  it('allows unrestricted public paths', () => {
    expect(canRoleAccessPath('student', '/login')).toBe(true)
  })
})
