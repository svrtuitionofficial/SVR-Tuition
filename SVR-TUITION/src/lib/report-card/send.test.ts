import { beforeEach, describe, expect, it, vi } from 'vitest'

const sendMail = vi.fn()
vi.mock('nodemailer', () => ({ default: { createTransport: () => ({ sendMail }) } }))
vi.mock('./data', async (orig) => ({
  ...(await orig<typeof import('./data')>()),
  loadReportCardData: vi.fn(async (_db: unknown, id: string) => ({ studentId: id, studentName: `Student ${id}`, studentEmail: `${id}@gmail.com`, monthLabel: 'September 2026', summary: 'ok' })),
}))
vi.mock('./pdf', () => ({ buildReportCardPdf: vi.fn(async () => new Uint8Array([37, 80, 68, 70])) }))

import { alreadyEmailed, dedupeRecipients, isDailyLimitError, isDeliverableEmail, ReportCardsUnavailableError, runReportCardEmails } from './send'
import { buildWhatsAppQueue, canViewReportCard, decideScope, phoneKey, type ScopeStudent } from './scope'

describe('recipients', () => {
  it('keeps real addresses and drops placeholders', () => {
    expect(isDeliverableEmail('parent@gmail.com')).toBe(true)
    expect(isDeliverableEmail('Parent.Name+svr@yahoo.co.in')).toBe(true)
    for (const bad of ['', null, 'no-at-sign', 'x@y', 'student@example.com', 'a@svr.local', 'noemail@gmail.com', 'placeholder1@gmail.com', 'b@school.invalid']) {
      expect(isDeliverableEmail(bad as string)).toBe(false)
    }
  })

  it('dedupes case-insensitively, first occurrence wins', () => {
    expect(dedupeRecipients([' Ravi@Gmail.com', 'dad@gmail.com', 'ravi@gmail.com', null, 'x@example.com', 'DAD@gmail.com'])).toEqual(['ravi@gmail.com', 'dad@gmail.com'])
  })

  it('recognises Gmail daily-limit errors', () => {
    expect(isDailyLimitError({ responseCode: 550, response: '550 5.4.5 Daily user sending limit exceeded.' })).toBe(true)
    expect(isDailyLimitError(new Error('Invalid login: 535-5.7.8 Username and Password not accepted'))).toBe(false)
    expect(isDailyLimitError({ responseCode: 421, response: '421 4.7.0 Temporary System Problem. Try again later.' })).toBe(false)
    expect(isDailyLimitError({ responseCode: 421, response: '421 4.7.28 Rate limit exceeded' })).toBe(true)
  })
})

/** Chainable stub: every filter returns itself; awaiting resolves [result]. Records inserts. */
function fakeDb(opts: { sent?: string[]; missingTable?: boolean; parents?: Array<{ email: string; is_active: boolean }> } = {}) {
  const inserts: Array<Record<string, unknown>> = []
  const from = (table: string) => {
    const result =
      table === 'report_card_sends'
        ? opts.missingTable
          ? { data: null, error: { code: 'PGRST205', message: "Could not find the table 'public.report_card_sends'" } }
          : { data: (opts.sent ?? []).map((student_id) => ({ student_id })), error: null }
        : table === 'parent_student'
          ? { data: opts.parents ? [{ parent_id: 'p1', can_receive_notifications: true }] : [], error: null }
          : { data: opts.parents ?? [], error: null }
    const q: Record<string, unknown> = {}
    let slice: [number, number] | null = null
    for (const m of ['select', 'eq', 'in', 'order']) q[m] = () => q
    q.range = (from: number, to: number) => {
      slice = [from, to]
      return q
    }
    q.insert = async (row: Record<string, unknown>) => {
      inserts.push(row)
      return { error: null }
    }
    q.then = (res: (v: unknown) => unknown) => {
      const r =
        slice && Array.isArray(result.data)
          ? { data: result.data.slice(slice[0], slice[1] + 1), error: result.error }
          : result
      return Promise.resolve(r).then(res)
    }
    return q
  }
  return { db: { from }, inserts }
}

