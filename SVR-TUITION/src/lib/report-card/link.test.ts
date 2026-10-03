import { beforeEach, describe, expect, it } from 'vitest'
import { signReportCardLink, verifyReportCardLink } from './link'

describe('report card links', () => {
  beforeEach(() => {
    process.env.FILE_ACCESS_SECRET = 'test-secret'
  })

  it('round-trips the student + month and expires after 30 days', () => {
    const now = Date.UTC(2026, 9, 1)
    const token = signReportCardLink({ studentId: 'a1b2', month: 9, year: 2026 }, { now })
    expect(token).toMatch(/^a1b2\.9\.2026\.\d+\./)
    expect(verifyReportCardLink(token, now)).toEqual({ studentId: 'a1b2', month: 9, year: 2026, expiresAt: now + 30 * 86_400_000 })
    expect(verifyReportCardLink(token, now + 29 * 86_400_000)).not.toBeNull()
    expect(verifyReportCardLink(token, now + 31 * 86_400_000)).toBeNull()
  })

  it('rejects tampering, garbage and a different secret', () => {
    const token = signReportCardLink({ studentId: 'a1b2', month: 9, year: 2026 })!
    expect(verifyReportCardLink(token.replace('a1b2', 'zzzz'))).toBeNull()
    expect(verifyReportCardLink(token.replace('.9.', '.8.'))).toBeNull()
    expect(verifyReportCardLink('nope')).toBeNull()
    expect(verifyReportCardLink(null)).toBeNull()
    process.env.FILE_ACCESS_SECRET = 'other'
    expect(verifyReportCardLink(token)).toBeNull()
  })
})
