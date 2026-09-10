import React, { useEffect, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import * as Clipboard from 'expo-clipboard'
import { Copy } from 'lucide-react-native'
import { Button, DateField, Input, Sheet, Text, useToast } from '../ui'
import { radius, spacing, useTheme } from '../../theme'
import { api, ApiError } from '../../lib/api'
import { UPI_CONFIG } from '../../lib/upi-payment'
import { formatDateISO } from '../../lib/date-utils'

type Props = {
  visible: boolean
  paymentId: string | null
  paymentLabel: string
  dueAmountPaise: number
  studentLabel?: string
  onClose: () => void
  onOpenGPayAgain: () => void
  /** Called after POST /api/payments/attempt succeeds. */
  onSaved: () => void
}

const hhmm = (d: Date) => `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`

/** Port of web PaymentConfirmationModal + handleSubmitPaidDetails (student/parent payments). */
export function PaymentConfirmationModal({ visible, paymentId, paymentLabel, dueAmountPaise, studentLabel, onClose, onOpenGPayAgain, onSaved }: Props) {
  const { colors } = useTheme()
  const toast = useToast()
  const [transactionId, setTransactionId] = useState('')
  const [paidAmount, setPaidAmount] = useState('')
  const [paidDate, setPaidDate] = useState('')
  const [paidTime, setPaidTime] = useState('')
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    if (!visible) return
    const now = new Date()
    setTransactionId('')
    setPaidAmount((dueAmountPaise / 100).toFixed(2))
    setPaidDate(formatDateISO(now))
    setPaidTime(hhmm(now))
  }, [visible, dueAmountPaise])

  const copyUpi = async () => {
    await Clipboard.setStringAsync(UPI_CONFIG.merchantId)
    toast.success('UPI ID copied to clipboard!')
  }

  const submit = async () => {
    if (!paymentId) return
    const txn = transactionId.trim()
    if (!txn) { toast.error('Please enter transaction ID / UTR'); return }
    const rupees = Number(paidAmount)
    if (!Number.isFinite(rupees) || rupees <= 0) { toast.error('Please enter a valid paid amount'); return }
    if (!paidDate || !paidTime) { toast.error('Please select paid date and time'); return }
    const paidAt = new Date(`${paidDate}T${paidTime}:00`)
    if (Number.isNaN(paidAt.getTime())) { toast.error('Invalid paid date and time'); return }
    setSaving(true)
    try {
      await api('/api/payments/attempt', { method: 'POST', body: { paymentId, transactionId: txn, amountPaid: Math.round(rupees * 100), paidAt: paidAt.toISOString() } })
      toast.success('Payment details saved. Status updated to Paid.')
      onClose()
      onSaved()
    } catch (e) {
      toast.error(e instanceof ApiError ? e.message : 'Failed to save payment details')
    } finally {
      setSaving(false)
    }
  }

  return (
    <Sheet visible={visible} onClose={saving ? () => {} : onClose} title="Submit Payment Details">
      <View style={[styles.box, { borderColor: colors.border, backgroundColor: colors.muted }]}>
        <Text variant="label">{paymentLabel}</Text>
        {studentLabel ? <Text variant="small" tone="muted">Student: {studentLabel}</Text> : null}
        <Text variant="small" tone="muted">Due Amount: ₹{(dueAmountPaise / 100).toLocaleString('en-IN')}</Text>
      </View>
      <View style={[styles.box, styles.upiRow, { borderColor: `${colors.primary}44`, backgroundColor: `${colors.primary}12` }]}>
        <View style={{ flex: 1 }}>
          <Text variant="small" tone="muted">Tuition UPI ID</Text>
          <Text variant="label" style={{ fontFamily: 'monospace' }}>{UPI_CONFIG.merchantId}</Text>
        </View>
        <Button title="Copy UPI" size="sm" variant="outline" onPress={copyUpi} icon={<Copy size={14} color={colors.foreground} />} />
      </View>
      <Input label="Transaction ID / UTR" placeholder="Enter UTR from GPay" value={transactionId} onChangeText={setTransactionId} editable={!saving} autoCapitalize="characters" />
      <Input label="Amount Paid (₹)" keyboardType="decimal-pad" value={paidAmount} onChangeText={setPaidAmount} editable={!saving} />
      <Text variant="label">Paid On</Text>
      <View style={{ flexDirection: 'row', gap: spacing.sm }}>
        <View style={{ flex: 1 }}><DateField value={paidDate} onChange={setPaidDate} mode="date" maximumDate={new Date()} disabled={saving} /></View>
        <View style={{ flex: 1 }}><DateField value={paidTime} onChange={setPaidTime} mode="time" disabled={saving} /></View>
      </View>
      <View style={{ gap: spacing.sm, marginTop: spacing.sm }}>
        <Button title="Open GPay Again" variant="outline" onPress={onOpenGPayAgain} disabled={saving} />
        <View style={{ flexDirection: 'row', gap: spacing.sm }}>
          <Button title="Cancel" variant="outline" onPress={onClose} disabled={saving} style={{ flex: 1 }} />
          <Button title={saving ? 'Saving...' : 'I Have Paid'} onPress={submit} loading={saving} style={{ flex: 1 }} />
        </View>
      </View>
    </Sheet>
  )
}

const styles = StyleSheet.create({
  box: { padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: 2 },
  upiRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
})
