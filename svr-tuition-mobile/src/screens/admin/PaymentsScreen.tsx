import React, { useEffect, useMemo, useState } from 'react'
import { Image, StyleSheet, Switch, View } from 'react-native'
import QRCode from 'react-native-qrcode-svg'
import {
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
  Wallet,
} from 'lucide-react-native'
import {
  Badge,
  Button,
  Card,
  CardHeader,
  EmptyState,
  ErrorState,
  IconButton,
  Input,
  LoadingState,
  Screen,
  Select,
  Sheet,
  Tap,
  Text,
  useToast,
  type BadgeTone,
} from '../../components/ui'
import { useAsyncData } from '../../hooks/useAsyncData'
import { api, ApiError } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import {
  DEFAULT_UPI_ACCOUNTS,
  generateUPILink,
  UPI_CONFIG,
  UPI_CONFIG_SETTING_KEY,
  type UpiAccount,
} from '../../lib/upi-payment'
import { openWhatsApp, toWhatsAppNumber } from '../../lib/whatsapp'
import { formatRupees, MONTH_NAMES } from '../../lib/date-utils'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, normalizePaymentStatus } from '../../lib/payment-status'
import { openFile } from '../../lib/files'
import { supabase } from '../../lib/supabase'
import { exportData } from './lib/csv-export'
import { ReceiptSheet, type ReceiptData } from '../../components/payments/ReceiptSheet'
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

const emptyForm = (): Form => ({
  studentId: '',
  amount: '1500',
  month: String(new Date().getMonth() + 1),
  year: String(new Date().getFullYear()),
  status: 'paid',
  paymentMethod: 'cash',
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
  const [upiModalOpen, setUpiModalOpen] = useState(false)
  const [upiAccounts, setUpiAccounts] = useState<UpiAccount[]>(DEFAULT_UPI_ACCOUNTS)
  const [savingUpi, setSavingUpi] = useState(false)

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

  const stats = useMemo(() => {
    const now = new Date()
    const thisMonthPaid = payments.filter((p) => isPaidLikePaymentStatus(p.status) && p.month === now.getMonth() + 1 && p.year === now.getFullYear()).reduce((s, p) => s + p.amount, 0)
    const thisMonthPending = payments.filter((p) => normalizePaymentStatus(p.status) === 'pending' && p.month === now.getMonth() + 1 && p.year === now.getFullYear()).reduce((s, p) => s + p.amount, 0)
    const totalMonth = thisMonthPaid + thisMonthPending
    const rate = totalMonth > 0 ? Math.round((thisMonthPaid / totalMonth) * 100) : 0

    return {
      total: payments.filter((p) => isPaidLikePaymentStatus(p.status)).reduce((s, p) => s + p.amount, 0),
      pending: payments.filter((p) => normalizePaymentStatus(p.status) === 'pending').reduce((s, p) => s + p.amount, 0),
      month: thisMonthPaid,
      monthRate: rate,
      monthTotalExpected: totalMonth,
    }
  }, [payments])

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

  const filteredTotal = useMemo(() => {
    return filtered.reduce((acc, p) => acc + (isPaidLikePaymentStatus(p.status) ? p.amount : 0), 0)
  }, [filtered])

  const set = (k: keyof Form) => (v: string) => {
    setForm((f) => ({ ...f, [k]: v }))
    setErrors((e) => ({ ...e, [k]: undefined }))
  }

  const openRecord = () => {
    setEditing(null)
    setForm(emptyForm())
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
          transactionId: form.paymentMethod === 'gpay' ? form.transactionId.trim() : null,
          description: form.description.trim() || `Fee payment for ${month ? `${MONTH_NAMES[month - 1]} ` : ''}${year}`,
        },
      })
      toast.success(editing ? 'Payment updated successfully' : 'Payment recorded successfully')
      close()
      await refetch()
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : editing ? 'Failed to update payment record' : 'Failed to create payment record')
    } finally {
      setSaving(false)
    }
  }

  const verify = async (p: Payment) => {
    setVerifying(p.id)
    try {
      await api('/api/payments/record', { method: 'PATCH', body: { paymentId: p.id, status: 'paid' } })
      toast.success('Payment verified & marked paid!')
      if (previewProof) setPreviewProof(null)
      await refetch()
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : 'Failed to verify payment')
    } finally {
      setVerifying(null)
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
        <Button title="Record" size="sm" onPress={openRecord} icon={<Plus size={16} color={palette.white} />} />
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
            <View style={[styles.tile, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
              <Clock size={18} color={palette.amber[500]} />
              <Text variant="small" tone="muted">Pending Amount</Text>
              <Text variant="heading" style={{ color: palette.amber[500] }} numberOfLines={1} adjustsFontSizeToFit>
                {formatRupees(stats.pending)}
              </Text>
            </View>
            <View style={[styles.tile, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
              <Calendar size={18} color={palette.blue[600]} />
              <Text variant="small" tone="muted">This Month ({stats.monthRate}%)</Text>
              <Text variant="heading" style={{ color: palette.blue[600] }} numberOfLines={1} adjustsFontSizeToFit>
                {formatRupees(stats.month)}
              </Text>
            </View>
          </View>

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
              filtered.map((p, i) => {
                const s = studentMap.get(p.student_id)
                const status = normalizePaymentStatus(p.status) ?? ''
                const isPaid = isPaidLikePaymentStatus(p.status)
                const unverified = (p.paid_by && p.paid_by !== p.student_id && !p.verified_by) || (status === 'pending' && p.proof_url)

                return (
                  <View key={p.id} style={[styles.record, i < filtered.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
                    <View style={styles.rowBetween}>
                      <View style={{ flex: 1 }}>
                        <Text variant="subheading" style={{ fontWeight: '700' }}>{s?.full_name || 'Unknown Student'}</Text>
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
                          <Button
                            title={verifying === p.id ? 'Verifying...' : 'Verify'}
                            size="sm"
                            onPress={() => verify(p)}
                            loading={verifying === p.id}
                            disabled={!!verifying}
                            icon={<BadgeCheck size={14} color={palette.white} />}
                            style={{ backgroundColor: palette.green[600] }}
                          />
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
          </Card>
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
            <Button
              title={saving ? (editing ? 'Updating...' : 'Recording...') : editing ? 'Update Payment' : 'Record Payment'}
              onPress={submit}
              loading={saving}
              style={{ flex: 1 }}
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
            <Select label="Month" value={form.month} options={[{ value: '', label: 'Select month' }, ...MONTH_NAMES.map((m, i) => ({ value: String(i + 1), label: m }))]} onChange={set('month')} />
          </View>
          <View style={{ flex: 1 }}>
            <Input label="Year *" keyboardType="number-pad" value={form.year} onChangeText={set('year')} />
          </View>
        </View>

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
                <Button
                  title={verifying === previewProof.payment.id ? 'Verifying...' : 'Verify & Mark Paid'}
                  onPress={() => verify(previewProof.payment)}
                  loading={verifying === previewProof.payment.id}
                  disabled={!!verifying}
                  icon={<BadgeCheck size={16} color={palette.white} />}
                  style={{ flex: 2, backgroundColor: palette.green[600] }}
                />
              ) : null}
            </View>
          ) : undefined
        }
      >
        {previewProof?.url ? (
          <View style={styles.proofModalWrap}>
            <Image source={{ uri: previewProof.url }} style={styles.proofModalImage} resizeMode="contain" />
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
})
