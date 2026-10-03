import { describe, expect, it } from 'vitest'
import { ApiError, parseRoster, recentReportMonths, reportCardWhatsAppMessage, reportMonthLabel, runEmailChunks, toWhatsAppNumber, type ReportCardSummary } from './shared'

describe('recentReportMonths', () => {
  it('IST month first, wraps the year, never future, last month is index 1', () => {
    const ms = recentReportMonths(new Date(Date.UTC(2026, 0, 15, 6)))
    expect(ms).toHaveLength(12)
    expect(ms[0]).toEqual({ month: 1, year: 2026 })
    expect(ms[1]).toEqual({ month: 12, year: 2025 })
    expect(ms[11]).toEqual({ month: 2, year: 2025 })
    // 28 Feb 19:00 UTC is already 1 March in IST.
    expect(recentReportMonths(new Date(Date.UTC(2026, 1, 28, 19)))[0]).toEqual({ month: 3, year: 2026 })
    expect(reportMonthLabel(ms[1])).toBe('December 2025')
  })
})

const s: ReportCardSummary = {
  link: 'https://x/pdf?token=t',
  studentName: 'Asha',
  monthLabel: 'September 2026',
  feeStatus: 'Paid',
  grade: 'A',
  summary: '',
  attendancePercent: 92,
  averagePercent: 81.5,
  lateCount: 2,
  lateMinutes: 15,
}

describe('reportCardWhatsAppMessage', () => {
  it('headline numbers, one-line note, greeting by relation', () => {
    const msg = reportCardWhatsAppMessage({ relation: 'Father', contactName: 'Ravi', s, note: ' Great work\n in algebra! ' })
    expect(msg.startsWith('Dear Ravi,')).toBe(true)
    expect(msg).toContain('• Attendance: 92%')
    expect(msg).toContain('• Late arrivals: 2 (15 min total)')
    expect(msg).toContain('• Average score: 81.5% (Grade A)')
    expect(msg).toContain("Tutor's note: Great work in algebra!")
    expect(msg).toContain('Report card (PDF): https://x/pdf?token=t')

    const plain = reportCardWhatsAppMessage({
      relation: 'Student',
      contactName: 'Asha',
      s: { ...s, link: 'l', monthLabel: 'm', feeStatus: 'Due', grade: '-', attendancePercent: null, averagePercent: null, lateCount: null, lateMinutes: null },
    })
    expect(plain.startsWith('Hi Asha,')).toBe(true)
    expect(plain).not.toContain('note')
    expect(plain).not.toContain('Late')
    expect(plain).toContain('• Average score: -')
  })

  it('normalises Indian numbers for wa.me', () => {
    expect(toWhatsAppNumber('98765 43210')).toBe('919876543210')
    expect(toWhatsAppNumber('+91 98765-43210')).toBe('919876543210')
    expect(toWhatsAppNumber('09876543210')).toBe('919876543210')
    expect(toWhatsAppNumber('12345')).toBeNull()
  })
})

describe('runEmailChunks', () => {
  it('follows the cursor, accumulates, waits out a 429 and retries the same cursor', async () => {
    const cursors: Array<string | null> = []
    let calls = 0
    const waited: number[] = []
    const run = await runEmailChunks(
      async (cursor) => {
        cursors.push(cursor)
        calls++
        if (calls === 2) throw new ApiError(429, 'busy', { retryAfter: 3 })
        return cursor == null
          ? { total: 5, sent: 2, skipped: 1, failed: 0, remaining: 2, cursor: 'c3' }
          : { total: 5, sent: 1, skipped: 0, failed: 1, remaining: 0, cursor: 'c5', failures: [{ name: 'Bo', reason: 'no email' }] }
      },
      { onWait: (n) => waited.push(n), wait: async () => {} }
    )
    expect(cursors).toEqual([null, 'c3', 'c3'])
    expect(waited).toEqual([3])
    expect([run.sent, run.skipped, run.failed, run.remaining, run.total - run.remaining]).toEqual([3, 1, 1, 0, 5])
    expect(run.failures).toEqual(['Bo: no email'])
  })

  it('stops when cancelled, on no progress, and rethrows other errors', async () => {
    let calls = 0
    await runEmailChunks(
      async () => {
        calls++
        return { total: 9, sent: 1, remaining: 8, cursor: `c${calls}` }
      },
      { cancelled: () => calls >= 2 }
    )
    expect(calls).toBe(2)

    calls = 0
    await runEmailChunks(async () => {
      calls++
      return { total: 9, remaining: 9, cursor: '' }
    })
    expect(calls).toBe(1)

    await expect(runEmailChunks(async () => Promise.reject(new ApiError(503, 'down', { code: 'unavailable' })))).rejects.toBeInstanceOf(ApiError)
  })
})

describe('parseRoster', () => {
  it('groups WhatsApp targets by student and counts the queue', () => {
    const r = parseRoster({
      students: [{ id: 's1', name: 'Anu' }, { id: 's2', name: '  ' }],
      whatsapp: [
        { studentId: 's1', studentName: 'Anu', phone: '9876500001', contactName: 'Raj', relation: 'Father', sent: true },
        { studentId: 's1', studentName: 'Anu', phone: '9876500002', contactName: '', relation: '', sent: false },
      ],
      emailed: 1,
    })
    expect(r.students.map((x) => x.name)).toEqual(['Anu', 'Student'])
    expect(r.queue).toBe(2)
    expect(r.emailed).toBe(1)
    expect(r.tracking).toBe(true)
    expect(r.targets.s1.map((t) => [t.contactName, t.relation, t.sent, t.key])).toEqual([
      ['Raj', 'Father', true, 's1|9876500001'],
      ['Anu', 'Parent', false, 's1|9876500002'],
    ])
    expect(parseRoster({ tracking: false }).tracking).toBe(false)
  })
})
