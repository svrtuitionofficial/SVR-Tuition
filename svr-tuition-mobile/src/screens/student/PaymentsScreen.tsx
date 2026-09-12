import React, { useEffect, useMemo, useRef, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import {
  AlertTriangle,
  ArrowRight,
  Calendar,
  CheckCircle2,
  Clock,
  CreditCard,
  History,
  Receipt,
  Sparkles,
  Wallet,
} from 'lucide-react-native'
import {
  Badge,
  Button,
  Card,
  CardHeader,
  EmptyState,
  ErrorState,
  Reveal,
  Screen,
  Select,
  Sheet,
  SkeletonPayments,
  Tap,
  Text,
  useToast,
  type BadgeTone,
} from '../../components/ui'
import { palette, radius, shadow, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRupees, MONTH_NAMES } from '../../lib/date-utils'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, isPendingPaymentStatus, normalizePaymentStatus } from '../../lib/payment-status'
import { buildGPayDeepLink, openUpiLink } from '../../lib/upi-payment'
import { PaymentConfirmationModal } from '../../components/payments/PaymentConfirmationModal'
import { ReceiptSheet, type ReceiptData } from '../../components/payments/ReceiptSheet'
import { computeStudentDues, type MonthDueState } from '../../lib/tuition-dues'
import type { StudentScreenProps } from '../../navigation/types'
import type { Payment } from '../../types/database'

async function loadPayments(uid: string) {
  const { data: student } = await supabase.from('profiles').select('id, full_name, created_at').eq('id', uid).single()
  const { data, error } = await supabase.from('payments').select('*').eq('student_id', uid).order('created_at', { ascending: false })
  if (error) throw new Error('Failed to load payments')
  return { payments: (data ?? []) as Payment[], studentInfo: student }
}

export const paymentLabelOf = (p: Payment) => (p.month && p.year ? `${MONTH_NAMES[p.month - 1]} ${p.year}` : p.description || 'Tuition Fee')
export const paymentNoteOf = (p: Payment) => (p.month && p.year ? `Fee payment - ${MONTH_NAMES[p.month - 1]} ${p.year}` : p.description ? `Fee payment - ${p.description}` : 'Fee payment - Tuition Fee')
const STATUS_TONE: Record<string, BadgeTone> = { paid: 'success', pending: 'warning', failed: 'destructive', refunded: 'neutral' }

const MONTH_ROWS = [
  [1, 2, 3, 4],
  [5, 6, 7, 8],
  [9, 10, 11, 12],
] as const

