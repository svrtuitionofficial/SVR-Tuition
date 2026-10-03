/**
 * Multi-account UPI helpers (port of the Flutter app's lib/upi_payment.dart): the admin-managed
 * Primary / Backup UPI accounts in `chat_settings.payment_upi_config`, account-aware deep links, and the
 * "pending UPI" marker that lets a payment interrupted by an app switch be resumed.
 *
 * `@/lib/upi-payment` keeps the single-account builders the older screens use; this module layers the
 * account parameter on top without changing that file.
 */
import type { SupabaseClient } from '@supabase/supabase-js'
import { UPI_CONFIG, UPI_CONFIG_SETTING_KEY, type GPayDeepLinkOptions, type PaymentDetails } from '@/lib/upi-payment'

export { UPI_CONFIG_SETTING_KEY }

export interface UpiAccount {
  id: string
  label: string
  upiId: string
  phone: string
  merchantName: string
  isDefault?: boolean
}

export const DEFAULT_UPI_ACCOUNTS: UpiAccount[] = [
  { id: 'primary', label: 'Primary UPI (PhonePe / YBL)', upiId: '9344628724@ybl', phone: '9344628724', merchantName: 'SVR Tuition', isDefault: true },
  { id: 'backup', label: 'Backup UPI (Paytm / GPay)', upiId: '9344628724@paytm', phone: '9344628724', merchantName: 'SVR Tuition', isDefault: false },
]

const str = (v: unknown): string => (v === null || v === undefined ? '' : String(v))

export function upiAccountFromJson(j: Record<string, unknown>): UpiAccount {
  return {
    id: str(j.id),
    label: str(j.label),
    upiId: str(j.upiId),
    phone: str(j.phone),
    merchantName: str(j.merchantName),
    isDefault: typeof j.isDefault === 'boolean' ? j.isDefault : undefined,
  }
}

/** Accounts stored in `chat_settings.payment_upi_config` (`{ accounts: [...] }`), or the defaults. */
export function parseUpiAccounts(settingValue: unknown): UpiAccount[] {
  const list = settingValue && typeof settingValue === 'object' ? (settingValue as { accounts?: unknown }).accounts : null
  if (!Array.isArray(list) || list.length === 0) return DEFAULT_UPI_ACCOUNTS
  return list.map((a) => upiAccountFromJson((a && typeof a === 'object' ? a : {}) as Record<string, unknown>))
}

/** Read the admin-configured accounts; falls back to the defaults on any error. */
export async function loadUpiAccounts(supabase: Pick<SupabaseClient, 'from'>): Promise<UpiAccount[]> {
  try {
    const { data } = await supabase.from('chat_settings').select('setting_value').eq('setting_key', UPI_CONFIG_SETTING_KEY).maybeSingle()
    return parseUpiAccounts(data?.setting_value)
  } catch {
    return DEFAULT_UPI_ACCOUNTS
  }
}

/** The account reminders quote: the one flagged default, else the first. */
export function defaultUpiAccount(accounts: UpiAccount[]): UpiAccount | undefined {
  return accounts.find((a) => a.isDefault === true) ?? accounts[0]
}

const pa = (a?: UpiAccount | null) => (a?.upiId ? a.upiId : UPI_CONFIG.merchantId)
const pn = (a?: UpiAccount | null) => (a?.merchantName ? a.merchantName : UPI_CONFIG.merchantName)

function payParams(payment: PaymentDetails, account?: UpiAccount | null): URLSearchParams {
  return new URLSearchParams({
    pa: pa(account),
    pn: pn(account),
    am: payment.amount.toFixed(2),
    cu: UPI_CONFIG.currency,
    tn: `Fee payment - ${payment.description}`,
  })
}

function optParams(options: GPayDeepLinkOptions, account?: UpiAccount | null): URLSearchParams {
  const p = new URLSearchParams({
    pa: pa(account),
    pn: pn(account),
    cu: UPI_CONFIG.currency,
    tn: options.transactionNote || 'Fee payment - SVR Tuition',
  })
  if (typeof options.amountRupees === 'number' && options.amountRupees > 0) p.set('am', options.amountRupees.toFixed(2))
  return p
}

