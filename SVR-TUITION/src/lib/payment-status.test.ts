import { describe, expect, it } from 'vitest'
import {
  formatPaymentStatusLabel,
  isPaidLikePaymentStatus,
  isPendingPaymentStatus,
  normalizeAdminRecordStatus,
  normalizePaymentStatus,
  normalizeVerificationStatus,
} from '@/lib/payment-status'

describe('payment-status helpers', () => {
  it('normalizes legacy statuses to canonical values', () => {
    expect(normalizePaymentStatus('confirmed')).toBe('paid')
    expect(normalizePaymentStatus('rejected')).toBe('failed')
    expect(normalizePaymentStatus(' paid ')).toBe('paid')
    expect(normalizePaymentStatus('FAILED')).toBe('failed')
  })

  it('returns null for unsupported statuses', () => {
    expect(normalizePaymentStatus('processing')).toBeNull()
    expect(normalizePaymentStatus('')).toBeNull()
    expect(normalizePaymentStatus(undefined)).toBeNull()
  })

  it('restricts verification statuses to paid or failed', () => {
    expect(normalizeVerificationStatus('confirmed')).toBe('paid')
    expect(normalizeVerificationStatus('rejected')).toBe('failed')
    expect(normalizeVerificationStatus('pending')).toBeNull()
    expect(normalizeVerificationStatus('refunded')).toBeNull()
  })

  it('supports all canonical values for admin records', () => {
    expect(normalizeAdminRecordStatus('pending')).toBe('pending')
    expect(normalizeAdminRecordStatus('confirmed')).toBe('paid')
    expect(normalizeAdminRecordStatus('rejected')).toBe('failed')
    expect(normalizeAdminRecordStatus('refunded')).toBe('refunded')
  })

  it('evaluates paid-like and pending status checks', () => {
    expect(isPaidLikePaymentStatus('paid')).toBe(true)
    expect(isPaidLikePaymentStatus('confirmed')).toBe(true)
    expect(isPaidLikePaymentStatus('failed')).toBe(false)

    expect(isPendingPaymentStatus('pending')).toBe(true)
    expect(isPendingPaymentStatus('confirmed')).toBe(false)
  })

  it('formats labels using canonical normalized values', () => {
    expect(formatPaymentStatusLabel('confirmed')).toBe('Paid')
    expect(formatPaymentStatusLabel('rejected')).toBe('Failed')
    expect(formatPaymentStatusLabel('refunded')).toBe('Refunded')
    expect(formatPaymentStatusLabel('')).toBe('Unknown')
  })
})
