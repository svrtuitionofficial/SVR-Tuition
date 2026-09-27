import React, { useEffect, useMemo, useState } from 'react'
import { ActivityIndicator, Image, StyleSheet, Switch, View } from 'react-native'
import QRCode from 'react-native-qrcode-svg'
import {
  AlertTriangle,
  BadgeCheck,
  BellRing,
  Calendar,
  CheckCircle2,
  Clock,
  Download,
  Eye,
  FileSpreadsheet,
  ImageIcon,
  IndianRupee,
  MessageCircle,
  Pencil,
  Plus,
  QrCode,
  Receipt,
  Search,
  SendHorizontal,
  Trash2,
  Users,
  Wallet,
} from 'lucide-react-native'
import {
  Avatar,
  Badge,
  Button,
  Card,
  CardHeader,
  DateField,
  EmptyState,
  ErrorState,
  IconButton,
  Input,
  LoadingState,
  Screen,
  Segmented,
  Select,
  Sheet,
  Tap,
  Text,
  useToast,
  type BadgeTone,
} from '../../components/ui'
import { useAsyncData } from '../../hooks/useAsyncData'
import { useWindowed } from '../../hooks/useWindowed'
import { api, ApiError } from '../../lib/api'
import { resolveStoredFileUrl } from '../../lib/upload'
import { confirm } from '../../lib/confirm'
import {
  DEFAULT_UPI_ACCOUNTS,
  generateUPILink,
  UPI_CONFIG,
  UPI_CONFIG_SETTING_KEY,
  type UpiAccount,
} from '../../lib/upi-payment'
import { openWhatsApp, toWhatsAppNumber } from '../../lib/whatsapp'
import { formatDateISO, formatRupees, MONTH_NAMES } from '../../lib/date-utils'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, isPendingPaymentStatus, normalizePaymentStatus } from '../../lib/payment-status'
import { openFile } from '../../lib/files'
import { supabase } from '../../lib/supabase'
import { exportData } from './lib/csv-export'
import { ReceiptSheet, type ReceiptData } from '../../components/payments/ReceiptSheet'
import { computeStudentDues, type StudentDuesSummary } from '../../lib/tuition-dues'
import type { AdminTabProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Json, Payment, PaymentStatus, Profile } from '../../types/database'

type Data = { payments: Payment[]; students: Profile[] }
type StatusFilter = 'all' | PaymentStatus
type MonthFilter = 'all' | 'current' | string
type Method = 'cash' | 'gpay'
type Form = {
  studentId: string
  amount: string
  month: string
  year: string
  status: PaymentStatus
  paymentMethod: Method
  paidAtDate: string
  transactionId: string
  description: string
}
type Errors = Partial<Record<keyof Form, string>>
type ReminderResult = {
  skipped?: boolean
  reason?: string
  sentEmails?: number
  remindersMarked?: number
  failedEmails?: number
  failures?: { reason?: string }[]
  error?: string
}

type Dunning = { enabled: boolean; beforeDue: boolean; dueDay: boolean; overdueWeekly: boolean; lastRunDate?: string | null }
const DUNNING_KEY = 'fee_dunning'
const DUNNING_DEFAULT: Dunning = { enabled: true, beforeDue: true, dueDay: true, overdueWeekly: true }
const DUNNING_STAGES: { key: 'beforeDue' | 'dueDay' | 'overdueWeekly'; label: string }[] = [
  { key: 'beforeDue', label: '3 days before the due date' },
  { key: 'dueDay', label: 'On the due date' },
  { key: 'overdueWeekly', label: 'Every 7 days while overdue' },
]
const familyPhone = (s: Profile) => s.father_phone || s.mother_phone || s.phone

const PRESET_AMOUNTS = [500, 1000, 1500, 2000, 2500, 3000]

const emptyForm = (
  defaultStudentId?: string,
  defaultMonth?: string,
  defaultYear?: string,
  defaultAmount?: string
): Form => ({
  studentId: defaultStudentId || '',
  amount: defaultAmount || '1000',
  month: defaultMonth || String(new Date().getMonth() + 1),
  year: defaultYear || String(new Date().getFullYear()),
  status: 'paid',
  paymentMethod: 'cash',
  paidAtDate: formatDateISO(new Date()),
  transactionId: '',
  description: '',
})

const STATUS_TONE: Record<string, BadgeTone> = { paid: 'success', pending: 'warning', failed: 'destructive' }