describe('runReportCardEmails', () => {
  beforeEach(() => {
    sendMail.mockReset()
    process.env.GMAIL_USER = 'svr@gmail.com'
    process.env.GMAIL_APP_PASSWORD = 'app-pass'
  })

  const run = (db: { from: (t: string) => unknown }, ids: string[]) =>
    runReportCardEmails(db as never, { studentIds: ids, month: 9, year: 2026, sentBy: 'tutor-1', deadlineAt: Date.now() + 10_000, minGapMs: 0 })

  it('skips students already emailed this month and mails student + parents once', async () => {
    sendMail.mockResolvedValue({})
    const { db, inserts } = fakeDb({ sent: ['a'], parents: [{ email: 'Dad@gmail.com', is_active: true }] })
    const r = await run(db, ['a', 'b'])
    expect(r).toMatchObject({ sent: 1, skipped: 1, failed: 0, processed: 2, stoppedForLimit: false })
    expect(sendMail).toHaveBeenCalledTimes(1)
    expect(sendMail.mock.calls[0][0].to).toEqual(['b@gmail.com', 'dad@gmail.com'])
    expect(sendMail.mock.calls[0][0].attachments[0].contentType).toBe('application/pdf')
    expect(inserts).toEqual([expect.objectContaining({ student_id: 'b', channel: 'email', status: 'sent', sent_by: 'tutor-1' })])
  })

  it('stops on the daily limit without consuming that student', async () => {
    sendMail.mockResolvedValueOnce({}).mockRejectedValueOnce(Object.assign(new Error('Daily user sending limit exceeded'), { responseCode: 550 }))
    const { db } = fakeDb()
    const r = await run(db, ['a', 'b', 'c'])
    expect(r).toMatchObject({ sent: 1, processed: 1, stoppedForLimit: true })
  })

  it('records other failures and carries on', async () => {
    sendMail.mockRejectedValueOnce(new Error('Mailbox unavailable')).mockResolvedValueOnce({})
    const { db, inserts } = fakeDb()
    const r = await run(db, ['a', 'b'])
    expect(r).toMatchObject({ sent: 1, failed: 1, processed: 2 })
    expect(r.failures).toEqual([{ studentId: 'a', name: 'Student a', reason: 'Mailbox unavailable' }])
    expect(inserts.map((i) => i.status)).toEqual(['failed', 'sent'])
  })

  it('refuses to run before the migration (no idempotency record)', async () => {
    const { db } = fakeDb({ missingTable: true })
    await expect(run(db, ['a'])).rejects.toBeInstanceOf(ReportCardsUnavailableError)
    expect(sendMail).not.toHaveBeenCalled()
  })

  it('paginates alreadyEmailed past the 1000-row PostgREST cap', async () => {
    const sentIds = Array.from({ length: 1205 }, (_, i) => `s-${i}`)
    const { db } = fakeDb({ sent: sentIds })
    const found = await alreadyEmailed(db as never, 9, 2026)
    expect(found.size).toBe(1205)
    expect(found.has('s-0')).toBe(true)
    expect(found.has('s-1204')).toBe(true)
  })
})

describe('scope decisions', () => {
  it('lets admin send for anyone and tutors only for their batches', () => {
    expect(decideScope('admin', [], { scope: 'all' })).toEqual({ ok: true, batchIds: null, studentIds: null })
    expect(decideScope('admin', [], { scope: 'batch', batchId: 'b9' })).toEqual({ ok: true, batchIds: ['b9'], studentIds: null })
    expect(decideScope('tutor', ['b1', 'b2'], { scope: 'all' })).toEqual({ ok: true, batchIds: ['b1', 'b2'], studentIds: null })
    expect(decideScope('tutor', ['b1'], { scope: 'batch', batchId: 'b1' })).toMatchObject({ ok: true, batchIds: ['b1'] })
    expect(decideScope('tutor', ['b1'], { scope: 'batch', batchId: 'b9' })).toMatchObject({ ok: false, status: 403 })
    expect(decideScope('tutor', ['b1'], { scope: 'students', studentIds: ['s1', 's1'] })).toEqual({ ok: true, batchIds: ['b1'], studentIds: ['s1'] })
  })

  it('rejects other roles and bad requests', () => {
    expect(decideScope('student', [], { scope: 'all' })).toMatchObject({ ok: false, status: 403 })
    expect(decideScope('parent', [], { scope: 'all' })).toMatchObject({ ok: false, status: 403 })
    expect(decideScope(null, [], { scope: 'all' })).toMatchObject({ ok: false, status: 403 })
    expect(decideScope('admin', [], { scope: 'batch' })).toMatchObject({ ok: false, status: 400 })
    expect(decideScope('admin', [], { scope: 'students', studentIds: [] })).toMatchObject({ ok: false, status: 400 })
    expect(decideScope('admin', [], { scope: 'everyone' })).toMatchObject({ ok: false, status: 400 })
  })

  it('decides who may view a report card', () => {
    const none = { parentLinked: false, tutorManages: false }
    expect(canViewReportCard('admin', 'x', 's1', none)).toBe(true)
    expect(canViewReportCard('student', 's1', 's1', none)).toBe(true)
    expect(canViewReportCard('student', 's2', 's1', none)).toBe(false)
    expect(canViewReportCard('parent', 'p1', 's1', { ...none, parentLinked: true })).toBe(true)
    expect(canViewReportCard('parent', 'p1', 's1', none)).toBe(false)
    expect(canViewReportCard('tutor', 't1', 's1', { ...none, tutorManages: true })).toBe(true)
    expect(canViewReportCard('tutor', 't1', 's1', { parentLinked: true, tutorManages: false })).toBe(false)
  })
})

describe('WhatsApp queue', () => {
  const student = (id: string, name: string, extra: Partial<ScopeStudent> = {}): ScopeStudent => ({
    id,
    name,
    phone: null,
    father_name: null,
    father_phone: null,
    mother_name: null,
    mother_phone: null,
    ...extra,
  })

  it('lists parents first, dedupes numbers per student and flags sent ones', () => {
    const q = buildWhatsAppQueue(
      [
        student('s2', 'Zara', { phone: '9876500002' }),
        student('s1', 'Anu', { phone: '+91 98765 00001', father_name: 'Raj', father_phone: '098765 00009', mother_phone: '9876500009' }),
      ],
      [{ parent_id: 'p1', student_id: 's1' }],
      new Map([['p1', { name: 'Raj Kumar', phone: '9876500009' }]]),
      new Set(['s1|9876500001'])
    )
    expect(q.map((i) => [i.studentName, i.relation, i.contactName, i.sent])).toEqual([
      ['Anu', 'Parent', 'Raj Kumar', false],
      ['Anu', 'Student', 'Anu', true],
      ['Zara', 'Student', 'Zara', false],
    ])
  })

  it('keys phones by their last 10 digits', () => {
    expect(phoneKey('+91 98765-43210')).toBe('9876543210')
    expect(phoneKey('12345')).toBeNull()
    expect(phoneKey(null)).toBeNull()
  })
})
