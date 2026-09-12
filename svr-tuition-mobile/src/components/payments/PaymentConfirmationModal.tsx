import React, { useEffect, useMemo, useState } from 'react'
import { Image, StyleSheet, View } from 'react-native'
import * as Clipboard from 'expo-clipboard'
import QRCode from 'react-native-qrcode-svg'
import {
  AlertTriangle,
  Camera,
  CheckCircle2,
  Copy,
  CreditCard,
  ImageIcon,
  MessageCircle,
  QrCode,
  RefreshCw,
  Smartphone,
  Sparkles,
  Trash2,
  Wallet,
} from 'lucide-react-native'
import { Badge, Button, DateField, IconButton, Input, Segmented, Sheet, Tap, Text, useToast } from '../ui'
import { palette, radius, spacing, useTheme } from '../../theme'
import { api, ApiError } from '../../lib/api'
import { supabase } from '../../lib/supabase'
import {
  buildGenericUpiLink,
  buildGPayDeepLink,
  buildPaytmDeepLink,
  buildPhonePeDeepLink,
  DEFAULT_UPI_ACCOUNTS,
  openUpiLink,
  UPI_CONFIG,
  UPI_CONFIG_SETTING_KEY,
  type UpiAccount,
} from '../../lib/upi-payment'
import { formatDateISO } from '../../lib/date-utils'
import { pickImage, uploadFile, UploadCancelledError } from '../../lib/upload'
import { openWhatsApp } from '../../lib/whatsapp'
import type { PickedFile } from '../../lib/file-validation'

type Props = {
  visible: boolean
  paymentId: string | null
  studentId?: string
  month?: number
  year?: number
  paymentLabel: string
  dueAmountPaise: number
  studentLabel?: string
  onClose: () => void
  onOpenGPayAgain?: () => void
  /** Called after payment submission succeeds. */
  onSaved: () => void
}

type PayTab = 'apps' | 'qr' | 'details'

const hhmm = (d: Date) => `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`

const TROUBLE_REASONS = [
  { key: 'Bank Server Busy', label: '⚡ Bank Server Busy' },
  { key: 'Scanner Not Working', label: '🚫 Scanner Failed' },
  { key: 'Payment Declined', label: '⚠️ Payment Declined' },
  { key: 'Daily Limit Reached', label: '📉 Limit Reached' },
]

