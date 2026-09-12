import React, { useEffect, useMemo, useRef, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { AlertTriangle, CheckCircle2, CreditCard, Receipt, Wallet } from 'lucide-react-native'
import { Badge, Button, Card, CardHeader, EmptyState, ErrorState, Reveal, Screen, Select, SkeletonPayments, Tap, Text, useCountUp, useToast, type BadgeTone } from '../../components/ui'
import { palette, radius, shadow, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRupees, MONTH_NAMES } from '../../lib/date-utils'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, isPendingPaymentStatus, normalizePaymentStatus } from '../../lib/payment-status'
import { buildGPayDeepLink, openUpiLink, UPI_CONFIG } from '../../lib/upi-payment'
import { PaymentConfirmationModal } from '../../components/payments/PaymentConfirmationModal'
import { ReceiptSheet, type ReceiptData } from '../../components/payments/ReceiptSheet'
import type { StudentScreenProps } from '../../navigation/types'
import type { Payment } from '../../types/database'

async function loadPayments(uid: string) {
  const { data: student } = await supabase.from('profiles').select('id, full_name').eq('id', uid).single()
  const { data, error } = await supabase.from('payments').select('*').eq('student_id', uid).order('created_at', { ascending: false })
  if (error) throw new Error('Failed to load payments')
  return { payments: (data ?? []) as Payment[], studentInfo: student }
}

export const paymentLabelOf = (p: Payment) => (p.month && p.year ? `${MONTH_NAMES[p.month - 1]} ${p.year}` : p.description || 'Tuition Fee')
export const paymentNoteOf = (p: Payment) => (p.month && p.year ? `Fee payment - ${MONTH_NAMES[p.month - 1]} ${p.year}` : p.description ? `Fee payment - ${p.description}` : 'Fee payment - Tuition Fee')
const STATUS_TONE: Record<string, BadgeTone> = { paid: 'success', pending: 'warning', failed: 'destructive', refunded: 'neutral' }

