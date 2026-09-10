import React, { useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { AlertTriangle, Calendar, CheckCircle, Clock, CreditCard, Wallet } from 'lucide-react-native'
import { Badge, Button, EmptyState, ErrorState, LoadingState, Screen, SkeletonList, StatGrid, StatTile, Text, useToast } from '../../components/ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRupees, MONTH_NAMES } from '../../lib/date-utils'
import { isPaidLikePaymentStatus, isPendingPaymentStatus } from '../../lib/payment-status'
import { buildGPayDeepLink, openUpiLink } from '../../lib/upi-payment'
import { PaymentConfirmationModal } from '../../components/payments/PaymentConfirmationModal'
import { ReceiptSheet, type ReceiptData } from '../../components/payments/ReceiptSheet'
import { useLinkedStudents } from './hooks/useLinkedStudents'
import { StudentSelector } from './components/StudentSelector'
import { NoStudentsLinked, ReadOnlyNotice } from './components/ReadOnlyNotice'
import type { ParentTabProps } from '../../navigation/types'
import type { Payment } from '../../types/database'

async function loadPayments(studentId: string) {
  const { data, error } = await supabase.from('payments').select('*').eq('student_id', studentId).order('created_at', { ascending: false })
  if (error) throw error
  return { key: studentId, payments: (data ?? []) as Payment[] }
}

const titleOf = (p: Payment) => p.description || (p.month && p.year ? `Fee for ${MONTH_NAMES[p.month - 1]} ${p.year}` : 'Tuition Fee')
const noteOf = (p: Payment) => (p.month ? `Fee payment - ${p.month}/${p.year || ''}` : `Fee payment - ${p.description || 'SVR Tuition'}`)
const isOverdue = (p: Payment) => !!p.due_date && new Date(p.due_date).getTime() < Date.now() && isPendingPaymentStatus(p.status)
const dmy = (d: string) => new Date(d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })

