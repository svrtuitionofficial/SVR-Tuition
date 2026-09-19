import React, { useEffect, useMemo, useState } from 'react'
import { getPendingUpi } from '../../lib/upi-payment'
import { StyleSheet, View } from 'react-native'
import {
  AlertTriangle,
  Calendar,
  CheckCircle,
  Clock,
  CreditCard,
  Receipt,
  Wallet,
} from 'lucide-react-native'
import {
  Badge,
  Button,
  Card,
  CardHeader,
  EmptyState,
  ErrorState,
  LoadingState,
  Screen,
  SkeletonList,
  StatGrid,
  StatTile,
  Sheet,
  Tap,
  Text,
  useToast,
} from '../../components/ui'
import { palette, radius, shadow, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRupees, MONTH_NAMES } from '../../lib/date-utils'
import { isPaidLikePaymentStatus, normalizePaymentStatus } from '../../lib/payment-status'
import { PaymentConfirmationModal } from '../../components/payments/PaymentConfirmationModal'
import { ReceiptSheet, type ReceiptData } from '../../components/payments/ReceiptSheet'
import { computeStudentDues, type MonthDueState } from '../../lib/tuition-dues'
import { useLinkedStudents } from './hooks/useLinkedStudents'
import { StudentSelector } from './components/StudentSelector'
import { NoStudentsLinked, ReadOnlyNotice } from './components/ReadOnlyNotice'
import type { ParentTabProps } from '../../navigation/types'
import type { Payment } from '../../types/database'

async function loadPayments(studentId: string) {
  const { data, error } = await supabase
    .from('payments')
    .select('*')
    .eq('student_id', studentId)
    .order('created_at', { ascending: false })
  if (error) throw error
  return { key: studentId, payments: (data ?? []) as Payment[] }
}

const titleOf = (p: Payment) =>
  p.description || (p.month && p.year ? `Fee for ${MONTH_NAMES[p.month - 1]} ${p.year}` : 'Tuition Fee')
const dmy = (d: string) =>
  new Date(d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })

type PayTarget = {
  paymentId?: string | null
  month?: number | null
  year?: number | null
  monthsList?: { month: number; year: number; amountPaise: number }[]
  amountPaise: number
  label: string
}