const decodeHtml = (s: string | null | undefined) =>
  (s || '')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#x27;/g, "'")
    .replace(/&#x2F;/g, '/')
    .replace(/&#x60;/g, '`')
    .replace(/&#x3D;/g, '=')

export default function PaymentsScreen(_props: AdminTabProps<'AdminPayments'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(
    async () => {
      const [payRes, users] = await Promise.all([
        supabase.from('payments').select('*').order('created_at', { ascending: false }),
        api<{ data?: Profile[]; error?: string }>('/api/admin/users?role=student'),
      ])
      if (payRes.error) throw new Error(payRes.error.message || 'Failed to load payment data')
      if (users.error) throw new Error(users.error)
      return { payments: (payRes.data || []) as Payment[], students: (users.data || []).filter((s) => s.is_active === true) }
    },
    { cacheKey: 'admin-payments-data' }
  )

  const [search, setSearch] = useState('')
  const [statusFilter, setStatusFilter] = useState<StatusFilter>('all')
  const [monthFilter, setMonthFilter] = useState<MonthFilter>('all')
  const [open, setOpen] = useState(false)
  const [editing, setEditing] = useState<Payment | null>(null)
  const [form, setForm] = useState<Form>(emptyForm)
  const [errors, setErrors] = useState<Errors>({})
  const [summary, setSummary] = useState<string[]>([])
  const [saving, setSaving] = useState(false)
  const [exporting, setExporting] = useState(false)
  const [sendingReminders, setSendingReminders] = useState(false)
  const [verifying, setVerifying] = useState<string | null>(null)
  const [runningDunning, setRunningDunning] = useState(false)
  const [receipt, setReceipt] = useState<ReceiptData | null>(null)
  const [previewProof, setPreviewProof] = useState<{ url: string; studentName: string; amount: number; payment: Payment } | null>(null)
  // Proofs live in the private payment-proofs bucket (or behind /api/files tokens): mint a viewable URL on open.
  const [proofSrc, setProofSrc] = useState<{ uri?: string; error?: string } | null>(null)
  useEffect(() => {
    const raw = previewProof?.url
    setProofSrc(null)
    if (!raw) return
    let active = true
    resolveStoredFileUrl(raw)
      .then((uri) => active && setProofSrc({ uri }))
      .catch((e) => active && setProofSrc({ error: e instanceof Error ? e.message : 'Could not load screenshot' }))
    return () => { active = false }
  }, [previewProof?.url])
  const [upiModalOpen, setUpiModalOpen] = useState(false)
  const [upiAccounts, setUpiAccounts] = useState<UpiAccount[]>(DEFAULT_UPI_ACCOUNTS)
  const [savingUpi, setSavingUpi] = useState(false)
  const [feeStartTarget, setFeeStartTarget] = useState<{ studentId: string; studentName: string; currentYear: number } | null>(null)
  const [feeStartMonth, setFeeStartMonth] = useState('6')
  const [feeStartYear, setFeeStartYear] = useState(String(new Date().getFullYear()))
  const [applyingFeeStart, setApplyingFeeStart] = useState(false)

  useEffect(() => {
    let active = true
    const load = async () => {
      try {
        const { data } = await supabase
          .from('chat_settings')
          .select('setting_value')
          .eq('setting_key', UPI_CONFIG_SETTING_KEY)
          .maybeSingle()
        const val = data?.setting_value as { accounts?: UpiAccount[] } | null
        if (active && val?.accounts && Array.isArray(val.accounts) && val.accounts.length > 0) {
          setUpiAccounts(val.accounts)
        }
      } catch {
        // fallback
      }
    }
    load()
    return () => {
      active = false
    }
  }, [])

  const saveUpiConfig = async () => {
    for (let i = 0; i < upiAccounts.length; i++) {
      const a = upiAccounts[i]
      if (!a.upiId.trim() || !a.upiId.includes('@')) {
        toast.error(`Account #${i + 1}: Valid UPI ID (e.g. name@bank) is required`)
        return
      }
      if (!a.phone.trim() || a.phone.trim().length < 10) {
        toast.error(`Account #${i + 1}: Valid 10-digit phone number is required`)
        return
      }
    }

    setSavingUpi(true)
    try {
      const payload = { accounts: upiAccounts }
      const { error: e } = await supabase
        .from('chat_settings')
        .upsert(
          { setting_key: UPI_CONFIG_SETTING_KEY, setting_value: payload as unknown as Json, updated_at: new Date().toISOString() },
          { onConflict: 'setting_key' }
        )
      if (e) throw e
      toast.success('UPI & QR settings updated! Students will now see these options.')
      setUpiModalOpen(false)
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to save UPI config')
    } finally {
      setSavingUpi(false)
    }
  }

  const addUpiAccount = () => {
    if (upiAccounts.length >= 3) {
      toast.error('Maximum 3 UPI accounts supported')
      return
    }
    const newIdx = upiAccounts.length + 1
    setUpiAccounts([
      ...upiAccounts,
      {
        id: `backup_${Date.now()}`,
        label: `Backup UPI #${newIdx}`,
        upiId: '',
        phone: '9344628724',
        merchantName: 'SVR Tuition',
        isDefault: false,
      },
    ])
  }

  const removeUpiAccount = (index: number) => {
    if (upiAccounts.length <= 1) {
      toast.error('At least 1 UPI account is required')
      return
    }
    setUpiAccounts(upiAccounts.filter((_, i) => i !== index))
  }

  const updateUpiAccount = (index: number, field: keyof UpiAccount, val: string) => {
    const copy = [...upiAccounts]
    copy[index] = { ...copy[index], [field]: val }
    setUpiAccounts(copy)
  }

  const dun = useAsyncData<Dunning>(
    async () => {
      const { data: row, error: e } = await supabase.from('chat_settings').select('setting_value').eq('setting_key', DUNNING_KEY).maybeSingle()
      if (e) throw e
      return { ...DUNNING_DEFAULT, ...((row?.setting_value as Partial<Dunning> | null) || {}) }
    },
    { cacheKey: 'admin-fee-dunning' }
  )

  const saveDunning = async (patch: Partial<Dunning>) => {
    const next: Dunning = { ...(dun.data || DUNNING_DEFAULT), ...patch }
    dun.setData(next)
    const { error: e } = await supabase
      .from('chat_settings')
      .upsert({ setting_key: DUNNING_KEY, setting_value: next, updated_at: new Date().toISOString() }, { onConflict: 'setting_key' })
      if (e) {
      toast.error('Could not save reminder settings', e.message)
      await dun.refetch()
    }
  }

  const runDunning = async () => {
    if (
      !(await confirm('Send fee reminders now to every student whose fee is due within 3 days or overdue? Linked parents are included.', {
        title: 'Send fee reminders',
        confirmLabel: 'Send now',
      }))
    )
      return
    setRunningDunning(true)
    try {
      const r = await api<{ studentsReminded?: number; notifications?: number; pushSent?: number }>('/api/admin/engagement', {
        body: { job: 'dunning' },
      })
      toast.success(`Reminded ${r.studentsReminded ?? 0} student(s): ${r.notifications ?? 0} alerts, ${r.pushSent ?? 0} push delivered`)
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : 'Failed to send fee reminders')
    } finally {
      setRunningDunning(false)
    }
  }

  const remindOnWhatsApp = async (p: Payment, s: Profile) => {
    const period = p.month ? `${MONTH_NAMES[p.month - 1]} ${p.year}` : String(p.year || 'this term')
    const upi = generateUPILink({ amount: p.amount / 100, studentId: s.id, studentName: s.full_name || s.email, description: period })
    const text = `Dear Parent, the SVR Tuition fee of ${formatRupees(p.amount)} for ${s.full_name || 'your ward'} (${period}) is pending. Pay instantly with any UPI app to ${UPI_CONFIG.merchantId} (${UPI_CONFIG.merchantName}), or open the SVR Tuition app → Fee Status → Pay.\n${upi}\nThank you!`
    if (!(await openWhatsApp(familyPhone(s), text))) toast.error('No phone number on this student profile')
  }

  const payments = data?.payments || []
  const studentMap = useMemo(() => new Map((data?.students || []).map((s) => [s.id, s])), [data])

  const [viewMode, setViewMode] = useState<'ledger' | 'records'>('ledger')

  const studentDuesList = useMemo(() => {
    const students = data?.students || []
    return students
      .map((s) => {
        const sPayments = payments.filter((p) => p.student_id === s.id)
        const dues = computeStudentDues(s.created_at, sPayments, new Date().getFullYear())
        return {
          student: s,
          payments: sPayments,
          dues,
        }
      })
      .sort((a, b) => b.dues.totalDuePaise - a.dues.totalDuePaise)
  }, [data?.students, payments])

  const stats = useMemo(() => {
    const now = new Date()
    const thisMonthPaid = payments
      .filter((p) => isPaidLikePaymentStatus(p.status) && p.month === now.getMonth() + 1 && p.year === now.getFullYear())
      .reduce((s, p) => s + p.amount, 0)
    const totalCollected = payments
      .filter((p) => isPaidLikePaymentStatus(p.status))
      .reduce((s, p) => s + p.amount, 0)
    const totalPendingDues = studentDuesList.reduce((s, item) => s + item.dues.totalDuePaise, 0)
    const studentsWithDues = studentDuesList.filter((item) => item.dues.totalDuePaise > 0).length

    return {
      total: totalCollected,
      pending: totalPendingDues,
      month: thisMonthPaid,
      studentsWithDues,
    }
  }, [payments, studentDuesList])

  const now = new Date()
  const currentMonthNum = now.getMonth() + 1

  const filtered = useMemo(() => {
    const q = search.toLowerCase()
    return payments.filter((p) => {
      const s = studentMap.get(p.student_id)
      if (!s) return false
      const matchesSearch = !q || (s.full_name || '').toLowerCase().includes(q) || s.email.toLowerCase().includes(q)
      const matchesStatus = statusFilter === 'all' || normalizePaymentStatus(p.status) === statusFilter
      const matchesMonth =
        monthFilter === 'all'
          ? true
          : monthFilter === 'current'
          ? p.month === currentMonthNum && p.year === now.getFullYear()
          : String(p.month) === monthFilter

      return matchesSearch && matchesStatus && matchesMonth
    })
  }, [payments, studentMap, search, statusFilter, monthFilter, currentMonthNum, now])

  const filteredLedger = useMemo(() => {
    const q = search.toLowerCase()
    return studentDuesList.filter((item) => {
      const name = (item.student.full_name || '').toLowerCase()
      const email = item.student.email.toLowerCase()
      const matchesSearch = !q || name.includes(q) || email.includes(q)
      if (statusFilter === 'all') return matchesSearch
      if (statusFilter === 'pending') return matchesSearch && item.dues.totalDuePaise > 0
      if (statusFilter === 'paid') return matchesSearch && item.dues.totalDuePaise === 0
      return matchesSearch
    })
  }, [studentDuesList, search, statusFilter])

  const filteredTotal = useMemo(() => {
    return filtered.reduce((acc, p) => acc + (isPaidLikePaymentStatus(p.status) ? p.amount : 0), 0)
  }, [filtered])

  // Every student / every payment ever recorded: page them so low-RAM phones don't mount thousands of rows.
  const ledger = useWindowed(filteredLedger)
  const records = useWindowed(filtered)

  const set = (k: keyof Form) => (v: string) => {
    setForm((f) => ({ ...f, [k]: v }))
    setErrors((e) => ({ ...e, [k]: undefined }))
  }

  const openRecord = (studentId?: string, month?: number, year?: number, amountPaise?: number) => {
    setEditing(null)
    setForm(
      emptyForm(
        studentId,
        month ? String(month) : undefined,
        year ? String(year) : undefined,
        amountPaise ? String(amountPaise / 100) : undefined
      )
    )
    setErrors({})
    setSummary([])
    setOpen(true)
  }

  const openEdit = (p: Payment) => {
    setEditing(p)
    setForm({
      studentId: p.student_id,
      amount: String(p.amount / 100),
      month: p.month ? String(p.month) : '',
      year: String(p.year || new Date().getFullYear()),
      status: normalizePaymentStatus(p.status) || 'paid',
      paymentMethod: p.payment_method === 'gpay' ? 'gpay' : 'cash',
      paidAtDate: p.paid_at ? formatDateISO(new Date(p.paid_at)) : formatDateISO(new Date()),
      transactionId: p.transaction_id || '',
      description: decodeHtml(p.description),
    })
    setErrors({})
    setSummary([])
    setOpen(true)
  }

  const close = () => {
    setOpen(false)
    setEditing(null)
    setForm(emptyForm())
    setErrors({})
    setSummary([])
  }

  const deletePayment = async (p: Payment) => {
    const s = studentMap.get(p.student_id)
    const who = s?.full_name || 'this student'
    if (
      !(await confirm(
        `Are you sure you want to delete the ${formatRupees(p.amount)} fee record for ${who}? This action cannot be undone.`,
        { destructive: true, confirmLabel: 'Delete Record' }
      ))
    )
      return

    try {
      await api(`/api/payments/record?paymentId=${encodeURIComponent(p.id)}`, { method: 'DELETE' })
      toast.success('Payment record deleted')
      close()
      await refetch()
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : 'Failed to delete payment record')
    }
  }

  const remindStudentDuesOnWhatsApp = async (item: (typeof studentDuesList)[0]) => {
    const s = item.student
    const dues = item.dues
    const phone = familyPhone(s)
    if (!phone) {
      toast.error('No phone number found on this student profile')
      return
    }
    const unpaidListStr = dues.unpaidMonths.map((m) => `${m.monthName} ${m.year}`).join(', ')
    const upi = generateUPILink({
      amount: dues.totalDuePaise / 100,
      studentId: s.id,
      studentName: s.full_name || s.email,
      description: `Tuition fee (${unpaidListStr})`,
    })
    const text = `Dear Parent, SVR Tuition fee for ${s.full_name || 'your ward'} is pending for: ${unpaidListStr} (Total: ${formatRupees(dues.totalDuePaise)}).\nPay instantly with any UPI app (GPay/PhonePe/Paytm) to ${UPI_CONFIG.merchantId} (${UPI_CONFIG.merchantName}) or tap:\n${upi}\nOr open SVR Tuition app → Fee Status → Pay.\nThank you!`
    if (!(await openWhatsApp(phone, text))) toast.error('Could not open WhatsApp on this device')
  }

  const submit = async () => {
    const e: Errors = {}
    const s: string[] = []
    const amount = parseInt(form.amount, 10)
    const year = parseInt(form.year, 10)
    if (!form.studentId) {
      e.studentId = 'Please select a student'
      s.push('Student is required')
    }
    if (!(amount > 0)) {
      e.amount = 'Please enter a valid amount'
      s.push('Valid amount is required')
    }
    if (!(year >= 2020 && year <= 2030)) {
      e.year = 'Please enter a valid year (2020-2030)'
      s.push('Please enter a valid year (2020-2030)')
    }
    if (form.paymentMethod === 'gpay' && !form.transactionId.trim()) {
      e.transactionId = 'Transaction ID is required for GPay payments'
      s.push('GPay transaction ID is required')
    }
    setErrors(e)
    setSummary(s)
    if (s.length > 0) return
    setSaving(true)
    const month = form.month ? parseInt(form.month, 10) : null
    const paidAtISO =
      form.status === 'paid' && form.paidAtDate
        ? new Date(`${form.paidAtDate}T12:00:00Z`).toISOString()
        : undefined

    try {
      let saved = false
      try {
        await api('/api/payments/record', {
          method: editing ? 'PATCH' : 'POST',
          body: {
            paymentId: editing?.id ?? null,
            studentId: form.studentId,
            amount: amount * 100,
            month,
            year,
            status: form.status,
            paymentMethod: form.paymentMethod,
            paidAt: paidAtISO,
            transactionId: form.paymentMethod === 'gpay' ? form.transactionId.trim() : null,
            description:
              form.description.trim() || `Fee payment for ${month ? `${MONTH_NAMES[month - 1]} ` : ''}${year}`,
          },
        })
        saved = true
      } catch {
        // Fallback to Supabase direct write
        const adminUid = (await supabase.auth.getUser()).data.user?.id
        const rowPayload: any = {
          student_id: form.studentId,
          amount: amount * 100,
          currency: 'INR',
          month,
          year,
          status: form.status,
          payment_method: form.paymentMethod,
          transaction_id: form.paymentMethod === 'gpay' ? form.transactionId.trim() : null,
          description:
            form.description.trim() || `Fee payment for ${month ? `${MONTH_NAMES[month - 1]} ` : ''}${year}`,
          updated_at: new Date().toISOString(),
        }
        if (form.status === 'paid') {
          rowPayload.paid_at = paidAtISO || new Date().toISOString()
          rowPayload.paid_by = adminUid
          rowPayload.verified_by = adminUid
          rowPayload.verified_at = new Date().toISOString()
        }
        if (editing?.id) {
          const { error: updErr } = await supabase.from('payments').update(rowPayload).eq('id', editing.id)
          if (updErr) throw updErr
        } else {
          const { error: insErr } = await supabase.from('payments').insert(rowPayload)
          if (insErr) throw insErr
        }
        saved = true
      }
      toast.success(editing ? 'Payment updated successfully' : 'Payment recorded successfully')
      close()
      await refetch()
    } catch (err) {
      toast.error(
        err instanceof ApiError && err.message
          ? err.message
          : err instanceof Error
          ? err.message
          : editing
          ? 'Failed to update payment record'
          : 'Failed to create payment record'
      )
    } finally {
      setSaving(false)
    }
  }

  const verify = async (p: Payment, newStatus: 'paid' | 'failed' = 'paid') => {
    setVerifying(p.id)
    try {
      try {
        await api('/api/payments/record', { method: 'PATCH', body: { paymentId: p.id, status: newStatus } })
      } catch {
        const adminUid = (await supabase.auth.getUser()).data.user?.id
        const updatePayload: any = {
          status: newStatus,
          updated_at: new Date().toISOString(),
        }
        if (newStatus === 'paid') {
          updatePayload.verified_by = adminUid
          updatePayload.verified_at = new Date().toISOString()
          if (!p.paid_at) {
            updatePayload.paid_at = new Date().toISOString()
          }
        }
        const { error: sbErr } = await supabase.from('payments').update(updatePayload).eq('id', p.id)
        if (sbErr) throw sbErr
      }
      toast.success(newStatus === 'paid' ? 'Payment verified & marked paid!' : 'Payment marked as failed/rejected')
      if (previewProof) setPreviewProof(null)
      await refetch()
    } catch (err) {
      toast.error(
        err instanceof ApiError && err.message
          ? err.message
          : err instanceof Error
          ? err.message
          : 'Failed to update payment verification'
      )
    } finally {
      setVerifying(null)
    }
  }

  const waiveMonth = async (studentId: string, monthStr: string, yearStr: string) => {
    if (!studentId || !monthStr || !yearStr) {
      toast.error('Please select student, month, and year')
      return
    }
    const m = parseInt(monthStr, 10)
    const y = parseInt(yearStr, 10)
    if (!(await confirm(`Waive the fee for ${m}/${y}? A zero-amount paid record is created and the month no longer shows as due.`, { title: 'Waive month', confirmLabel: 'Waive' }))) return
    setSaving(true)
    try {
      const adminUid = (await supabase.auth.getUser()).data.user?.id
      const payload: any = {
        student_id: studentId,
        amount: 0,
        currency: 'INR',
        month: m,
        year: y,
        status: 'paid',
        payment_method: 'cash',
        paid_at: new Date().toISOString(),
        waived_at: new Date().toISOString(),
        waived_by: adminUid,
        description: `Fee Waived / Exempted for ${MONTH_NAMES[m - 1]} ${y}`,
        notes: 'Exempted by admin. No fee due.',
      }
      const { error: insErr } = await supabase.from('payments').insert(payload)
      if (insErr) throw insErr
      toast.success(`Marked ${MONTH_NAMES[m - 1]} ${y} as Exempt / Waived!`)
      close()
      await refetch()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to waive fee for this month')
    } finally {
      setSaving(false)
    }
  }

  const applyFeeStart = async () => {
    if (!feeStartTarget) return
    setApplyingFeeStart(true)
    try {
      const adminUid = (await supabase.auth.getUser()).data.user?.id
      const startM = parseInt(feeStartMonth, 10)
      const startY = parseInt(feeStartYear, 10)

      const studentPayments = payments.filter((p) => p.student_id === feeStartTarget.studentId && p.year === startY)
      const waivedRows: any[] = []
      for (let m = 1; m < startM; m++) {
        const existing = studentPayments.find((p) => p.month === m)
        if (!existing) {
          waivedRows.push({
            student_id: feeStartTarget.studentId,
            amount: 0,
            currency: 'INR',
            month: m,
            year: startY,
            status: 'paid',
            payment_method: 'cash',
            paid_at: new Date().toISOString(),
            waived_at: new Date().toISOString(),
            waived_by: adminUid,
            description: `Exempted - Student joined in ${MONTH_NAMES[startM - 1]} ${startY}`,
            notes: 'Tuition start month adjustment by admin.',
          })
        }
      }
      if (waivedRows.length > 0) {
        const { error: insErr } = await supabase.from('payments').insert(waivedRows)
        if (insErr) throw insErr
      }
      toast.success(`Fee start set to ${MONTH_NAMES[startM - 1]} ${startY}. Prior months exempted!`)
      setFeeStartTarget(null)
      await refetch()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to set fee start month')
    } finally {
      setApplyingFeeStart(false)
    }
  }

  const handleExport = async () => {
    setExporting(true)
    try {
      const opts: { status?: string; month?: number; year?: number } = {}
      if (statusFilter !== 'all') opts.status = statusFilter
      if (monthFilter === 'current') {
        opts.month = currentMonthNum
        opts.year = now.getFullYear()
      } else if (monthFilter !== 'all') {
        opts.month = parseInt(monthFilter, 10)
        opts.year = now.getFullYear()
      }
      await exportData('payments', opts)
      toast.success('Payment report ready for share / download')
    } catch (e) {
      toast.error(e instanceof Error ? e.message : 'Failed to export payment report')
    } finally {
      setExporting(false)
    }
  }

  const sendReminders = async () => {
    if (sendingReminders) return
    setSendingReminders(true)
    try {
      const result = await api<ReminderResult>('/api/admin/payments/reminders', { method: 'POST' })
      if (result.skipped) {
        toast.info(result.reason || 'No unpaid students found for reminders')
        return
      }
      const sent = Number(result.sentEmails || 0)
      const marked = Number(result.remindersMarked || 0)
      const failed = Number(result.failedEmails || 0)
      if (sent <= 0) {
        toast.error(`No reminder emails were accepted by the mail server.${result.failures?.[0]?.reason ? ` ${result.failures[0].reason}` : ''}`)
        return
      }
      if (failed > 0) {
        toast.info(`Reminder run partial: ${sent} accepted, ${failed} failed, ${marked} student(s) covered.`)
        return
      }
      toast.success(`Reminder run complete: ${sent} email(s) sent for ${marked} unpaid record(s).`)
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : 'Failed to send payment reminders')
    } finally {
      setSendingReminders(false)
    }
  }

  const showReceipt = (p: Payment, s?: Profile) => {
    setReceipt({
      receiptNumber: `SVR-${p.id.slice(0, 8).toUpperCase()}`,
      institutionName: 'SVR Tuition',
      studentName: s?.full_name || s?.email || 'Student',
      studentEmail: s?.email,
      payerName: 'Parent / Student',
      amountPaise: p.amount,
      currency: p.currency,
      paymentStatus: p.status,
      paymentMethod: p.payment_method || 'upi',
      transactionId: p.transaction_id,
      description: p.description,
      month: p.month,
      year: p.year,
      createdAt: p.created_at,
      paidAt: p.paid_at,
    })
  }

  const monthOpts = [
    { value: 'all', label: 'All Months' },
    { value: 'current', label: `Current Month (${MONTH_NAMES[now.getMonth()]})` },
    ...MONTH_NAMES.map((m, i) => ({ value: String(i + 1), label: m })),
  ]

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={styles.headRow}>
        <View style={{ flex: 1 }}>
          <Text variant="title">Payment Management</Text>
          <Text variant="caption" tone="muted">Track collections, record cash/UPI, and audit receipts</Text>
        </View>
        <IconButton label="Send reminder emails" onPress={sendReminders} disabled={sendingReminders} size={40} style={{ borderWidth: 1, borderColor: colors.inputBorder }}>
          <SendHorizontal size={18} color={sendingReminders ? colors.mutedForeground : colors.foreground} />
        </IconButton>
        <Button title="UPI & QR" size="sm" variant="outline" onPress={() => setUpiModalOpen(true)} icon={<QrCode size={15} color={colors.foreground} />} />
        <Button title="Export CSV" size="sm" variant="outline" onPress={handleExport} loading={exporting} icon={<FileSpreadsheet size={15} color={colors.foreground} />} />
        <Button title="Record" size="sm" onPress={() => openRecord()} icon={<Plus size={16} color={palette.white} />} />
      </View>

      {loading && !data ? (
        <LoadingState label="Loading payment records..." />
      ) : error && !data ? (
        <ErrorState error={error} onRetry={refetch} />
      ) : (
        <>
          {/* Metrics Tiles */}
          <View style={styles.tiles}>
            <View style={[styles.tile, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
              <IndianRupee size={18} color={palette.green[600]} />
              <Text variant="small" tone="muted">Total Collected</Text>
              <Text variant="heading" style={{ color: palette.green[600] }} numberOfLines={1} adjustsFontSizeToFit>
                {formatRupees(stats.total)}
              </Text>
            </View>
            <View style={[styles.tile, { backgroundColor: colors.card, borderColor: stats.pending > 0 ? palette.red[500] : colors.cardBorder }]}>
              <Clock size={18} color={stats.pending > 0 ? palette.red[500] : palette.emerald[600]} />
              <Text variant="small" tone="muted">Outstanding Dues</Text>
              <Text variant="heading" style={{ color: stats.pending > 0 ? palette.red[600] : palette.emerald[600] }} numberOfLines={1} adjustsFontSizeToFit>
                {formatRupees(stats.pending)}
              </Text>
              <Text variant="caption" tone="muted">
                {stats.studentsWithDues} student{stats.studentsWithDues === 1 ? '' : 's'} with back-dues
              </Text>
            </View>
            <View style={[styles.tile, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
              <Calendar size={18} color={palette.blue[600]} />
              <Text variant="small" tone="muted">This Month Paid</Text>
              <Text variant="heading" style={{ color: palette.blue[600] }} numberOfLines={1} adjustsFontSizeToFit>
                {formatRupees(stats.month)}
              </Text>
            </View>
          </View>

          {/* View Mode Switcher */}
          <View style={{ marginVertical: spacing.xs }}>
            <Segmented<'ledger' | 'records'>
              value={viewMode}
              onChange={setViewMode}
              options={[
                { value: 'ledger', label: 'Student Dues Ledger', count: stats.studentsWithDues },
                { value: 'records', label: 'All Transactions', count: filtered.length },
              ]}
            />
          </View>

          {viewMode === 'ledger' ? (
            <Card>
              <CardHeader
                title={`Student Dues Ledger (${filteredLedger.length})`}
                subtitle={`Total Outstanding Back-Dues: ${formatRupees(stats.pending)} • Tap any unpaid month chip to record fee`}
              />
              <Input
                placeholder="Search student name or email..."
                value={search}
                onChangeText={setSearch}
                left={<Search size={18} color={colors.mutedForeground} />}
                autoCapitalize="none"
              />
              <View style={{ flexDirection: 'row', gap: spacing.xs, marginVertical: spacing.xs, flexWrap: 'wrap' }}>
                <Tap
                  onPress={() => setStatusFilter('all')}
                  style={[styles.filterChip, { backgroundColor: statusFilter === 'all' ? palette.blue[600] : colors.muted }]}
                >
                  <Text variant="small" style={{ color: statusFilter === 'all' ? palette.white : colors.foreground, fontWeight: '700' }}>
                    All Students ({studentDuesList.length})
                  </Text>
                </Tap>
                <Tap
                  onPress={() => setStatusFilter('pending')}
                  style={[styles.filterChip, { backgroundColor: statusFilter === 'pending' ? palette.red[600] : colors.muted }]}
                >
                  <Text variant="small" style={{ color: statusFilter === 'pending' ? palette.white : colors.foreground, fontWeight: '700' }}>
                    With Dues ({stats.studentsWithDues})
                  </Text>
                </Tap>
                <Tap
                  onPress={() => setStatusFilter('paid')}
                  style={[styles.filterChip, { backgroundColor: statusFilter === 'paid' ? palette.green[600] : colors.muted }]}
                >
                  <Text variant="small" style={{ color: statusFilter === 'paid' ? palette.white : colors.foreground, fontWeight: '700' }}>
                    Cleared ({studentDuesList.length - stats.studentsWithDues})
                  </Text>
                </Tap>
              </View>

              {filteredLedger.length === 0 ? (
                <EmptyState
                  title="No students found"
                  description="No students match the current search or status filter."
                />
              ) : (
                ledger.visible.map((item, i) => {
                  const s = item.student
                  const dues = item.dues
                  const hasDues = dues.totalDuePaise > 0
                  const pendingVerification = item.payments.find(
                    (p) => isPendingPaymentStatus(p.status) && (p.proof_url || p.transaction_id)
                  )
                  const isLast = i === ledger.visible.length - 1

                  return (
                    <View
                      key={s.id}
                      style={[
                        styles.ledgerRow,
                        !isLast && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border },
                      ]}
                    >
                      <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.sm }}>
                        <Avatar name={s.full_name || s.email} size={40} />
                        <View style={{ flex: 1 }}>
                          <Text variant="label" style={{ fontWeight: '800' }} numberOfLines={1}>{s.full_name || s.email}</Text>
                          <Text variant="caption" tone="muted">
                            {familyPhone(s) || s.email} • Joined {new Date(s.created_at).toLocaleDateString('en-IN', { month: 'short', year: 'numeric' })}
                          </Text>
                        </View>
                        <View style={{ alignItems: 'flex-end', gap: 2 }}>
                          {pendingVerification ? (
                            <Badge label="Needs Verification" tone="warning" />
                          ) : null}
                          <Badge
                            label={hasDues ? `${formatRupees(dues.totalDuePaise)} Due` : 'Cleared ✓'}
                            tone={hasDues ? 'destructive' : 'success'}
                          />
                        </View>
                      </View>

                      {/* Unpaid Month Pills */}
                      {dues.unpaidMonths.length > 0 ? (
                        <View style={{ gap: spacing.xs, marginTop: 4 }}>
                          <Text variant="caption" tone="muted">Unpaid Months (tap chip to record payment):</Text>
                          <View style={styles.chips}>
                            {dues.unpaidMonths.map((m) => (
                              <Tap
                                key={`${m.year}-${m.month}`}
                                onPress={() => openRecord(s.id, m.month, m.year, m.amountPaise)}
                                style={[
                                  styles.monthDueChip,
                                  {
                                    backgroundColor: m.status === 'overdue' ? (isDark ? 'rgba(239,68,68,0.2)' : palette.red[50]) : (isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50]),
                                    borderColor: m.status === 'overdue' ? palette.red[500] : palette.indigo[400],
                                  },
                                ]}
                              >
                                <Text
                                  variant="caption"
                                  style={{
                                    fontWeight: '700',
                                    color: m.status === 'overdue' ? palette.red[700] : palette.indigo[700],
                                  }}
                                >
                                  {m.shortMonthName} {m.year}: {formatRupees(m.amountPaise)}
                                </Text>
                              </Tap>
                            ))}
                          </View>
                        </View>
                      ) : (
                        <Text variant="caption" style={{ color: palette.emerald[600], marginTop: 2 }}>
                          ✓ All tuition fees paid up to date through {MONTH_NAMES[now.getMonth()]}
                        </Text>
                      )}

                      {/* Quick Actions */}
                      <View style={[styles.actionRow, { justifyContent: 'flex-end', marginTop: 6 }]}>
                        {pendingVerification ? (
                          <Button
                            title="Review Proof"
                            size="sm"
                            onPress={() =>
                              setPreviewProof({
                                url: pendingVerification.proof_url || '',
                                studentName: s.full_name || s.email || 'Student',
                                amount: pendingVerification.amount,
                                payment: pendingVerification,
                              })
                            }
                            icon={<ImageIcon size={14} color={palette.white} />}
                            style={{ backgroundColor: palette.amber[600] }}
                          />
                        ) : null}
                        <Button
                          title="Record Payment"
                          size="sm"
                          onPress={() => openRecord(s.id, dues.oldestUnpaidMonth?.month, dues.oldestUnpaidMonth?.year, dues.oldestUnpaidMonth?.amountPaise)}
                          icon={<Plus size={14} color={palette.white} />}
                        />
                        <Button
                          title="Set Start Month"
                          size="sm"
                          variant="outline"
                          onPress={() => {
                            setFeeStartTarget({ studentId: s.id, studentName: s.full_name || s.email, currentYear: now.getFullYear() })
                            setFeeStartMonth(String(now.getMonth() + 1))
                            setFeeStartYear(String(now.getFullYear()))
                          }}
                          icon={<Calendar size={14} color={colors.foreground} />}
                        />
                        {hasDues && familyPhone(s) ? (
                          <Button
                            title="Remind (WhatsApp)"
                            size="sm"
                            variant="outline"
                            onPress={() => remindStudentDuesOnWhatsApp(item)}
                            icon={<MessageCircle size={14} color={palette.green[600]} />}
                          />
                        ) : null}
                      </View>
                    </View>
                  )
                })
              )}
              {ledger.remaining > 0 ? <Button title={`Show ${Math.min(ledger.remaining, 40)} more (${ledger.remaining} left)`} variant="outline" size="sm" onPress={ledger.showMore} style={{ marginTop: spacing.md }} /> : null}
            </Card>
          ) : (
            <>
              {/* Automated Fee Dunning Card */}
              <Card style={{ gap: spacing.sm }}>
                <CardHeader
                  title="Automatic Fee Reminders"
                  subtitle="Push + in-app alert with a 1-tap UPI pay link, daily 9 AM"
                  right={<Switch value={!!dun.data?.enabled} onValueChange={(v) => saveDunning({ enabled: v })} disabled={!dun.data} accessibilityLabel="Automatic fee reminders" />}
                />
                {DUNNING_STAGES.map((st) => (
                  <View key={st.key} style={styles.rowBetween}>
                    <Text variant="caption" tone={dun.data?.enabled ? 'default' : 'muted'}>{st.label}</Text>
                    <Switch value={!!dun.data?.[st.key]} onValueChange={(v) => saveDunning({ [st.key]: v })} disabled={!dun.data?.enabled} accessibilityLabel={st.label} />
                  </View>
                ))}
                {dun.error && !dun.data ? <Text variant="small" tone="destructive">Could not load reminder settings.</Text> : null}
                <View style={styles.rowBetween}>
                  <Text variant="small" tone="muted" style={{ flex: 1 }}>
                    {dun.data?.lastRunDate ? `Last automatic run: ${dun.data.lastRunDate}` : 'Automatic run has not happened yet'}
                  </Text>
                  <Button title={runningDunning ? 'Sending...' : 'Send now'} size="sm" variant="outline" onPress={runDunning} loading={runningDunning} disabled={runningDunning} icon={<BellRing size={14} color={colors.foreground} />} />
                </View>
              </Card>

              {/* Search & Filters */}
              <Input placeholder="Search student name or email..." value={search} onChangeText={setSearch} left={<Search size={18} color={colors.mutedForeground} />} autoCapitalize="none" />
              <View style={{ flexDirection: 'row', gap: spacing.sm }}>
                <View style={{ flex: 1 }}>
                  <Select<StatusFilter>
                    value={statusFilter}
                    onChange={setStatusFilter}
                    options={[
                      { value: 'all', label: 'All Status' },
                      { value: 'paid', label: 'Paid' },
                      { value: 'pending', label: 'Pending' },
                      { value: 'failed', label: 'Failed' },
                      { value: 'refunded', label: 'Refunded' },
                    ]}
                  />
                </View>
                <View style={{ flex: 1 }}>
                  <Select<MonthFilter> value={monthFilter} onChange={setMonthFilter} options={monthOpts} />
                </View>
              </View>

              {/* Payment Records List */}
              <Card>
                <CardHeader
                  title={`Payment Records (${filtered.length})`}
                  subtitle={`Total Collected in View: ${formatRupees(filteredTotal)} · Filter by month or status`}
                />
            {filtered.length === 0 ? (
              <EmptyState title="No payment records found" description="Try clearing filters or search to view records." />
            ) : (
              records.visible.map((p, i) => {
                const s = studentMap.get(p.student_id)
                const status = normalizePaymentStatus(p.status) ?? ''
                const isPaid = isPaidLikePaymentStatus(p.status)
                const unverified = (p.paid_by && p.paid_by !== p.student_id && !p.verified_by) || (status === 'pending' && p.proof_url)

                return (
                  <View key={p.id} style={[styles.record, i < records.visible.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
                    <View style={styles.rowBetween}>
                      <View style={{ flex: 1 }}>
                        <Text variant="subheading" style={{ fontWeight: '700' }} numberOfLines={1}>{s?.full_name || 'Unknown Student'}</Text>
                        <Text variant="small" tone="muted">{s?.email || 'No email'}</Text>
                      </View>
                      <IconButton label="Edit payment record" onPress={() => openEdit(p)} size={38}>
                        <Pencil size={15} color={colors.foreground} />
                      </IconButton>
                    </View>

                    <View style={styles.rowBetween}>
                      <Text variant="heading" style={{ color: isPaid ? palette.green[600] : colors.foreground }}>
                        {formatRupees(p.amount)}
                      </Text>
                      <Badge label={formatPaymentStatusLabel(p.status)} tone={STATUS_TONE[status] ?? 'neutral'} />
                    </View>

                    <Text variant="small" tone="muted">
                      Period: {p.month ? `${MONTH_NAMES[p.month - 1]} ${p.year}` : p.year} · Created: {new Date(p.created_at).toLocaleDateString()}
                    </Text>

                    <View style={[styles.details, { backgroundColor: colors.surface }]}>
                      {p.description ? (
                        <Text variant="small">{decodeHtml(p.description)}</Text>
                      ) : (
                        <Text variant="small" tone="muted" style={{ fontStyle: 'italic' }}>No description</Text>
                      )}

                      <View style={styles.chips}>
                        <Badge label={p.payment_method || 'cash'} icon={<Receipt size={12} color={isDark ? palette.slate[200] : palette.slate[700]} />} />
                        {p.transaction_id ? (
                          <Badge label={p.transaction_id} icon={<IndianRupee size={12} color={isDark ? palette.slate[200] : palette.slate[700]} />} style={{ maxWidth: 200 }} />
                        ) : null}
                        {unverified ? <Badge label="Needs Verification" tone="warning" /> : null}
                      </View>

                      {/* Action Bar per row */}
                      <View style={styles.actionRow}>
                        {p.proof_url ? (
                          <Button
                            title="View Screenshot"
                            size="sm"
                            variant="outline"
                            onPress={() => setPreviewProof({ url: p.proof_url!, studentName: s?.full_name || 'Student', amount: p.amount, payment: p })}
                            icon={<ImageIcon size={14} color={palette.blue[600]} />}
                          />
                        ) : null}

                        {isPaid ? (
                          <Button
                            title="Receipt"
                            size="sm"
                            variant="outline"
                            onPress={() => showReceipt(p, s)}
                            icon={<Receipt size={14} color={colors.foreground} />}
                          />
                        ) : null}

                        {unverified || (p.paid_by && p.paid_by !== p.student_id && !p.verified_by) ? (
                          <>
                            <Button
                              title={verifying === p.id ? 'Verifying...' : 'Verify'}
                              size="sm"
                              onPress={() => verify(p, 'paid')}
                              loading={verifying === p.id}
                              disabled={!!verifying}
                              icon={<BadgeCheck size={14} color={palette.white} />}
                              style={{ backgroundColor: palette.green[600] }}
                            />
                            <Button
                              title="Reject"
                              size="sm"
                              variant="destructive"
                              onPress={() => verify(p, 'failed')}
                              loading={verifying === p.id}
                              disabled={!!verifying}
                            />
                          </>
                        ) : !isPaid ? (
                          <Button
                            title={verifying === p.id ? 'Marking...' : 'Mark Paid'}
                            size="sm"
                            variant="outline"
                            onPress={() => verify(p)}
                            loading={verifying === p.id}
                            disabled={!!verifying}
                            icon={<CheckCircle2 size={14} color={palette.green[600]} />}
                          />
                        ) : null}

                        {status === 'pending' && s && toWhatsAppNumber(familyPhone(s)) ? (
                          <Button
                            title="WhatsApp"
                            size="sm"
                            variant="outline"
                            onPress={() => remindOnWhatsApp(p, s)}
                            icon={<MessageCircle size={14} color={palette.green[600]} />}
                          />
                        ) : null}
                      </View>
                    </View>
                  </View>
                )
              })
            )}
            {records.remaining > 0 ? <Button title={`Show ${Math.min(records.remaining, 40)} more (${records.remaining} left)`} variant="outline" size="sm" onPress={records.showMore} style={{ marginTop: spacing.md }} /> : null}
              </Card>
            </>
          )}
        </>
      )}

      {/* Manual Record & Edit Sheet */}
      <Sheet
        visible={open}
        onClose={close}
        title={editing ? 'Update Payment' : 'Record Payment'}
        subtitle={editing ? 'Update details for this payment record' : 'Add manual cash / offline / UPI payment for a student'}
        footer={
          <View style={{ flexDirection: 'row', gap: spacing.sm, flex: 1 }}>
            {editing ? (
              <Button
                title="Delete"
                variant="destructive"
                onPress={() => deletePayment(editing)}
                disabled={saving}
                icon={<Trash2 size={15} color={palette.white} />}
              />
            ) : null}
            <Button title="Cancel" variant="outline" onPress={close} style={{ flex: 1 }} disabled={saving} />
            {!editing && form.studentId && form.month && form.year ? (
              <Button
                title="Waive / Exempt"
                variant="outline"
                onPress={() => waiveMonth(form.studentId, form.month, form.year)}
                disabled={saving}
                style={{ flex: 1 }}
              />
            ) : null}
            <Button
              title={saving ? (editing ? 'Updating...' : 'Recording...') : editing ? 'Update Payment' : 'Record Payment'}
              onPress={submit}
              loading={saving}
              style={{ flex: 1.2 }}
            />
          </View>
        }
      >
        {summary.length > 0 ? (
          <View style={[styles.summary, { backgroundColor: isDark ? 'rgba(244,63,94,0.12)' : palette.red[50], borderColor: isDark ? 'rgba(244,63,94,0.4)' : palette.red[100] }]}>
            <Text variant="label" tone="destructive">Please fix the following errors:</Text>
            {summary.map((msg, i) => (
              <Text key={i} variant="small" tone="destructive">• {msg}</Text>
            ))}
          </View>
        ) : null}

        <Select
          label="Student *"
          placeholder="Select a student"
          value={form.studentId}
          options={(data?.students || []).map((s) => ({ value: s.id, label: `${s.full_name || s.email}` }))}
          onChange={set('studentId')}
          disabled={!!editing}
        />
        {errors.studentId ? <Text variant="small" tone="destructive">{errors.studentId}</Text> : null}

        <View style={{ gap: spacing.xs }}>
          <Input label="Amount (₹) *" keyboardType="number-pad" value={form.amount} onChangeText={set('amount')} />
          {/* Quick preset amount chips */}
          <View style={styles.presets}>
            {PRESET_AMOUNTS.map((amt) => (
              <Tap
                key={amt}
                onPress={() => set('amount')(String(amt))}
                style={[
                  styles.presetChip,
                  { borderColor: form.amount === String(amt) ? palette.blue[600] : colors.border, backgroundColor: form.amount === String(amt) ? `${palette.blue[600]}18` : colors.surface },
                ]}
              >
                <Text variant="caption" style={{ fontWeight: '600', color: form.amount === String(amt) ? palette.blue[600] : colors.foreground }}>
                  ₹{amt}
                </Text>
              </Tap>
            ))}
          </View>
        </View>
        {errors.amount ? <Text variant="small" tone="destructive">{errors.amount}</Text> : null}

        <View style={{ flexDirection: 'row', gap: spacing.sm }}>
          <View style={{ flex: 1 }}>
            <Select label="Month *" value={form.month} options={[{ value: '', label: 'Select month' }, ...MONTH_NAMES.map((m, i) => ({ value: String(i + 1), label: m }))]} onChange={set('month')} />
          </View>
          <View style={{ flex: 1 }}>
            <Input label="Year *" keyboardType="number-pad" value={form.year} onChangeText={set('year')} />
          </View>
        </View>

        {/* Quick Month Chips */}
        <View style={{ gap: spacing.xs }}>
          <Text variant="caption" tone="muted">Quick Select Month:</Text>
          <View style={styles.presets}>
            {MONTH_NAMES.map((mName, idx) => {
              const mNum = String(idx + 1)
              const isSelected = form.month === mNum
              return (
                <Tap
                  key={mNum}
                  onPress={() => set('month')(mNum)}
                  style={[
                    styles.presetChip,
                    {
                      borderColor: isSelected ? palette.blue[600] : colors.border,
                      backgroundColor: isSelected ? `${palette.blue[600]}18` : colors.surface,
                    },
                  ]}
                >
                  <Text
                    variant="caption"
                    style={{
                      fontWeight: isSelected ? '700' : '500',
                      color: isSelected ? palette.blue[600] : colors.foreground,
                    }}
                  >
                    {mName.slice(0, 3)}
                  </Text>
                </Tap>
              )
            })}
          </View>
        </View>

        {/* Date Received / Backdate */}
        <DateField
          label="Date Received (Set backdate if paid earlier)"
          value={form.paidAtDate}
          onChange={set('paidAtDate')}
          mode="date"
          maximumDate={new Date()}
        />

        <View style={{ flexDirection: 'row', gap: spacing.sm }}>
          <View style={{ flex: 1 }}>
            <Select
              label="Status *"
              value={form.status}
              options={[
                { value: 'paid', label: 'Paid' },
                { value: 'pending', label: 'Pending' },
                { value: 'failed', label: 'Failed' },
                { value: 'refunded', label: 'Refunded' },
              ]}
              onChange={(v) => set('status')(v as PaymentStatus)}
            />
          </View>
          <View style={{ flex: 1 }}>
            <Select
              label="Method *"
              value={form.paymentMethod}
              options={[
                { value: 'cash', label: 'Cash / In-Person' },
                { value: 'gpay', label: 'UPI / GPay' },
              ]}
              onChange={(v) => set('paymentMethod')(v as Method)}
            />
          </View>
        </View>

        {form.paymentMethod === 'gpay' ? (
          <Input label="Transaction ID / UTR *" placeholder="Enter 12-digit UTR" value={form.transactionId} onChangeText={set('transactionId')} autoCapitalize="characters" />
        ) : null}

        <Input label="Description (optional)" placeholder="e.g. September Tuition Fee" value={form.description} onChangeText={set('description')} />
      </Sheet>

      {/* Proof Screenshot Preview Sheet */}
      <Sheet
        visible={!!previewProof}
        onClose={() => setPreviewProof(null)}
        title="Payment Screenshot"
        subtitle={previewProof ? `${previewProof.studentName} · ${formatRupees(previewProof.amount)}` : undefined}
        footer={
          previewProof ? (
            <View style={{ flexDirection: 'row', gap: spacing.sm, flex: 1 }}>
              <Button title="Close" variant="outline" onPress={() => setPreviewProof(null)} style={{ flex: 1 }} />
              {normalizePaymentStatus(previewProof.payment.status) !== 'paid' ? (
                <>
                  <Button
                    title="Reject"
                    variant="destructive"
                    onPress={() => verify(previewProof.payment, 'failed')}
                    loading={verifying === previewProof.payment.id}
                    disabled={!!verifying}
                    style={{ flex: 1 }}
                  />
                  <Button
                    title={verifying === previewProof.payment.id ? 'Verifying...' : 'Verify & Mark Paid'}
                    onPress={() => verify(previewProof.payment, 'paid')}
                    loading={verifying === previewProof.payment.id}
                    disabled={!!verifying}
                    icon={<BadgeCheck size={16} color={palette.white} />}
                    style={{ flex: 2, backgroundColor: palette.green[600] }}
                  />
                </>
              ) : null}
            </View>
          ) : undefined
        }
      >
        {previewProof?.url ? (
          <View style={styles.proofModalWrap}>
            {proofSrc?.uri ? (
              <Image source={{ uri: proofSrc.uri }} style={styles.proofModalImage} resizeMode="contain" />
            ) : proofSrc?.error ? (
              <Text variant="small" tone="destructive">{proofSrc.error}</Text>
            ) : (
              <ActivityIndicator color={colors.primary} />
            )}
          </View>
        ) : null}
      </Sheet>

      {/* UPI & Dual QR Setup Sheet */}
      <Sheet
        visible={upiModalOpen}
        onClose={() => setUpiModalOpen(false)}
        title="UPI & Dual QR Setup"
        subtitle="Manage Primary & Backup UPI accounts. If bank servers are busy or a scanner fails, students can switch to the backup QR."
        footer={
          <View style={{ flexDirection: 'row', gap: spacing.sm, flex: 1 }}>
            <Button title="Cancel" variant="outline" onPress={() => setUpiModalOpen(false)} style={{ flex: 1 }} disabled={savingUpi} />
            <Button
              title={savingUpi ? 'Saving...' : 'Save Settings'}
              onPress={saveUpiConfig}
              loading={savingUpi}
              style={{ flex: 1 }}
            />
          </View>
        }
      >
        <View style={{ gap: spacing.md }}>
          {upiAccounts.map((acc, idx) => (
            <Card key={acc.id || idx} style={{ gap: spacing.sm, borderColor: idx === 0 ? palette.blue[500] : colors.border }}>
              <View style={styles.rowBetween}>
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.xs }}>
                  <Badge
                    label={idx === 0 ? 'Primary QR #1' : `Backup QR #${idx + 1}`}
                    tone={idx === 0 ? 'primary' : 'warning'}
                  />
                  <Text variant="subheading" style={{ fontWeight: '700' }}>
                    {acc.label || `Account ${idx + 1}`}
                  </Text>
                </View>
                {upiAccounts.length > 1 ? (
                  <IconButton label="Remove UPI account" onPress={() => removeUpiAccount(idx)} size={32}>
                    <Trash2 size={15} color={colors.destructive} />
                  </IconButton>
                ) : null}
              </View>

              <Input
                label="Account Label *"
                placeholder="e.g. Primary Account (PhonePe / YBL)"
                value={acc.label}
                onChangeText={(v) => updateUpiAccount(idx, 'label', v)}
              />

              <Input
                label="UPI ID (VPA) *"
                placeholder="e.g. 9344628724@ybl"
                value={acc.upiId}
                onChangeText={(v) => updateUpiAccount(idx, 'upiId', v)}
                autoCapitalize="none"
              />

              <View style={{ flexDirection: 'row', gap: spacing.sm }}>
                <View style={{ flex: 1 }}>
                  <Input
                    label="Phone Number *"
                    placeholder="10-digit phone"
                    keyboardType="phone-pad"
                    value={acc.phone}
                    onChangeText={(v) => updateUpiAccount(idx, 'phone', v)}
                  />
                </View>
                <View style={{ flex: 1 }}>
                  <Input
                    label="Payee Name"
                    placeholder="SVR Tuition"
                    value={acc.merchantName}
                    onChangeText={(v) => updateUpiAccount(idx, 'merchantName', v)}
                  />
                </View>
              </View>

              {/* Dynamic QR Preview */}
              {acc.upiId && acc.upiId.includes('@') ? (
                <View style={styles.upiQrPreviewBox}>
                  <Text variant="caption" tone="muted" style={{ fontWeight: '600' }}>
                    LIVE QR PREVIEW FOR {acc.label.toUpperCase()}:
                  </Text>
                  <View style={styles.miniQrWrapper}>
                    <QRCode
                      value={generateUPILink({ amount: 1500, studentId: 'preview', studentName: 'Student', description: 'Tuition Fee' }, acc)}
                      size={110}
                      color="#0f172a"
                      backgroundColor="#ffffff"
                    />
                  </View>
                  <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>
                    Scans directly to: {acc.upiId} ({acc.merchantName})
                  </Text>
                </View>
              ) : (
                <Text variant="caption" tone="muted" style={{ fontStyle: 'italic' }}>
                  Enter a valid UPI ID (e.g. 9344628724@ybl) to preview its QR code
                </Text>
              )}
            </Card>
          ))}

          {upiAccounts.length < 3 ? (
            <Button
              title="+ Add Another UPI ID & QR"
              variant="outline"
              onPress={addUpiAccount}
              icon={<Plus size={15} color={colors.foreground} />}
            />
          ) : null}
        </View>
      </Sheet>

      {/* Set Fee Start Month / Exemption Sheet */}
      <Sheet
        visible={!!feeStartTarget}
        onClose={() => setFeeStartTarget(null)}
        title="Set Tuition Start Month"
        subtitle={feeStartTarget ? `${feeStartTarget.studentName} · Exempt months before joining` : undefined}
        footer={
          <View style={{ flexDirection: 'row', gap: spacing.sm, flex: 1 }}>
            <Button title="Cancel" variant="outline" onPress={() => setFeeStartTarget(null)} style={{ flex: 1 }} disabled={applyingFeeStart} />
            <Button
              title={applyingFeeStart ? 'Applying...' : 'Apply Start Month'}
              onPress={applyFeeStart}
              loading={applyingFeeStart}
              style={{ flex: 2 }}
            />
          </View>
        }
      >
        <View style={{ gap: spacing.md }}>
          <Text variant="body" tone="muted">
            Select the month this student officially joined SVR Tuition. All prior months in this year will be automatically marked as Exempt / Not Enrolled (no dues calculated and no alert symbols shown).
          </Text>

          <View style={{ flexDirection: 'row', gap: spacing.sm }}>
            <View style={{ flex: 2 }}>
              <Select
                label="Student Joined Month *"
                value={feeStartMonth}
                options={MONTH_NAMES.map((m, i) => ({ value: String(i + 1), label: m }))}
                onChange={setFeeStartMonth}
              />
            </View>
            <View style={{ flex: 1 }}>
              <Input
                label="Year *"
                keyboardType="number-pad"
                value={feeStartYear}
                onChangeText={setFeeStartYear}
              />
            </View>
          </View>

          <View style={[styles.summary, { backgroundColor: isDark ? 'rgba(99,102,241,0.1)' : palette.indigo[50], borderColor: palette.indigo[200] }]}>
            <Text variant="small" style={{ color: palette.indigo[700], fontWeight: '700' }}>
              What this does:
            </Text>
            <Text variant="caption" tone="muted" style={{ marginTop: 2 }}>
              Months 1 through {parseInt(feeStartMonth, 10) - 1 > 0 ? MONTH_NAMES[parseInt(feeStartMonth, 10) - 2] : 'None'} will be exempted for {feeStartYear}. The student will only owe tuition starting from {MONTH_NAMES[parseInt(feeStartMonth, 10) - 1]} {feeStartYear}.
            </Text>
          </View>
        </View>
      </Sheet>

      {/* Digital Receipt Sheet */}
      <ReceiptSheet receipt={receipt} visible={!!receipt} onClose={() => setReceipt(null)} />
    </Screen>
  )
}

