import React, { useMemo, useState } from 'react'
import { StyleSheet, Switch, View } from 'react-native'
import { BadgeCheck, BellRing, Calendar, Clock, ImageIcon, IndianRupee, MessageCircle, Pencil, Plus, Receipt, Search, SendHorizontal } from 'lucide-react-native'
import { Badge, Button, Card, CardHeader, EmptyState, ErrorState, IconButton, Input, LoadingState, Screen, Select, Sheet, Text, useToast, type BadgeTone } from '../../components/ui'
import { useAsyncData } from '../../hooks/useAsyncData'
import { api, ApiError } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { generateUPILink, UPI_CONFIG } from '../../lib/upi-payment'
import { openWhatsApp, toWhatsAppNumber } from '../../lib/whatsapp'
import { formatRupees, MONTH_NAMES } from '../../lib/date-utils'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, normalizePaymentStatus } from '../../lib/payment-status'
import { openFile } from '../../lib/files'
import { supabase } from '../../lib/supabase'
import type { AdminTabProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Payment, PaymentStatus, Profile } from '../../types/database'

type Data = { payments: Payment[]; students: Profile[] }
type StatusFilter = 'all' | PaymentStatus
type Method = 'cash' | 'gpay'
type Form = { studentId: string; amount: string; month: string; year: string; status: PaymentStatus; paymentMethod: Method; transactionId: string; description: string }
type Errors = Partial<Record<keyof Form, string>>
type ReminderResult = { skipped?: boolean; reason?: string; sentEmails?: number; remindersMarked?: number; failedEmails?: number; failures?: { reason?: string }[]; error?: string }

type Dunning = { enabled: boolean; beforeDue: boolean; dueDay: boolean; overdueWeekly: boolean; lastRunDate?: string | null }
const DUNNING_KEY = 'fee_dunning' // chat_settings row read by the backend engagement cron
const DUNNING_DEFAULT: Dunning = { enabled: true, beforeDue: true, dueDay: true, overdueWeekly: true }
const DUNNING_STAGES: { key: 'beforeDue' | 'dueDay' | 'overdueWeekly'; label: string }[] = [
  { key: 'beforeDue', label: '3 days before the due date' },
  { key: 'dueDay', label: 'On the due date' },
  { key: 'overdueWeekly', label: 'Every 7 days while overdue' },
]
const familyPhone = (s: Profile) => s.father_phone || s.mother_phone || s.phone

const emptyForm = (): Form => ({ studentId: '', amount: '', month: '', year: String(new Date().getFullYear()), status: 'paid', paymentMethod: 'cash', transactionId: '', description: '' })
const STATUS_TONE: Record<string, BadgeTone> = { paid: 'success', pending: 'warning', failed: 'destructive' }

/** Port of web decodeHtml (src/lib/sanitize.ts). */
const decodeHtml = (s: string | null | undefined) => (s || '').replace(/&amp;/g, '&').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#x27;/g, "'").replace(/&#x2F;/g, '/').replace(/&#x60;/g, '`').replace(/&#x3D;/g, '=')