export function PaymentConfirmationModal({
  visible,
  paymentId,
  studentId,
  month,
  year,
  paymentLabel,
  dueAmountPaise,
  studentLabel,
  onClose,
  onSaved,
}: Props) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const [activeTab, setActiveTab] = useState<PayTab>('apps')
  const [transactionId, setTransactionId] = useState('')
  const [paidAmount, setPaidAmount] = useState('')
  const [paidDate, setPaidDate] = useState('')
  const [paidTime, setPaidTime] = useState('')
  const [saving, setSaving] = useState(false)
  const [uploadingProof, setUploadingProof] = useState(false)
  const [proofFile, setProofFile] = useState<PickedFile | null>(null)
  const [proofUrl, setProofUrl] = useState<string | null>(null)
  const [accounts, setAccounts] = useState<UpiAccount[]>(DEFAULT_UPI_ACCOUNTS)
  const [activeAccountIndex, setActiveAccountIndex] = useState(0)
  const [troubleReason, setTroubleReason] = useState<string | null>(null)

  const rupees = dueAmountPaise > 0 ? dueAmountPaise / 100 : 0

  useEffect(() => {
    // Load accounts from chat_settings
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
          setAccounts(val.accounts)
        }
      } catch {
        // use default fallback
      }
    }
    load()
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    if (!visible) return
    const now = new Date()
    setTransactionId('')
    setPaidAmount(rupees.toFixed(2))
    setPaidDate(formatDateISO(now))
    setPaidTime(hhmm(now))
    setProofFile(null)
    setProofUrl(null)
    setActiveTab('apps')
    setActiveAccountIndex(0)
    setTroubleReason(null)
  }, [visible, rupees])

  const activeAccount = accounts[activeAccountIndex] || accounts[0] || DEFAULT_UPI_ACCOUNTS[0]

  const upiUri = useMemo(() => {
    return buildGenericUpiLink(
      {
        amountRupees: rupees,
        transactionNote: `${paymentLabel} - ${studentLabel || 'SVR Tuition'}`.slice(0, 50),
      },
      activeAccount
    )
  }, [rupees, paymentLabel, studentLabel, activeAccount])

  const copyUpi = async () => {
    await Clipboard.setStringAsync(activeAccount.upiId)
    toast.success(`UPI ID copied (${activeAccount.upiId})`)
  }

  const copyPhone = async () => {
    await Clipboard.setStringAsync(activeAccount.phone)
    toast.success(`Phone number copied (${activeAccount.phone})`)
  }

  const handleLaunchApp = async (type: 'gpay' | 'phonepe' | 'paytm' | 'generic') => {
    const note = `${paymentLabel} - ${studentLabel || 'SVR Tuition'}`.slice(0, 50)
    let url = upiUri
    if (type === 'gpay') url = buildGPayDeepLink({ amountRupees: rupees, transactionNote: note }, activeAccount)
    else if (type === 'phonepe') url = buildPhonePeDeepLink({ amountRupees: rupees, transactionNote: note }, activeAccount)
    else if (type === 'paytm') url = buildPaytmDeepLink({ amountRupees: rupees, transactionNote: note }, activeAccount)

    const ok = await openUpiLink(url)
    if (!ok) toast.error('Could not open this app. Try another app or scan the QR code.')
  }

  const handleSelectTroubleReason = (reason: string) => {
    setTroubleReason(reason)
    if (accounts.length > 1) {
      const nextIndex = (activeAccountIndex + 1) % accounts.length
      setActiveAccountIndex(nextIndex)
      const nextAcc = accounts[nextIndex]
      toast.info(`Switched to ${nextAcc.label} (${nextAcc.upiId})`)
    } else {
      toast.info('Issue noted. Please try scanning the QR code directly.')
    }
  }

  const handlePickProof = async () => {
    try {
      const file = await pickImage('library')
      if (!file) return
      setProofFile(file)
      setUploadingProof(true)
      const upload = await uploadFile(file, 'payment_proof', `payments/${paymentId || 'proof'}`)
      setProofUrl(upload.url)
      toast.success('Payment receipt attached!')
    } catch (e) {
      if (!(e instanceof UploadCancelledError)) {
        toast.error('Could not upload receipt image. You can still enter the UTR number.')
      }
      setProofFile(null)
      setProofUrl(null)
    } finally {
      setUploadingProof(false)
    }
  }

  const handleShareWhatsApp = async () => {
    const period = paymentLabel || 'Tuition Fee'
    const student = studentLabel || 'Student'
    const utrText = transactionId.trim() ? `\nTransaction UTR: ${transactionId.trim()}` : ''
    const text = `Hi SVR Tuition, I have paid the fee of ₹${rupees} for ${student} (${period}) to ${activeAccount.upiId}.${utrText}\nPlease verify and clear the bill. Thank you!`
    const ok = await openWhatsApp(activeAccount.phone, text)
    if (!ok) toast.error('Could not open WhatsApp on this device.')
  }

  const submit = async () => {
    const txn = transactionId.trim()
    if (!txn && !proofUrl) {
      toast.error('Please enter the 12-digit UTR number or attach a payment screenshot.')
      return
    }
    const enteredRupees = Number(paidAmount)
    if (!Number.isFinite(enteredRupees) || enteredRupees <= 0) {
      toast.error('Please enter a valid paid amount.')
      return
    }
    if (!paidDate || !paidTime) {
      toast.error('Please select paid date and time.')
      return
    }
    const paidAt = new Date(`${paidDate}T${paidTime}:00`)
    if (Number.isNaN(paidAt.getTime())) {
      toast.error('Invalid paid date and time.')
      return
    }

    setSaving(true)
    try {
      const notesParts = [
        `Paid on ${paidDate} at ${paidTime}`,
        `[UPI: ${activeAccount.upiId}]`,
      ]
      if (troubleReason) {
        notesParts.push(`[Reason: ${troubleReason}]`)
      }
      const finalTxn = txn ? `${txn}${activeAccountIndex > 0 ? ' (Backup UPI)' : ''}` : `UPI-${activeAccount.id.toUpperCase()}`
      const amountPaise = Math.round(enteredRupees * 100)

      if (paymentId) {
        let apiSuccess = false
        try {
          await api('/api/payments/attempt', {
            method: 'POST',
            body: {
              paymentId,
              transactionId: finalTxn,
              amountPaid: amountPaise,
              paidAt: paidAt.toISOString(),
              proofUrl: proofUrl || undefined,
            },
          })
          apiSuccess = true
        } catch {
          // If API route is unreachable or fails, fall back to Supabase RPC
        }

        if (!apiSuccess && studentId && month && year) {
          const { error: rpcErr } = await (supabase.rpc as any)('submit_student_payment', {
            p_student_id: studentId,
            p_month: month,
            p_year: year,
            p_amount: amountPaise,
            p_transaction_id: finalTxn,
            p_proof_url: proofUrl || null,
            p_paid_at: paidAt.toISOString(),
            p_notes: notesParts.join(' • '),
          })
          if (rpcErr) throw rpcErr
        }
      } else if (studentId && month && year) {
        // Direct payment attempt for a month without an existing row
        const { error: rpcErr } = await (supabase.rpc as any)('submit_student_payment', {
          p_student_id: studentId,
          p_month: month,
          p_year: year,
          p_amount: amountPaise,
          p_transaction_id: finalTxn,
          p_proof_url: proofUrl || null,
          p_paid_at: paidAt.toISOString(),
          p_notes: notesParts.join(' • '),
        })
        if (rpcErr) throw rpcErr
      } else {
        toast.error('Unable to match fee period. Please select a month to pay.')
        return
      }

      toast.success('Payment submitted! Awaiting tutor/admin verification.')
      onClose()
      onSaved()
    } catch (e) {
      toast.error(e instanceof ApiError ? e.message : e instanceof Error ? e.message : 'Failed to save payment details')
    } finally {
      setSaving(false)
    }
  }

  return (
    <Sheet visible={visible} onClose={saving || uploadingProof ? () => {} : onClose} title="Pay Tuition Fee">
      {/* Hero Card */}
      <View style={[styles.heroCard, { backgroundColor: isDark ? 'rgba(30, 41, 59, 0.7)' : '#f8fafc', borderColor: colors.border }]}>
        <View style={styles.rowBetween}>
          <View style={{ flex: 1 }}>
            <Text variant="label" numberOfLines={1}>{paymentLabel}</Text>
            {studentLabel ? <Text variant="small" tone="muted">Student: {studentLabel}</Text> : null}
          </View>
          <Badge label="0% Fee · Direct UPI" tone="success" icon={<Sparkles size={11} color={palette.emerald[600]} />} />
        </View>
        <Text variant="display" style={{ color: palette.emerald[600], marginTop: 4 }}>
          ₹{rupees.toLocaleString('en-IN')}
        </Text>
      </View>

      {/* Account Switcher (Primary / Backup UPI) */}
      {accounts.length > 1 ? (
        <View style={styles.accountSwitcherWrap}>
          <Text variant="caption" tone="muted" style={{ fontWeight: '600' }}>
            RECEIVING UPI ACCOUNT:
          </Text>
          <View style={styles.accountChipsRow}>
            {accounts.map((acc, idx) => {
              const isSelected = activeAccountIndex === idx
              return (
                <Tap
                  key={acc.id || idx}
                  onPress={() => {
                    setActiveAccountIndex(idx)
                    setTroubleReason(null)
                  }}
                  style={[
                    styles.accountChip,
                    {
                      borderColor: isSelected ? palette.blue[600] : colors.border,
                      backgroundColor: isSelected ? `${palette.blue[600]}15` : colors.surface,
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
                    {isSelected ? '✓ ' : ''}{acc.label}
                  </Text>
                </Tap>
              )
            })}
          </View>
        </View>
      ) : null}

      {/* Mode Selector */}
      <Segmented<PayTab>
        value={activeTab}
        onChange={setActiveTab}
        options={[
          { value: 'apps', label: '1-Tap Apps' },
          { value: 'qr', label: 'Scan QR' },
          { value: 'details', label: 'UPI / Phone' },
        ]}
      />

      {/* Tab 1: 1-Tap Apps */}
      {activeTab === 'apps' ? (
        <View style={styles.appsGrid}>
          <Text variant="caption" tone="muted">
            Tap your preferred UPI app to open it with the exact fee amount prefilled:
          </Text>
          <View style={styles.gridRow}>
            <Tap onPress={() => handleLaunchApp('gpay')} style={[styles.appTile, { borderColor: colors.border, backgroundColor: colors.surface }]}>
              <View style={[styles.appIcon, { backgroundColor: '#4285F418' }]}>
                <Wallet size={20} color="#4285F4" />
              </View>
              <Text variant="label" style={{ fontSize: 13 }}>Google Pay</Text>
            </Tap>
            <Tap onPress={() => handleLaunchApp('phonepe')} style={[styles.appTile, { borderColor: colors.border, backgroundColor: colors.surface }]}>
              <View style={[styles.appIcon, { backgroundColor: '#5f259f18' }]}>
                <Smartphone size={20} color="#5f259f" />
              </View>
              <Text variant="label" style={{ fontSize: 13 }}>PhonePe</Text>
            </Tap>
          </View>
          <View style={styles.gridRow}>
            <Tap onPress={() => handleLaunchApp('paytm')} style={[styles.appTile, { borderColor: colors.border, backgroundColor: colors.surface }]}>
              <View style={[styles.appIcon, { backgroundColor: '#00b9f118' }]}>
                <CreditCard size={20} color="#00b9f1" />
              </View>
              <Text variant="label" style={{ fontSize: 13 }}>Paytm</Text>
            </Tap>
            <Tap onPress={() => handleLaunchApp('generic')} style={[styles.appTile, { borderColor: colors.border, backgroundColor: colors.surface }]}>
              <View style={[styles.appIcon, { backgroundColor: `${palette.teal[500]}18` }]}>
                <QrCode size={20} color={palette.teal[600]} />
              </View>
              <Text variant="label" style={{ fontSize: 13 }}>Other UPI App</Text>
            </Tap>
          </View>
        </View>
      ) : null}

      {/* Tab 2: Dynamic QR Code */}
      {activeTab === 'qr' ? (
        <View style={styles.qrContainer}>
          <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>
            Point any phone camera or GPay / PhonePe / Paytm / BHIM app at this QR code:
          </Text>
          <View style={[styles.qrWrapper, { borderColor: colors.border }]}>
            <QRCode
              value={upiUri}
              size={180}
              color="#0f172a"
              backgroundColor="#ffffff"
            />
          </View>
          <View style={styles.qrFooter}>
            <Text variant="label" style={{ textAlign: 'center', color: palette.emerald[600] }}>
              ₹{rupees.toLocaleString('en-IN')} prefilled
            </Text>
            <Text variant="small" tone="muted" style={{ textAlign: 'center' }}>
              Payee: {activeAccount.merchantName} ({activeAccount.upiId})
            </Text>
            <Text variant="caption" tone="muted" style={{ textAlign: 'center', fontStyle: 'italic' }}>
              QR Code: {activeAccount.label}
            </Text>
          </View>
        </View>
      ) : null}

      {/* Tab 3: UPI & Phone Details */}
      {activeTab === 'details' ? (
        <View style={{ gap: spacing.sm }}>
          <Text variant="caption" tone="muted">
            You can pay directly by searching either the mobile number or UPI ID in any UPI app:
          </Text>
          <View style={[styles.detailBox, { borderColor: colors.border, backgroundColor: colors.surface }]}>
            <View style={{ flex: 1 }}>
              <Text variant="small" tone="muted">GPay / PhonePe Mobile Number</Text>
              <Text variant="subheading" style={{ fontWeight: '700', fontFamily: 'monospace' }}>
                {activeAccount.phone}
              </Text>
            </View>
            <Button title="Copy" size="sm" variant="outline" onPress={copyPhone} icon={<Copy size={14} color={colors.foreground} />} />
          </View>
          <View style={[styles.detailBox, { borderColor: colors.border, backgroundColor: colors.surface }]}>
            <View style={{ flex: 1 }}>
              <Text variant="small" tone="muted">Tuition UPI ID (VPA)</Text>
              <Text variant="subheading" style={{ fontWeight: '700', fontFamily: 'monospace' }}>
                {activeAccount.upiId}
              </Text>
            </View>
            <Button title="Copy" size="sm" variant="outline" onPress={copyUpi} icon={<Copy size={14} color={colors.foreground} />} />
          </View>
        </View>
      ) : null}

      {/* Troubleshooting Fallback Assistant */}
      <View style={[styles.troubleCard, { backgroundColor: isDark ? 'rgba(245,158,11,0.08)' : palette.amber[50], borderColor: palette.amber[200] }]}>
        <View style={styles.rowBetween}>
          <View style={{ flex: 1 }}>
            <Text variant="label" style={{ color: palette.amber[800], fontWeight: '700' }}>
              Facing payment issues or scanner busy?
            </Text>
            <Text variant="caption" style={{ color: palette.amber[700] }}>
              Tap a reason below to instantly switch to our Backup UPI ID & QR:
            </Text>
          </View>
          {troubleReason ? (
            <Badge label={troubleReason} tone="warning" />
          ) : null}
        </View>

        <View style={styles.reasonChipsRow}>
          {TROUBLE_REASONS.map((r) => (
            <Tap
              key={r.key}
              onPress={() => handleSelectTroubleReason(r.key)}
              style={[
                styles.reasonChip,
                {
                  borderColor: troubleReason === r.key ? palette.amber[600] : palette.amber[300],
                  backgroundColor: troubleReason === r.key ? palette.amber[600] : '#ffffffcc',
                },
              ]}
            >
              <Text
                variant="caption"
                style={{
                  color: troubleReason === r.key ? palette.white : palette.amber[900],
                  fontWeight: '600',
                }}
              >
                {r.label}
              </Text>
            </Tap>
          ))}
        </View>

        {activeAccountIndex > 0 ? (
          <View style={styles.backupActiveBanner}>
            <CheckCircle2 size={14} color={palette.emerald[600]} />
            <Text variant="caption" style={{ color: palette.emerald[700], fontWeight: '600', flex: 1 }}>
              Switched to {activeAccount.label} ({activeAccount.upiId}). Scan or launch apps above.
            </Text>
          </View>
        ) : null}
      </View>

      {/* Proof & Verification Section */}
      <View style={[styles.proofSection, { borderTopColor: colors.border }]}>
        <Text variant="subheading" style={{ fontWeight: '700' }}>
          Confirm Payment
        </Text>
        <Text variant="caption" tone="muted">
          Attach a payment screenshot or enter the 12-digit UTR from your bank app.
        </Text>

        {/* Screenshot Uploader */}
        {proofFile && proofUrl ? (
          <View style={[styles.proofPreview, { borderColor: palette.emerald[500], backgroundColor: isDark ? 'rgba(16,185,129,0.1)' : palette.emerald[50] }]}>
            <Image source={{ uri: proofFile.uri }} style={styles.proofThumb} />
            <View style={{ flex: 1 }}>
              <Text variant="label" numberOfLines={1} style={{ color: palette.emerald[700] }}>
                Receipt Attached
              </Text>
              <Text variant="small" tone="muted" numberOfLines={1}>{proofFile.name}</Text>
            </View>
            <IconButton label="Remove screenshot" onPress={() => { setProofFile(null); setProofUrl(null) }} size={36}>
              <Trash2 size={16} color={colors.destructive} />
            </IconButton>
          </View>
        ) : (
          <Button
            title={uploadingProof ? 'Uploading Receipt...' : 'Attach Payment Screenshot'}
            variant="outline"
            onPress={handlePickProof}
            loading={uploadingProof}
            disabled={uploadingProof || saving}
            icon={<Camera size={16} color={colors.foreground} />}
          />
        )}

        <Input
          label="Transaction ID / UTR"
          placeholder="Enter 12-digit UTR (Optional if screenshot attached)"
          value={transactionId}
          onChangeText={setTransactionId}
          editable={!saving && !uploadingProof}
          autoCapitalize="characters"
        />

        <View style={{ flexDirection: 'row', gap: spacing.sm }}>
          <View style={{ flex: 1 }}>
            <DateField value={paidDate} onChange={setPaidDate} mode="date" maximumDate={new Date()} disabled={saving} />
          </View>
          <View style={{ flex: 1 }}>
            <DateField value={paidTime} onChange={setPaidTime} mode="time" disabled={saving} />
          </View>
        </View>

        <View style={{ gap: spacing.sm, marginTop: spacing.sm }}>
          <View style={{ flexDirection: 'row', gap: spacing.sm }}>
            <Button title="Cancel" variant="outline" onPress={onClose} disabled={saving || uploadingProof} style={{ flex: 1 }} />
            <Button
              title={saving ? 'Verifying...' : 'I Have Paid'}
              onPress={submit}
              loading={saving}
              disabled={saving || uploadingProof}
              icon={<CheckCircle2 size={16} color={palette.white} />}
              style={{ flex: 2, backgroundColor: palette.emerald[600] }}
            />
          </View>
          <Button
            title="Send Receipt via WhatsApp to Tuition"
            variant="ghost"
            size="sm"
            onPress={handleShareWhatsApp}
            disabled={saving}
            icon={<MessageCircle size={15} color={palette.green[600]} />}
          />
        </View>
      </View>
    </Sheet>
  )
}

const styles = StyleSheet.create({
  heroCard: { padding: spacing.md, borderRadius: radius.xl, borderWidth: 1, gap: 2 },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  appsGrid: { gap: spacing.sm },
  gridRow: { flexDirection: 'row', gap: spacing.sm },
  appTile: { flex: 1, flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  appIcon: { width: 36, height: 36, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  qrContainer: { alignItems: 'center', gap: spacing.sm },
  qrWrapper: { padding: spacing.md, backgroundColor: '#ffffff', borderRadius: radius.xl, borderWidth: 1, alignItems: 'center', justifyContent: 'center' },
  qrFooter: { alignItems: 'center', gap: 2 },
  detailBox: { flexDirection: 'row', alignItems: 'center', padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: spacing.md },
  proofSection: { marginTop: spacing.md, paddingTop: spacing.md, borderTopWidth: StyleSheet.hairlineWidth, gap: spacing.sm },
  proofPreview: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderRadius: radius.lg, borderWidth: 1 },
  proofThumb: { width: 44, height: 44, borderRadius: radius.md },
  accountSwitcherWrap: { gap: 4 },
  accountChipsRow: { flexDirection: 'row', gap: spacing.xs, flexWrap: 'wrap' },
  accountChip: { paddingHorizontal: spacing.sm, paddingVertical: 6, borderRadius: radius.full, borderWidth: 1 },
  troubleCard: { padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: spacing.sm },
  troubleHeader: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  reasonChipsRow: { flexDirection: 'row', gap: spacing.xs, flexWrap: 'wrap' },
  reasonChip: { paddingHorizontal: spacing.sm, paddingVertical: 5, borderRadius: radius.full, borderWidth: 1 },
  backupActiveBanner: { flexDirection: 'row', alignItems: 'center', gap: 6, backgroundColor: '#10b98115', padding: spacing.xs, borderRadius: radius.sm },
})