const styles = StyleSheet.create({
  headRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, flexWrap: 'wrap' },
  tiles: { flexDirection: 'row', gap: spacing.sm },
  tile: { flex: 1, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: 4 },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  record: { paddingVertical: spacing.md, gap: 6 },
  details: { padding: spacing.md, borderRadius: radius.md, gap: spacing.sm, marginTop: 4 },
  chips: { flexDirection: 'row', gap: spacing.xs, flexWrap: 'wrap', alignItems: 'center' },
  actionRow: { flexDirection: 'row', gap: spacing.xs, flexWrap: 'wrap', alignItems: 'center', marginTop: 4 },
  summary: { borderWidth: 1, borderRadius: radius.md, padding: spacing.md, gap: 4 },
  presets: { flexDirection: 'row', gap: spacing.xs, flexWrap: 'wrap', marginTop: 4 },
  presetChip: { paddingHorizontal: spacing.sm, paddingVertical: 4, borderRadius: radius.full, borderWidth: 1 },
  proofModalWrap: { alignItems: 'center', justifyContent: 'center', backgroundColor: '#00000010', borderRadius: radius.lg, overflow: 'hidden', padding: spacing.sm },
  proofModalImage: { width: '100%', height: 380, borderRadius: radius.md },
  upiQrPreviewBox: { marginTop: spacing.sm, padding: spacing.sm, backgroundColor: '#00000008', borderRadius: radius.md, alignItems: 'center', gap: 6 },
  miniQrWrapper: { padding: spacing.sm, backgroundColor: '#ffffff', borderRadius: radius.lg, borderWidth: 1, borderColor: '#00000015', alignItems: 'center', justifyContent: 'center' },
  ledgerRow: { paddingVertical: spacing.md, gap: spacing.xs },
  monthDueChip: { paddingHorizontal: 8, paddingVertical: 4, borderRadius: radius.sm, borderWidth: 1, marginRight: 4, marginBottom: 4 },
  filterChip: { paddingHorizontal: 12, paddingVertical: 6, borderRadius: radius.full, marginRight: 6 },
})
