import { describe, expect, it } from 'vitest'
import { adminCanOpen, adminSectionList, adminSectionOf, adminSections, parseAdminSections } from './admin-scope'

// Mirrors the Flutter admin nav (test/admin_scope_test.dart).
const adminNavPaths = [
  '/admin',
  '/admin/students',
  '/admin/tutors',
  '/admin/parents',
  '/admin/batches',
  '/admin/timings',
  '/admin/linking',
  '/admin/exams',
  '/admin/question-papers',
  '/admin/payments',
  '/admin/finance',
  '/admin/analytics',
  '/admin/sheets',
  '/admin/search',
  '/admin/access',
]

describe('admin scope', () => {
  it('full admins open everything, including access management', () => {
    for (const p of adminNavPaths) expect(adminCanOpen(null, p), p).toBe(true)
  })

  it('a finance-only admin sees finance + always-open areas, never access management', () => {
    const scope = new Set(['finance'] as const)
    expect(adminCanOpen(scope, '/admin')).toBe(true)
    expect(adminCanOpen(scope, '/admin/search?q=x')).toBe(true)
    expect(adminCanOpen(scope, '/admin/notifications')).toBe(true)
    expect(adminCanOpen(scope, '/admin/payments')).toBe(true)
    expect(adminCanOpen(scope, '/admin/finance')).toBe(true)
    expect(adminCanOpen(scope, '/admin/students')).toBe(false)
    expect(adminCanOpen(scope, '/admin/batches/abc/enrollments')).toBe(false)
    expect(adminCanOpen(scope, '/admin/analytics')).toBe(false)
    expect(adminCanOpen(scope, '/admin/access')).toBe(false)
    expect(adminCanOpen(scope, '/admin/access?x=1')).toBe(false)
  })

  it('every admin nav item outside dashboard/search/access maps to a section', () => {
    const open = new Set(['/admin', '/admin/search', '/admin/access'])
    for (const p of adminNavPaths) {
      if (open.has(p)) continue
      expect(adminSectionOf(p), `${p} has no section`).not.toBeNull()
    }
    expect(adminSectionOf('/admin')).toBeNull()
    expect(adminSectionOf('/student/payments')).toBeNull()
    expect(adminSectionOf('/admin/batches/abc/enrollments')).toBe('batches')
  })

  it('parseAdminSections ignores unknown values', () => {
    expect(parseAdminSections(['finance', 'bogus', 'people'])).toEqual(new Set(['finance', 'people']))
    expect(parseAdminSections(null)).toBeNull()
    expect(parseAdminSections('finance')).toBeNull()
    expect(parseAdminSections([])).toEqual(new Set())
  })

  it('adminSectionList keeps the canonical order', () => {
    expect(adminSectionList(new Set(['insights', 'people']))).toEqual(['people', 'insights'])
    expect(adminSectionList(new Set(adminSections))).toEqual([...adminSections])
  })
})
