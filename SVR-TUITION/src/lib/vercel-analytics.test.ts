import { describe, expect, it } from 'vitest'
import { sanitizeAnalyticsEvent } from './vercel-analytics'

describe('sanitizeAnalyticsEvent', () => {
  it('drops auth and API routes', () => {
    expect(
      sanitizeAnalyticsEvent({
        type: 'pageview',
        url: 'https://svr-tuition.vercel.app/auth/callback?code=secret',
      })
    ).toBeNull()
    expect(
      sanitizeAnalyticsEvent({
        type: 'pageview',
        url: 'https://svr-tuition.vercel.app/reset-password?token=abc',
      })
    ).toBeNull()
    expect(
      sanitizeAnalyticsEvent({
        type: 'event',
        url: 'https://svr-tuition.vercel.app/api/payments/verify',
      })
    ).toBeNull()
  })

  it('strips query parameters and hashes from portal routes', () => {
    const out = sanitizeAnalyticsEvent({
      type: 'pageview',
      url: 'https://svr-tuition.vercel.app/student/payments?pay=inv_123&email=a@b.com#receipt',
    })
    expect(out).toEqual({
      type: 'pageview',
      url: 'https://svr-tuition.vercel.app/student/payments',
    })
  })

  it('keeps only UTM parameters on public marketing routes', () => {
    const out = sanitizeAnalyticsEvent({
      type: 'pageview',
      url: 'https://svr-tuition.vercel.app/enquire?utm_source=whatsapp&utm_campaign=summer&phone=9999999999#form',
    })
    expect(out).toEqual({
      type: 'pageview',
      url: 'https://svr-tuition.vercel.app/enquire?utm_source=whatsapp&utm_campaign=summer',
    })
  })

  it('returns null on malformed URLs', () => {
    expect(sanitizeAnalyticsEvent({ type: 'pageview', url: 'not a url' })).toBeNull()
  })
})