export const generateUPILinkFor = (payment: PaymentDetails, account?: UpiAccount | null) => `upi://pay?${payParams(payment, account)}`
export const generateGPayLinkFor = (payment: PaymentDetails, account?: UpiAccount | null) => `gpay://upi/pay?${payParams(payment, account)}`
export const buildGPayDeepLinkFor = (options: GPayDeepLinkOptions = {}, account?: UpiAccount | null) => `gpay://upi/pay?${optParams(options, account)}`
export const buildPhonePeDeepLinkFor = (options: GPayDeepLinkOptions = {}, account?: UpiAccount | null) => `phonepe://pay?${optParams(options, account)}`
export const buildPaytmDeepLinkFor = (options: GPayDeepLinkOptions = {}, account?: UpiAccount | null) => `paytmmp://pay?${optParams(options, account)}`
export const buildGenericUpiLinkFor = (options: GPayDeepLinkOptions = {}, account?: UpiAccount | null) => `upi://pay?${optParams(options, account)}`

/** Hand the browser a UPI deep link (the web equivalent of launching the app). */
export function openUpiLink(url: string): boolean {
  if (typeof window === 'undefined') return false
  window.location.href = url
  return true
}

/* ---------------------------------------------------------------------------------------------
   Resume safety: the browser/PWA may be backgrounded or killed while the UPI app is in front.
   Persist only what is needed to reopen the same bill: no UTR, no proof, no PII.
---------------------------------------------------------------------------------------------- */
export interface PendingUpiMonth {
  month: number
  year: number
  amountPaise: number
}

export interface PendingUpiTarget {
  paymentId?: string | null
  month?: number | null
  year?: number | null
  monthsList?: PendingUpiMonth[] | null
  amountPaise: number
  label: string
}

export interface PendingUpi {
  studentId: string
  target: PendingUpiTarget
  paidAmount: string
  accountIndex: number
  at: number
}

export const PENDING_UPI_KEY = 'svr:pending-upi'
export const PENDING_UPI_TTL_MS = 2 * 60 * 60 * 1000

type StorageLike = Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>

function storage(): StorageLike | null {
  try {
    return typeof localStorage !== 'undefined' ? localStorage : null
  } catch {
    return null
  }
}

export function savePendingUpi(
  input: { studentId: string; target: PendingUpiTarget; paidAmount: string; accountIndex: number },
  store: StorageLike | null = storage(),
  now = Date.now()
): void {
  const p: PendingUpi = { ...input, at: now }
  try {
    store?.setItem(PENDING_UPI_KEY, JSON.stringify(p))
  } catch {
    // storage unavailable (private mode / quota): the payment still works, it just cannot be resumed
  }
}

export function clearPendingUpi(store: StorageLike | null = storage()): void {
  try {
    store?.removeItem(PENDING_UPI_KEY)
  } catch {
    // ignore
  }
}

function readPending(store: StorageLike | null): PendingUpi | null {
  try {
    const raw = store?.getItem(PENDING_UPI_KEY)
    if (!raw) return null
    const j = JSON.parse(raw) as Partial<PendingUpi>
    if (!j || typeof j !== 'object' || !j.target || typeof j.target !== 'object') return null
    return {
      studentId: str(j.studentId),
      target: {
        paymentId: typeof j.target.paymentId === 'string' ? j.target.paymentId : null,
        month: typeof j.target.month === 'number' ? j.target.month : null,
        year: typeof j.target.year === 'number' ? j.target.year : null,
        monthsList: Array.isArray(j.target.monthsList) ? j.target.monthsList : null,
        amountPaise: typeof j.target.amountPaise === 'number' ? j.target.amountPaise : 0,
        label: str(j.target.label),
      },
      paidAmount: str(j.paidAmount),
      accountIndex: typeof j.accountIndex === 'number' ? j.accountIndex : 0,
      at: typeof j.at === 'number' ? j.at : 0,
    }
  } catch {
    return null
  }
}

/** The unfinished UPI payment for this student, if one was started in the last 2 hours. */
export function getPendingUpi(studentId: string | null | undefined, store: StorageLike | null = storage(), now = Date.now()): PendingUpi | null {
  if (!studentId) return null
  const p = readPending(store)
  if (!p) return null
  if (now - p.at > PENDING_UPI_TTL_MS) {
    clearPendingUpi(store)
    return null
  }
  return p.studentId === studentId ? p : null
}
