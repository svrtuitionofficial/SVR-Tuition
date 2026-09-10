'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { FormFieldWrapper, FormSummaryErrors, SelectField } from '@/components/ui/FormFieldWrapper'
import { TableCardResponsive, StatusBadge } from '@/components/ui/TableCardResponsive'
import { PageState } from '@/components/ui/PageState'
import { toast } from 'sonner'
import { Textarea } from '@/components/ui/textarea'
import { PaymentStatus } from '@/types/database'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, normalizePaymentStatus } from '@/lib/payment-status'
import { useDataCache } from '@/hooks/use-data-cache'
import { decodeHtml } from '@/lib/sanitize'
import { 
  Loader2,
  Plus, 
  Search, 
  SendHorizontal,
  Receipt, 
  DollarSign, 
  Calendar, 
  Clock,
  Pencil
} from 'lucide-react'

interface Profile {
  id: string
  full_name: string | null
  email: string
  is_active?: boolean
}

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
  payment_method?: string | null
  transaction_id?: string | null
  created_at: string
}

interface PaymentPageData {
  payments: Payment[]
  students: Profile[]
  studentMap: Record<string, Profile>
}

export default function AdminPaymentsPage() {
  const supabase = useMemo(() => createClient(), [])
  const [searchQuery, setSearchQuery] = useState('')
  const [statusFilter, setStatusFilter] = useState<string>('all')
  const [showModal, setShowModal] = useState(false)
  const [isSubmitting, setIsSubmitting] = useState(false)
  const [isSendingReminders, setIsSendingReminders] = useState(false)
  const [editingPaymentId, setEditingPaymentId] = useState<string | null>(null)
  
  // Form state
  const [selectedStudentId, setSelectedStudentId] = useState('')
  const [amount, setAmount] = useState('')
  const [description, setDescription] = useState('')
  const [month, setMonth] = useState('')
  const [year, setYear] = useState(new Date().getFullYear().toString())
  const [status, setStatus] = useState<PaymentStatus>('paid')
  const [paymentMethod, setPaymentMethod] = useState<'cash' | 'gpay'>('cash')
  const [transactionId, setTransactionId] = useState('')
  
  // Form validation errors
  const [formErrors, setFormErrors] = useState<Record<string, string>>({})
  const [summaryErrors, setSummaryErrors] = useState<string[]>([])

  const fetchPaymentsData = useCallback(async (): Promise<PaymentPageData> => {
    const [paymentsResult, studentsResponse] = await Promise.all([
      supabase
        .from('payments')
        .select('*')
        .order('created_at', { ascending: false }),
      fetch('/api/admin/users?role=student'),
    ])

    if (paymentsResult.error) {
      throw paymentsResult.error
    }

    const studentsResult = await studentsResponse.json().catch(() => ({}))
    if (!studentsResponse.ok) {
      throw new Error(studentsResult.error || 'Failed to load students')
    }

    const activeStudents = (studentsResult.data as Profile[] | undefined)?.filter((student) => student.is_active) || []
    const map: Record<string, Profile> = {}
    activeStudents.forEach((student) => {
      map[student.id] = student
    })

    return {
      payments: (paymentsResult.data as Payment[]) || [],
      students: activeStudents,
      studentMap: map,
    }
  }, [supabase])

  const {
    data: paymentsPageData,
    error: paymentsPageError,
    isLoading: loading,
    mutate: refreshData,
  } = useDataCache(fetchPaymentsData, {
    ttl: 60000,
    cacheKey: 'admin-payments-data',
  })

  const payments = paymentsPageData?.payments || []
  const students = paymentsPageData?.students || []
  const studentMap = paymentsPageData?.studentMap || {}

  useEffect(() => {
    if (paymentsPageError) {
      console.error(paymentsPageError)
      toast.error(paymentsPageError.message || 'Failed to load payment data')
    }
  }, [paymentsPageError])

  function validateForm(): boolean {
    const errors: Record<string, string> = {}
    const summary: string[] = []

    if (!selectedStudentId) {
      errors.student = 'Please select a student'
      summary.push('Student is required')
    }
    if (!amount || parseInt(amount) <= 0) {
      errors.amount = 'Please enter a valid amount'
      summary.push('Valid amount is required')
    }
    if (!year || parseInt(year) < 2020 || parseInt(year) > 2030) {
      errors.year = 'Please enter a valid year (2020-2030)'
      summary.push('Valid year is required')
    }
    if (paymentMethod === 'gpay' && !transactionId.trim()) {
      errors.transactionId = 'Transaction ID is required for GPay payments'
      summary.push('GPay transaction ID is required')
    }

    setFormErrors(errors)
    setSummaryErrors(summary)
    return summary.length === 0
  }

  async function handleSubmitPayment(e: React.FormEvent) {
    e.preventDefault()
    
    if (!validateForm()) {
      return
    }

    setIsSubmitting(true)

    try {
      const isEditing = !!editingPaymentId
      const url = '/api/payments/record'
      const method = isEditing ? 'PATCH' : 'POST'
      
      const response = await fetch(url, {
        method,
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          paymentId: editingPaymentId,
          studentId: selectedStudentId,
          amount: parseInt(amount) * 100, // store in paise/cents
          month: month ? parseInt(month) : null,
          year: parseInt(year),
          status,
          paymentMethod,
          transactionId: paymentMethod === 'gpay' ? transactionId.trim() : null,
          description: description || `Fee payment for ${month ? getMonthName(parseInt(month)) : ''} ${year}`,
        }),
      })

      const result = await response.json().catch(() => ({}))

      if (!response.ok) {
        toast.error(result.error || `Failed to ${isEditing ? 'update' : 'create'} payment record`)
        return
      }

      toast.success(`Payment ${isEditing ? 'updated' : 'recorded'} successfully`)
      setShowModal(false)
      resetForm()
      await refreshData()
    } finally {
      setIsSubmitting(false)
    }
  }

  function handleEditClick(payment: Payment) {
    setEditingPaymentId(payment.id)
    setSelectedStudentId(payment.student_id)
    setAmount((payment.amount / 100).toString())
    setDescription(decodeHtml(payment.description))
    setMonth(payment.month ? payment.month.toString() : '')
    setYear(payment.year ? payment.year.toString() : new Date().getFullYear().toString())
    setStatus(normalizePaymentStatus(payment.status) as PaymentStatus || 'paid')
    setPaymentMethod((payment.payment_method as 'cash' | 'gpay') || 'cash')
    setTransactionId(payment.transaction_id || '')
    
    setFormErrors({})
    setSummaryErrors([])
    setShowModal(true)
  }

  async function handleManualReminderTrigger() {
    if (isSendingReminders) {
      return
    }

    setIsSendingReminders(true)

    try {
      const response = await fetch('/api/admin/payments/reminders', {
        method: 'POST',
      })

      const result = await response.json().catch(() => ({}))

      if (!response.ok) {
        toast.error(result.error || 'Failed to send payment reminders')
        return
      }

      if (result.skipped) {
        toast.message(result.reason || 'No unpaid students found for reminders')
        return
      }

      const sentEmails = Number(result.sentEmails || 0)
      const remindersMarked = Number(result.remindersMarked || 0)
      const failedEmails = Number(result.failedEmails || 0)

      if (sentEmails <= 0) {
        const firstFailure = Array.isArray(result.failures) && result.failures[0]?.reason
          ? ` ${result.failures[0].reason}`
          : ''
        toast.error(`No reminder emails were accepted by the mail server.${firstFailure}`)
        return
      }

      if (failedEmails > 0) {
        toast.message(
          `Reminder run partial: ${sentEmails} accepted, ${failedEmails} failed, ${remindersMarked} student(s) covered.`
        )
        return
      }

      toast.success(`Reminder run complete: ${sentEmails} email(s) sent for ${remindersMarked} unpaid record(s).`)
    } catch {
      toast.error('Failed to send payment reminders')
    } finally {
      setIsSendingReminders(false)
    }
  }

  function resetForm() {
    setSelectedStudentId('')
    setAmount('')
    setDescription('')
    setMonth('')
    setYear(new Date().getFullYear().toString())
    setStatus('paid')
    setPaymentMethod('cash')
    setTransactionId('')
    setEditingPaymentId(null)
    setFormErrors({})
    setSummaryErrors([])
  }

  function getMonthName(month: number) {
    const months = ['', 'January', 'February', 'March', 'April', 'May', 'June', 
                    'July', 'August', 'September', 'October', 'November', 'December']
    return months[month] || ''
  }

  function getStatusVariant(status: string): 'success' | 'warning' | 'error' | 'neutral' {
    const normalized = normalizePaymentStatus(status) || status

    switch (normalized) {
      case 'paid':
        return 'success'
      case 'pending':
        return 'warning'
      case 'failed':
        return 'error'
      default:
        return 'neutral'
    }
  }

  const filteredPayments = payments.filter(payment => {
    const student = studentMap[payment.student_id]
    const matchesSearch = student?.full_name?.toLowerCase().includes(searchQuery.toLowerCase()) ||
                          student?.email.toLowerCase().includes(searchQuery.toLowerCase())
    const normalizedStatus = normalizePaymentStatus(payment.status) || payment.status
    const matchesStatus = statusFilter === 'all' || normalizedStatus === statusFilter
    return matchesSearch && matchesStatus
  })

  // Calculate stats
  const totalCollected = payments
    .filter(p => isPaidLikePaymentStatus(p.status))
    .reduce((sum, p) => sum + p.amount, 0)
  const pendingAmount = payments
    .filter(p => normalizePaymentStatus(p.status) === 'pending')
    .reduce((sum, p) => sum + p.amount, 0)
  const thisMonthPaid = payments
    .filter(p => isPaidLikePaymentStatus(p.status) && 
            p.month === new Date().getMonth() + 1 && 
            p.year === new Date().getFullYear())
    .reduce((sum, p) => sum + p.amount, 0)

  // Use PageState for loading
  if (loading) {
    return <PageState isLoading loadingMessage="Loading payment records..." />
  }

  // Define columns for TableCardResponsive
  const paymentColumns = [
    {
      key: 'student' as const,
      header: 'Student',
      render: (payment: Payment) => {
        const student = studentMap[payment.student_id]
        return (
          <div>
            <p className="font-medium">{student?.full_name || 'Unknown'}</p>
            <p className="text-sm text-muted-foreground">{student?.email}</p>
          </div>
        )
      },
    },
    {
      key: 'amount' as const,
      header: 'Amount',
      render: (payment: Payment) => (
        <span className="font-medium">₹{(payment.amount / 100).toLocaleString()}</span>
      ),
    },
    {
      key: 'period' as const,
      header: 'Period',
      render: (payment: Payment) =>
        payment.month ? `${getMonthName(payment.month)} ${payment.year}` : String(payment.year),
      hideOnMobile: true,
    },
    {
      key: 'status' as const,
      header: 'Status',
      render: (payment: Payment) => {
        const normalizedStatus = normalizePaymentStatus(payment.status) || payment.status

        return (
          <StatusBadge
            status={formatPaymentStatusLabel(payment.status)}
            variant={getStatusVariant(normalizedStatus)}
          />
        )
      },
    },
    {
      key: 'created_at' as const,
      header: 'Date',
      render: (payment: Payment) => (
        <span className="text-sm text-muted-foreground">
          {new Date(payment.created_at).toLocaleDateString()}
        </span>
      ),
      hideOnMobile: true,
    },
    {
      key: 'description' as const,
      header: 'Details',
      render: (payment: Payment) => {
        return (
          <div className="space-y-2 min-w-[200px] max-w-[450px] py-1">
            <div className="text-sm leading-relaxed whitespace-pre-wrap break-words bg-background p-3 rounded-lg border border-border/40 shadow-sm text-foreground/90">
              {payment.description ? decodeHtml(payment.description) : <span className="text-muted-foreground/50 italic">No description</span>}
            </div>
            <div className="text-[11px] text-muted-foreground font-semibold flex flex-wrap gap-x-3 gap-y-1.5 px-1 uppercase tracking-wider">
              <span className="flex items-center gap-1.5 px-2 py-0.5 bg-muted/40 rounded-full border border-border/10">
                <Receipt className="w-3.5 h-3.5 text-primary/70" /> {payment.payment_method || 'cash'}
              </span>
              {payment.payment_method === 'gpay' && payment.transaction_id && (
                <span className="flex items-center gap-1.5 px-2 py-0.5 bg-muted/40 rounded-full border border-border/10 truncate max-w-[180px]" title={payment.transaction_id}>
                  <DollarSign className="w-3.5 h-3.5 text-primary/70" /> {payment.transaction_id}
                </span>
              )}
            </div>
          </div>
        );
      },
      hideOnMobile: true,
    },
    {
      key: 'actions' as const,
      header: 'Actions',
      render: (payment: Payment) => (
        <Button
          variant="ghost"
          size="sm"
          onClick={() => handleEditClick(payment)}
          className="h-8 w-8 p-0"
          title="Edit payment record"
        >
          <Pencil className="h-4 w-4" />
        </Button>
      ),
    },
  ]

  return (
    <div className="space-y-6">
      <div className="flex flex-col sm:flex-row justify-between items-start sm:items-center gap-4">
        <div>
          <h1 className="text-2xl font-bold">Payment Management</h1>
          <p className="text-muted-foreground">Track and manage student fee payments</p>
        </div>
        <div className="flex items-center gap-2">
          <Button
            type="button"
            variant="outline"
            className="h-10 w-10 p-0"
            onClick={handleManualReminderTrigger}
            disabled={isSendingReminders}
            title="Send reminder emails to unpaid students"
            aria-label="Send reminder emails to unpaid students"
          >
            {isSendingReminders ? (
              <Loader2 className="w-4 h-4 animate-spin" />
            ) : (
              <SendHorizontal className="w-4 h-4" />
            )}
          </Button>

          <Button onClick={() => setShowModal(true)}>
            <Plus className="w-4 h-4 mr-2" />
            Record Payment
          </Button>
        </div>
      </div>

      {/* Stats */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
        <Card>
          <CardContent className="pt-6">
            <div className="flex items-center gap-4">
              <div className="p-3 bg-green-100 rounded-lg dark:bg-green-900/30">
                <DollarSign className="w-6 h-6 text-green-600 dark:text-green-400" />
              </div>
              <div>
                <p className="text-sm text-muted-foreground">Total Collected</p>
                <p className="text-2xl font-bold">₹{(totalCollected / 100).toLocaleString()}</p>
              </div>
            </div>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="pt-6">
            <div className="flex items-center gap-4">
              <div className="p-3 bg-yellow-100 rounded-lg dark:bg-yellow-900/30">
                <Clock className="w-6 h-6 text-yellow-600 dark:text-yellow-400" />
              </div>
              <div>
                <p className="text-sm text-muted-foreground">Pending Amount</p>
                <p className="text-2xl font-bold">₹{(pendingAmount / 100).toLocaleString()}</p>
              </div>
            </div>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="pt-6">
            <div className="flex items-center gap-4">
              <div className="p-3 bg-blue-100 rounded-lg dark:bg-blue-900/30">
                <Calendar className="w-6 h-6 text-blue-600 dark:text-blue-400" />
              </div>
              <div>
                <p className="text-sm text-muted-foreground">This Month</p>
                <p className="text-2xl font-bold">₹{(thisMonthPaid / 100).toLocaleString()}</p>
              </div>
            </div>
          </CardContent>
        </Card>
      </div>

      {/* Filters */}
      <div className="flex flex-col sm:flex-row gap-4">
        <div className="relative flex-1">
          <Search className="absolute left-3 top-1/2 transform -translate-y-1/2 text-muted-foreground w-4 h-4" />
          <Input
            placeholder="Search by student name or email..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="pl-10"
          />
        </div>
        <select
          value={statusFilter}
          onChange={(e) => setStatusFilter(e.target.value)}
          className="px-3 py-2 border rounded-md"
        >
          <option value="all">All Status</option>
          <option value="paid">Paid</option>
          <option value="pending">Pending</option>
          <option value="failed">Failed</option>
          <option value="refunded">Refunded</option>
        </select>
      </div>

      {/* Payments List - Using TableCardResponsive */}
      <Card>
        <CardHeader>
          <CardTitle>Payment Records</CardTitle>
        </CardHeader>
        <CardContent>
          <TableCardResponsive
            data={filteredPayments}
            columns={paymentColumns}
            keyExtractor={(payment) => payment.id}
            emptyMessage="No payment records found"
          />
        </CardContent>
      </Card>

      {/* Create Payment Modal - Using DialogBase */}
      <DialogBase
        open={showModal}
        onOpenChange={(open) => {
          setShowModal(open)
          if (!open) resetForm()
        }}
        title={editingPaymentId ? "Update Payment" : "Record Payment"}
        description={editingPaymentId ? "Update details for this payment record" : "Add a new payment record for a student"}
        size="md"
      >
        <form onSubmit={handleSubmitPayment} className="space-y-4">
          <FormSummaryErrors errors={summaryErrors} />
          
          <FormFieldWrapper
            label="Student"
            required
            error={formErrors.student}
          >
            <SelectField
              value={selectedStudentId}
              onChange={(e) => {
                setSelectedStudentId(e.target.value)
                setFormErrors(prev => ({ ...prev, student: '' }))
              }}
              placeholder="Select Student"
              options={students.map((s) => ({
                value: s.id,
                label: s.full_name || s.email,
              }))}
            />
          </FormFieldWrapper>

          <FormFieldWrapper
            label="Amount (₹)"
            required
            error={formErrors.amount}
            helpText="Enter amount in rupees"
          >
            <Input
              type="number"
              value={amount}
              onChange={(e) => {
                setAmount(e.target.value)
                setFormErrors(prev => ({ ...prev, amount: '' }))
              }}
              placeholder="Enter amount"
              min="1"
            />
          </FormFieldWrapper>

          <div className="grid grid-cols-2 gap-4">
            <FormFieldWrapper label="Month">
              <SelectField
                value={month}
                onChange={(e) => setMonth(e.target.value)}
                placeholder="N/A"
                options={[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12].map((m) => ({
                  value: String(m),
                  label: getMonthName(m),
                }))}
              />
            </FormFieldWrapper>
            <FormFieldWrapper
              label="Year"
              required
              error={formErrors.year}
            >
              <Input
                type="number"
                value={year}
                onChange={(e) => {
                  setYear(e.target.value)
                  setFormErrors(prev => ({ ...prev, year: '' }))
                }}
                placeholder="Year"
                min="2020"
                max="2030"
              />
            </FormFieldWrapper>
          </div>

          <FormFieldWrapper label="Status" required>
            <SelectField
              value={status}
              onChange={(e) => setStatus(e.target.value as PaymentStatus)}
              options={[
                { value: 'paid', label: 'Paid' },
                { value: 'pending', label: 'Pending' },
                { value: 'failed', label: 'Failed' },
                { value: 'refunded', label: 'Refunded' },
              ]}
            />
          </FormFieldWrapper>

          <FormFieldWrapper label="Payment Method" required>
            <SelectField
              value={paymentMethod}
              onChange={(e) => setPaymentMethod(e.target.value as 'cash' | 'gpay')}
              options={[
                { value: 'cash', label: 'Cash' },
                { value: 'gpay', label: 'GPay' },
              ]}
            />
          </FormFieldWrapper>

          {paymentMethod === 'gpay' && (
            <FormFieldWrapper
              label="Transaction ID"
              required
              error={formErrors.transactionId}
              helpText="Enter the GPay transaction reference"
            >
              <Input
                value={transactionId}
                onChange={(e) => {
                  setTransactionId(e.target.value)
                  setFormErrors(prev => ({ ...prev, transactionId: '' }))
                }}
                placeholder="Enter GPay transaction ID"
              />
            </FormFieldWrapper>
          )}

          <FormFieldWrapper label="Description" helpText="Optional note for this payment">
            <Textarea
              value={description}
              onChange={(e) => setDescription(e.target.value)}
              placeholder="Payment description (optional)"
              className="resize-none"
              rows={3}
            />
          </FormFieldWrapper>

          <DialogFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => {
                setShowModal(false)
                resetForm()
              }}
              disabled={isSubmitting}
            >
              Cancel
            </Button>
            <Button type="submit" disabled={isSubmitting}>
              {isSubmitting 
                ? (editingPaymentId ? 'Updating...' : 'Recording...') 
                : (editingPaymentId ? 'Update Payment' : 'Record Payment')}
            </Button>
          </DialogFooter>
        </form>
      </DialogBase>
    </div>
  )
}
