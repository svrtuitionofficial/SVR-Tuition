import { describe, expect, it } from 'vitest'
import { cleanMeetingUrl, displayDate, istMidnight, istParts, istTime, nextRunAt, normalizeIndianMobile, notificationTypeFor, renderTemplate, rupees, usedPlaceholders } from './template'
import { parseCompose } from './compose'
import { parseEnquiry } from './enquiry'
import { parseAudience } from './audience'

const A = '11111111-1111-4111-8111-111111111111'
const B = '22222222-2222-4222-8222-222222222222'

describe('renderTemplate', () => {
  it('fills placeholders case-insensitively and falls back for missing values', () => {
    expect(renderTemplate('Dear {parent}, {Student} owes {amount} for {month}.', { parent: 'Ravi', student: 'Anu', month: 'October 2026' })).toBe(
      'Dear Ravi, Anu owes the fee for October 2026.'
    )
  })
  it('leaves unknown braces alone and trims values', () => {
    expect(renderTemplate('{foo} {batch}', { batch: '  X-A  ' })).toBe('{foo} X-A')
  })
  it('lists used placeholders', () => {
    expect([...usedPlaceholders('{student} {x}', '{AMOUNT}')].sort()).toEqual(['amount', 'student'])
  })
})

describe('nextRunAt', () => {
  const at = new Date('2026-10-06T04:30:00Z')
  it('returns null without repeat', () => expect(nextRunAt(at, 'none', at)).toBeNull())
  it('adds a day / a week', () => {
    expect(nextRunAt(at, 'daily', new Date('2026-10-06T04:31:00Z'))?.toISOString()).toBe('2026-10-07T04:30:00.000Z')
    expect(nextRunAt(at, 'weekly', new Date('2026-10-06T04:31:00Z'))?.toISOString()).toBe('2026-10-13T04:30:00.000Z')
  })
  it('skips runs missed while the runner was down, keeping the time of day', () => {
    expect(nextRunAt(at, 'daily', new Date('2026-10-09T05:00:00Z'))?.toISOString()).toBe('2026-10-10T04:30:00.000Z')
    expect(nextRunAt(at, 'daily', new Date('2026-10-09T04:30:00Z'))?.toISOString()).toBe('2026-10-10T04:30:00.000Z')
  })
})

describe('validators', () => {
  it('normalizes Indian mobiles', () => {
    expect(normalizeIndianMobile('+91 98765-43210')).toBe('9876543210')
    expect(normalizeIndianMobile('09876543210')).toBe('9876543210')
    expect(normalizeIndianMobile('919876543210')).toBe('9876543210')
    expect(normalizeIndianMobile('12345')).toBeNull()
    expect(normalizeIndianMobile('5876543210')).toBeNull()
    expect(normalizeIndianMobile(9876543210)).toBeNull()
  })
  it('accepts only https meeting links', () => {
    expect(cleanMeetingUrl(' https://meet.google.com/abc-defg-hij ')).toBe('https://meet.google.com/abc-defg-hij')
    expect(cleanMeetingUrl('http://zoom.us/j/1')).toBeNull()
    expect(cleanMeetingUrl('javascript:alert(1)')).toBeNull()
    expect(cleanMeetingUrl('https://localhost/x')).toBeNull()
    expect(cleanMeetingUrl('https://meet.jit.si/a b')).toBeNull()
  })
  it('maps categories to notification types', () => {
    expect(notificationTypeFor('fees')).toBe('payment')
    expect(notificationTypeFor('attendance')).toBe('class')
    expect(notificationTypeFor('greetings')).toBe('announcement')
  })
})

describe('IST helpers', () => {
  it('converts across midnight', () => {
    expect(istParts(new Date('2026-10-05T19:00:00Z')).date).toBe('2026-10-06')
    expect(istMidnight('2026-10-06').toISOString()).toBe('2026-10-05T18:30:00.000Z')
    expect(istTime(new Date('2026-10-06T12:00:00Z'))).toBe('5:30 pm')
    expect(displayDate('2026-10-06')).toBe('6 Oct 2026')
    expect(rupees(150000)).toBe('₹1,500')
  })
})

describe('parseCompose', () => {
  const now = new Date('2026-10-06T06:00:00Z')
  const base = { title: 'Hi', body: 'Hello {student}', channels: ['push', 'bogus'], audience: { batchIds: [A, A, 'x'] } }
  it('accepts a send-now message and cleans lists', () => {
    const r = parseCompose(base, now)
    expect('error' in r).toBe(false)
    if ('error' in r) return
    expect(r.channels).toEqual(['push'])
    expect(r.audience.batchIds).toEqual([A])
    expect(r.sendAt).toBeNull()
    expect(r.sendTo).toBe('parents')
  })
  it('validates schedule and repeat', () => {
    expect(parseCompose({ ...base, sendAt: '2026-10-06T05:00:00Z' }, now)).toEqual({ error: 'The scheduled time is in the past' })
    expect(parseCompose({ ...base, repeat: 'daily' }, now)).toEqual({ error: 'Pick the first send time for a repeating message' })
    const r = parseCompose({ ...base, sendAt: '2026-10-07T03:30:00Z', repeat: 'weekly' }, now)
    expect('error' in r ? r.error : r.sendAt?.toISOString()).toBe('2026-10-07T03:30:00.000Z')
  })
  it('requires channels and an audience', () => {
    expect(parseCompose({ ...base, channels: [] }, now)).toEqual({ error: 'Choose at least one channel' })
    expect(parseCompose({ ...base, audience: {} }, now)).toEqual({ error: 'Choose who should receive this message' })
  })
})

describe('parseAudience', () => {
  it('keeps only uuids', () => expect(parseAudience({ all: 'yes', studentIds: [B, 1, 'nope'] })).toEqual({ all: false, batchIds: [], studentIds: [B] }))
})

describe('parseEnquiry', () => {
  const ok = { name: 'Anu', standard: 'Class 9', phone: '98765 43210', consent: true, subjects: ['Maths', 'Maths', ''], referralCode: 'ab-12!' }
  it('normalizes a valid enquiry', () => {
    const r = parseEnquiry(ok)
    expect(r).toMatchObject({ name: 'Anu', phone: '9876543210', subjects: ['Maths'], referralCode: 'AB-12' })
  })
  it('rejects bad phone and missing consent', () => {
    expect(parseEnquiry({ ...ok, phone: '123' })).toEqual({ error: 'Enter a valid 10-digit mobile number' })
    expect(parseEnquiry({ ...ok, consent: false })).toEqual({ error: 'Please allow us to contact you about admission' })
  })
})
