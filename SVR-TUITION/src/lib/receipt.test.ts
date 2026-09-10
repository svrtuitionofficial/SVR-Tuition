import { describe, expect, it, vi, beforeEach, afterEach } from 'vitest'
import {
  buildReceiptHtml,
  formatAmount,
  formatDate,
  getBillingPeriod,
  openReceiptWindow,
  showReceipt,
  type ReceiptData,
} from '@/lib/receipt'

describe('receipt utilities', () => {
  const sampleReceipt: ReceiptData = {
    receiptNumber: 'SVR-TEST1234',
    institutionName: 'SVR Tuition',
    studentName: 'Rahul Sharma',
    studentEmail: 'rahul@example.com',
    payerName: 'Vijay Sharma',
    amountPaise: 250000,
    currency: 'INR',
    paymentStatus: 'paid',
    paymentMethod: 'upi',
    transactionId: 'TXN987654321',
    description: 'Monthly Tuition Fee - Grade 10',
    month: 8,
    year: 2026,
    createdAt: '2026-08-01T10:00:00Z',
    paidAt: '2026-08-01T10:05:00Z',
  }

  it('formats amount correctly in INR', () => {
    expect(formatAmount(250000)).toContain('2,500.00')
    expect(formatAmount(100)).toContain('1.00')
  })

  it('formats dates properly', () => {
    expect(formatDate(null)).toBe('N/A')
    expect(formatDate('2026-08-01T10:00:00Z')).toContain('2026')
  })

  it('calculates billing period correctly', () => {
    expect(getBillingPeriod(null, null)).toBe('General Fee')
    expect(getBillingPeriod(8, 2026)).toBe('August 2026')
  })

  it('builds full valid receipt HTML containing data fields', () => {
    const html = buildReceiptHtml(sampleReceipt)
    expect(html).toContain('SVR Tuition')
    expect(html).toContain('SVR-TEST1234')
    expect(html).toContain('Rahul Sharma')
    expect(html).toContain('Vijay Sharma')
    expect(html).toContain('2,500.00')
    expect(html).toContain('TXN987654321')
    expect(html).toContain('August 2026')
  })

  describe('event dispatching in browser environment', () => {
    const originalWindow = globalThis.window

    beforeEach(() => {
      // Mock minimal window and CustomEvent for node test environment
      class MockCustomEvent {
        type: string
        detail: any
        constructor(type: string, options?: { detail: any }) {
          this.type = type
          this.detail = options?.detail
        }
      }

      const mockWindow = {
        dispatchEvent: vi.fn(),
      }

      ;(globalThis as any).window = mockWindow
      ;(globalThis as any).CustomEvent = MockCustomEvent
    })

    afterEach(() => {
      ;(globalThis as any).window = originalWindow
      delete (globalThis as any).CustomEvent
    })

    it('dispatches svr:show-receipt custom event on openReceiptWindow', () => {
      openReceiptWindow(sampleReceipt)

      expect(globalThis.window.dispatchEvent).toHaveBeenCalled()
      const event = (globalThis.window.dispatchEvent as any).mock.calls[0][0]
      expect(event.type).toBe('svr:show-receipt')
      expect(event.detail).toEqual(sampleReceipt)
    })

    it('showReceipt is an alias to openReceiptWindow', () => {
      showReceipt(sampleReceipt)

      expect(globalThis.window.dispatchEvent).toHaveBeenCalled()
      const event = (globalThis.window.dispatchEvent as any).mock.calls[0][0]
      expect(event.type).toBe('svr:show-receipt')
    })
  })

  describe('SSR / Node safety', () => {
    it('does not throw when window is undefined', () => {
      const originalWindow = globalThis.window
      delete (globalThis as any).window

      expect(() => openReceiptWindow(sampleReceipt)).not.toThrow()

      ;(globalThis as any).window = originalWindow
    })
  })
})
