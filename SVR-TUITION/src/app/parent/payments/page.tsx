'use client'

import { useState, useEffect, useCallback } from 'react'
import dynamic from 'next/dynamic'
import { createClient } from '@/lib/supabase/client'
import { Profile, Payment } from '@/types/database'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { Button } from '@/components/ui/button'
import { SelectField } from '@/components/ui/select-field'
import { openReceiptWindow } from '@/lib/receipt'
import { buildGPayDeepLink, getMobilePlatform, toLocalDateTimeInputValue } from '@/lib/upi-payment'
import { isPaidLikePaymentStatus, isPendingPaymentStatus } from '@/lib/payment-status'
import { toast } from 'sonner'
import {
  CreditCard,
  CheckCircle,
  Clock,
  AlertTriangle,
  Eye,
  IndianRupee,
  Calendar,
  Wallet
} from 'lucide-react'

export default function ParentPaymentsPage() {
  const [students, setStudents] = useState<Profile[]>([])
  const [selectedStudent, setSelectedStudent] = useState<string | null>(null)
  const [payments, setPayments] = useState<Payment[]>([])
  const [loading, setLoading] = useState(true)
  const [parentId, setParentId] = useState<string | null>(null)
  const [showConfirmModal, setShowConfirmModal] = useState(false)
  const [selectedPayment, setSelectedPayment] = useState<Payment | null>(null)
  const [transactionIdInput, setTransactionIdInput] = useState('')
  const [paidAmountInput, setPaidAmountInput] = useState('')
  const [paidAtInput, setPaidAtInput] = useState('')
  const [savingPaymentDetails, setSavingPaymentDetails] = useState(false)
  const supabase = createClient()

  const PaymentConfirmationModal = dynamic(
    () => import('@/components/ui/PaymentConfirmationModal').then((mod) => mod.PaymentConfirmationModal),
    { ssr: false }
  )

  const loadStudents = useCallback(async () => {
    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) return

      setParentId(user.id)
      const cacheKey = `offline:parent-students:${user.id}`
      const cached = await readOfflineCache<Profile[]>(cacheKey)
      if (cached && cached.length > 0) {
        setStudents(cached)
        if (!selectedStudent) {
          setSelectedStudent(cached[0].id)
        }
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      const { data: links } = await supabase
        .from('parent_student')
        .select('student_id')
        .eq('parent_id', user.id)

      if (!links || links.length === 0) {
        setLoading(false)
        return
      }

      const studentIds = links.map((l: { student_id: string }) => l.student_id)
      const { data: studentProfiles } = await supabase
        .from('profiles')
        .select('*')
        .in('id', studentIds)

      if (studentProfiles) {
        setStudents(studentProfiles as Profile[])
        if (studentProfiles.length > 0) {
          setSelectedStudent(studentProfiles[0].id)
        }
        await writeOfflineCache(cacheKey, studentProfiles as Profile[], 30 * 60 * 1000)
      }
    } catch (error) {
      console.error('Error loading students:', error)
    } finally {
      setLoading(false)
    }
  }, [])

  const loadPayments = useCallback(async () => {
    if (!selectedStudent) return

    const cacheKey = parentId
      ? `offline:parent-payments:${parentId}:${selectedStudent}`
      : null
    if (cacheKey) {
      const cached = await readOfflineCache<Payment[]>(cacheKey)
      if (cached && cached.length > 0) {
        setPayments(cached)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }
    }

    const { data } = await supabase
      .from('payments')
      .select('*')
      .eq('student_id', selectedStudent)
      .order('created_at', { ascending: false })

    if (data) {
      const nextPayments = data as Payment[]
      setPayments(nextPayments)
      if (cacheKey) {
        await writeOfflineCache(cacheKey, nextPayments, 20 * 60 * 1000)
      }
    }
  }, [parentId, selectedStudent])

  useEffect(() => {
    loadStudents()
  }, [loadStudents])

  useEffect(() => {
    if (selectedStudent) {
      loadPayments()
    }
  }, [selectedStudent, loadPayments])

  const pendingPayments = payments.filter(p => isPendingPaymentStatus(p.status))
  const completedPayments = payments.filter(p => isPaidLikePaymentStatus(p.status))
  const totalPending = pendingPayments.reduce((acc, p) => acc + p.amount, 0)
  const totalPaid = completedPayments.reduce((acc, p) => acc + p.amount, 0)
  const selectedStudentProfile = students.find(s => s.id === selectedStudent)

  function getMonthName(month: number) {
    return new Date(2000, month - 1, 1).toLocaleString('en-IN', { month: 'long' })
  }

  function isOverdue(payment: Payment) {
    if (!payment.due_date) return false
    return new Date(payment.due_date) < new Date() && isPendingPaymentStatus(payment.status)
  }

  function buildGPayLink(payment: Payment) {
    const transactionNote = payment.month
      ? `Fee payment - ${payment.month}/${payment.year || ''}`
      : `Fee payment - ${payment.description || 'SVR Tuition'}`

    return buildGPayDeepLink({
      amountRupees: payment.amount / 100,
      transactionNote,
    })
  }

  function handlePayNow(payment: Payment) {
    setSelectedPayment(payment)
    setTransactionIdInput('')
    setPaidAmountInput((payment.amount / 100).toFixed(2))
    setPaidAtInput(toLocalDateTimeInputValue(new Date()))
    setShowConfirmModal(true)

    const platform = getMobilePlatform()
    if (platform !== 'other') {
      toast.info('Opening UPI app for payment. Submit UTR details here after completion.')
      window.location.href = buildGPayLink(payment)
    } else {
      toast.info('Please pay using the UPI details below and enter the transaction UTR number.')
    }
  }

  function closeConfirmModal() {
    setShowConfirmModal(false)
    setSelectedPayment(null)
    setTransactionIdInput('')
    setPaidAmountInput('')
    setPaidAtInput('')
  }

  async function handleSubmitPaidDetails() {
    if (!selectedPayment) {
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
          paymentId: selectedPayment.id,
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
    try {
      openReceiptWindow({
        receiptNumber: `SVR-${payment.id.slice(0, 8).toUpperCase()}`,
        institutionName: 'SVR Tuition',
        studentName: selectedStudentProfile?.full_name || 'Student',
        studentEmail: selectedStudentProfile?.email,
        payerName: 'Parent / Guardian',
        amountPaise: payment.amount,
        currency: payment.currency,
        paymentStatus: payment.status,
        paymentMethod: payment.payment_method || 'upi',
        transactionId: payment.transaction_id,
        description: payment.description,
        month: payment.month,
        year: payment.year,
        createdAt: payment.created_at,
        paidAt: payment.paid_at,
      })
    } catch (error) {
      console.error('Receipt generation failed:', error)
      toast.error('Could not display receipt. Please try again.')
    }
  }

  if (loading) {
    return (
      <div className="min-h-screen flex items-center justify-center">
        <div className="animate-spin rounded-full h-12 w-12 border-t-2 border-b-2 border-amber-500"></div>
      </div>
    )
  }

  if (students.length === 0) {
    return (
      <div className="min-h-screen flex items-center justify-center">
        <div className="text-center">
          <Eye className="w-16 h-16 text-slate-600 mx-auto mb-4" />
          <h2 className="text-2xl font-bold text-white mb-2">No Students Linked</h2>
          <p className="text-slate-400">Contact the administrator to link your account.</p>
        </div>
      </div>
    )
  }

  return (
    <div className="space-y-8">
      {/* Header */}
      <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
        <div>
          <h1 className="text-3xl font-bold text-white flex items-center gap-3">
            <div className="p-2 rounded-xl bg-gradient-to-br from-amber-400/20 to-orange-500/20">
              <CreditCard className="w-8 h-8 text-amber-400" />
            </div>
            Payment History
          </h1>
          <p className="text-slate-400 mt-1">View fee payments and pending dues</p>
        </div>

        {students.length > 1 && (
          <SelectField
            title="Select student"
            aria-label="Select student"
            value={selectedStudent || ''}
            onChange={(e) => setSelectedStudent(e.target.value)}
            className="w-full sm:w-auto bg-slate-800/50 border-slate-700 text-white focus-visible:ring-amber-500"
          >
            {students.map(s => (
              <option key={s.id} value={s.id}>{s.full_name}</option>
            ))}
          </SelectField>
        )}
      </div>

      {/* Stats */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
        <div className="p-6 rounded-2xl bg-gradient-to-br from-green-500/10 to-emerald-500/10 border border-green-500/20">
          <div className="flex items-center gap-3 mb-4">
            <div className="p-3 rounded-xl bg-green-500/20">
              <CheckCircle className="w-6 h-6 text-green-400" />
            </div>
            <span className="text-slate-400">Total Paid</span>
          </div>
          <p className="text-3xl font-bold text-green-400 flex items-center gap-1">
            <IndianRupee className="w-6 h-6" />
            {(totalPaid / 100).toLocaleString('en-IN')}
          </p>
          <p className="text-sm text-slate-400 mt-1">{completedPayments.length} payments</p>
        </div>

        <div className="p-6 rounded-2xl bg-gradient-to-br from-amber-500/10 to-orange-500/10 border border-amber-500/20">
          <div className="flex items-center gap-3 mb-4">
            <div className="p-3 rounded-xl bg-amber-500/20">
              <Clock className="w-6 h-6 text-amber-400" />
            </div>
            <span className="text-slate-400">Pending</span>
          </div>
          <p className="text-3xl font-bold text-amber-400 flex items-center gap-1">
            <IndianRupee className="w-6 h-6" />
            {(totalPending / 100).toLocaleString('en-IN')}
          </p>
          <p className="text-sm text-slate-400 mt-1">{pendingPayments.length} payments</p>
        </div>

        <div className="p-6 rounded-2xl bg-gradient-to-br from-red-500/10 to-red-600/10 border border-red-500/20">
          <div className="flex items-center gap-3 mb-4">
            <div className="p-3 rounded-xl bg-red-500/20">
              <AlertTriangle className="w-6 h-6 text-red-400" />
            </div>
            <span className="text-slate-400">Overdue</span>
          </div>
          <p className="text-3xl font-bold text-red-400">
            {pendingPayments.filter(isOverdue).length}
          </p>
          <p className="text-sm text-slate-400 mt-1">payments overdue</p>
        </div>
      </div>

      {/* Pending Payments */}
      {pendingPayments.length > 0 && (
        <div className="space-y-4">
          <h2 className="text-xl font-semibold text-white flex items-center gap-2">
            <Clock className="w-5 h-5 text-amber-400" />
            Pending Payments
          </h2>
          <div className="space-y-3">
            {pendingPayments.map((payment) => {
              const overdue = isOverdue(payment)
              return (
                <div
                  key={payment.id}
                  className={`p-4 rounded-xl border ${
                    overdue 
                      ? 'bg-red-500/10 border-red-500/30' 
                      : 'bg-amber-500/10 border-amber-500/30'
                  }`}
                >
                  <div className="flex items-center justify-between">
                    <div>
                      <h3 className="font-medium text-white">
                        {payment.description || (payment.month && payment.year
                          ? `Fee for ${getMonthName(payment.month)} ${payment.year}`
                          : 'Tuition Fee')}
                      </h3>
                      {payment.due_date && (
                        <div className="flex items-center gap-2 mt-1">
                          <Calendar className="w-4 h-4 text-slate-400" />
                          <span className={`text-sm ${overdue ? 'text-red-400' : 'text-slate-400'}`}>
                            Due: {new Date(payment.due_date).toLocaleDateString('en-IN', {
                              day: 'numeric',
                              month: 'short',
                              year: 'numeric'
                            })}
                            {overdue && ' (Overdue)'}
                          </span>
                        </div>
                      )}
                    </div>
                    <div className="text-right">
                      <p className={`text-xl font-bold flex items-center gap-1 ${
                        overdue ? 'text-red-400' : 'text-amber-400'
                      }`}>
                        <IndianRupee className="w-5 h-5" />
                        {(payment.amount / 100).toLocaleString('en-IN')}
                      </p>
                      <Button
                        type="button"
                        size="xs"
                        variant="outline"
                        onClick={() => handlePayNow(payment)}
                        className="mt-2 border-amber-500/40 text-amber-300 hover:bg-amber-500/10"
                      >
                        <Wallet className="w-3.5 h-3.5" />
                        Pay Now
                      </Button>
                      {overdue && (
                        <span className="text-xs text-red-400 flex items-center gap-1 justify-end mt-1">
                          <AlertTriangle className="w-3 h-3" />
                          Overdue
                        </span>
                      )}
                    </div>
                  </div>
                </div>
              )
            })}
          </div>
        </div>
      )}

      {/* Payment History */}
      <div className="space-y-4">
        <h2 className="text-xl font-semibold text-white flex items-center gap-2">
          <CheckCircle className="w-5 h-5 text-green-400" />
          Payment History
        </h2>
        
        {completedPayments.length > 0 ? (
          <div className="space-y-3">
            {completedPayments.map((payment) => (
              <div
                key={payment.id}
                className="p-4 rounded-xl bg-slate-800/50 border border-slate-700/50"
              >
                <div className="flex items-center justify-between">
                  <div>
                    <h3 className="font-medium text-white">
                      {payment.description || (payment.month && payment.year
                        ? `Fee for ${getMonthName(payment.month)} ${payment.year}`
                        : 'Tuition Fee')}
                    </h3>
                    {payment.paid_at && (
                      <div className="flex items-center gap-2 mt-1">
                        <Calendar className="w-4 h-4 text-slate-400" />
                        <span className="text-sm text-slate-400">
                          Paid on {new Date(payment.paid_at).toLocaleDateString('en-IN', {
                            day: 'numeric',
                            month: 'short',
                            year: 'numeric'
                          })}
                        </span>
                      </div>
                    )}
                  </div>
                  <div className="text-right">
                    <p className="text-xl font-bold text-green-400 flex items-center gap-1">
                      <IndianRupee className="w-5 h-5" />
                      {(payment.amount / 100).toLocaleString('en-IN')}
                    </p>
                    <span className="text-xs text-green-400 flex items-center gap-1 justify-end mt-1">
                      <CheckCircle className="w-3 h-3" />
                      Paid
                    </span>
                    <Button
                      type="button"
                      size="xs"
                      variant="outline"
                      onClick={() => handleGenerateReceipt(payment)}
                      className="mt-2 border-emerald-500/40 text-emerald-300 hover:bg-emerald-500/10"
                    >
                      Download Receipt
                    </Button>
                  </div>
                </div>
              </div>
            ))}
          </div>
        ) : (
          <div className="p-12 rounded-2xl bg-slate-800/50 border border-slate-700/50 text-center">
            <CreditCard className="w-12 h-12 text-slate-600 mx-auto mb-4" />
            <p className="text-slate-400">No payment history available</p>
          </div>
        )}
      </div>

      {/* Read-Only Notice */}
      <div className="p-4 rounded-xl bg-amber-500/10 border border-amber-500/20 flex items-center gap-3">
        <Eye className="w-5 h-5 text-amber-400" />
        <p className="text-sm text-slate-400">
          You can pay via GPay and submit UTR details here. Contact the tuition center for billing support.
        </p>
      </div>

      <PaymentConfirmationModal
        open={showConfirmModal && !!selectedPayment}
        paymentLabel={selectedPayment
          ? (selectedPayment.description || (selectedPayment.month && selectedPayment.year
              ? `Fee for ${getMonthName(selectedPayment.month)} ${selectedPayment.year}`
              : 'Tuition Fee'))
          : 'Tuition Fee'}
        dueAmountPaise={selectedPayment?.amount || 0}
        studentLabel={selectedStudentProfile?.full_name || 'Student'}
        transactionId={transactionIdInput}
        paidAmount={paidAmountInput}
        paidAt={paidAtInput}
        saving={savingPaymentDetails}
        onClose={closeConfirmModal}
        onOpenGPayAgain={() => {
          if (selectedPayment) {
            const platform = getMobilePlatform()
            if (platform !== 'other') {
              window.location.href = buildGPayLink(selectedPayment)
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
