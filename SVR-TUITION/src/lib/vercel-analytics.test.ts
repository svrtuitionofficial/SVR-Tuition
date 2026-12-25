import { describe, expect, it } from 'vitest'
import {
  sanitizeAnalyticsEvent,
  sanitizeSpeedInsightsEvent,
  sanitizeTelemetryUrl,
} from './vercel-analytics'

describe('sanitizeAnalyticsEvent / sanitizeSpeedInsightsEvent', () => {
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
    expect(
      sanitizeSpeedInsightsEvent({
        type: 'vital' as const,
        url: 'https://svr-tuition.vercel.app/auth/callback?code=secret',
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
    const vital = sanitizeSpeedInsightsEvent({
      type: 'vital' as const,
      route: '/student/work-done',
      url: 'https://svr-tuition.vercel.app/student/work-done?tab=month#top',
    })
    expect(vital).toEqual({
      type: 'vital',
      route: '/student/work-done',
      url: 'https://svr-tuition.vercel.app/student/work-done',
    })
  })

  it('keeps only UTM parameters on public marketing routes', () => {
    const out = sanitizeTelemetryUrl(
      'https://svr-tuition.vercel.app/enquire?utm_source=whatsapp&utm_campaign=summer&phone=9999999999#form'
    )
    expect(out).toBe('https://svr-tuition.vercel.app/enquire?utm_source=whatsapp&utm_campaign=summer')
  })

  it('returns null on malformed URLs', () => {
    expect(sanitizeAnalyticsEvent({ type: 'pageview', url: 'not a url' })).toBeNull()
    expect(sanitizeTelemetryUrl('not a url')).toBeNull()
  })
})
