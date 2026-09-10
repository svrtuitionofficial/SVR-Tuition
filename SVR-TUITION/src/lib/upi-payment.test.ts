import { describe, expect, it } from 'vitest'
import { buildGPayDeepLink, toLocalDateTimeInputValue, UPI_CONFIG } from '@/lib/upi-payment'

describe('upi-payment helpers', () => {
  it('builds a valid GPay deep link with default note', () => {
    const link = buildGPayDeepLink()

    expect(link.startsWith('gpay://upi/pay?')).toBe(true)

    const params = new URLSearchParams(link.split('?')[1])
    expect(params.get('pa')).toBe(UPI_CONFIG.merchantId)
    expect(params.get('pn')).toBe(UPI_CONFIG.merchantName)
    expect(params.get('cu')).toBe(UPI_CONFIG.currency)
    expect(params.get('tn')).toBe('Fee payment - SVR Tuition')
    expect(params.get('am')).toBeNull()
  })

  it('builds a valid GPay deep link with amount and custom note', () => {
    const link = buildGPayDeepLink({
      amountRupees: 1250.5,
      transactionNote: 'Fee payment - April 2026',
    })

    const params = new URLSearchParams(link.split('?')[1])
    expect(params.get('am')).toBe('1250.50')
    expect(params.get('tn')).toBe('Fee payment - April 2026')
  })

  it('formats local datetime value for datetime-local inputs', () => {
    const date = new Date('2026-03-28T18:45:30.000Z')
    const value = toLocalDateTimeInputValue(date)

    const expected = new Date(date.getTime() - date.getTimezoneOffset() * 60000)
      .toISOString()
      .slice(0, 16)

    expect(value).toBe(expected)
    expect(value).toMatch(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/)
  })
})