function AnimatedRupeeTile({ label, amount, color, colors }: { label: string; amount: number; color: string; colors: any }) {
  const animatedAmount = useCountUp(amount, 650)
  return (
    <View style={[styles.tile, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
      <Text variant="small" tone="muted">{label}</Text>
      <Text variant="heading" style={{ color, fontWeight: '800' }} numberOfLines={1} adjustsFontSizeToFit>
        {formatRupees(animatedAmount)}
      </Text>
    </View>
  )
}

export default function PaymentsScreen({ route }: StudentScreenProps<'StudentPayments'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, fromCache, refresh, refetch } = useAsyncData(() => loadPayments(uid), { cacheKey: `student-payments:${uid}`, deps: [uid] })
  const autoPaid = useRef<string | null>(null)
  const currentYear = new Date().getFullYear()
  const [yearFilter, setYearFilter] = useState(String(currentYear))
  const [confirmFor, setConfirmFor] = useState<Payment | null>(null)
  const [receipt, setReceipt] = useState<ReceiptData | null>(null)

  const payments = data?.payments ?? []
  const d = useMemo(() => {
    const paid = payments.filter((p) => isPaidLikePaymentStatus(p.status))
    const pending = payments.filter((p) => isPendingPaymentStatus(p.status))
    const years = [...new Set([...payments.map((p) => p.year).filter((y): y is number => !!y), currentYear])].sort((a, b) => b - a)
    return {
      totalPaid: paid.reduce((s, p) => s + p.amount, 0),
      pendingAmount: pending.reduce((s, p) => s + p.amount, 0),
      thisYearPaid: paid.filter((p) => p.year === currentYear).reduce((s, p) => s + p.amount, 0),
      pending,
      filtered: payments.filter((p) => String(p.year) === yearFilter),
      years,
    }
  }, [payments, yearFilter, currentYear])

  const payNow = async (p: Payment) => {
    setConfirmFor(p)
    toast.info('Opening UPI app for payment. Submit UTR details here after completion.')
    const ok = await openUpiLink(buildGPayDeepLink({ amountRupees: p.amount / 100, transactionNote: paymentNoteOf(p) }))
    if (!ok) toast.error('No UPI app found on this device.')
  }
  // Fee-reminder push tap ('/student/payments?pay=<id>'): open the UPI app for that bill once, using fresh (non-cached) data.
  useEffect(() => {
    const payId = route.params?.payId
    if (!payId || autoPaid.current === payId || !data || fromCache) return
    autoPaid.current = payId
    const target = data.payments.find((p) => p.id === payId)
    if (target && isPendingPaymentStatus(target.status)) payNow(target)
    else if (target) toast.success('This fee is already cleared. Thank you!')
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [route.params?.payId, data, fromCache])

  const showReceipt = (p: Payment) => setReceipt({
    receiptNumber: `SVR-${p.id.slice(0, 8).toUpperCase()}`, institutionName: 'SVR Tuition', studentName: data?.studentInfo?.full_name || profile?.full_name || 'Student', amountPaise: p.amount, currency: p.currency,
    paymentStatus: p.status, paymentMethod: p.payment_method || 'upi', transactionId: p.transaction_id || p.stripe_payment_id, description: p.description, month: p.month, year: p.year, createdAt: p.created_at, paidAt: p.paid_at,
  })

  const monthCell = (m: number) => {
    const rows = d.filtered.filter((p) => p.month === m)
    const paid = rows.find((p) => isPaidLikePaymentStatus(p.status))
    const pending = rows.find((p) => isPendingPaymentStatus(p.status))
    const bg = paid ? (isDark ? 'rgba(16,185,129,0.15)' : palette.emerald[50]) : pending ? (isDark ? 'rgba(245,158,11,0.15)' : palette.amber[50]) : colors.muted
    const inner = (
      <>
        <Text variant="small" tone="muted" style={{ fontWeight: '600' }}>{MONTH_NAMES[m - 1].slice(0, 3).toUpperCase()}</Text>
        {paid ? <><CheckCircle2 size={16} color={palette.emerald[600]} /><Text variant="small" style={{ color: palette.emerald[700], fontWeight: '700' }}>{formatRupees(paid.amount)}</Text></>
          : pending ? <><Wallet size={16} color={palette.amber[600]} /><Text variant="small" style={{ color: palette.amber[700], fontWeight: '700' }}>Pay</Text></>
          : <Text variant="small" tone="muted">-</Text>}
      </>
    )
    return pending && !paid ? (
      <Tap key={m} onPress={() => payNow(pending)} accessibilityRole="button" style={[styles.month, { backgroundColor: bg }]}>
        {inner}
      </Tap>
    ) : (
      <View key={m} style={[styles.month, { backgroundColor: bg }]}>{inner}</View>
    )
  }

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <Reveal delay={0}>
        <View style={styles.headRow}>
          <View style={{ flex: 1 }}>
            <Text variant="small" tone="muted" style={{ letterSpacing: 1.5, fontWeight: '700' }}>TUITION & ACCOUNTS</Text>
            <Text variant="title" style={{ fontWeight: '800' }}>Fee Status & Invoices</Text>
          </View>
          {d.pendingAmount > 0 ? (
            <Button title="Pay via UPI (GPay)" size="sm" onPress={() => d.pending[0] && payNow(d.pending[0])} icon={<CreditCard size={14} color={palette.white} />} />
          ) : (
            <Badge label="All Dues Cleared" tone="success" icon={<CheckCircle2 size={12} color={palette.emerald[600]} />} />
          )}
        </View>
      </Reveal>

      {loading && !data ? (
        <SkeletonPayments />
      ) : error && !data ? (
        <ErrorState error={error} onRetry={refetch} />
      ) : (
        <>
          {d.pendingAmount > 0 ? (
            <Reveal delay={40}>
              <View style={[styles.alert, { backgroundColor: isDark ? 'rgba(245,158,11,0.12)' : palette.amber[50], borderColor: palette.amber[200] }]}>
                <AlertTriangle size={20} color={palette.amber[600]} />
                <View style={{ flex: 1 }}>
                  <Text variant="small" style={{ color: palette.amber[700], letterSpacing: 1, fontWeight: '700' }}>OUTSTANDING BALANCE</Text>
                  <Text variant="heading" style={{ color: palette.amber[700], fontWeight: '800' }}>{formatRupees(d.pendingAmount)} Total Due</Text>
                  <Text variant="small" tone="muted">{d.pending.length} pending bill{d.pending.length === 1 ? '' : 's'} • Pay to {UPI_CONFIG.merchantPhone}</Text>
                </View>
                <Button title="Pay Now" size="sm" onPress={() => payNow(d.pending[0])} style={{ backgroundColor: palette.amber[600] }} />
              </View>
            </Reveal>
          ) : null}

          <Reveal delay={80}>
            <View style={styles.tiles}>
              <AnimatedRupeeTile label="Total Paid" amount={d.totalPaid} color={palette.emerald[600]} colors={colors} />
              <AnimatedRupeeTile label="Pending" amount={d.pendingAmount} color={palette.amber[600]} colors={colors} />
              <AnimatedRupeeTile label={`${currentYear} Paid`} amount={d.thisYearPaid} color={palette.indigo[600]} colors={colors} />
            </View>
          </Reveal>

          <Reveal delay={120}>
            <Select label="Financial Year:" value={yearFilter} onChange={setYearFilter} options={d.years.map((y) => ({ value: String(y), label: String(y) }))} />
          </Reveal>

          <Reveal delay={160}>
            <Card>
              <CardHeader title={`${yearFilter} Monthly Fee Tracker`} subtitle="Tap pending to pay" />
              <View style={styles.monthGrid}>{Array.from({ length: 12 }, (_, i) => monthCell(i + 1))}</View>
            </Card>
          </Reveal>

          <Reveal delay={200}>
            <Card>
              <CardHeader title="Payment History & Receipts" right={<Badge label={`${d.filtered.length} records`} />} />
              {d.filtered.length === 0 ? (
                <EmptyState title={`No payment records found for ${yearFilter}`} icon={<Receipt size={26} color={colors.mutedForeground} />} />
              ) : (
                d.filtered.map((p, i) => {
                  const status = normalizePaymentStatus(p.status) ?? 'unknown'
                  return (
                    <View key={p.id} style={[styles.histRow, i < d.filtered.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
                      <View style={{ flex: 1 }}>
                        <Text variant="label" style={{ fontWeight: '700' }}>{paymentLabelOf(p)}</Text>
                        <Text variant="small" tone="muted">{new Date(p.created_at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })}</Text>
                        <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.sm, marginTop: 4 }}>
                          <Text variant="subheading" style={{ fontWeight: '800' }}>{formatRupees(p.amount)}</Text>
                          <Badge label={formatPaymentStatusLabel(p.status)} tone={STATUS_TONE[status] ?? 'neutral'} />
                        </View>
                      </View>
                      {isPaidLikePaymentStatus(p.status) ? (
                        <Button title="Receipt" size="sm" variant="outline" onPress={() => showReceipt(p)} icon={<Receipt size={14} color={colors.foreground} />} />
                      ) : isPendingPaymentStatus(p.status) ? (
                        <Button title="Pay" size="sm" onPress={() => payNow(p)} style={{ backgroundColor: palette.amber[600] }} />
                      ) : null}
                    </View>
                  )
                })
              )}
            </Card>
          </Reveal>
        </>
      )}

      <PaymentConfirmationModal
        visible={!!confirmFor}
        paymentId={confirmFor?.id ?? null}
        paymentLabel={confirmFor ? paymentLabelOf(confirmFor) : ''}
        dueAmountPaise={confirmFor?.amount ?? 0}
        studentLabel={data?.studentInfo?.full_name || profile?.full_name || 'Student'}
        onClose={() => setConfirmFor(null)}
        onOpenGPayAgain={() => confirmFor && openUpiLink(buildGPayDeepLink({ amountRupees: confirmFor.amount / 100, transactionNote: paymentNoteOf(confirmFor) }))}
        onSaved={refetch}
      />
      <ReceiptSheet receipt={receipt} visible={!!receipt} onClose={() => setReceipt(null)} />
    </Screen>
  )
}

const styles = StyleSheet.create({
  headRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, flexWrap: 'wrap' },
  alert: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.lg, borderRadius: radius.xl, borderWidth: 1 },
  tiles: { flexDirection: 'row', gap: spacing.sm },
  tile: { flex: 1, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: 2 },
  monthGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  month: { width: '22%', flexGrow: 1, minHeight: TOUCH_TARGET + 16, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center', gap: 2, padding: spacing.xs },
  histRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, paddingVertical: spacing.md },
})

