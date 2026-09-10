'use client'

import { useEffect, useState, useCallback } from 'react'
import dynamic from 'next/dynamic'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { buildGPayDeepLink, getMobilePlatform, toLocalDateTimeInputValue } from '@/lib/upi-payment'
import {
  formatPaymentStatusLabel,
  isPaidLikePaymentStatus,
  isPendingPaymentStatus,
  normalizePaymentStatus,
} from '@/lib/payment-status'
import { openReceiptWindow } from '@/lib/receipt'
import { toast } from 'sonner'
import { 
  Receipt, 
  DollarSign, 
  Calendar, 
  CheckCircle, 
  XCircle, 
  Clock,
  AlertTriangle,
  CreditCard,
  Wallet
} from 'lucide-react'

interface Payment {
  id: string
  student_id: string
  amount: number
  currency: string
  status: string
  description: string | null
  month: number | null
  year: number | null
  stripe_payment_id: string | null
  payment_method: string | null
  transaction_id: string | null
  paid_at: string | null
  created_at: string
}

const PaymentConfirmationModal = dynamic(
  () => import('@/components/ui/PaymentConfirmationModal').then((mod) => mod.PaymentConfirmationModal),
  { ssr: false }
)

export default function StudentPaymentsPage() {
  const supabase = createClient()
  const [payments, setPayments] = useState<Payment[]>([])
  const [loading, setLoading] = useState(true)
  const [yearFilter, setYearFilter] = useState(new Date().getFullYear())
  const [studentInfo, setStudentInfo] = useState<{ id: string; name: string } | null>(null)
  const [showConfirmModal, setShowConfirmModal] = useState(false)
  const [paymentToConfirm, setPaymentToConfirm] = useState<Payment | null>(null)
  const [transactionIdInput, setTransactionIdInput] = useState('')
  const [paidAmountInput, setPaidAmountInput] = useState('')
  const [paidAtInput, setPaidAtInput] = useState('')
  const [savingPaymentDetails, setSavingPaymentDetails] = useState(false)

  useEffect(() => {
    loadPayments()
  }, [])

  useOnlineSync(loadPayments)

  async function loadPayments() {
    setLoading(true)
    let hasCached = false

    // Auth with offline fallback
    let userId: string | null = null
    try {
      const { data: { user } } = await supabase.auth.getUser()
      userId = user?.id ?? null
      if (userId && typeof localStorage !== 'undefined') {
        localStorage.setItem('svr:last-user-id', userId)
      }
    } catch { /* offline */ }

    if (!userId && typeof localStorage !== 'undefined') {
      userId = localStorage.getItem('svr:last-user-id')
    }
    if (!userId) {
      setLoading(false)
      return
    }

    const cacheKey = `offline:student-payments:${userId}`
    const cached = await readOfflineCache<{ payments: Payment[]; studentInfo: { id: string; name: string } | null }>(cacheKey)
    if (cached) {
      hasCached = true
      setPayments(cached.payments || [])
      setStudentInfo(cached.studentInfo || null)
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) {
        return
      }
    }

    // Get student profile
    const { data: profile } = await supabase
      .from('profiles')
      .select('id, full_name')
      .eq('id', userId)
      .single()
    
    if (profile) {
      setStudentInfo({ id: profile.id, name: profile.full_name || 'Student' })
    }

    const { data, error } = await supabase
      .from('payments')
      .select('*')
      .eq('student_id', userId)
      .order('created_at', { ascending: false })

    if (error) {
      if (!hasCached) {
        toast.error('Failed to load payments')
      }
      setLoading(false)
      return
    }

    const nextPayments = (data as Payment[]) || []
    const nextStudentInfo = profile
      ? { id: profile.id, name: profile.full_name || 'Student' }
      : studentInfo

    setPayments(nextPayments)
    if (nextStudentInfo) {
      setStudentInfo(nextStudentInfo)
    }
    await writeOfflineCache(cacheKey, { payments: nextPayments, studentInfo: nextStudentInfo || null }, 7 * 24 * 60 * 60 * 1000)
    setLoading(false)
  }

  function getMonthName(month: number) {
    const months = ['', 'January', 'February', 'March', 'April', 'May', 'June', 
                    'July', 'August', 'September', 'October', 'November', 'December']
    return months[month] || ''
  }

  function getStatusBadge(status: string) {
    const normalized = normalizePaymentStatus(status) || 'pending'

    const config: Record<string, { bg: string; text: string; icon: React.ReactNode }> = {
      paid: { 
        bg: 'bg-green-100 dark:bg-green-900/30', 
        text: 'text-green-700 dark:text-green-300', 
        icon: <CheckCircle className="w-4 h-4" /> 
      },
      pending: { 
        bg: 'bg-yellow-100 dark:bg-yellow-900/30', 
        text: 'text-yellow-700 dark:text-yellow-300', 
        icon: <Clock className="w-4 h-4" /> 
      },
      failed: { 
        bg: 'bg-red-100 dark:bg-red-900/30', 
        text: 'text-red-700 dark:text-red-300', 
        icon: <XCircle className="w-4 h-4" /> 
      },
      refunded: { 
        bg: 'bg-gray-100 dark:bg-gray-800', 
        text: 'text-gray-700 dark:text-gray-300', 
        icon: <Receipt className="w-4 h-4" /> 
      },
    }

    const { bg, text, icon } = config[normalized] || config.pending

    return (
      <span className={`inline-flex items-center gap-1 px-2 py-1 rounded-full text-xs font-medium ${bg} ${text}`}>
        {icon}
        {formatPaymentStatusLabel(status)}
      </span>
    )
  }

  function buildGPayLink(payment?: Payment) {
    const transactionNote = payment
      ? `Fee payment - ${payment.month ? `${getMonthName(payment.month)} ${payment.year || ''}` : payment.description || 'Tuition Fee'}`
      : 'Fee payment - SVR Tuition'

    return buildGPayDeepLink({
      amountRupees: payment?.amount ? payment.amount / 100 : undefined,
      transactionNote,
    })
  }

  function handlePayNow(payment?: Payment) {
    const gpayLink = buildGPayLink(payment)

    if (payment) {
      setPaymentToConfirm(payment)
      setTransactionIdInput('')
      setPaidAmountInput((payment.amount / 100).toFixed(2))
      setPaidAtInput(toLocalDateTimeInputValue(new Date()))
      setShowConfirmModal(true)
    }

    const platform = getMobilePlatform()
    if (platform !== 'other') {
      toast.info('Opening UPI app for payment. Submit UTR details here after completion.')
      window.location.href = gpayLink
    } else {
      toast.info('Please pay using the UPI details below and enter the transaction UTR number.')
    }
  }

  function closeConfirmModal() {
    setShowConfirmModal(false)
    setPaymentToConfirm(null)
    setTransactionIdInput('')
    setPaidAmountInput('')
    setPaidAtInput('')
  }

  async function handleSubmitPaidDetails() {
    if (!paymentToConfirm) {
      toast.error('No payment selected for confirmation')
      return
    }

    const transactionId = transactionIdInput.trim()
    if (!transactionId) {
      toast.error('Please enter transaction ID / UTR')
      return
    }

    const amountRupees = Number(paidAmountInput)
    if (!Number.isFinite(amountRupees) || amountRupees <= 0) {
      toast.error('Please enter a valid paid amount')
      return
    }

    if (!paidAtInput) {
      toast.error('Please select paid date and time')
      return
    }

    const parsedPaidAt = new Date(paidAtInput)
    if (Number.isNaN(parsedPaidAt.getTime())) {
      toast.error('Invalid paid date and time')
      return
    }

    setSavingPaymentDetails(true)

    try {
      const response = await fetch('/api/payments/attempt', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          paymentId: paymentToConfirm.id,
          transactionId,
          amountPaid: Math.round(amountRupees * 100),
          paidAt: parsedPaidAt.toISOString(),
        }),
      })

      const result = await response.json().catch(() => ({}))

      if (!response.ok) {
        throw new Error(result.error || 'Failed to submit payment details')
      }

      toast.success('Payment details saved. Status updated to Paid.')
      closeConfirmModal()
      await loadPayments()
    } catch (error) {
      console.error('Failed to submit payment details:', error)
      toast.error(error instanceof Error ? error.message : 'Failed to submit payment details')
    } finally {
      setSavingPaymentDetails(false)
    }
  }

  function handleGenerateReceipt(payment: Payment) {
    if (!studentInfo) {
      toast.error('Student profile not available for receipt generation')
      return
    }

    try {
      openReceiptWindow({
        receiptNumber: `SVR-${payment.id.slice(0, 8).toUpperCase()}`,
        institutionName: 'SVR Tuition',
        studentName: studentInfo.name,
        amountPaise: payment.amount,
        currency: payment.currency,
        paymentStatus: payment.status,
        paymentMethod: payment.payment_method || 'upi',
        transactionId: payment.transaction_id || payment.stripe_payment_id || null,
        description: payment.description,
        month: payment.month,
        year: payment.year,
        createdAt: payment.created_at,
        paidAt: payment.paid_at || null,
      })
    } catch (error) {
      console.error('Receipt generation failed:', error)
      toast.error('Could not display receipt. Please try again.')
    }
  }

  // Calculate stats
  const totalPaid = payments
    .filter(p => isPaidLikePaymentStatus(p.status))
    .reduce((sum, p) => sum + p.amount, 0)
  
  const pendingAmount = payments
    .filter(p => isPendingPaymentStatus(p.status))
    .reduce((sum, p) => sum + p.amount, 0)

  const currentYear = new Date().getFullYear()
  const thisYearPaid = payments
    .filter(p => isPaidLikePaymentStatus(p.status) && p.year === currentYear)
    .reduce((sum, p) => sum + p.amount, 0)

  const pendingPayments = payments.filter(p => isPendingPaymentStatus(p.status))

  // Filter by year
  const filteredPayments = payments.filter(p => p.year === yearFilter)

  // Get unique years for filter
  const years = [...new Set(payments.map(p => p.year).filter(Boolean))]
  if (!years.includes(currentYear)) years.push(currentYear)
  years.sort((a, b) => (b || 0) - (a || 0))

  if (loading && payments.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[60vh] space-y-4">
        <div className="w-12 h-12 border-[3px] border-indigo-600/20 border-t-indigo-600 rounded-full animate-spin" />
        <p className="text-sm font-semibold text-slate-500 animate-pulse">Loading fee & payment records...</p>
      </div>
    )
  }

  return (
    <div className="space-y-4 max-w-xl mx-auto pb-16 px-1 sm:px-2">
      {/* 1. Sleek Modern Financial Header Banner */}
      <div className="relative overflow-hidden rounded-[24px] border border-slate-200/80 dark:border-slate-800 bg-white dark:bg-slate-900 p-5 sm:p-6 shadow-xs">
        <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-4">
          <div className="space-y-1 min-w-0">
            <div className="flex items-center gap-2">
              <span className="w-2 h-2 rounded-full bg-indigo-500 animate-pulse" />
              <span className="text-xs font-bold text-slate-400 dark:text-slate-500 uppercase tracking-widest">
                Tuition &amp; Accounts
              </span>
            </div>
            <h1 className="text-2xl sm:text-3xl font-extrabold tracking-tight text-slate-900 dark:text-white">
              Fee Status &amp; Invoices
            </h1>
          </div>

          <div className="flex items-center gap-2 shrink-0">
            {pendingAmount > 0 ? (
              <Button
                onClick={() => handlePayNow(pendingPayments[0])}
                className="h-10 px-4 rounded-xl bg-indigo-600 hover:bg-indigo-700 text-white font-semibold text-xs shadow-xs gap-2"
              >
                <Wallet className="w-4 h-4" />
                <span>Pay via UPI (GPay)</span>
              </Button>
            ) : (
              <div className="flex items-center gap-2 px-3.5 py-2 rounded-xl bg-emerald-50 dark:bg-emerald-950/40 text-emerald-700 dark:text-emerald-300 border border-emerald-200/60 dark:border-emerald-900/40 text-xs font-bold">
                <CheckCircle className="w-4 h-4 text-emerald-600 dark:text-emerald-400" />
                <span>All Dues Cleared</span>
              </div>
            )}
          </div>
        </div>
      </div>

      {/* 2. Pending Dues Alert Banner if any */}
      {pendingPayments.length > 0 && (
        <div className="p-4 rounded-2xl bg-amber-500 text-white shadow-xs flex items-center justify-between gap-4">
          <div className="space-y-0.5 min-w-0">
            <div className="flex items-center gap-1.5 text-[10px] font-extrabold uppercase tracking-wider text-amber-100">
              <AlertTriangle className="w-3.5 h-3.5" />
              Outstanding Balance
            </div>
            <p className="text-base sm:text-lg font-black truncate">
              ₹{(pendingAmount / 100).toLocaleString()} Total Due
            </p>
            <p className="text-[11px] text-amber-100 font-medium truncate">
              {pendingPayments.length} pending bill{pendingPayments.length > 1 ? 's' : ''} • Pay to 9344628724
            </p>
          </div>

          <Button 
            className="rounded-xl bg-white text-slate-900 hover:bg-amber-50 font-bold text-xs px-3.5 py-2 h-auto shrink-0 shadow-2xs"
            onClick={() => handlePayNow(pendingPayments[0])}
          >
            <Wallet className="w-3.5 h-3.5 mr-1.5 text-amber-600" />
            Pay Now
          </Button>
        </div>
      )}

      {/* 3. Financial Statistics Grid */}
      <div className="grid grid-cols-3 gap-2.5 sm:gap-3">
        <div className="p-3.5 sm:p-4 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-center shadow-2xs">
          <p className="text-[10px] sm:text-xs font-bold text-emerald-600 dark:text-emerald-400 uppercase tracking-wider">Total Paid</p>
          <p className="text-sm sm:text-base font-black text-slate-900 dark:text-white mt-0.5">₹{(totalPaid / 100).toLocaleString()}</p>
        </div>

        <div className="p-3.5 sm:p-4 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-center shadow-2xs">
          <p className="text-[10px] sm:text-xs font-bold text-amber-500 uppercase tracking-wider">Pending</p>
          <p className="text-sm sm:text-base font-black text-amber-600 dark:text-amber-400 mt-0.5">₹{(pendingAmount / 100).toLocaleString()}</p>
        </div>

        <div className="p-3.5 sm:p-4 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-center shadow-2xs">
          <p className="text-[10px] sm:text-xs font-bold text-indigo-600 dark:text-indigo-400 uppercase tracking-wider">{currentYear} Paid</p>
          <p className="text-sm sm:text-base font-black text-slate-900 dark:text-white mt-0.5">₹{(thisYearPaid / 100).toLocaleString()}</p>
        </div>
      </div>

      {/* 4. Year Selector Bar */}
      <div className="flex items-center justify-between px-1">
        <span className="text-xs font-bold text-slate-800 dark:text-slate-200">
          Financial Year:
        </span>
        <select
          value={yearFilter}
          onChange={(e) => setYearFilter(parseInt(e.target.value))}
          className="px-3 py-1.5 text-xs font-bold border border-slate-200 dark:border-slate-800 rounded-xl bg-white dark:bg-slate-900 focus:ring-2 focus:ring-indigo-500 shadow-2xs"
        >
          {years.map(y => (
            <option key={y} value={y || currentYear}>{y || currentYear}</option>
          ))}
        </select>
      </div>

      {/* 5. Monthly Breakdown Matrix */}
      <div className="p-4 sm:p-5 rounded-[24px] bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 shadow-[0_2px_12px_-2px_rgba(0,0,0,0.03)] space-y-3">
        <div className="flex items-center justify-between">
          <h2 className="text-xs sm:text-sm font-bold text-slate-900 dark:text-white flex items-center gap-2">
            <span className="w-2 h-4 rounded-full bg-indigo-600" />
            {yearFilter} Monthly Fee Tracker
          </h2>
          <span className="text-[10px] font-semibold text-slate-400">
            Tap pending to pay
          </span>
        </div>

        <div className="grid grid-cols-3 sm:grid-cols-4 md:grid-cols-6 gap-2">
          {[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12].map((month) => {
            const monthPayments = filteredPayments.filter(p => p.month === month)
            const paid = monthPayments.filter(p => isPaidLikePaymentStatus(p.status)).length > 0
            const pending = monthPayments.filter(p => isPendingPaymentStatus(p.status)).length > 0
            const pendingPayment = monthPayments.find(p => isPendingPaymentStatus(p.status))
            const amount = monthPayments
              .filter(p => isPaidLikePaymentStatus(p.status))
              .reduce((sum, p) => sum + p.amount, 0)

            return (
              <div 
                key={month} 
                className={`p-2.5 rounded-2xl text-center cursor-pointer transition-all border ${
                  paid 
                    ? 'bg-emerald-50 dark:bg-emerald-950/40 border-emerald-200/60 dark:border-emerald-900/40 text-emerald-800 dark:text-emerald-300' 
                    : pending 
                      ? 'bg-amber-50 dark:bg-amber-950/40 border-amber-200/60 dark:border-amber-900/40 text-amber-800 dark:text-amber-300 hover:scale-105 shadow-sm'
                      : 'bg-slate-50 dark:bg-slate-800/40 border-slate-100 dark:border-slate-800 text-slate-400'
                }`}
                onClick={() => {
                  if (pending && pendingPayment) {
                    handlePayNow(pendingPayment)
                  }
                }}
              >
                <p className="text-[11px] font-extrabold uppercase">{getMonthName(month).slice(0, 3)}</p>
                {paid && (
                  <div className="mt-1">
                    <CheckCircle className="w-3.5 h-3.5 mx-auto text-emerald-600 dark:text-emerald-400" />
                    <p className="text-[10px] font-black mt-0.5">₹{(amount / 100).toLocaleString()}</p>
                  </div>
                )}
                {!paid && pending && (
                  <div className="mt-1">
                    <Wallet className="w-3.5 h-3.5 mx-auto text-amber-600 animate-bounce" />
                    <p className="text-[10px] font-black text-amber-700 dark:text-amber-300 mt-0.5">Pay</p>
                  </div>
                )}
                {!paid && !pending && (
                  <p className="text-[10px] mt-1 text-slate-300 dark:text-slate-600">-</p>
                )}
              </div>
            )
          })}
        </div>
      </div>

      {/* 6. Payment History List */}
      <div className="space-y-3">
        <div className="flex items-center justify-between px-1">
          <h2 className="text-xs sm:text-sm font-bold text-slate-900 dark:text-white flex items-center gap-2">
            <span className="w-2 h-4 rounded-full bg-emerald-600" />
            Payment History &amp; Receipts
          </h2>
          <span className="text-[11px] font-semibold text-slate-400">
            {filteredPayments.length} records
          </span>
        </div>

        {filteredPayments.length === 0 ? (
          <div className="p-8 rounded-[24px] bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-center space-y-2 shadow-xs">
            <CreditCard className="w-10 h-10 mx-auto text-slate-300 dark:text-slate-600" />
            <p className="text-xs text-slate-500 font-semibold">No payment records found for {yearFilter}</p>
          </div>
        ) : (
          <div className="space-y-2.5">
            {filteredPayments.map((payment) => (
              <div 
                key={payment.id} 
                className="p-3.5 sm:p-4 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 shadow-[0_2px_12px_-2px_rgba(0,0,0,0.03)] flex items-center justify-between gap-3 hover:border-indigo-300 dark:hover:border-indigo-700 transition-all duration-200"
              >
                <div className="flex items-center gap-3 min-w-0">
                  <div className="w-10 h-10 rounded-xl bg-slate-100 dark:bg-slate-800 flex items-center justify-center shrink-0">
                    <Receipt className="w-5 h-5 text-indigo-600 dark:text-indigo-400" />
                  </div>
                  <div className="min-w-0 space-y-0.5">
                    <p className="text-xs sm:text-sm font-bold text-slate-900 dark:text-white truncate">
                      {payment.month 
                        ? `${getMonthName(payment.month)} ${payment.year}` 
                        : payment.description || 'Tuition Fee'
                      }
                    </p>
                    <p className="text-[11px] text-slate-400 font-medium truncate">
                      {new Date(payment.created_at).toLocaleDateString('en-IN', {
                        day: 'numeric',
                        month: 'short',
                        year: 'numeric'
                      })}
                    </p>
                  </div>
                </div>

                <div className="flex items-center gap-2 shrink-0">
                  <div className="text-right mr-1">
                    <p className="text-xs sm:text-sm font-black text-slate-900 dark:text-white">
                      ₹{(payment.amount / 100).toLocaleString()}
                    </p>
                  </div>

                  {getStatusBadge(payment.status)}

                  {isPaidLikePaymentStatus(payment.status) && (
                    <Button
                      size="sm"
                      variant="outline"
                      className="rounded-xl h-8 px-2.5 text-xs font-bold border-slate-200 dark:border-slate-800"
                      onClick={() => handleGenerateReceipt(payment)}
                    >
                      <Receipt className="w-3.5 h-3.5 mr-1 text-emerald-600" />
                      Receipt
                    </Button>
                  )}

                  {isPendingPaymentStatus(payment.status) && (
                    <Button 
                      size="sm" 
                      className="rounded-xl h-8 px-3 text-xs font-bold bg-indigo-600 hover:bg-indigo-700 text-white"
                      onClick={() => handlePayNow(payment)}
                    >
                      <Wallet className="w-3.5 h-3.5 mr-1" />
                      Pay
                    </Button>
                  )}
                </div>
              </div>
            ))}
          </div>
        )}
      </div>

      <PaymentConfirmationModal
        open={showConfirmModal && !!paymentToConfirm}
        paymentLabel={paymentToConfirm
          ? (paymentToConfirm.month
              ? `${getMonthName(paymentToConfirm.month)} ${paymentToConfirm.year}`
              : paymentToConfirm.description || 'Fee Payment')
          : 'Fee Payment'}
        dueAmountPaise={paymentToConfirm?.amount || 0}
        transactionId={transactionIdInput}
        paidAmount={paidAmountInput}
        paidAt={paidAtInput}
        saving={savingPaymentDetails}
        onClose={closeConfirmModal}
        onOpenGPayAgain={() => {
          if (paymentToConfirm) {
            const platform = getMobilePlatform()
            if (platform !== 'other') {
              window.location.href = buildGPayLink(paymentToConfirm)
            } else {
              toast.info('UPI ID: 9344628724@ybl — Pay via any UPI app and enter UTR.')
            }
          }
        }}
        onSubmit={handleSubmitPaidDetails}
        onTransactionIdChange={setTransactionIdInput}
        onPaidAmountChange={setPaidAmountInput}
        onPaidAtChange={setPaidAtInput}
      />
    </div>
  )
}