type PayTarget = {
  paymentId?: string | null
  month: number
  year: number
  amountPaise: number
  label: string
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
  const [payTarget, setPayTarget] = useState<PayTarget | null>(null)
  const [payChooserVisible, setPayChooserVisible] = useState(false)
  const [receipt, setReceipt] = useState<ReceiptData | null>(null)

  const payments = data?.payments ?? []
  const dues = useMemo(() => {
    return computeStudentDues(data?.studentInfo?.created_at, payments, parseInt(yearFilter, 10) || currentYear)
  }, [data?.studentInfo?.created_at, payments, yearFilter, currentYear])

  const filteredHistory = useMemo(() => {
    return payments.filter((p) => String(p.year) === yearFilter)
  }, [payments, yearFilter])

  // Open direct payment modal for a month
  const initiatePayment = (target: PayTarget) => {
    setPayChooserVisible(false)
    setPayTarget(target)
  }

  const payForMonthState = (m: MonthDueState) => {
    initiatePayment({
      paymentId: m.paymentRecord?.id ?? null,
      month: m.month,
      year: m.year,
      amountPaise: m.amountPaise,
      label: `Tuition Fee - ${m.monthName} ${m.year}`,
    })
  }

  // Push notification deep-link tap ('/student/payments?pay=<id>')
  useEffect(() => {
    const payId = route.params?.payId
    if (!payId || autoPaid.current === payId || !data || fromCache) return
    autoPaid.current = payId
    const target = data.payments.find((p) => p.id === payId)
    if (target && isPendingPaymentStatus(target.status)) {
      initiatePayment({
        paymentId: target.id,
        month: target.month || new Date().getMonth() + 1,
        year: target.year || new Date().getFullYear(),
        amountPaise: target.amount,
        label: paymentLabelOf(target),
      })
    } else if (target) {
      toast.success('This fee is already cleared. Thank you!')
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [route.params?.payId, data, fromCache])

  const showReceipt = (p: Payment) =>
    setReceipt({
      receiptNumber: `SVR-${p.id.slice(0, 8).toUpperCase()}`,
      institutionName: 'SVR Tuition',
      studentName: data?.studentInfo?.full_name || profile?.full_name || 'Student',
      amountPaise: p.amount,
      currency: p.currency,
      paymentStatus: p.status,
      paymentMethod: p.payment_method || 'upi',
      transactionId: p.transaction_id || p.stripe_payment_id,
      description: p.description,
      month: p.month,
      year: p.year,
      createdAt: p.created_at,
      paidAt: p.paid_at,
    })

  const monthCell = (m: number) => {
    const state = dues.months[m - 1]
    if (!state) return null

    let bg = colors.muted
    let borderColor = colors.cardBorder
    let titleColor = colors.foreground
    let statusBadge: React.ReactNode = null

    switch (state.status) {
      case 'paid':
        bg = isDark ? 'rgba(16,185,129,0.16)' : '#ecfdf5'
        borderColor = isDark ? 'rgba(16,185,129,0.45)' : palette.emerald[400]
        titleColor = isDark ? palette.emerald[300] : palette.emerald[800]
        statusBadge = (
          <>
            <CheckCircle2 size={16} color={palette.emerald[600]} />
            <Text
              variant="caption"
              numberOfLines={1}
              style={{ color: isDark ? palette.emerald[300] : palette.emerald[700], fontWeight: '800', fontSize: 11 }}
            >
              Paid ✓
            </Text>
          </>
        )
        break
      case 'verifying':
        bg = isDark ? 'rgba(245,158,11,0.16)' : '#fffbeb'
        borderColor = isDark ? 'rgba(245,158,11,0.45)' : palette.amber[400]
        titleColor = isDark ? palette.amber[300] : palette.amber[800]
        statusBadge = (
          <>
            <Clock size={15} color={palette.amber[600]} />
            <Text
              variant="caption"
              numberOfLines={1}
              style={{ color: isDark ? palette.amber[300] : palette.amber[700], fontWeight: '800', fontSize: 11 }}
            >
              Review
            </Text>
          </>
        )
        break
      case 'overdue':
        bg = isDark ? 'rgba(239,68,68,0.14)' : '#fef2f2'
        borderColor = isDark ? 'rgba(239,68,68,0.45)' : palette.red[500]
        titleColor = isDark ? '#fca5a5' : palette.red[700]
        statusBadge = (
          <>
            <AlertTriangle size={16} color={palette.red[600]} />
            <Text
              variant="caption"
              numberOfLines={1}
              style={{ color: isDark ? '#fca5a5' : palette.red[700], fontWeight: '800', fontSize: 11 }}
            >
              Due
            </Text>
          </>
        )
        break
      case 'due':
        bg = isDark ? 'rgba(99,102,241,0.16)' : '#eef2ff'
        borderColor = isDark ? 'rgba(99,102,241,0.5)' : palette.indigo[400]
        titleColor = isDark ? palette.indigo[300] : palette.indigo[800]
        statusBadge = (
          <>
            <Wallet size={15} color={palette.indigo[600]} />
            <Text
              variant="caption"
              numberOfLines={1}
              style={{ color: isDark ? palette.indigo[300] : palette.indigo[700], fontWeight: '800', fontSize: 11 }}
            >
              Current
            </Text>
          </>
        )
        break
      case 'upcoming':
        bg = isDark ? 'rgba(255,255,255,0.03)' : '#f8fafc'
        borderColor = isDark ? colors.border : palette.slate[200]
        titleColor = colors.mutedForeground
        statusBadge = (
          <>
            <Sparkles size={13} color={colors.mutedForeground} />
            <Text variant="caption" tone="muted" numberOfLines={1} style={{ fontWeight: '700', fontSize: 10 }}>
              Advance
            </Text>
          </>
        )
        break
      case 'exempt':
      case 'not_enrolled':
      default:
        bg = isDark ? 'rgba(255,255,255,0.02)' : colors.muted
        borderColor = colors.cardBorder
        titleColor = colors.mutedForeground
        statusBadge = <Text variant="small" tone="muted" style={{ fontWeight: '700', fontSize: 13 }}>—</Text>
        break
    }

    const content = (
      <View style={[styles.monthCellContent, { backgroundColor: bg, borderColor }]}>
        <Text variant="caption" style={[styles.monthNameText, { color: titleColor }]}>
          {state.shortMonthName}
        </Text>
        {statusBadge}
      </View>
    )

    if (state.status === 'paid' && state.paymentRecord) {
      return (
        <Tap
          key={m}
          containerStyle={styles.monthCellSlot}
          onPress={() => state.paymentRecord && showReceipt(state.paymentRecord)}
          accessibilityRole="button"
          accessibilityLabel={`${state.shortMonthName} paid, view receipt`}
        >
          {content}
        </Tap>
      )
    }

    if (state.canPay) {
      return (
        <Tap
          key={m}
          containerStyle={styles.monthCellSlot}
          onPress={() => payForMonthState(state)}
          accessibilityRole="button"
          accessibilityLabel={`Pay fee for ${state.shortMonthName}`}
        >
          {content}
        </Tap>
      )
    }

    return (
      <View key={m} style={styles.monthCellSlot}>
        {content}
      </View>
    )
  }

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <Reveal delay={0}>
        <View style={styles.headRow}>
          <View style={{ flex: 1 }}>
            <Text variant="small" tone="muted" style={{ letterSpacing: 1.5, fontWeight: '700' }}>
              TUITION & ACCOUNTS
            </Text>
            <Text variant="title" style={{ fontWeight: '800' }}>
              Fee Status & Invoices
            </Text>
          </View>
          {dues.totalDuePaise > 0 ? (
            <Button
              title={`Pay Fee (${formatRupees(dues.oldestUnpaidMonth?.amountPaise || dues.monthlyFeePaise)})`}
              size="sm"
              onPress={() => setPayChooserVisible(true)}
              icon={<CreditCard size={14} color={palette.white} />}
            />
          ) : (
            <Button
              title="Pay Advance Fee"
              size="sm"
              variant="outline"
              onPress={() => setPayChooserVisible(true)}
              icon={<Wallet size={14} color={colors.foreground} />}
            />
          )}
        </View>
      </Reveal>

      {loading && !data ? (
        <SkeletonPayments />
      ) : error && !data ? (
        <ErrorState error={error} onRetry={refetch} />
      ) : (
        <>
          {/* Outstanding Balance Banner */}
          {dues.totalDuePaise > 0 ? (
            <Reveal delay={40}>
              <View
                style={[
                  styles.alert,
                  {
                    backgroundColor: isDark ? 'rgba(239,68,68,0.12)' : palette.red[50],
                    borderColor: isDark ? palette.red[700] : palette.red[100],
                  },
                ]}
              >
                <AlertTriangle size={22} color={palette.red[600]} />
                <View style={{ flex: 1 }}>
                  <Text variant="small" style={{ color: palette.red[700], letterSpacing: 1, fontWeight: '700' }}>
                    OUTSTANDING TUITION BALANCE
                  </Text>
                  <Text variant="heading" style={{ color: palette.red[700], fontWeight: '800' }}>
                    {formatRupees(dues.totalDuePaise)} Total Due
                  </Text>
                  <Text variant="small" tone="muted">
                    {dues.previousDuesPaise > 0
                      ? `${formatRupees(dues.previousDuesPaise)} back-dues (${dues.unpaidMonths.filter((m) => m.status === 'overdue').length} mos)${
                          dues.currentMonthDuePaise > 0 ? ` + ${formatRupees(dues.currentMonthDuePaise)} this month` : ''
                        }`
                      : `${formatRupees(dues.currentMonthDuePaise)} due for ${dues.currentMonthState?.monthName || 'this month'}`}
                    {' • 0% UPI fee'}
                  </Text>
                </View>
                <Button
                  title="Pay Now"
                  size="sm"
                  onPress={() => dues.oldestUnpaidMonth && payForMonthState(dues.oldestUnpaidMonth)}
                  style={{ backgroundColor: palette.red[600] }}
                />
              </View>
            </Reveal>
          ) : (
            <Reveal delay={40}>
              <View
                style={[
                  styles.alert,
                  {
                    backgroundColor: isDark ? 'rgba(16,185,129,0.12)' : palette.emerald[50],
                    borderColor: isDark ? palette.emerald[800] : palette.emerald[200],
                  },
                ]}
              >
                <CheckCircle2 size={22} color={palette.emerald[600]} />
                <View style={{ flex: 1 }}>
                  <Text variant="small" style={{ color: palette.emerald[700], letterSpacing: 1, fontWeight: '700' }}>
                    ALL TUITION DUES CLEARED
                  </Text>
                  <Text variant="subheading" style={{ color: palette.emerald[700], fontWeight: '800' }}>
                    You are completely up to date!
                  </Text>
                  <Text variant="small" tone="muted">
                    Thank you for prompt payments. You can pay upcoming months in advance anytime.
                  </Text>
                </View>
                <Button
                  title="Pay Advance"
                  size="sm"
                  variant="outline"
                  onPress={() => setPayChooserVisible(true)}
                />
              </View>
            </Reveal>
          )}

          {/* Quick Status Metrics (Focused on peace of mind & current dues only) */}
          <Reveal delay={80}>
            <View style={styles.tiles}>
              <View style={[styles.tile, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
                <Text variant="small" tone="muted">Tuition Status</Text>
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: 4, marginTop: 4 }}>
                  {dues.totalDuePaise > 0 ? (
                    <>
                      <AlertTriangle size={15} color={palette.red[600]} />
                      <Text variant="heading" style={{ color: palette.red[600], fontWeight: '800' }}>Fee Due</Text>
                    </>
                  ) : (
                    <>
                      <CheckCircle2 size={15} color={palette.emerald[600]} />
                      <Text variant="heading" style={{ color: palette.emerald[600], fontWeight: '800' }}>All Clear ✓</Text>
                    </>
                  )}
                </View>
                <Text variant="caption" tone="muted" style={{ fontSize: 11, marginTop: 2 }}>
                  {dues.totalDuePaise > 0 ? `${dues.unpaidMonths.length} month(s) pending` : 'Zero arrears'}
                </Text>
              </View>

              <View style={[styles.tile, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
                <Text variant="small" tone="muted">Outstanding Due</Text>
                <Text
                  variant="heading"
                  style={{
                    color: dues.totalDuePaise > 0 ? palette.red[600] : palette.emerald[600],
                    fontWeight: '800',
                    marginTop: 4,
                  }}
                  numberOfLines={1}
                >
                  {dues.totalDuePaise > 0 ? formatRupees(dues.totalDuePaise) : '₹0 Due'}
                </Text>
                <Text variant="caption" tone="muted" style={{ fontSize: 11, marginTop: 2 }}>
                  {dues.totalDuePaise > 0 ? 'Clear previous dues' : 'Up to date'}
                </Text>
              </View>

              <View style={[styles.tile, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
                <Text variant="small" tone="muted">{MONTH_NAMES[new Date().getMonth()]} Fee</Text>
                <Text
                  variant="heading"
                  style={{
                    color: dues.currentMonthState?.status === 'paid' ? palette.emerald[600] : palette.indigo[600],
                    fontWeight: '800',
                    marginTop: 4,
                  }}
                  numberOfLines={1}
                >
                  {dues.currentMonthState?.status === 'paid'
                    ? 'Paid ✓'
                    : dues.currentMonthState?.status === 'verifying'
                    ? 'Review'
                    : formatRupees(dues.currentMonthDuePaise || dues.monthlyFeePaise)}
                </Text>
                <Text variant="caption" tone="muted" style={{ fontSize: 11, marginTop: 2 }}>
                  {dues.currentMonthState?.status === 'paid' ? 'Current month clear' : 'Current month fee'}
                </Text>
              </View>
            </View>
          </Reveal>

          {/* Year Switcher */}
          <Reveal delay={120}>
            <Select
              label="Academic / Calendar Year:"
              value={yearFilter}
              onChange={setYearFilter}
              options={dues.availableYears.map((y) => ({ value: String(y), label: String(y) }))}
            />
          </Reveal>

          {/* 12-Month Interactive Grid */}
          <Reveal delay={160}>
            <Card>
              <CardHeader
                title={`${yearFilter} Monthly Fee Tracker`}
                subtitle="Tap paid for receipt • Tap due to pay instantly"
              />

              {/* Status Legend */}
              <View style={[styles.legendRow, { borderBottomColor: colors.border }]}>
                <View style={styles.legendItem}>
                  <CheckCircle2 size={13} color={palette.emerald[600]} />
                  <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>Paid</Text>
                </View>
                <View style={styles.legendItem}>
                  <AlertTriangle size={13} color={palette.red[600]} />
                  <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>Due</Text>
                </View>
                <View style={styles.legendItem}>
                  <Wallet size={13} color={palette.indigo[600]} />
                  <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>Current</Text>
                </View>
                <View style={styles.legendItem}>
                  <Text variant="caption" tone="muted" style={{ fontWeight: '800', fontSize: 13 }}>—</Text>
                  <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>Exempt / Not Due</Text>
                </View>
              </View>

              <View style={{ gap: spacing.sm, marginTop: spacing.xs }}>
                {MONTH_ROWS.map((row, rIdx) => (
                  <View key={rIdx} style={styles.monthRow}>
                    {row.map((m) => monthCell(m))}
                  </View>
                ))}
              </View>
            </Card>
          </Reveal>

          {/* History */}
          <Reveal delay={200}>
            <Card>
              <CardHeader title="Payment History & Receipts" right={<Badge label={`${filteredHistory.length} records`} />} />
              {filteredHistory.length === 0 ? (
                <EmptyState title={`No payment records recorded for ${yearFilter}`} icon={<Receipt size={26} color={colors.mutedForeground} />} />
              ) : (
                filteredHistory.map((p, i) => {
                  const status = normalizePaymentStatus(p.status) ?? 'unknown'
                  return (
                    <View
                      key={p.id}
                      style={[
                        styles.histRow,
                        i < filteredHistory.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border },
                      ]}
                    >
                      <View style={{ flex: 1 }}>
                        <Text variant="label" style={{ fontWeight: '700' }}>{paymentLabelOf(p)}</Text>
                        <Text variant="small" tone="muted">
                          {new Date(p.created_at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })}
                        </Text>
                        <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.sm, marginTop: 4 }}>
                          {isPaidLikePaymentStatus(p.status) ? (
                            <Badge label="Fee Cleared ✓" tone="success" icon={<CheckCircle2 size={12} color={palette.emerald[600]} />} />
                          ) : (
                            <>
                              <Text variant="subheading" style={{ fontWeight: '800', color: palette.red[600] }}>{formatRupees(p.amount)}</Text>
                              <Badge label={formatPaymentStatusLabel(p.status)} tone={STATUS_TONE[status] ?? 'neutral'} />
                            </>
                          )}
                        </View>
                      </View>
                      {isPaidLikePaymentStatus(p.status) ? (
                        <Button
                          title="Receipt"
                          size="sm"
                          variant="outline"
                          onPress={() => showReceipt(p)}
                          icon={<Receipt size={14} color={colors.foreground} />}
                        />
                      ) : (
                        <Button
                          title="Pay"
                          size="sm"
                          onPress={() =>
                            initiatePayment({
                              paymentId: p.id,
                              month: p.month || new Date().getMonth() + 1,
                              year: p.year || new Date().getFullYear(),
                              amountPaise: p.amount,
                              label: paymentLabelOf(p),
                            })
                          }
                          style={{ backgroundColor: palette.amber[600] }}
                        />
                      )}
                    </View>
                  )
                })
              )}
            </Card>
          </Reveal>
        </>
      )}

      {/* Quick Pay Options Chooser Sheet */}
      <Sheet visible={payChooserVisible} onClose={() => setPayChooserVisible(false)} title="Choose Fee Period">
        <View style={{ gap: spacing.md }}>
          <Text variant="body" tone="muted">
            Select which tuition month you would like to pay for. You can pay past dues, the current month, or advance.
          </Text>

          {/* Option 1: Oldest Past Due (Recommended) */}
          {dues.oldestUnpaidMonth ? (
            <Tap
              onPress={() => dues.oldestUnpaidMonth && payForMonthState(dues.oldestUnpaidMonth)}
              style={[styles.payOptionCard, { borderColor: palette.red[500], backgroundColor: isDark ? 'rgba(239,68,68,0.1)' : palette.red[50] }]}
            >
              <View style={{ flex: 1 }}>
                <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.xs }}>
                  <Badge label="Recommended" tone="destructive" />
                  <Text variant="small" style={{ color: palette.red[700], fontWeight: '700' }}>Oldest Unpaid Due</Text>
                </View>
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 4 }}>
                  {dues.oldestUnpaidMonth.monthName} {dues.oldestUnpaidMonth.year}
                </Text>
                <Text variant="caption" tone="muted">Clear previous dues sequentially</Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 4 }}>
                <Text variant="heading" style={{ color: palette.red[600], fontWeight: '800' }}>
                  {formatRupees(dues.oldestUnpaidMonth.amountPaise)}
                </Text>
                <Button
                  title="Pay Now"
                  size="sm"
                  onPress={() => dues.oldestUnpaidMonth && payForMonthState(dues.oldestUnpaidMonth)}
                  style={{ backgroundColor: palette.red[600] }}
                />
              </View>
            </Tap>
          ) : null}

          {/* Option 2: Current Month */}
          {dues.currentMonthState && dues.currentMonthState !== dues.oldestUnpaidMonth && dues.currentMonthState.status !== 'paid' ? (
            <Tap
              onPress={() => dues.currentMonthState && payForMonthState(dues.currentMonthState)}
              style={[styles.payOptionCard, { borderColor: palette.indigo[400], backgroundColor: isDark ? 'rgba(99,102,241,0.1)' : palette.indigo[50] }]}
            >
              <View style={{ flex: 1 }}>
                <Badge label="Current Month" tone="neutral" />
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 4 }}>
                  {dues.currentMonthState.monthName} {dues.currentMonthState.year}
                </Text>
                <Text variant="caption" tone="muted">Regular monthly tuition fee</Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 4 }}>
                <Text variant="heading" style={{ color: palette.indigo[600], fontWeight: '800' }}>
                  {formatRupees(dues.currentMonthState.amountPaise)}
                </Text>
                <Button
                  title="Pay This Mo"
                  size="sm"
                  onPress={() => dues.currentMonthState && payForMonthState(dues.currentMonthState)}
                />
              </View>
            </Tap>
          ) : null}

          {/* Option 3: Next Month Advance */}
          {dues.nextMonthState && dues.nextMonthState.status !== 'paid' ? (
            <Tap
              onPress={() => dues.nextMonthState && payForMonthState(dues.nextMonthState)}
              style={[styles.payOptionCard, { borderColor: colors.border, backgroundColor: colors.card }]}
            >
              <View style={{ flex: 1 }}>
                <Badge label="Advance Payment" tone="neutral" />
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 4 }}>
                  {dues.nextMonthState.monthName} {dues.nextMonthState.year}
                </Text>
                <Text variant="caption" tone="muted">Pay ahead for upcoming classes</Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 4 }}>
                <Text variant="heading" style={{ fontWeight: '800' }}>
                  {formatRupees(dues.nextMonthState.amountPaise)}
                </Text>
                <Button
                  title="Pay Advance"
                  size="sm"
                  variant="outline"
                  onPress={() => dues.nextMonthState && payForMonthState(dues.nextMonthState)}
                />
              </View>
            </Tap>
          ) : null}

          <View style={{ paddingVertical: spacing.sm, alignItems: 'center' }}>
            <Text variant="small" tone="muted">
              Or tap any month directly in the 12-Month Fee Tracker above!
            </Text>
          </View>
        </View>
      </Sheet>

      {/* Payment Confirmation Modal with 0% UPI / QR */}
      <PaymentConfirmationModal
        visible={!!payTarget}
        paymentId={payTarget?.paymentId ?? null}
        studentId={uid}
        month={payTarget?.month}
        year={payTarget?.year}
        paymentLabel={payTarget?.label ?? 'Tuition Fee'}
        dueAmountPaise={payTarget?.amountPaise ?? 0}
        studentLabel={data?.studentInfo?.full_name || profile?.full_name || 'Student'}
        onClose={() => setPayTarget(null)}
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
  monthRow: {
    flexDirection: 'row',
    alignItems: 'stretch',
    gap: spacing.sm,
  },
  monthCellSlot: {
    flex: 1,
  },
  monthCellContent: {
    width: '100%',
    minHeight: 74,
    borderRadius: radius.lg,
    borderWidth: 1.5,
    alignItems: 'center',
    justifyContent: 'center',
    paddingVertical: spacing.xs + 2,
    paddingHorizontal: 2,
    gap: 3,
  },
  monthNameText: {
    fontWeight: '800',
    letterSpacing: 0.8,
    fontSize: 12,
  },
  legendRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: spacing.xs,
    paddingBottom: spacing.sm,
    marginBottom: spacing.xs,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  legendItem: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
  },
  legendDot: {
    width: 8,
    height: 8,
    borderRadius: 4,
  },
  histRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, paddingVertical: spacing.md },
  payOptionCard: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    padding: spacing.md,
    borderRadius: radius.lg,
    borderWidth: 1,
    gap: spacing.md,
  },
})
