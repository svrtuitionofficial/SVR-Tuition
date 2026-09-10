import type { PaymentStatus } from '../types/database'

export type PaymentStatusInput = PaymentStatus | 'confirmed' | 'rejected' | string | null | undefined

/**
 * Converts legacy status values to canonical DB-backed statuses.
 */
export function normalizePaymentStatus(status: PaymentStatusInput): PaymentStatus | null {
  if (typeof status !== 'string') {
    return null
  }

  const normalized = status.trim().toLowerCase()

  switch (normalized) {
    case 'paid':
    case 'confirmed':
      return 'paid'
    case 'failed':
    case 'rejected':
      return 'failed'
    case 'pending':
      return 'pending'
    case 'refunded':
      return 'refunded'
    default:
      return null
  }
}

/**
 * Payment verification may only move pending payments to paid/failed.
 */
export function normalizeVerificationStatus(status: PaymentStatusInput): 'paid' | 'failed' | null {
  const normalized = normalizePaymentStatus(status)
  if (normalized === 'paid' || normalized === 'failed') {
    return normalized
  }
  return null
}

/**
 * Admin manual records may set any canonical status.
 */
export function normalizeAdminRecordStatus(status: PaymentStatusInput): PaymentStatus | null {
  const normalized = normalizePaymentStatus(status)
  if (!normalized) {
    return null
  }

  if (normalized === 'pending' || normalized === 'paid' || normalized === 'failed' || normalized === 'refunded') {
    return normalized
  }

  return null
}

export function isPaidLikePaymentStatus(status: PaymentStatusInput): boolean {
  return normalizePaymentStatus(status) === 'paid'
}

export function isPendingPaymentStatus(status: PaymentStatusInput): boolean {
  return normalizePaymentStatus(status) === 'pending'
}

export function formatPaymentStatusLabel(status: PaymentStatusInput): string {
  const normalized = normalizePaymentStatus(status)

  if (!normalized) {
    if (typeof status !== 'string' || status.trim().length === 0) {
      return 'Unknown'
    }
    return status.charAt(0).toUpperCase() + status.slice(1)
  }

  return normalized.charAt(0).toUpperCase() + normalized.slice(1)
}
