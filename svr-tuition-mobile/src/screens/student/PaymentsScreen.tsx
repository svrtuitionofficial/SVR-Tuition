import React, { useEffect, useMemo, useRef, useState } from 'react'
import { getPendingUpi } from '../../lib/upi-payment'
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
  Sheet,
  SkeletonPayments,
  Tap,
  Text,
  useToast,
  type BadgeTone,
} from '../../components/ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRupees, MONTH_NAMES } from '../../lib/date-utils'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, isPendingPaymentStatus, normalizePaymentStatus } from '../../lib/payment-status'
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
  month?: number | null
  year?: number | null
  monthsList?: { month: number; year: number; amountPaise: number }[]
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
  // Reopen a UPI payment interrupted by Android killing the app while the UPI app was in front.
  useEffect(() => {
    let active = true
    getPendingUpi(uid).then((p) => { if (active && p) setPayTarget(p.target) })
    return () => { active = false }
  }, [uid])
  const [payChooserVisible, setPayChooserVisible] = useState(false)
  const [receipt, setReceipt] = useState<ReceiptData | null>(null)

  const payments = data?.payments ?? []
  const dues = useMemo(() => {
    return computeStudentDues(data?.studentInfo?.created_at, payments, parseInt(yearFilter, 10) || currentYear)
  }, [data?.studentInfo?.created_at, payments, yearFilter, currentYear])

  const filteredHistory = useMemo(() => {
    return payments.filter((p) => String(p.year) === yearFilter)
  }, [payments, yearFilter])

  // Open direct payment modal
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
      monthsList: [{ month: m.month, year: m.year, amountPaise: m.amountPaise }],
    })
  }

  const payTotalOutstanding = () => {
    if (dues.unpaidMonths.length === 0) return
    initiatePayment({
      amountPaise: dues.totalDuePaise,
      label: `Total Outstanding (${dues.unpaidMonths.length} Months)`,
      monthsList: dues.unpaidMonths.map((m) => ({
        month: m.month,
        year: m.year,
        amountPaise: m.amountPaise,
      })),
      month: dues.oldestUnpaidMonth?.month ?? null,
      year: dues.oldestUnpaidMonth?.year ?? null,
    })
  }

  const payBackDues = () => {
    const pastMonths = dues.unpaidMonths.filter((m) => m.status === 'overdue')
    if (pastMonths.length === 0) return
    initiatePayment({
      amountPaise: dues.previousDuesPaise,
      label: `Past Back Dues (${pastMonths.length} Months)`,
      monthsList: pastMonths.map((m) => ({
        month: m.month,
        year: m.year,
        amountPaise: m.amountPaise,
      })),
      month: pastMonths[0]?.month ?? null,
      year: pastMonths[0]?.year ?? null,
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
        bg = isDark ? 'rgba(16,185,129,0.12)' : '#ecfdf5'
        borderColor = isDark ? 'rgba(16,185,129,0.35)' : '#a7f3d0'
        titleColor = isDark ? palette.emerald[300] : palette.emerald[800]
        statusBadge = (
          <View style={styles.cellBadge}>
            <CheckCircle2 size={12} color={palette.emerald[600]} />
            <Text
              variant="caption"
              numberOfLines={1}
              style={{ color: isDark ? palette.emerald[300] : palette.emerald[700], fontWeight: '700', fontSize: 11 }}
            >
              Paid
            </Text>
          </View>
        )
        break
      case 'verifying':
        bg = isDark ? 'rgba(245,158,11,0.12)' : '#fffbeb'
        borderColor = isDark ? 'rgba(245,158,11,0.35)' : '#fde68a'
        titleColor = isDark ? palette.amber[300] : palette.amber[800]
        statusBadge = (
          <View style={styles.cellBadge}>
            <Clock size={12} color={palette.amber[600]} />
            <Text
              variant="caption"
              numberOfLines={1}
              style={{ color: isDark ? palette.amber[300] : palette.amber[700], fontWeight: '700', fontSize: 11 }}
            >
              Review
            </Text>
          </View>
        )
        break
      case 'overdue':
        bg = isDark ? 'rgba(244,63,94,0.1)' : '#fff1f2'
        borderColor = isDark ? 'rgba(244,63,94,0.35)' : '#fecdd3'
        titleColor = isDark ? '#fda4af' : palette.rose[700]
        statusBadge = (
          <View style={styles.cellBadge}>
            <View style={[styles.cellDot, { backgroundColor: palette.rose[500] }]} />
            <Text
              variant="caption"
              numberOfLines={1}
              style={{ color: isDark ? '#fda4af' : palette.rose[700], fontWeight: '700', fontSize: 11 }}
            >
              Due
            </Text>
          </View>
        )
        break
      case 'due':
        bg = isDark ? 'rgba(99,102,241,0.12)' : '#eef2ff'
        borderColor = isDark ? 'rgba(99,102,241,0.45)' : '#c7d2fe'
        titleColor = isDark ? palette.indigo[300] : palette.indigo[800]
        statusBadge = (
          <View style={styles.cellBadge}>
            <View style={[styles.cellDot, { backgroundColor: palette.indigo[500] }]} />
            <Text
              variant="caption"
              numberOfLines={1}
              style={{ color: isDark ? palette.indigo[300] : palette.indigo[700], fontWeight: '700', fontSize: 11 }}
            >
              Current
            </Text>
          </View>
        )
        break
      case 'upcoming':
        bg = isDark ? 'rgba(255,255,255,0.02)' : '#f8fafc'
        borderColor = isDark ? 'rgba(255,255,255,0.06)' : palette.slate[200]
        titleColor = colors.mutedForeground
        statusBadge = (
          <View style={styles.cellBadge}>
            <Text variant="caption" tone="muted" numberOfLines={1} style={{ fontWeight: '600', fontSize: 10 }}>
              Advance
            </Text>
          </View>
        )
        break
      case 'exempt':
      case 'not_enrolled':
      default:
        bg = isDark ? 'rgba(255,255,255,0.01)' : colors.muted
        borderColor = 'transparent'
        titleColor = colors.mutedForeground
        statusBadge = <Text variant="small" tone="muted" style={{ fontWeight: '600', fontSize: 12 }}>—</Text>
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
      {/* Sleek Top Header */}
      <Reveal delay={0}>
        <View style={styles.headRow}>
          <Text variant="title" style={{ fontWeight: '800', fontSize: 22 }}>
            Fee Status
          </Text>
          {dues.totalDuePaise > 0 ? (
            <Button
              title="Pay Fees"
              size="sm"
              onPress={() => setPayChooserVisible(true)}
              icon={<CreditCard size={14} color={palette.white} />}
              style={styles.pillButton}
            />
          ) : (
            <Button
              title="Pay Advance"
              size="sm"
              variant="outline"
              onPress={() => setPayChooserVisible(true)}
              icon={<Wallet size={14} color={colors.foreground} />}
              style={styles.pillButton}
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
          {/* Outstanding Balance Hero Card */}
          <Reveal delay={40}>
            {dues.totalDuePaise > 0 ? (
              <View
                style={[
                  styles.heroBanner,
                  shadow.card,
                  {
                    backgroundColor: isDark ? 'rgba(244,63,94,0.08)' : '#fff1f2',
                    borderColor: isDark ? 'rgba(244,63,94,0.3)' : '#fecdd3',
                  },
                ]}
              >
                <View style={styles.heroTopRow}>
                  <View
                    style={[
                      styles.bannerTag,
                      { backgroundColor: isDark ? 'rgba(244,63,94,0.2)' : '#ffe4e6' },
                    ]}
                  >
                    <View style={[styles.cellDot, { backgroundColor: palette.rose[600] }]} />
                    <Text style={[styles.bannerTagText, { color: isDark ? '#fda4af' : palette.rose[700] }]}>
                      {dues.unpaidMonths.length} {dues.unpaidMonths.length === 1 ? 'Month' : 'Months'} Pending
                    </Text>
                  </View>
                </View>

                <View style={styles.heroMainRow}>
                  <View style={{ flex: 1 }}>
                    <Text variant="caption" tone="muted" style={{ fontWeight: '700', fontSize: 10, letterSpacing: 0.8 }}>
                      TOTAL OUTSTANDING
                    </Text>
                    <Text style={[styles.heroAmount, { color: isDark ? '#fda4af' : palette.rose[700] }]}>
                      {formatRupees(dues.totalDuePaise)}
                    </Text>
                  </View>
                  <Button
                    title="Pay Fees"
                    size="sm"
                    onPress={() => setPayChooserVisible(true)}
                    icon={<ArrowRight size={14} color={palette.white} />}
                    style={{ backgroundColor: palette.rose[600], borderRadius: radius.full, paddingHorizontal: 16 }}
                  />
                </View>
              </View>
            ) : (
              <View
                style={[
                  styles.heroBanner,
                  shadow.card,
                  {
                    backgroundColor: isDark ? 'rgba(16,185,129,0.08)' : '#f0fdf4',
                    borderColor: isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200],
                  },
                ]}
              >
                <View style={styles.heroTopRow}>
                  <View
                    style={[
                      styles.bannerTag,
                      { backgroundColor: isDark ? 'rgba(16,185,129,0.2)' : palette.emerald[100] },
                    ]}
                  >
                    <CheckCircle2 size={13} color={palette.emerald[600]} />
                    <Text style={[styles.bannerTagText, { color: isDark ? palette.emerald[300] : palette.emerald[700] }]}>
                      All Fees Cleared
                    </Text>
                  </View>
                </View>

                <View style={styles.heroMainRow}>
                  <View style={{ flex: 1 }}>
                    <Text variant="caption" tone="muted" style={{ fontWeight: '700', fontSize: 10, letterSpacing: 0.8 }}>
                      BALANCE DUE
                    </Text>
                    <Text style={[styles.heroAmount, { color: isDark ? palette.emerald[300] : palette.emerald[700] }]}>
                      ₹0
                    </Text>
                  </View>
                  <Button
                    title="Pay Advance"
                    size="sm"
                    variant="outline"
                    onPress={() => setPayChooserVisible(true)}
                    style={{ borderRadius: radius.full, paddingHorizontal: 16 }}
                  />
                </View>
              </View>
            )}
          </Reveal>

          {/* Quick 3-Stat Overview (Clear, Distinct, No Repetition) */}
          <Reveal delay={80}>
            <View style={styles.tiles}>
              {/* Stat 1: Back Dues */}
              <Tap
                onPress={() => (dues.previousDuesPaise > 0 ? payBackDues() : toast.info('No past back dues pending.'))}
                style={[styles.tile, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}
              >
                <View style={styles.tileHeader}>
                  <Text variant="caption" tone="muted" style={{ fontSize: 11, fontWeight: '600' }}>Back Dues</Text>
                  <View style={[styles.tileIconCircle, { backgroundColor: isDark ? 'rgba(244,63,94,0.15)' : '#ffe4e6' }]}>
                    <History size={12} color={palette.rose[600]} />
                  </View>
                </View>
                <Text
                  variant="subheading"
                  style={{
                    color: dues.previousDuesPaise > 0 ? palette.rose[600] : palette.emerald[600],
                    fontWeight: '800',
                    fontSize: 16,
                    marginTop: 2,
                  }}
                  numberOfLines={1}
                >
                  {formatRupees(dues.previousDuesPaise)}
                </Text>
                <Text variant="caption" tone="muted" style={{ fontSize: 10 }}>
                  Past months
                </Text>
              </Tap>

              {/* Stat 2: Current Month */}
              <Tap
                onPress={() => {
                  if (dues.currentMonthState && dues.currentMonthState.canPay) {
                    payForMonthState(dues.currentMonthState)
                  } else if (dues.currentMonthState?.status === 'paid') {
                    toast.info('Current month fee is already paid.')
                  } else if (dues.currentMonthState?.status === 'verifying') {
                    toast.info('Payment submitted and currently awaiting verification.')
                  }
                }}
                style={[styles.tile, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}
              >
                <View style={styles.tileHeader}>
                  <Text variant="caption" tone="muted" style={{ fontSize: 11, fontWeight: '600' }}>
                    {MONTH_NAMES[new Date().getMonth()].slice(0, 3)} Fee
                  </Text>
                  <View style={[styles.tileIconCircle, { backgroundColor: isDark ? 'rgba(99,102,241,0.15)' : '#e0e7ff' }]}>
                    <Calendar size={12} color={palette.indigo[600]} />
                  </View>
                </View>
                <Text
                  variant="subheading"
                  style={{
                    color: dues.currentMonthState?.status === 'paid' ? palette.emerald[600] : palette.indigo[600],
                    fontWeight: '800',
                    fontSize: 16,
                    marginTop: 2,
                  }}
                  numberOfLines={1}
                >
                  {dues.currentMonthState?.status === 'paid'
                    ? 'Paid ✓'
                    : dues.currentMonthState?.status === 'verifying'
                    ? 'Review'
                    : formatRupees(dues.currentMonthDuePaise || dues.monthlyFeePaise)}
                </Text>
                <Text variant="caption" tone="muted" style={{ fontSize: 10 }}>
                  Current month
                </Text>
              </Tap>

              {/* Stat 3: Monthly Rate */}
              <View style={[styles.tile, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
                <View style={styles.tileHeader}>
                  <Text variant="caption" tone="muted" style={{ fontSize: 11, fontWeight: '600' }}>Monthly Fee</Text>
                  <View style={[styles.tileIconCircle, { backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100] }]}>
                    <Wallet size={12} color={colors.mutedForeground} />
                  </View>
                </View>
                <Text
                  variant="subheading"
                  style={{
                    color: colors.foreground,
                    fontWeight: '800',
                    fontSize: 16,
                    marginTop: 2,
                  }}
                  numberOfLines={1}
                >
                  {formatRupees(dues.monthlyFeePaise)}
                </Text>
                <Text variant="caption" tone="muted" style={{ fontSize: 10 }}>
                  Tuition rate
                </Text>
              </View>
            </View>
          </Reveal>

          {/* 12-Month Interactive Grid with Integrated Year Switcher */}
          <Reveal delay={120}>
            <Card>
              <View style={styles.trackerHeader}>
                <Text variant="label" style={{ fontWeight: '800', fontSize: 16 }}>
                  Fee Tracker
                </Text>

                {/* Integrated Year Pills */}
                <View style={styles.yearPills}>
                  {dues.availableYears.map((y) => {
                    const isSelected = String(y) === yearFilter
                    return (
                      <Pressable
                        key={y}
                        onPress={() => setYearFilter(String(y))}
                        style={[
                          styles.yearPill,
                          isSelected
                            ? { backgroundColor: colors.primary }
                            : { backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100] },
                        ]}
                        accessibilityRole="button"
                        accessibilityState={{ selected: isSelected }}
                      >
                        <Text
                          variant="caption"
                          style={{
                            fontWeight: isSelected ? '800' : '600',
                            color: isSelected ? palette.white : colors.mutedForeground,
                            fontSize: 12,
                          }}
                        >
                          {y}
                        </Text>
                      </Pressable>
                    )
                  })}
                </View>
              </View>

              {/* Minimal Clean Legend */}
              <View style={[styles.legendRow, { borderBottomColor: colors.border }]}>
                <View style={styles.legendItem}>
                  <View style={[styles.legendDot, { backgroundColor: palette.emerald[500] }]} />
                  <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>Paid</Text>
                </View>
                <View style={styles.legendItem}>
                  <View style={[styles.legendDot, { backgroundColor: palette.rose[500] }]} />
                  <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>Due</Text>
                </View>
                <View style={styles.legendItem}>
                  <View style={[styles.legendDot, { backgroundColor: palette.indigo[500] }]} />
                  <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>Current</Text>
                </View>
                <View style={styles.legendItem}>
                  <View style={[styles.legendDot, { backgroundColor: palette.slate[400] }]} />
                  <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>Advance</Text>
                </View>
              </View>

              {/* Month Grid */}
              <View style={{ gap: spacing.sm, marginTop: spacing.xs }}>
                {MONTH_ROWS.map((row, rIdx) => (
                  <View key={rIdx} style={styles.monthRow}>
                    {row.map((m) => monthCell(m))}
                  </View>
                ))}
              </View>
            </Card>
          </Reveal>

          {/* Payment History */}
          <Reveal delay={160}>
            <Card>
              <CardHeader title="Payment History & Receipts" right={<Badge label={`${filteredHistory.length} records`} />} />
              {filteredHistory.length === 0 ? (
                <EmptyState title={`No payment records for ${yearFilter}`} icon={<Receipt size={26} color={colors.mutedForeground} />} />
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
                              <Text variant="subheading" style={{ fontWeight: '800', color: palette.rose[600] }}>{formatRupees(p.amount)}</Text>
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
                          style={{ borderRadius: radius.full }}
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
                          style={{ backgroundColor: palette.amber[600], borderRadius: radius.full }}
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

      {/* Quick Pay Options Chooser Sheet (Modern & Non-Texty) */}
      <Sheet visible={payChooserVisible} onClose={() => setPayChooserVisible(false)} title="Choose Fee Period">
        <View style={{ gap: spacing.md, paddingTop: spacing.xs }}>
          {/* Option 1: Total Outstanding Dues (Bulk) */}
          {dues.unpaidMonths.length > 1 ? (
            <Tap
              onPress={payTotalOutstanding}
              style={[
                styles.payOptionCard,
                {
                  borderColor: isDark ? 'rgba(244,63,94,0.5)' : '#f43f5e',
                  backgroundColor: isDark ? 'rgba(244,63,94,0.12)' : '#fff1f2',
                },
              ]}
            >
              <View style={{ flex: 1, gap: 4 }}>
                <View style={styles.optionPill}>
                  <View style={[styles.cellDot, { backgroundColor: palette.rose[600] }]} />
                  <Text style={[styles.optionPillText, { color: isDark ? '#fda4af' : palette.rose[700] }]}>
                    All Outstanding ({dues.unpaidMonths.length} Months)
                  </Text>
                </View>
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 2 }}>
                  Clear Total Balance
                </Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 6 }}>
                <Text variant="heading" style={{ color: palette.rose[600], fontWeight: '800' }}>
                  {formatRupees(dues.totalDuePaise)}
                </Text>
                <Button
                  title="Pay All"
                  size="sm"
                  onPress={payTotalOutstanding}
                  icon={<ArrowRight size={13} color={palette.white} />}
                  style={{ backgroundColor: palette.rose[600], borderRadius: radius.full, paddingHorizontal: 14 }}
                />
              </View>
            </Tap>
          ) : null}

          {/* Option 2: Past Back Dues Only */}
          {dues.previousDuesPaise > 0 && dues.previousDuesPaise !== dues.totalDuePaise ? (
            <Tap
              onPress={payBackDues}
              style={[
                styles.payOptionCard,
                {
                  borderColor: isDark ? 'rgba(245,158,11,0.5)' : '#fde68a',
                  backgroundColor: isDark ? 'rgba(245,158,11,0.08)' : '#fffbeb',
                },
              ]}
            >
              <View style={{ flex: 1, gap: 4 }}>
                <View style={styles.optionPill}>
                  <View style={[styles.cellDot, { backgroundColor: palette.amber[600] }]} />
                  <Text style={[styles.optionPillText, { color: isDark ? palette.amber[300] : palette.amber[800] }]}>
                    Back Dues ({dues.unpaidMonths.filter((m) => m.status === 'overdue').length} Months)
                  </Text>
                </View>
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 2 }}>
                  Past Arrears Only
                </Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 6 }}>
                <Text variant="heading" style={{ color: palette.amber[600], fontWeight: '800' }}>
                  {formatRupees(dues.previousDuesPaise)}
                </Text>
                <Button
                  title="Pay Back Dues"
                  size="sm"
                  onPress={payBackDues}
                  icon={<ArrowRight size={13} color={palette.white} />}
                  style={{ backgroundColor: palette.amber[600], borderRadius: radius.full, paddingHorizontal: 14 }}
                />
              </View>
            </Tap>
          ) : null}

          {/* Option 3: Current Month */}
          {dues.currentMonthState && dues.currentMonthState.status === 'due' ? (
            <Tap
              onPress={() => dues.currentMonthState && payForMonthState(dues.currentMonthState)}
              style={[
                styles.payOptionCard,
                {
                  borderColor: isDark ? 'rgba(99,102,241,0.4)' : '#c7d2fe',
                  backgroundColor: isDark ? 'rgba(99,102,241,0.08)' : '#eef2ff',
                },
              ]}
            >
              <View style={{ flex: 1, gap: 4 }}>
                <View style={styles.optionPill}>
                  <View style={[styles.cellDot, { backgroundColor: palette.indigo[600] }]} />
                  <Text style={[styles.optionPillText, { color: isDark ? palette.indigo[300] : palette.indigo[700] }]}>
                    Current Month
                  </Text>
                </View>
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 2 }}>
                  {dues.currentMonthState.monthName} {dues.currentMonthState.year}
                </Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 6 }}>
                <Text variant="heading" style={{ color: palette.indigo[600], fontWeight: '800' }}>
                  {formatRupees(dues.currentMonthState.amountPaise)}
                </Text>
                <Button
                  title="Pay This Mo"
                  size="sm"
                  onPress={() => dues.currentMonthState && payForMonthState(dues.currentMonthState)}
                  style={{ backgroundColor: palette.indigo[600], borderRadius: radius.full, paddingHorizontal: 14 }}
                />
              </View>
            </Tap>
          ) : null}

          {/* Option 4: Oldest Single Due Month */}
          {dues.oldestUnpaidMonth && dues.oldestUnpaidMonth !== dues.currentMonthState && dues.unpaidMonths.length > 1 ? (
            <Tap
              onPress={() => dues.oldestUnpaidMonth && payForMonthState(dues.oldestUnpaidMonth)}
              style={[
                styles.payOptionCard,
                {
                  borderColor: colors.cardBorder,
                  backgroundColor: colors.card,
                },
              ]}
            >
              <View style={{ flex: 1, gap: 4 }}>
                <View style={styles.optionPill}>
                  <View style={[styles.cellDot, { backgroundColor: palette.slate[500] }]} />
                  <Text style={[styles.optionPillText, { color: colors.mutedForeground }]}>
                    Oldest Single Month
                  </Text>
                </View>
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 2 }}>
                  {dues.oldestUnpaidMonth.monthName} {dues.oldestUnpaidMonth.year}
                </Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 6 }}>
                <Text variant="heading" style={{ color: colors.foreground, fontWeight: '800' }}>
                  {formatRupees(dues.oldestUnpaidMonth.amountPaise)}
                </Text>
                <Button
                  title="Pay 1 Month"
                  size="sm"
                  variant="outline"
                  onPress={() => dues.oldestUnpaidMonth && payForMonthState(dues.oldestUnpaidMonth)}
                  style={{ borderRadius: radius.full, paddingHorizontal: 14 }}
                />
              </View>
            </Tap>
          ) : null}

          {/* Option 5: Next Month Advance */}
          {dues.nextMonthState && dues.nextMonthState.status !== 'paid' && dues.nextMonthState.status !== 'verifying' ? (
            <Tap
              onPress={() => dues.nextMonthState && payForMonthState(dues.nextMonthState)}
              style={[
                styles.payOptionCard,
                {
                  borderColor: colors.cardBorder,
                  backgroundColor: colors.card,
                },
              ]}
            >
              <View style={{ flex: 1, gap: 4 }}>
                <View style={styles.optionPill}>
                  <View style={[styles.cellDot, { backgroundColor: palette.slate[500] }]} />
                  <Text style={[styles.optionPillText, { color: colors.mutedForeground }]}>
                    Advance Payment
                  </Text>
                </View>
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 2 }}>
                  {dues.nextMonthState.monthName} {dues.nextMonthState.year}
                </Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 6 }}>
                <Text variant="heading" style={{ fontWeight: '800' }}>
                  {formatRupees(dues.nextMonthState.amountPaise)}
                </Text>
                <Button
                  title="Pay Advance"
                  size="sm"
                  variant="outline"
                  onPress={() => dues.nextMonthState && payForMonthState(dues.nextMonthState)}
                  style={{ borderRadius: radius.full, paddingHorizontal: 14 }}
                />
              </View>
            </Tap>
          ) : null}
        </View>
      </Sheet>

      {/* Payment Confirmation Modal with Official Brand Logos */}
      <PaymentConfirmationModal
        visible={!!payTarget}
        paymentId={payTarget?.paymentId ?? null}
        studentId={uid}
        month={payTarget?.month}
        year={payTarget?.year}
        monthsList={payTarget?.monthsList}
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
  headRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.md,
  },
  pillButton: {
    borderRadius: radius.full,
    paddingHorizontal: 14,
  },
  heroBanner: {
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: spacing.xs,
  },
  heroTopRow: {
    flexDirection: 'row',
    alignItems: 'center',
  },
  bannerTag: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radius.full,
  },
  bannerTagText: {
    fontWeight: '700',
    fontSize: 11,
    letterSpacing: 0.3,
  },
  heroMainRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingTop: 2,
  },
  heroAmount: {
    fontSize: 26,
    fontWeight: '900',
    letterSpacing: -0.5,
  },
  tiles: {
    flexDirection: 'row',
    gap: spacing.sm,
  },
  tile: {
    flex: 1,
    padding: spacing.md,
    borderRadius: radius.lg,
    borderWidth: 1,
    gap: 2,
  },
  tileHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  tileIconCircle: {
    width: 24,
    height: 24,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
  },
  trackerHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: spacing.xs,
    paddingTop: spacing.xs,
    paddingBottom: spacing.sm,
  },
  yearPills: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
  },
  yearPill: {
    paddingHorizontal: 11,
    paddingVertical: 5,
    borderRadius: radius.full,
  },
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
    minHeight: 68,
    borderRadius: radius.md,
    borderWidth: 1.5,
    alignItems: 'center',
    justifyContent: 'center',
    paddingVertical: spacing.xs,
    paddingHorizontal: 2,
    gap: 4,
  },
  monthNameText: {
    fontWeight: '800',
    letterSpacing: 0.5,
    fontSize: 12,
  },
  cellBadge: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 3,
  },
  cellDot: {
    width: 6,
    height: 6,
    borderRadius: 3,
  },
  legendRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-around',
    paddingHorizontal: spacing.xs,
    paddingBottom: spacing.sm,
    marginBottom: spacing.xs,
    borderBottomWidth: StyleSheet.hairlineWidth,
  },
  legendItem: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  legendDot: {
    width: 7,
    height: 7,
    borderRadius: 4,
  },
  histRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    paddingVertical: spacing.md,
  },
  payOptionCard: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1.5,
    gap: spacing.md,
  },
  optionPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  optionPillText: {
    fontWeight: '700',
    fontSize: 11,
    letterSpacing: 0.2,
  },
})
