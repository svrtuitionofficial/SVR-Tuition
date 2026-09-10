import { describe, expect, it } from 'vitest'
import { canRoleAccessPath, getDashboardPathForRole } from '@/lib/role-permissions'

describe('role-permissions', () => {
  it('returns dashboard paths for known roles', () => {
    expect(getDashboardPathForRole('admin')).toBe('/admin')
    expect(getDashboardPathForRole('tutor')).toBe('/tutor')
    expect(getDashboardPathForRole('student')).toBe('/student')
    expect(getDashboardPathForRole('parent')).toBe('/parent')
  })

  it('falls back to login for unknown role', () => {
    expect(getDashboardPathForRole('guest')).toBe('/login')
  })

  it('enforces role route access', () => {
    expect(canRoleAccessPath('student', '/student/calendar')).toBe(true)
    expect(canRoleAccessPath('student', '/tutor/calendar')).toBe(false)
    expect(canRoleAccessPath('admin', '/tutor/calendar')).toBe(true)
    expect(canRoleAccessPath('parent', '/parent/results')).toBe(true)
  })

  it('allows unrestricted public paths', () => {
    expect(canRoleAccessPath('student', '/login')).toBe(true)
  })
})