export default function PaymentsScreen(_: ParentTabProps<'ParentPayments'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const ls = useLinkedStudents()
  const sid = ls.selectedId
  const q = useAsyncData(() => loadPayments(sid!), { cacheKey: `parent-payments:${ls.uid}:${sid}`, deps: [sid], enabled: !!sid })
  const payments = q.data?.key === sid ? q.data.payments : null
  const [confirmFor, setConfirmFor] = useState<Payment | null>(null)
  const [receipt, setReceipt] = useState<ReceiptData | null>(null)
  const refresh = async () => { await Promise.all([ls.refresh(), q.refresh()]) }

  const pending = (payments ?? []).filter((p) => isPendingPaymentStatus(p.status))
  const completed = (payments ?? []).filter((p) => isPaidLikePaymentStatus(p.status))
  const totalPending = pending.reduce((a, p) => a + p.amount, 0)
  const totalPaid = completed.reduce((a, p) => a + p.amount, 0)
  const overdueCount = pending.filter(isOverdue).length

  const payNow = async (p: Payment) => {
    setConfirmFor(p)
    toast.info('Opening UPI app for payment. Submit UTR details here after completion.')
    const ok = await openUpiLink(buildGPayDeepLink({ amountRupees: p.amount / 100, transactionNote: noteOf(p) }))
    if (!ok) toast.info('Please pay using the UPI details below and enter the transaction UTR number.')
  }
  const showReceipt = (p: Payment) => {
    try {
      setReceipt({
        receiptNumber: `SVR-${p.id.slice(0, 8).toUpperCase()}`, institutionName: 'SVR Tuition', studentName: ls.selected?.full_name || 'Student', studentEmail: ls.selected?.email, payerName: 'Parent / Guardian',
        amountPaise: p.amount, currency: p.currency, paymentStatus: p.status, paymentMethod: p.payment_method || 'upi', transactionId: p.transaction_id, description: p.description, month: p.month, year: p.year, createdAt: p.created_at, paidAt: p.paid_at,
      })
    } catch {
      toast.error('Could not display receipt. Please try again.')
    }
  }

  const body = () => {
    if (!payments) return q.error ? <ErrorState error={q.error} onRetry={q.refetch} /> : <SkeletonList count={3} lines={2} />
    return (
      <>
        {pending.length > 0 ? (
          <View style={{ gap: spacing.sm }}>
            <View style={styles.sectionHead}><Clock size={18} color={palette.amber[500]} /><Text variant="heading">Pending Payments</Text></View>
            {pending.map((p) => {
              const overdue = isOverdue(p)
              const c = overdue ? palette.red[500] : palette.amber[500]
              return (
                <View key={p.id} style={[styles.row, { backgroundColor: isDark ? `${c}1f` : `${c}14`, borderColor: `${c}4d` }]}>
                  <View style={{ flex: 1 }}>
                    <Text variant="label">{titleOf(p)}</Text>
                    {p.due_date ? (
                      <View style={styles.meta}><Calendar size={14} color={colors.mutedForeground} /><Text variant="small" style={{ color: overdue ? palette.red[500] : colors.mutedForeground }}>Due: {dmy(p.due_date)}{overdue ? ' (Overdue)' : ''}</Text></View>
                    ) : null}
                  </View>
                  <View style={{ alignItems: 'flex-end', gap: 6 }}>
                    <Text variant="heading" style={{ color: c }}>{formatRupees(p.amount)}</Text>
                    <Button title="Pay Now" size="sm" variant="outline" onPress={() => payNow(p)} icon={<Wallet size={14} color={colors.foreground} />} />
                    {overdue ? <Badge label="Overdue" tone="destructive" icon={<AlertTriangle size={12} color={palette.red[500]} />} /> : null}
                  </View>
                </View>
              )
            })}
          </View>
        ) : null}
        <View style={{ gap: spacing.sm }}>
          <View style={styles.sectionHead}><CheckCircle size={18} color={palette.green[500]} /><Text variant="heading">Payment History</Text></View>
          {completed.length ? completed.map((p) => (
            <View key={p.id} style={[styles.row, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
              <View style={{ flex: 1 }}>
                <Text variant="label">{titleOf(p)}</Text>
                {p.paid_at ? <View style={styles.meta}><Calendar size={14} color={colors.mutedForeground} /><Text variant="small" tone="muted">Paid on {dmy(p.paid_at)}</Text></View> : null}
              </View>
              <View style={{ alignItems: 'flex-end', gap: 6 }}>
                <Text variant="heading" style={{ color: palette.green[500] }}>{formatRupees(p.amount)}</Text>
                <Badge label="Paid" tone="success" icon={<CheckCircle size={12} color={palette.emerald[600]} />} />
                <Button title="Download Receipt" size="sm" variant="outline" onPress={() => showReceipt(p)} />
              </View>
            </View>
          )) : <EmptyState title="No payment history available" icon={<CreditCard size={26} color={colors.mutedForeground} />} />}
        </View>
        <ReadOnlyNotice text="You can pay via GPay and submit UTR details here. Contact the tuition center for billing support." />
      </>
    )
  }

  return (
    <Screen refreshing={ls.refreshing || q.refreshing} onRefresh={refresh}>
      <View style={styles.head}>
        <View style={[styles.iconTile, { backgroundColor: 'rgba(245,158,11,0.15)' }]}><CreditCard size={24} color={palette.amber[500]} /></View>
        <View style={{ flex: 1 }}>
          <Text variant="title">Payment History</Text>
          <Text variant="caption" tone="muted">View fee payments and pending dues</Text>
        </View>
      </View>
      <StudentSelector students={ls.students} value={ls.selectedId} onChange={ls.select} />
      {ls.loading && !ls.students.length ? <LoadingState /> : ls.error && !ls.students.length ? <ErrorState error={ls.error} onRetry={ls.refetch} /> : !sid ? <NoStudentsLinked /> : (
        <>
          <StatGrid>
            <StatTile label="Total Paid" value={formatRupees(totalPaid)} sub={`${completed.length} payments`} color={palette.green[500]} icon={<CheckCircle size={20} color={palette.green[500]} />} style={{ flexBasis: '100%' }} />
            <StatTile label="Pending" value={formatRupees(totalPending)} sub={`${pending.length} payments`} color={palette.amber[500]} icon={<Clock size={20} color={palette.amber[500]} />} />
            <StatTile label="Overdue" value={overdueCount} sub="payments overdue" color={palette.red[500]} icon={<AlertTriangle size={20} color={palette.red[500]} />} />
          </StatGrid>
          {body()}
        </>
      )}
      <PaymentConfirmationModal
        visible={!!confirmFor}
        paymentId={confirmFor?.id ?? null}
        paymentLabel={confirmFor ? titleOf(confirmFor) : 'Tuition Fee'}
        dueAmountPaise={confirmFor?.amount ?? 0}
        studentLabel={ls.selected?.full_name || 'Student'}
        onClose={() => setConfirmFor(null)}
        onOpenGPayAgain={() => confirmFor && openUpiLink(buildGPayDeepLink({ amountRupees: confirmFor.amount / 100, transactionNote: noteOf(confirmFor) }))}
        onSaved={q.refetch}
      />
      <ReceiptSheet receipt={receipt} visible={!!receipt} onClose={() => setReceipt(null)} />
    </Screen>
  )
}

const styles = StyleSheet.create({
  head: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  iconTile: { width: 44, height: 44, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  sectionHead: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, marginTop: spacing.sm },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 6, marginTop: 4 },
})
