/**
 * UPI Payment Integration for SVR Tuition
 * Free alternative to Stripe - Direct UPI deep linking
 * Supports GPay, PhonePe, Paytm, and generic UPI apps
 */
import { isStaging } from '@/lib/staging-guard'

// SVR Tuition UPI details. Fallback only — loadUpiConfig() overwrites these from the
// admin-managed chat_settings row that the mobile apps already read.
// In staging, use synthetic placeholder UPI values so production merchant VPA is never used.
export const UPI_CONFIG = isStaging()
  ? {
      merchantId: process.env.NEXT_PUBLIC_STAGING_UPI_ID || 'staging-test@upi',
      merchantPhone: '0000000000',
      merchantName: process.env.NEXT_PUBLIC_STAGING_UPI_NAME || 'SVR Tuition (Staging)',
      currency: 'INR',
    }
  : {
      merchantId: '9344628724@ybl', // UPI ID format: phone@ybl (PhonePe), phone@gpay, etc.
      merchantPhone: '9344628724',
      merchantName: 'SVR Tuition',
      currency: 'INR',
    }

/** chat_settings.setting_key holding `{ accounts: [{ upiId, merchantName, phone, isDefault }] }`. */
export const UPI_CONFIG_SETTING_KEY = 'payment_upi_config'

export interface UpiAccount {
  id?: string
  label?: string
  upiId: string
  phone?: string
  merchantName?: string
  isDefault?: boolean
}

let upiConfigPromise: Promise<typeof UPI_CONFIG> | null = null

/**
 * Load the admin-managed UPI account into UPI_CONFIG so the web shows the same VPA as the apps.
 * Fetched once per page load; every link builder below reads UPI_CONFIG at call time.
 */
export function loadUpiConfig(): Promise<typeof UPI_CONFIG> {
  upiConfigPromise ??= (async () => {
    try {
      const { createClient } = await import('@/lib/supabase/client')
      const { data } = await createClient()
        .from('chat_settings')
        .select('setting_value')
        .eq('setting_key', UPI_CONFIG_SETTING_KEY)
        .maybeSingle()

      const accounts = (data?.setting_value as { accounts?: UpiAccount[] } | null)?.accounts
      const account = accounts?.find((a) => a.isDefault) ?? accounts?.[0]

      if (account?.upiId) {
        UPI_CONFIG.merchantId = account.upiId
        UPI_CONFIG.merchantPhone = account.phone || UPI_CONFIG.merchantPhone
        UPI_CONFIG.merchantName = account.merchantName || UPI_CONFIG.merchantName
      }
    } catch {
      // keep the hard-coded fallback
    }
    return UPI_CONFIG
  })()

  return upiConfigPromise
}

// ponytail: kicked off on first import in the browser so deep links built from a click also pick up
// the admin VPA. A click within ~100ms of page load still uses the fallback above; move this into a
// layout-level await if that ever matters.
if (typeof window !== 'undefined') {
  void loadUpiConfig()
}