export default function PaymentsScreen(_: ParentTabProps<'ParentPayments'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const ls = useLinkedStudents()
  const sid = ls.selectedId
  const q = useAsyncData(() => loadPayments(sid!), {
    cacheKey: `parent-payments:${ls.uid}:${sid}`,
    deps: [sid],
    enabled: !!sid,
  })
  const payments = q.data?.key === sid ? q.data.payments : []
  const currentYear = new Date().getFullYear()

  const [payTarget, setPayTarget] = useState<PayTarget | null>(null)
  // Reopen a UPI payment interrupted by Android killing the app while the UPI app was in front.
  useEffect(() => {
    let active = true
    getPendingUpi(sid).then((p) => { if (active && p) setPayTarget(p.target) })
    return () => { active = false }
  }, [sid])
  const [payChooserVisible, setPayChooserVisible] = useState(false)
  const [receipt, setReceipt] = useState<ReceiptData | null>(null)

  const refresh = async () => {
    await Promise.all([ls.refresh(), q.refresh()])
  }

  const selectedStudent = ls.selected
  const dues = useMemo(() => {
    return computeStudentDues(selectedStudent?.created_at, payments, currentYear)
  }, [selectedStudent?.created_at, payments, currentYear])

  const completed = useMemo(() => {
    return payments.filter((p) => isPaidLikePaymentStatus(p.status))
  }, [payments])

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

  const showReceipt = (p: Payment) => {
    try {
      setReceipt({
        receiptNumber: `SVR-${p.id.slice(0, 8).toUpperCase()}`,
        institutionName: 'SVR Tuition',
        studentName: selectedStudent?.full_name || 'Student',
        studentEmail: selectedStudent?.email,
        payerName: 'Parent / Guardian',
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
    } catch {
      toast.error('Could not display receipt. Please try again.')
    }
  }

  const body = () => {
    if (!q.data && q.loading) return <SkeletonList count={3} lines={2} />
    if (q.error) return <ErrorState error={q.error} onRetry={q.refetch} />

    return (
      <>
        {/* Outstanding Dues Section */}
        {dues.totalDuePaise > 0 ? (
          <View style={{ gap: spacing.sm, marginTop: spacing.sm }}>
            <View style={[styles.sectionHead, { justifyContent: 'space-between', flexWrap: 'wrap', gap: spacing.xs }]}>
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.sm }}>
                <Clock size={18} color={palette.red[500]} />
                <Text variant="heading" style={{ color: palette.red[600] }}>
                  Pending Tuition Dues ({formatRupees(dues.totalDuePaise)})
                </Text>
              </View>
              {dues.unpaidMonths.length > 1 ? (
                <Button
                  title={`Pay All (${formatRupees(dues.totalDuePaise)})`}
                  size="sm"
                  onPress={payTotalOutstanding}
                  icon={<Wallet size={13} color={palette.white} />}
                  style={{ backgroundColor: palette.red[600], borderRadius: radius.full, paddingHorizontal: 12 }}
                />
              ) : null}
            </View>

            {dues.unpaidMonths.map((m) => {
              const isPast = m.status === 'overdue'
              const c = isPast ? palette.red[500] : palette.indigo[500]
              return (
                <View
                  key={`${m.year}-${m.month}`}
                  style={[styles.row, { backgroundColor: isDark ? `${c}1f` : `${c}14`, borderColor: `${c}4d` }]}
                >
                  <View style={{ flex: 1 }}>
                    <Text variant="label">
                      {m.monthName} {m.year} Fee
                    </Text>
                    <View style={styles.meta}>
                      <Calendar size={14} color={colors.mutedForeground} />
                      <Text variant="small" style={{ color: isPast ? palette.red[500] : colors.mutedForeground }}>
                        {isPast ? 'Past Due' : 'Current Month Fee'}
                      </Text>
                    </View>
                  </View>
                  <View style={{ alignItems: 'flex-end', gap: 6 }}>
                    <Text variant="heading" style={{ color: c }}>
                      {formatRupees(m.amountPaise)}
                    </Text>
                    <Button
                      title="Pay Now"
                      size="sm"
                      onPress={() => payForMonthState(m)}
                      icon={<Wallet size={14} color={palette.white} />}
                      style={{ backgroundColor: isPast ? palette.red[600] : palette.indigo[600] }}
                    />
                    {isPast ? (
                      <Badge label="Past Due" tone="destructive" icon={<AlertTriangle size={12} color={palette.red[500]} />} />
                    ) : null}
                  </View>
                </View>
              )
            })}
          </View>
        ) : (
          <View
            style={[
              styles.row,
              {
                backgroundColor: isDark ? 'rgba(16,185,129,0.12)' : palette.emerald[50],
                borderColor: palette.emerald[300],
                marginTop: spacing.sm,
              },
            ]}
          >
            <CheckCircle size={22} color={palette.emerald[600]} />
            <View style={{ flex: 1 }}>
              <Text variant="label" style={{ color: palette.emerald[700], fontWeight: '700' }}>
                All Dues Cleared
              </Text>
              <Text variant="small" tone="muted">
                Tuition fees are completely paid up to date. You can pay upcoming months in advance.
              </Text>
            </View>
            <Button title="Pay Advance" size="sm" variant="outline" onPress={() => setPayChooserVisible(true)} />
          </View>
        )}

        {/* Payment History */}
        <View style={{ gap: spacing.sm, marginTop: spacing.md }}>
          <View style={styles.sectionHead}>
            <CheckCircle size={18} color={palette.green[500]} />
            <Text variant="heading">Payment History & Receipts</Text>
          </View>
          {completed.length ? (
            completed.map((p) => (
              <View
                key={p.id}
                style={[styles.row, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}
              >
                <View style={{ flex: 1 }}>
                  <Text variant="label">{titleOf(p)}</Text>
                  {p.paid_at ? (
                    <View style={styles.meta}>
                      <Calendar size={14} color={colors.mutedForeground} />
                      <Text variant="small" tone="muted">
                        Paid on {dmy(p.paid_at)}
                      </Text>
                    </View>
                  ) : null}
                </View>
                <View style={{ alignItems: 'flex-end', gap: 6 }}>
                  <Badge label="Fee Cleared ✓" tone="success" icon={<CheckCircle size={12} color={palette.emerald[600]} />} />
                  <Button title="Receipt" size="sm" variant="outline" onPress={() => showReceipt(p)} />
                </View>
              </View>
            ))
          ) : (
            <EmptyState title="No past payment records" icon={<CreditCard size={26} color={colors.mutedForeground} />} />
          )}
        </View>
        <ReadOnlyNotice text="Tuition fees can be paid securely via UPI (GPay, PhonePe, Paytm, or QR) with instant receipt generation." />
      </>
    )
  }

  return (
    <Screen refreshing={ls.refreshing || q.refreshing} onRefresh={refresh}>
      <View style={styles.head}>
        <View style={[styles.iconTile, { backgroundColor: 'rgba(245,158,11,0.15)' }]}>
          <CreditCard size={24} color={palette.amber[500]} />
        </View>
        <View style={{ flex: 1 }}>
          <Text variant="title">Student Fee Status</Text>
          <Text variant="caption" tone="muted">
            Track monthly tuition dues, receipts, and pay anytime
          </Text>
        </View>
        {sid ? (
          <Button
            title={dues.totalDuePaise > 0 ? 'Pay Fees' : 'Pay Advance'}
            size="sm"
            onPress={() => setPayChooserVisible(true)}
            icon={<Wallet size={14} color={palette.white} />}
            style={{ borderRadius: radius.full, paddingHorizontal: 16 }}
          />
        ) : null}
      </View>

      <StudentSelector students={ls.students} value={ls.selectedId} onChange={ls.select} />

      {ls.loading && !ls.students.length ? (
        <LoadingState />
      ) : ls.error && !ls.students.length ? (
        <ErrorState error={ls.error} onRetry={ls.refetch} />
      ) : !sid ? (
        <NoStudentsLinked />
      ) : (
        <>
          <StatGrid>
            <StatTile
              label="Tuition Status"
              value={dues.totalDuePaise > 0 ? 'Fee Due' : 'All Cleared ✓'}
              sub={dues.totalDuePaise > 0 ? `${dues.unpaidMonths.length} month(s) pending` : 'Up to date'}
              color={dues.totalDuePaise > 0 ? palette.red[500] : palette.green[500]}
              icon={dues.totalDuePaise > 0 ? <AlertTriangle size={20} color={palette.red[500]} /> : <CheckCircle size={20} color={palette.green[500]} />}
              style={{ flexBasis: '100%' }}
            />
            <StatTile
              label="Outstanding Due"
              value={dues.totalDuePaise > 0 ? formatRupees(dues.totalDuePaise) : '₹0 Due'}
              sub={dues.totalDuePaise > 0 ? 'Clear previous dues' : 'Zero arrears'}
              color={dues.totalDuePaise > 0 ? palette.red[500] : palette.green[500]}
              icon={<Clock size={20} color={dues.totalDuePaise > 0 ? palette.red[500] : palette.green[500]} />}
            />
            <StatTile
              label={`${MONTH_NAMES[new Date().getMonth()]} Fee`}
              value={
                dues.currentMonthState?.status === 'paid'
                  ? 'Paid ✓'
                  : dues.currentMonthState?.status === 'verifying'
                  ? 'Review'
                  : formatRupees(dues.currentMonthDuePaise || dues.monthlyFeePaise)
              }
              sub={dues.currentMonthState?.status === 'paid' ? 'Current month clear' : 'Current month fee'}
              color={dues.currentMonthState?.status === 'paid' ? palette.green[500] : palette.indigo[500]}
              icon={<Calendar size={20} color={dues.currentMonthState?.status === 'paid' ? palette.green[500] : palette.indigo[500]} />}
            />
          </StatGrid>
          {body()}
        </>
      )}

      {/* Choose Month to Pay Sheet */}
      <Sheet visible={payChooserVisible} onClose={() => setPayChooserVisible(false)} title="Select Tuition Period">
        <View style={{ gap: spacing.md }}>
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
                <Badge label={`All Outstanding (${dues.unpaidMonths.length} Months)`} tone="destructive" />
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 2 }}>
                  Clear Total Balance
                </Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 6 }}>
                <Text variant="heading" style={{ color: palette.red[600], fontWeight: '800' }}>
                  {formatRupees(dues.totalDuePaise)}
                </Text>
                <Button
                  title="Pay All"
                  size="sm"
                  onPress={payTotalOutstanding}
                  icon={<Wallet size={13} color={palette.white} />}
                  style={{ backgroundColor: palette.red[600], borderRadius: radius.full, paddingHorizontal: 14 }}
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
                <Badge label={`Back Dues (${dues.unpaidMonths.filter((m) => m.status === 'overdue').length} Months)`} tone="warning" />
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
                  icon={<Wallet size={13} color={palette.white} />}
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
                { borderColor: palette.indigo[400], backgroundColor: isDark ? 'rgba(99,102,241,0.1)' : palette.indigo[50] },
              ]}
            >
              <View style={{ flex: 1 }}>
                <Badge label="Current Month" tone="neutral" />
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 4 }}>
                  {dues.currentMonthState.monthName} {dues.currentMonthState.year}
                </Text>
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

          {/* Option 4: Oldest Unpaid Single Month */}
          {dues.oldestUnpaidMonth && dues.oldestUnpaidMonth !== dues.currentMonthState && dues.unpaidMonths.length > 1 ? (
            <Tap
              onPress={() => dues.oldestUnpaidMonth && payForMonthState(dues.oldestUnpaidMonth)}
              style={[styles.payOptionCard, { borderColor: colors.border, backgroundColor: colors.card }]}
            >
              <View style={{ flex: 1 }}>
                <Badge label="Oldest Single Month" tone="destructive" />
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 4 }}>
                  {dues.oldestUnpaidMonth.monthName} {dues.oldestUnpaidMonth.year}
                </Text>
              </View>
              <View style={{ alignItems: 'flex-end', gap: 4 }}>
                <Text variant="heading" style={{ fontWeight: '800' }}>
                  {formatRupees(dues.oldestUnpaidMonth.amountPaise)}
                </Text>
                <Button
                  title="Pay 1 Month"
                  size="sm"
                  variant="outline"
                  onPress={() => dues.oldestUnpaidMonth && payForMonthState(dues.oldestUnpaidMonth)}
                />
              </View>
            </Tap>
          ) : null}

          {/* Option 5: Next Month Advance */}
          {dues.nextMonthState && dues.nextMonthState.status !== 'paid' && dues.nextMonthState.status !== 'verifying' ? (
            <Tap
              onPress={() => dues.nextMonthState && payForMonthState(dues.nextMonthState)}
              style={[styles.payOptionCard, { borderColor: colors.border, backgroundColor: colors.card }]}
            >
              <View style={{ flex: 1 }}>
                <Badge label="Advance Payment" tone="neutral" />
                <Text variant="heading" style={{ fontWeight: '800', marginTop: 4 }}>
                  {dues.nextMonthState.monthName} {dues.nextMonthState.year}
                </Text>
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
        </View>
      </Sheet>

      <PaymentConfirmationModal
        visible={!!payTarget}
        paymentId={payTarget?.paymentId ?? null}
        studentId={sid ?? undefined}
        month={payTarget?.month}
        year={payTarget?.year}
        monthsList={payTarget?.monthsList}
        paymentLabel={payTarget?.label ?? 'Tuition Fee'}
        dueAmountPaise={payTarget?.amountPaise ?? 0}
        studentLabel={selectedStudent?.full_name || 'Student'}
        onClose={() => setPayTarget(null)}
        onSaved={q.refetch}
      />

      <ReceiptSheet receipt={receipt} visible={!!receipt} onClose={() => setReceipt(null)} />
    </Screen>
  )
}

const styles = StyleSheet.create({
  head: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, flexWrap: 'wrap' },
  iconTile: { width: 44, height: 44, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  sectionHead: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, marginTop: spacing.sm },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 6, marginTop: 4 },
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
