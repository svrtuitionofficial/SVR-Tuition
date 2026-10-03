import { describe, expect, it } from 'vitest'
import { chatRestriction, doubtStats, doubtStatus, faqTokens, formatAvgHours, formatRelativeTime, isMissingSchema, matchFaqs, type BatchFaq } from './doubts'

const faq = (id: string, question: string, chapter?: string): BatchFaq => ({ id, batch_id: 'b', doubt_id: null, subject: null, chapter: chapter ?? null, question, answer: 'a', created_at: null })

// Mirrors /home/user/SVR-Flutter-/test/doubt_faq_match_test.dart
describe('batch FAQ matching', () => {
  const faqs = [
    faq('1', 'How do I find the roots of a quadratic equation?', 'Quadratic Equations'),
    faq('2', 'Why is the derivative of sin x equal to cos x?'),
    faq('3', 'Difference between speed and velocity'),
    faq('4', 'Discriminant of a quadratic: what does a negative value mean?'),
  ]

  it('stopwords, punctuation, case and plurals are normalised', () => {
    expect(faqTokens('What is the ROOT of Equations?!')).toEqual(new Set(['root', 'equation']))
    expect(faqTokens('class')).toEqual(new Set(['class']))
  })

  it('ranks by shared words, ties keep newest-first order, capped at limit', () => {
    expect(matchFaqs('roots of quadratic equations', faqs).map((f) => f.id)).toEqual(['1'])
    expect(matchFaqs('quadratic', faqs).map((f) => f.id)).toEqual(['1', '4'])
    expect(matchFaqs('quadratic', faqs, 1).map((f) => f.id)).toEqual(['1'])
  })

  it('weak overlap and empty input return nothing', () => {
    expect(matchFaqs('', faqs)).toEqual([])
    expect(matchFaqs('what is this please', faqs)).toEqual([])
    expect(matchFaqs('photosynthesis in plants needs sunlight and speed', faqs)).toEqual([])
  })
})

describe('doubt status + stats', () => {
  const now = Date.parse('2026-10-03T12:00:00Z')
  const h = (n: number) => new Date(now - n * 3600000).toISOString()

  it('labels resolved / answered / waiting / awaiting', () => {
    expect(doubtStatus({ status: 'resolved', first_response_at: null, created_at: h(1) }, now)).toEqual({ label: 'Resolved', tone: 'success' })
    expect(doubtStatus({ status: 'open', first_response_at: h(1), created_at: h(2) }, now)).toEqual({ label: 'Answered', tone: 'info' })
    expect(doubtStatus({ status: 'open', first_response_at: null, created_at: h(30) }, now)).toEqual({ label: 'Waiting 30h', tone: 'destructive' })
    expect(doubtStatus({ status: 'open', first_response_at: null, created_at: h(3) }, now)).toEqual({ label: 'Awaiting reply', tone: 'warning' })
  })

  it('counts open / breached / resolved and averages first-response hours', () => {
    const s = doubtStats(
      [
        { status: 'open', first_response_at: null, created_at: h(30) },
        { status: 'open', first_response_at: h(1), created_at: h(3) },
        { status: 'resolved', first_response_at: h(4), created_at: h(8) },
        { status: 'open', first_response_at: null, created_at: h(2) },
      ],
      now,
    )
    expect(s).toEqual({ open: 3, breached: 1, resolved: 1, avgHours: 3 })
    expect(doubtStats([], now).avgHours).toBeNull()
    expect(formatAvgHours(null)).toBe('—')
    expect(formatAvgHours(0.4)).toBe('<1h')
    expect(formatAvgHours(3.6)).toBe('4h')
  })
})

describe('misc helpers', () => {
  it('detects a missing doubt_faqs table', () => {
    expect(isMissingSchema({ code: '42P01', message: 'relation does not exist' })).toBe(true)
    expect(isMissingSchema({ code: 'PGRST205' })).toBe(true)
    expect(isMissingSchema({ code: '23505' })).toBe(false)
    expect(isMissingSchema(new Error('x'))).toBe(false)
  })

  it('chat restriction mirrors the Flutter rule', () => {
    expect(chatRestriction(null)).toBeNull()
    expect(chatRestriction({ role: 'admin', is_suspended: true })).toBeNull()
    expect(chatRestriction({ role: 'student', is_suspended: true })).toBe('Your account is currently suspended')
    expect(chatRestriction({ role: 'student', is_payment_locked: true })).toBe('Chat access restricted due to pending payments')
    expect(chatRestriction({ role: 'student' })).toBeNull()
  })

  it('formats relative time like the mobile feed', () => {
    const now = Date.parse('2026-10-03T12:00:00Z')
    const ago = (ms: number) => new Date(now - ms).toISOString()
    expect(formatRelativeTime(ago(10_000), now)).toBe('Just now')
    expect(formatRelativeTime(ago(5 * 60_000), now)).toBe('5m ago')
    expect(formatRelativeTime(ago(3 * 3_600_000), now)).toBe('3h ago')
    expect(formatRelativeTime(ago(30 * 3_600_000), now)).toBe('Yesterday')
    expect(formatRelativeTime(ago(5 * 86_400_000), now)).toMatch(/^28 Sep/)
  })
})
