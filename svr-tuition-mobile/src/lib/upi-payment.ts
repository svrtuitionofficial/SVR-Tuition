/**
 * UPI Payment Integration for SVR Tuition (ported from web src/lib/upi-payment.ts)
 * Direct UPI deep linking — GPay first, generic upi:// chooser as fallback.
 */
import { Linking, Platform } from 'react-native'
import { storage } from './storage'

export const UPI_CONFIG = {
  merchantId: '9344628724@ybl',
  merchantPhone: '9344628724',
  merchantName: 'SVR Tuition',
  currency: 'INR',
}

export interface UpiAccount {
  id: string
  label: string
  upiId: string
  phone: string
  merchantName: string
  isDefault?: boolean
}

export interface PaymentGatewaysConfig {
  accounts: UpiAccount[]
}

export const DEFAULT_UPI_ACCOUNTS: UpiAccount[] = [
  {
    id: 'primary',
    label: 'Primary UPI (PhonePe / YBL)',
    upiId: '9344628724@ybl',
    phone: '9344628724',
    merchantName: 'SVR Tuition',
    isDefault: true,
  },
  {
    id: 'backup',
    label: 'Backup UPI (Paytm / GPay)',
    upiId: '9344628724@paytm',
    phone: '9344628724',
    merchantName: 'SVR Tuition',
    isDefault: false,
  },
]

export const DEFAULT_UPI_CONFIG: PaymentGatewaysConfig = {
  accounts: DEFAULT_UPI_ACCOUNTS,
}

export const UPI_CONFIG_SETTING_KEY = 'payment_upi_config'

export interface PaymentDetails {
  amount: number // rupees
  studentId: string
  studentName: string
  description: string
  month?: number
  year?: number
}

export interface GPayDeepLinkOptions {
  amountRupees?: number
  transactionNote?: string
}

function params(entries: Record<string, string>): string {
  return Object.entries(entries).map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`).join('&')
}

export function generateUPILink(payment: PaymentDetails, account?: Partial<UpiAccount>): string {
  const pa = account?.upiId || UPI_CONFIG.merchantId
  const pn = account?.merchantName || UPI_CONFIG.merchantName
  return `upi://pay?${params({ pa, pn, am: payment.amount.toFixed(2), cu: UPI_CONFIG.currency, tn: `Fee payment - ${payment.description}` })}`
}

export function generateGPayLink(payment: PaymentDetails, account?: Partial<UpiAccount>): string {
  const pa = account?.upiId || UPI_CONFIG.merchantId
  const pn = account?.merchantName || UPI_CONFIG.merchantName
  return `gpay://upi/pay?${params({ pa, pn, am: payment.amount.toFixed(2), cu: UPI_CONFIG.currency, tn: `Fee payment - ${payment.description}` })}`
}

export function buildGPayDeepLink(options: GPayDeepLinkOptions = {}, account?: Partial<UpiAccount>): string {
  const pa = account?.upiId || UPI_CONFIG.merchantId
  const pn = account?.merchantName || UPI_CONFIG.merchantName
  const p: Record<string, string> = {
    pa,
    pn,
    cu: UPI_CONFIG.currency,
    tn: options.transactionNote || 'Fee payment - SVR Tuition',
  }
  if (typeof options.amountRupees === 'number' && options.amountRupees > 0) p.am = options.amountRupees.toFixed(2)
  return `gpay://upi/pay?${params(p)}`
}

export function generatePhonePeLink(payment: PaymentDetails, account?: Partial<UpiAccount>): string {
  const pa = account?.upiId || UPI_CONFIG.merchantId
  const pn = account?.merchantName || UPI_CONFIG.merchantName
  return `phonepe://pay?${params({ pa, pn, am: payment.amount.toFixed(2), cu: UPI_CONFIG.currency, tn: `Fee payment - ${payment.description}` })}`
}

export function buildPhonePeDeepLink(options: GPayDeepLinkOptions = {}, account?: Partial<UpiAccount>): string {
  const pa = account?.upiId || UPI_CONFIG.merchantId
  const pn = account?.merchantName || UPI_CONFIG.merchantName
  const p: Record<string, string> = {
    pa,
    pn,
    cu: UPI_CONFIG.currency,
    tn: options.transactionNote || 'Fee payment - SVR Tuition',
  }
  if (typeof options.amountRupees === 'number' && options.amountRupees > 0) p.am = options.amountRupees.toFixed(2)
  return `phonepe://pay?${params(p)}`
}

export function generatePaytmLink(payment: PaymentDetails, account?: Partial<UpiAccount>): string {
  const pa = account?.upiId || UPI_CONFIG.merchantId
  const pn = account?.merchantName || UPI_CONFIG.merchantName
  return `paytmmp://pay?${params({ pa, pn, am: payment.amount.toFixed(2), cu: UPI_CONFIG.currency, tn: `Fee payment - ${payment.description}` })}`
}