export interface PaymentDetails {
  amount: number // In rupees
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

/**
 * Generate UPI payment link
 * This creates a universal UPI link that works with all UPI apps
 */
export function generateUPILink(payment: PaymentDetails): string {
  const params = new URLSearchParams({
    pa: UPI_CONFIG.merchantId, // Payee address (UPI ID)
    pn: UPI_CONFIG.merchantName, // Payee name
    am: payment.amount.toFixed(2), // Amount
    cu: UPI_CONFIG.currency, // Currency
    tn: `Fee payment - ${payment.description}`, // Transaction note
  })

  return `upi://pay?${params.toString()}`
}

/**
 * Generate GPay deep link
 */
export function generateGPayLink(payment: PaymentDetails): string {
  const params = new URLSearchParams({
    pa: UPI_CONFIG.merchantId,
    pn: UPI_CONFIG.merchantName,
    am: payment.amount.toFixed(2),
    cu: UPI_CONFIG.currency,
    tn: `Fee payment - ${payment.description}`,
  })

  return `gpay://upi/pay?${params.toString()}`
}

/**
 * Build a direct GPay deep link with optional amount and transaction note.
 */
export function buildGPayDeepLink(options: GPayDeepLinkOptions = {}): string {
  const params = new URLSearchParams({
    pa: UPI_CONFIG.merchantId,
    pn: UPI_CONFIG.merchantName,
    cu: UPI_CONFIG.currency,
    tn: options.transactionNote || 'Fee payment - SVR Tuition',
  })

  if (typeof options.amountRupees === 'number' && options.amountRupees > 0) {
    params.set('am', options.amountRupees.toFixed(2))
  }

  return `gpay://upi/pay?${params.toString()}`
}

/**
 * Convert a Date into datetime-local input value in local timezone.
 */
export function toLocalDateTimeInputValue(date: Date): string {
  const tzOffset = date.getTimezoneOffset() * 60000
  return new Date(date.getTime() - tzOffset).toISOString().slice(0, 16)
}

/**
 * Generate PhonePe deep link
 */
export function generatePhonePeLink(payment: PaymentDetails): string {
  const params = new URLSearchParams({
    pa: UPI_CONFIG.merchantId,
    pn: UPI_CONFIG.merchantName,
    am: payment.amount.toFixed(2),
    cu: UPI_CONFIG.currency,
    tn: `Fee payment - ${payment.description}`,
  })

  return `phonepe://pay?${params.toString()}`
}

/**
 * Generate Paytm deep link
 */
export function generatePaytmLink(payment: PaymentDetails): string {
  const params = new URLSearchParams({
    pa: UPI_CONFIG.merchantId,
    pn: UPI_CONFIG.merchantName,
    am: payment.amount.toFixed(2),
    cu: UPI_CONFIG.currency,
    tn: `Fee payment - ${payment.description}`,
  })

  return `paytmmp://pay?${params.toString()}`
}

/**
 * Generate intent URL that shows UPI app chooser
 */
export function generateUPIIntent(payment: PaymentDetails): string {
  const params = new URLSearchParams({
    pa: UPI_CONFIG.merchantId,
    pn: UPI_CONFIG.merchantName,
    am: payment.amount.toFixed(2),
    cu: UPI_CONFIG.currency,
    tn: `Fee payment - ${payment.description}`,
  })

  // This intent works on Android to show app chooser
  return `intent://pay?${params.toString()}#Intent;scheme=upi;package=com.google.android.apps.nbu.paisa.user;end`
}

/**
 * Get all payment links for a payment
 */
export function getAllPaymentLinks(payment: PaymentDetails): {
  upi: string
  gpay: string
  phonepe: string
  paytm: string
  qrData: string
} {
  return {
    upi: generateUPILink(payment),
    gpay: generateGPayLink(payment),
    phonepe: generatePhonePeLink(payment),
    paytm: generatePaytmLink(payment),
    qrData: generateUPILink(payment), // QR contains the UPI link
  }
}

/**
 * Format amount in Indian Rupees
 */
export function formatINR(amount: number): string {
  return new Intl.NumberFormat('en-IN', {
    style: 'currency',
    currency: 'INR',
    minimumFractionDigits: 0,
    maximumFractionDigits: 0,
  }).format(amount)
}

/**
 * Generate a unique transaction reference
 */
export function generateTransactionRef(): string {
  const timestamp = Date.now().toString(36)
  const random = Math.random().toString(36).substring(2, 8)
  return `SVR${timestamp}${random}`.toUpperCase()
}

/**
 * Detect mobile platform
 */
export function getMobilePlatform(): 'ios' | 'android' | 'other' {
  if (typeof window === 'undefined') return 'other'
  
  const ua = navigator.userAgent.toLowerCase()
  
  if (/iphone|ipad|ipod/.test(ua)) {
    return 'ios'
  }
  
  if (/android/.test(ua)) {
    return 'android'
  }
  
  return 'other'
}

/**
 * Open UPI payment with best available app
 */
export function openUPIPayment(payment: PaymentDetails): void {
  if (isStaging()) {
    console.info('[STAGING SANDBOX] Blocked real UPI app launch for amount:', payment.amount)
    return
  }

  const platform = getMobilePlatform()
  const links = getAllPaymentLinks(payment)
  
  if (platform === 'android') {
    // On Android, try GPay first, then generic UPI
    window.location.href = links.gpay
    
    // Fallback to generic UPI after delay
    setTimeout(() => {
      window.location.href = links.upi
    }, 500)
  } else if (platform === 'ios') {
    // On iOS, use generic UPI scheme
    window.location.href = links.upi
  } else {
    // On desktop, show QR code (handled by component)
    console.log('Desktop detected - show QR code')
  }
}

/**
 * Payment status types
 */
export type PaymentVerificationStatus = 
  | 'pending'
  | 'awaiting_confirmation'
  | 'paid'
  | 'failed'

/**
 * Manual payment confirmation data
 */
export interface ManualPaymentConfirmation {
  paymentId: string
  transactionId: string
  amount: number
  paidAt: Date
  screenshot?: string
  confirmedBy?: string
}