export default function PaymentsScreen(_props: AdminTabProps<'AdminPayments'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(async () => {
    const [payRes, users] = await Promise.all([
      supabase.from('payments').select('*').order('created_at', { ascending: false }),
      api<{ data?: Profile[]; error?: string }>('/api/admin/users?role=student'),
    ])
    if (payRes.error) throw new Error(payRes.error.message || 'Failed to load payment data')
    if (users.error) throw new Error(users.error)
    return { payments: (payRes.data || []) as Payment[], students: (users.data || []).filter((s) => s.is_active === true) }
  }, { cacheKey: 'admin-payments-data' })

  const [search, setSearch] = useState('')
  const [statusFilter, setStatusFilter] = useState<StatusFilter>('all')
  const [open, setOpen] = useState(false)
  const [editing, setEditing] = useState<Payment | null>(null)
  const [form, setForm] = useState<Form>(emptyForm)
  const [errors, setErrors] = useState<Errors>({})
  const [summary, setSummary] = useState<string[]>([])
  const [saving, setSaving] = useState(false)
  const [sendingReminders, setSendingReminders] = useState(false)
  const [verifying, setVerifying] = useState<string | null>(null)
  const [runningDunning, setRunningDunning] = useState(false)

  const dun = useAsyncData<Dunning>(async () => {
    const { data: row, error: e } = await supabase.from('chat_settings').select('setting_value').eq('setting_key', DUNNING_KEY).maybeSingle()
    if (e) throw e
    return { ...DUNNING_DEFAULT, ...((row?.setting_value as Partial<Dunning> | null) || {}) }
  }, { cacheKey: 'admin-fee-dunning' })

  const saveDunning = async (patch: Partial<Dunning>) => {
    const next: Dunning = { ...(dun.data || DUNNING_DEFAULT), ...patch }
    dun.setData(next)
    const { error: e } = await supabase.from('chat_settings').upsert({ setting_key: DUNNING_KEY, setting_value: next, updated_at: new Date().toISOString() }, { onConflict: 'setting_key' })
    if (e) { toast.error('Could not save reminder settings', e.message); await dun.refetch() }
  }

  const runDunning = async () => {
    if (!(await confirm('Send fee reminders now to every student whose fee is due within 3 days or overdue? Linked parents are included.', { title: 'Send fee reminders', confirmLabel: 'Send now' }))) return
    setRunningDunning(true)
    try {
      const r = await api<{ studentsReminded?: number; notifications?: number; pushSent?: number }>('/api/admin/engagement', { body: { job: 'dunning' } })
      toast.success(`Reminded ${r.studentsReminded ?? 0} student(s): ${r.notifications ?? 0} alerts, ${r.pushSent ?? 0} push delivered`)
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : 'Failed to send fee reminders')
    } finally { setRunningDunning(false) }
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
    return {
      total: payments.filter((p) => isPaidLikePaymentStatus(p.status)).reduce((s, p) => s + p.amount, 0),
      pending: payments.filter((p) => normalizePaymentStatus(p.status) === 'pending').reduce((s, p) => s + p.amount, 0),
      month: payments.filter((p) => isPaidLikePaymentStatus(p.status) && p.month === now.getMonth() + 1 && p.year === now.getFullYear()).reduce((s, p) => s + p.amount, 0),
    }
  }, [payments])

  const filtered = useMemo(() => {
    const q = search.toLowerCase()
    return payments.filter((p) => {
      const s = studentMap.get(p.student_id)
      if (!s) return false
      const matchesSearch = !q || (s.full_name || '').toLowerCase().includes(q) || s.email.toLowerCase().includes(q)
      return matchesSearch && (statusFilter === 'all' || normalizePaymentStatus(p.status) === statusFilter)
    })
  }, [payments, studentMap, search, statusFilter])

  const set = (k: keyof Form) => (v: string) => { setForm((f) => ({ ...f, [k]: v })); setErrors((e) => ({ ...e, [k]: undefined })) }
  const openRecord = () => { setEditing(null); setForm(emptyForm()); setErrors({}); setSummary([]); setOpen(true) }
  const openEdit = (p: Payment) => {
    setEditing(p)
    setForm({ studentId: p.student_id, amount: String(p.amount / 100), month: p.month ? String(p.month) : '', year: String(p.year || new Date().getFullYear()), status: normalizePaymentStatus(p.status) || 'paid', paymentMethod: p.payment_method === 'gpay' ? 'gpay' : 'cash', transactionId: p.transaction_id || '', description: decodeHtml(p.description) })
    setErrors({}); setSummary([]); setOpen(true)
  }
  const close = () => { setOpen(false); setEditing(null); setForm(emptyForm()); setErrors({}); setSummary([]) }

  const submit = async () => {
    const e: Errors = {}; const s: string[] = []
    const amount = parseInt(form.amount, 10); const year = parseInt(form.year, 10)
    if (!form.studentId) { e.studentId = 'Please select a student'; s.push('Student is required') }
    if (!(amount > 0)) { e.amount = 'Please enter a valid amount'; s.push('Valid amount is required') }
    if (!(year >= 2020 && year <= 2030)) { e.year = 'Please enter a valid year (2020-2030)'; s.push('Please enter a valid year (2020-2030)') }
    if (form.paymentMethod === 'gpay' && !form.transactionId.trim()) { e.transactionId = 'Transaction ID is required for GPay payments'; s.push('GPay transaction ID is required') }
    setErrors(e); setSummary(s)
    if (s.length > 0) return
    setSaving(true)
    const month = form.month ? parseInt(form.month, 10) : null
    try {
      await api('/api/payments/record', {
        method: editing ? 'PATCH' : 'POST',
        body: {
          paymentId: editing?.id ?? null, studentId: form.studentId, amount: amount * 100, month, year, status: form.status, paymentMethod: form.paymentMethod,
          transactionId: form.paymentMethod === 'gpay' ? form.transactionId.trim() : null,
          description: form.description.trim() || `Fee payment for ${month ? `${MONTH_NAMES[month - 1]} ` : ''}${year}`,
        },
      })
      toast.success(editing ? 'Payment updated successfully' : 'Payment recorded successfully')
      close()
      await refetch()
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : editing ? 'Failed to update payment record' : 'Failed to create payment record')
    } finally { setSaving(false) }
  }

  const verify = async (p: Payment) => {
    setVerifying(p.id)
    try {
      await api('/api/payments/record', { method: 'PATCH', body: { paymentId: p.id, status: 'paid' } })
      toast.success('Payment verified')
      await refetch()
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : 'Failed to verify payment')
    } finally { setVerifying(null) }
  }

  const sendReminders = async () => {
    if (sendingReminders) return
    setSendingReminders(true)
    try {
      const result = await api<ReminderResult>('/api/admin/payments/reminders', { method: 'POST' })
      if (result.skipped) { toast.info(result.reason || 'No unpaid students found for reminders'); return }
      const sent = Number(result.sentEmails || 0); const marked = Number(result.remindersMarked || 0); const failed = Number(result.failedEmails || 0)
      if (sent <= 0) { toast.error(`No reminder emails were accepted by the mail server.${result.failures?.[0]?.reason ? ` ${result.failures[0].reason}` : ''}`); return }
      if (failed > 0) { toast.info(`Reminder run partial: ${sent} accepted, ${failed} failed, ${marked} student(s) covered.`); return }
      toast.success(`Reminder run complete: ${sent} email(s) sent for ${marked} unpaid record(s).`)
    } catch (err) {
      toast.error(err instanceof ApiError && err.message ? err.message : 'Failed to send payment reminders')
    } finally { setSendingReminders(false) }
  }

  const monthOpts = MONTH_NAMES.map((m, i) => ({ value: String(i + 1), label: m }))

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={styles.headRow}>
        <View style={{ flex: 1 }}>
          <Text variant="title">Payment Management</Text>
          <Text variant="caption" tone="muted">Track and manage student fee payments</Text>
        </View>
        <IconButton label="Send reminder emails to unpaid students" onPress={sendReminders} disabled={sendingReminders} size={44} style={{ borderWidth: 1, borderColor: colors.inputBorder }}>
          <SendHorizontal size={18} color={sendingReminders ? colors.mutedForeground : colors.foreground} />
        </IconButton>
        <Button title="Record Payment" size="sm" onPress={openRecord} icon={<Plus size={16} color={palette.white} />} />
      </View>

      {loading && !data ? <LoadingState label="Loading payment records..." /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : (
        <>
          <View style={styles.tiles}>
            {[{ label: 'Total Collected', value: stats.total, color: palette.green[600], icon: IndianRupee }, { label: 'Pending Amount', value: stats.pending, color: palette.amber[500], icon: Clock }, { label: 'This Month', value: stats.month, color: palette.blue[600], icon: Calendar }].map((t) => (
              <View key={t.label} style={[styles.tile, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
                <t.icon size={18} color={t.color} />
                <Text variant="small" tone="muted">{t.label}</Text>
                <Text variant="heading" style={{ color: t.color }} numberOfLines={1} adjustsFontSizeToFit>{formatRupees(t.value)}</Text>
              </View>
            ))}
          </View>
          <Card style={{ gap: spacing.sm }}>
            <CardHeader title="Automatic Fee Reminders" subtitle="Push + in-app alert with a 1-tap UPI pay link, daily 9 AM" right={<Switch value={!!dun.data?.enabled} onValueChange={(v) => saveDunning({ enabled: v })} disabled={!dun.data} accessibilityLabel="Automatic fee reminders" />} />
            {DUNNING_STAGES.map((st) => (
              <View key={st.key} style={styles.rowBetween}>
                <Text variant="caption" tone={dun.data?.enabled ? 'default' : 'muted'}>{st.label}</Text>
                <Switch value={!!dun.data?.[st.key]} onValueChange={(v) => saveDunning({ [st.key]: v })} disabled={!dun.data?.enabled} accessibilityLabel={st.label} />
              </View>
            ))}
            {dun.error && !dun.data ? <Text variant="small" tone="destructive">Could not load reminder settings.</Text> : null}
            <View style={styles.rowBetween}>
              <Text variant="small" tone="muted" style={{ flex: 1 }}>{dun.data?.lastRunDate ? `Last automatic run: ${dun.data.lastRunDate}` : 'Automatic run has not happened yet'}</Text>
              <Button title={runningDunning ? 'Sending...' : 'Send now'} size="sm" variant="outline" onPress={runDunning} loading={runningDunning} disabled={runningDunning} icon={<BellRing size={14} color={colors.foreground} />} />
            </View>
          </Card>
          <Input placeholder="Search by student name or email..." value={search} onChangeText={setSearch} left={<Search size={18} color={colors.mutedForeground} />} autoCapitalize="none" />
          <Select<StatusFilter> value={statusFilter} onChange={setStatusFilter} options={[{ value: 'all', label: 'All Status' }, { value: 'paid', label: 'Paid' }, { value: 'pending', label: 'Pending' }, { value: 'failed', label: 'Failed' }, { value: 'refunded', label: 'Refunded' }]} />

          <Card>
            <CardHeader title="Payment Records" />
            {filtered.length === 0 ? <EmptyState title="No payment records found" /> : filtered.map((p, i) => {
              const s = studentMap.get(p.student_id)
              const status = normalizePaymentStatus(p.status) ?? ''
              return (
                <View key={p.id} style={[styles.record, i < filtered.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
                  <View style={styles.rowBetween}>
                    <View style={{ flex: 1 }}>
                      <Text variant="subheading">{s?.full_name || 'Unknown'}</Text>
                      <Text variant="small" tone="muted">{s?.email}</Text>
                    </View>
                    <IconButton label="Edit payment record" onPress={() => openEdit(p)} size={40}><Pencil size={16} color={colors.foreground} /></IconButton>
                  </View>
                  <View style={styles.rowBetween}>
                    <Text variant="heading">{formatRupees(p.amount)}</Text>
                    <Badge label={formatPaymentStatusLabel(p.status)} tone={STATUS_TONE[status] ?? 'neutral'} />
                  </View>
                  <Text variant="small" tone="muted">Period: {p.month ? `${MONTH_NAMES[p.month - 1]} ${p.year}` : p.year} · Date: {new Date(p.created_at).toLocaleDateString()}</Text>
                  <View style={[styles.details, { backgroundColor: colors.surface }]}>
                    {p.description ? <Text variant="small">{decodeHtml(p.description)}</Text> : <Text variant="small" tone="muted" style={{ fontStyle: 'italic' }}>No description</Text>}
                    <View style={styles.chips}>
                      <Badge label={p.payment_method || 'cash'} icon={<Receipt size={12} color={isDark ? palette.slate[200] : palette.slate[700]} />} />
                      {p.payment_method === 'gpay' && p.transaction_id ? <Badge label={p.transaction_id} icon={<IndianRupee size={12} color={isDark ? palette.slate[200] : palette.slate[700]} />} style={{ maxWidth: 200 }} /> : null}
                      {p.paid_by && p.paid_by !== p.student_id && !p.verified_by ? <Badge label="Staff entry · unverified" tone="warning" /> : null}
                    </View>
                    {p.proof_url || (p.paid_by && p.paid_by !== p.student_id && !p.verified_by) ? (
                      <View style={styles.chips}>
                        {p.proof_url ? <Button title="View screenshot" size="sm" variant="outline" onPress={() => openFile(p.proof_url!).catch(() => toast.error('Could not open screenshot'))} icon={<ImageIcon size={14} color={colors.foreground} />} /> : null}
                        {p.paid_by && p.paid_by !== p.student_id && !p.verified_by ? <Button title={verifying === p.id ? 'Verifying...' : 'Verify'} size="sm" onPress={() => verify(p)} loading={verifying === p.id} disabled={!!verifying} icon={<BadgeCheck size={14} color={palette.white} />} style={{ backgroundColor: palette.green[600] }} /> : null}
                      </View>
                    ) : null}
                    {status === 'pending' && s && toWhatsAppNumber(familyPhone(s)) ? <Button title="WhatsApp reminder" size="sm" variant="outline" onPress={() => remindOnWhatsApp(p, s)} icon={<MessageCircle size={14} color={palette.green[600]} />} style={{ alignSelf: 'flex-start' }} /> : null}
                  </View>
                </View>
              )
            })}
          </Card>
        </>
      )}

      <Sheet visible={open} onClose={close} title={editing ? 'Update Payment' : 'Record Payment'} subtitle={editing ? 'Update details for this payment record' : 'Add a new payment record for a student'}
        footer={<><Button title="Cancel" variant="outline" onPress={close} style={{ flex: 1 }} disabled={saving} /><Button title={saving ? (editing ? 'Updating...' : 'Recording...') : editing ? 'Update Payment' : 'Record Payment'} onPress={submit} loading={saving} style={{ flex: 1 }} /></>}>
        {summary.length > 0 ? (
          <View style={[styles.summary, { backgroundColor: isDark ? 'rgba(244,63,94,0.12)' : palette.red[50], borderColor: isDark ? 'rgba(244,63,94,0.4)' : palette.red[100] }]}>
            <Text variant="label" tone="destructive">Please fix the following errors:</Text>
            {summary.map((s) => <Text key={s} variant="small" tone="destructive">• {s}</Text>)}
          </View>
        ) : null}
        <Select label="Student" required placeholder="Select Student" value={form.studentId || null} onChange={set('studentId')} options={(data?.students || []).map((s) => ({ value: s.id, label: s.full_name || s.email, description: s.full_name ? s.email : undefined }))} error={errors.studentId} searchable />
        <Input label="Amount (₹)" required keyboardType="number-pad" value={form.amount} onChangeText={set('amount')} error={errors.amount} hint="Enter amount in rupees" />
        <Select label="Month" placeholder="N/A" value={form.month || null} onChange={set('month')} options={monthOpts} />
        <Input label="Year" required keyboardType="number-pad" value={form.year} onChangeText={set('year')} error={errors.year} />
        <Select<PaymentStatus> label="Status" required value={form.status} onChange={(v) => setForm((f) => ({ ...f, status: v }))} options={[{ value: 'paid', label: 'Paid' }, { value: 'pending', label: 'Pending' }, { value: 'failed', label: 'Failed' }, { value: 'refunded', label: 'Refunded' }]} />
        <Select<Method> label="Payment Method" required value={form.paymentMethod} onChange={(v) => setForm((f) => ({ ...f, paymentMethod: v }))} options={[{ value: 'cash', label: 'Cash' }, { value: 'gpay', label: 'GPay' }]} />
        {form.paymentMethod === 'gpay' ? <Input label="Transaction ID" required value={form.transactionId} onChangeText={set('transactionId')} error={errors.transactionId} hint="Enter the GPay transaction reference" autoCapitalize="characters" /> : null}
        <Input label="Description" value={form.description} onChangeText={set('description')} hint="Optional note for this payment" multiline />
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  headRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  tiles: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  tile: { flexGrow: 1, flexBasis: '30%', minWidth: 100, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: 2 },
  record: { paddingVertical: spacing.md, gap: spacing.xs },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  details: { padding: spacing.sm, borderRadius: radius.md, gap: spacing.xs, marginTop: 4 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.xs },
  summary: { padding: spacing.md, borderRadius: radius.md, borderWidth: 1, gap: 2 },
})