export function buildPaytmDeepLink(options: GPayDeepLinkOptions = {}, account?: Partial<UpiAccount>): string {
  const pa = account?.upiId || UPI_CONFIG.merchantId
  const pn = account?.merchantName || UPI_CONFIG.merchantName
  const p: Record<string, string> = {
    pa,
    pn,
    cu: UPI_CONFIG.currency,
    tn: options.transactionNote || 'Fee payment - SVR Tuition',
  }
  if (typeof options.amountRupees === 'number' && options.amountRupees > 0) p.am = options.amountRupees.toFixed(2)
  return `paytmmp://pay?${params(p)}`
}

export function buildGenericUpiLink(options: GPayDeepLinkOptions = {}, account?: Partial<UpiAccount>): string {
  const pa = account?.upiId || UPI_CONFIG.merchantId
  const pn = account?.merchantName || UPI_CONFIG.merchantName
  const p: Record<string, string> = {
    pa,
    pn,
    cu: UPI_CONFIG.currency,
    tn: options.transactionNote || 'Fee payment - SVR Tuition',
  }
  if (typeof options.amountRupees === 'number' && options.amountRupees > 0) p.am = options.amountRupees.toFixed(2)
  return `upi://pay?${params(p)}`
}

export function formatINR(amount: number): string {
  return `₹${Math.round(amount).toLocaleString('en-IN')}`
}

export function generateTransactionRef(): string {
  const timestamp = Date.now().toString(36)
  const random = Math.random().toString(36).substring(2, 8)
  return `SVR${timestamp}${random}`.toUpperCase()
}

export function getMobilePlatform(): 'ios' | 'android' | 'other' {
  return Platform.OS === 'ios' ? 'ios' : Platform.OS === 'android' ? 'android' : 'other'
}

/**
 * Open a UPI deep link (replaces `window.location.href = gpay://…`).
 * Tries the GPay scheme, then the generic upi:// app chooser. Returns false if nothing opened.
 */
export async function openUpiLink(gpayLink: string): Promise<boolean> {
  const generic = gpayLink.replace(/^gpay:\/\/upi\/pay/, 'upi://pay')
  for (const url of [gpayLink, generic]) {
    try {
      await Linking.openURL(url)
      return true
    } catch {
      // try next scheme
    }
  }
  return false
}

export async function openUPIPayment(payment: PaymentDetails): Promise<boolean> {
  return openUpiLink(generateGPayLink(payment))
}

export type PaymentVerificationStatus = 'pending' | 'awaiting_confirmation' | 'paid' | 'failed'

export interface ManualPaymentConfirmation {
  paymentId: string
  transactionId: string
  amount: number
  paidAt: Date
  screenshot?: string
  confirmedBy?: string
}

/* ---------------------------------------------------------------------------------------------
   Process-death safety: Android may kill the app while PhonePe/GPay/Paytm is in front (common on
   2-3 GB phones). Persist only what is needed to reopen the same bill: no UTR, no proof, no PII.
---------------------------------------------------------------------------------------------- */
export type PendingUpiTarget = {
  paymentId?: string | null
  month?: number | null
  year?: number | null
  monthsList?: { month: number; year: number; amountPaise: number }[]
  amountPaise: number
  label: string
}
export type PendingUpi = { studentId: string; target: PendingUpiTarget; paidAmount: string; accountIndex: number; at: number }

const PENDING_UPI_KEY = 'svr:pending-upi'
const PENDING_UPI_TTL_MS = 2 * 60 * 60 * 1000

export const savePendingUpi = (p: Omit<PendingUpi, 'at'>) => storage.setJSON(PENDING_UPI_KEY, { ...p, at: Date.now() })
export const clearPendingUpi = () => storage.remove(PENDING_UPI_KEY)

/** The unfinished UPI payment for this student, if one was started in the last 2 hours. */
export async function getPendingUpi(studentId: string | null | undefined): Promise<PendingUpi | null> {
  if (!studentId) return null
  const p = await storage.getJSON<PendingUpi | null>(PENDING_UPI_KEY, null)
  if (!p || Date.now() - p.at > PENDING_UPI_TTL_MS) {
    if (p) await clearPendingUpi()
    return null
  }
  return p.studentId === studentId ? p : null
}

/** Any unexpired pending UPI payment on this device (studentId check happens on the Payments screen). */
export async function hasPendingUpi(): Promise<boolean> {
  const p = await storage.getJSON<PendingUpi | null>(PENDING_UPI_KEY, null)
  return !!p && Date.now() - p.at <= PENDING_UPI_TTL_MS
}
