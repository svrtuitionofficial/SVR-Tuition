import { describe, expect, it } from 'vitest'
import {
  DEFAULT_UPI_ACCOUNTS,
  PENDING_UPI_KEY,
  PENDING_UPI_TTL_MS,
  buildGPayDeepLinkFor,
  buildGenericUpiLinkFor,
  buildPaytmDeepLinkFor,
  buildPhonePeDeepLinkFor,
  clearPendingUpi,
  defaultUpiAccount,
  generateUPILinkFor,
  getPendingUpi,
  parseUpiAccounts,
  savePendingUpi,
  type UpiAccount,
} from '@/lib/upi-accounts'
import { UPI_CONFIG } from '@/lib/upi-payment'

const backup: UpiAccount = { id: 'backup', label: 'Backup', upiId: 'svr@paytm', phone: '9000000000', merchantName: 'SVR Backup', isDefault: false }

function memStorage() {
  const m = new Map<string, string>()
  return {
    getItem: (k: string) => m.get(k) ?? null,
    setItem: (k: string, v: string) => void m.set(k, v),
    removeItem: (k: string) => void m.delete(k),
  }
}

describe('upi-accounts', () => {
  it('parses the chat_settings value and falls back to the defaults', () => {
    expect(parseUpiAccounts(null)).toBe(DEFAULT_UPI_ACCOUNTS)
    expect(parseUpiAccounts({ accounts: [] })).toBe(DEFAULT_UPI_ACCOUNTS)
    const parsed = parseUpiAccounts({ accounts: [{ id: 'p', label: 'Primary', upiId: 'a@b', phone: 123, merchantName: 'X', isDefault: true }] })
    expect(parsed).toEqual([{ id: 'p', label: 'Primary', upiId: 'a@b', phone: '123', merchantName: 'X', isDefault: true }])
    expect(defaultUpiAccount([backup, { ...backup, id: 'd', isDefault: true }])?.id).toBe('d')
    expect(defaultUpiAccount([backup])?.id).toBe('backup')
  })

  it('builds deep links against the chosen account, defaulting to UPI_CONFIG', () => {
    const link = generateUPILinkFor({ amount: 1500, studentId: 's', studentName: 'S', description: 'October 2026' }, backup)
    expect(link.startsWith('upi://pay?')).toBe(true)
    const params = new URLSearchParams(link.split('?')[1])
    expect(params.get('pa')).toBe('svr@paytm')
    expect(params.get('pn')).toBe('SVR Backup')
    expect(params.get('am')).toBe('1500.00')
    expect(params.get('tn')).toBe('Fee payment - October 2026')

    const fallback = new URLSearchParams(buildGPayDeepLinkFor({ amountRupees: 0 }).split('?')[1])
    expect(fallback.get('pa')).toBe(UPI_CONFIG.merchantId)
    expect(fallback.get('am')).toBeNull()
    expect(fallback.get('tn')).toBe('Fee payment - SVR Tuition')

    expect(buildPhonePeDeepLinkFor({}, backup).startsWith('phonepe://pay?')).toBe(true)
    expect(buildPaytmDeepLinkFor({}, backup).startsWith('paytmmp://pay?')).toBe(true)
    expect(buildGenericUpiLinkFor({ amountRupees: 12.5 }, backup)).toContain('am=12.50')
  })

  it('persists and expires the pending UPI marker per student', () => {
    const store = memStorage()
    const target = { paymentId: 'p1', month: 10, year: 2026, amountPaise: 150000, label: 'Tuition Fee - October 2026', monthsList: null }
    savePendingUpi({ studentId: 's1', target, paidAmount: '1500', accountIndex: 1 }, store, 1000)
    expect(store.getItem(PENDING_UPI_KEY)).toBeTruthy()

    const p = getPendingUpi('s1', store, 2000)
    expect(p?.target).toEqual(target)
    expect(p?.paidAmount).toBe('1500')
    expect(p?.accountIndex).toBe(1)
    expect(getPendingUpi('s2', store, 2000)).toBeNull()
    expect(getPendingUpi(null, store, 2000)).toBeNull()

    // Expired: cleared on read.
    expect(getPendingUpi('s1', store, 1000 + PENDING_UPI_TTL_MS + 1)).toBeNull()
    expect(store.getItem(PENDING_UPI_KEY)).toBeNull()

    savePendingUpi({ studentId: 's1', target, paidAmount: '', accountIndex: 0 }, store, 5)
    clearPendingUpi(store)
    expect(getPendingUpi('s1', store, 6)).toBeNull()
  })
})
