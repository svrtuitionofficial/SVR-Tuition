import React from 'react'
import { StyleSheet, View } from 'react-native'
import { AlertCircle, CheckCircle2, Clock, Receipt, Share2 } from 'lucide-react-native'
import { Button, Sheet, Text } from '../ui'
import { palette, radius, spacing, useTheme } from '../../theme'
import { shareText } from '../../lib/share'

/** Port of web src/lib/receipt.ts (pure formatting) */
export interface ReceiptData {
  receiptNumber: string
  institutionName: string
  studentName: string
  studentEmail?: string
  payerName?: string
  amountPaise: number
  currency?: string
  paymentStatus: string
  paymentMethod?: string | null
  transactionId?: string | null
  description?: string | null
  month?: number | null
  year?: number | null
  createdAt: string
  paidAt?: string | null
}

export function formatAmount(amountPaise: number): string {
  return `INR ${(amountPaise / 100).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
}

export function formatReceiptDate(dateValue?: string | null): string {
  if (!dateValue) return 'N/A'
  try {
    const d = new Date(dateValue)
    if (Number.isNaN(d.getTime())) return 'N/A'
    return d.toLocaleString('en-IN', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })
  } catch {
    return 'N/A'
  }
}

export function getBillingPeriod(month?: number | null, year?: number | null): string {
  if (!month || !year) return 'General Fee'
  return `${new Date(year, month - 1, 1).toLocaleString('en-IN', { month: 'long' })} ${year}`
}

/** The 9-line text the web "Copy details" action builds — used for Share. */
export function buildReceiptText(r: ReceiptData): string {
  return [
    `${r.institutionName || 'SVR Tuition'} - Payment Receipt`,
    `Receipt No: ${r.receiptNumber}`,
    `Student: ${r.studentName}`,
    `Amount: ${formatAmount(r.amountPaise)}`,
    `Status: ${r.paymentStatus.toUpperCase()}`,
    `Billing Period: ${getBillingPeriod(r.month, r.year)}`,
    `Payment Method: ${(r.paymentMethod ?? 'upi').toUpperCase()}`,
    `Transaction ID: ${r.transactionId ?? 'N/A'}`,
    `Date: ${formatReceiptDate(r.paidAt ?? r.createdAt)}`,
  ].join('\n')
}

export function ReceiptSheet({ receipt, visible, onClose }: { receipt: ReceiptData | null; visible: boolean; onClose: () => void }) {
  const { colors, isDark } = useTheme()
  if (!receipt) return null
  const isPaid = ['paid', 'completed', 'success'].includes(receipt.paymentStatus.toLowerCase())
  const Field = ({ label, value, mono, wide }: { label: string; value: string; mono?: boolean; wide?: boolean }) => (
    <View style={[styles.field, { borderColor: colors.cardBorder, backgroundColor: colors.surface }, wide && { flexBasis: '100%' }]}>
      <Text variant="small" tone="muted" style={styles.label}>{label}</Text>
      <Text variant="caption" style={mono && { fontFamily: 'monospace', fontSize: 12 }}>{value}</Text>
    </View>
  )
  return (
    <Sheet visible={visible} onClose={onClose} footer={<Button title="Share" fullWidth style={{ flex: 1 }} onPress={() => shareText(buildReceiptText(receipt), `Receipt ${receipt.receiptNumber}`)} icon={<Share2 size={16} color={palette.white} />} />}>
      <View style={[styles.banner, { backgroundColor: palette.indigo[600] }]}>
        <View style={styles.bannerRow}>
          <View style={styles.bannerIcon}><Receipt size={22} color={palette.white} /></View>
          <View style={{ flex: 1 }}>
            <Text variant="heading" tone="inverse">{receipt.institutionName || 'SVR Tuition'}</Text>
            <Text variant="small" style={{ color: 'rgba(255,255,255,0.8)' }}>Official Payment Receipt</Text>
          </View>
          <View style={[styles.status, { backgroundColor: isPaid ? 'rgba(16,185,129,0.25)' : 'rgba(245,158,11,0.25)' }]}>
            {isPaid ? <CheckCircle2 size={14} color={palette.emerald[200]} /> : <Clock size={14} color={palette.amber[200]} />}
            <Text variant="small" style={{ color: isPaid ? palette.emerald[200] : palette.amber[200], textTransform: 'uppercase', letterSpacing: 0.6 }}>{receipt.paymentStatus}</Text>
          </View>
        </View>
      </View>
      <View style={[styles.amount, { borderColor: colors.cardBorder, backgroundColor: colors.muted }]}>
        <Text variant="small" tone="muted" style={styles.label}>Amount Paid</Text>
        <Text variant="display" tone="primary">{formatAmount(receipt.amountPaise)}</Text>
        {receipt.description ? <Text variant="caption" tone="muted">{receipt.description}</Text> : null}
      </View>
      <View style={styles.grid}>
        <Field label="Receipt Number" value={receipt.receiptNumber} mono />
        <Field label="Date & Time" value={formatReceiptDate(receipt.paidAt ?? receipt.createdAt)} />
        <Field label="Student Name" value={receipt.studentEmail ? `${receipt.studentName} (${receipt.studentEmail})` : receipt.studentName} />
        <Field label="Payer" value={receipt.payerName || receipt.studentName} />
        <Field label="Billing Period" value={getBillingPeriod(receipt.month, receipt.year)} />
        <Field label="Payment Method" value={(receipt.paymentMethod ?? 'upi').toUpperCase()} />
        <Field label="Transaction ID" value={receipt.transactionId ?? 'N/A'} mono wide />
      </View>
      <View style={[styles.note, { backgroundColor: isDark ? colors.muted : palette.slate[100] }]}>
        <AlertCircle size={16} color={colors.mutedForeground} />
        <Text variant="small" tone="muted" style={{ flex: 1, fontWeight: '400' }}>This is a system-generated receipt for the payment recorded above. Please keep it for your records.</Text>
      </View>
    </Sheet>
  )
}

const styles = StyleSheet.create({
  banner: { borderRadius: radius.lg, padding: spacing.lg },
  bannerRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  bannerIcon: { width: 44, height: 44, borderRadius: radius.md, backgroundColor: 'rgba(255,255,255,0.15)', alignItems: 'center', justifyContent: 'center' },
  status: { flexDirection: 'row', alignItems: 'center', gap: 4, paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full },
  amount: { alignItems: 'center', padding: spacing.lg, borderRadius: radius.lg, borderWidth: 1, gap: 2 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  field: { flexGrow: 1, flexBasis: '45%', padding: spacing.md, borderRadius: radius.md, borderWidth: 1, gap: 2 },
  label: { textTransform: 'uppercase', letterSpacing: 0.8, fontSize: 11 },
  note: { flexDirection: 'row', gap: spacing.sm, padding: spacing.md, borderRadius: radius.md },
})
