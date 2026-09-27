import React, { useEffect, useMemo, useState } from 'react'
import { Image, StyleSheet, View } from 'react-native'
import * as Clipboard from 'expo-clipboard'
import QRCode from 'react-native-qrcode-svg'
import {
  ArrowUpRight,
  Camera,
  Check,
  CheckCircle2,
  Copy,
  RefreshCw,
  Trash2,
  User,
} from 'lucide-react-native'
import { Button, DateField, IconButton, Input, Sheet, Tap, Text, useToast } from '../ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { api, ApiError } from '../../lib/api'
import { supabase } from '../../lib/supabase'
import {
  buildGenericUpiLink,
  buildGPayDeepLink,
  buildPaytmDeepLink,
  buildPhonePeDeepLink,
  DEFAULT_UPI_ACCOUNTS,
  clearPendingUpi,
  getPendingUpi,
  openUpiLink,
  savePendingUpi,
  UPI_CONFIG_SETTING_KEY,
  type UpiAccount,
} from '../../lib/upi-payment'
import { formatDateISO } from '../../lib/date-utils'
import { pickImage, uploadFile, UploadCancelledError } from '../../lib/upload'
import { openWhatsApp } from '../../lib/whatsapp'
import type { PickedFile } from '../../lib/file-validation'

/* =========================================================================
   AUTHENTIC BRAND LOGOS (Official Assets)
   ========================================================================= */
const GPAY_LOGO = require('../../../assets/logos/gpay.png')
const PHONEPE_LOGO = require('../../../assets/logos/phonepe.png')
const PAYTM_LOGO = require('../../../assets/logos/paytm.png')
const UPI_LOGO = require('../../../assets/logos/upi.png')
const WHATSAPP_LOGO = require('../../../assets/logos/whatsapp.png')

type Props = {
  visible: boolean
  paymentId: string | null
  studentId?: string
  month?: number | null
  year?: number | null
  monthsList?: { month: number; year: number; amountPaise: number }[]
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

export function PaymentConfirmationModal({
  visible,
  paymentId,
  studentId,
  month,
  year,
  monthsList,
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
  const [copiedField, setCopiedField] = useState<'upi' | 'phone' | null>(null)

  const rupees = dueAmountPaise > 0 ? dueAmountPaise / 100 : 0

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
        if (active && val?.accounts && val.accounts.length > 0) {
          setAccounts(val.accounts)
        }
      } catch {
        // use defaults
      }
    }
    if (visible) load()
    return () => {
      active = false
    }
  }, [visible])

  // Reset inputs when modal opens
  useEffect(() => {
    if (visible) {
      setPaidAmount(rupees > 0 ? String(rupees) : '')
      const now = new Date()
      setPaidDate(formatDateISO(now))
      setPaidTime(hhmm(now))
      setTransactionId('')
      setProofFile(null)
      setProofUrl(null)
      setActiveTab('apps')
      setActiveAccountIndex(0)
      setCopiedField(null)
      // Came back after Android killed the app while the UPI app was open: restore the same amount/account.
      let active = true
      getPendingUpi(studentId).then((p) => {
        if (!active || !p || p.target.label !== paymentLabel) return
        if (p.paidAmount) setPaidAmount(p.paidAmount)
        setActiveAccountIndex(p.accountIndex)
        toast.info('Finish your payment', 'Enter the UPI transaction ID (UTR) and submit.')
      })
      return () => { active = false }
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [visible, rupees])

  const close = () => {
    clearPendingUpi()
    onClose()
  }

  const activeAccount = accounts[activeAccountIndex] || DEFAULT_UPI_ACCOUNTS[0]

  const toggleAccount = () => {
    setActiveAccountIndex((prev) => (prev + 1) % accounts.length)
    toast.info(`Switched to ${accounts[(activeAccountIndex + 1) % accounts.length].label}`)
  }

  // Generate deep links with real amount
  const payRupees = useMemo(() => {
    const custom = parseFloat(paidAmount)
    return !Number.isNaN(custom) && custom > 0 ? custom : rupees
  }, [paidAmount, rupees])

  const note = `Fee - ${paymentLabel}`
  const gpayLink = useMemo(() => buildGPayDeepLink({ amountRupees: payRupees, transactionNote: note }, activeAccount), [activeAccount, payRupees, note])
  const phonepeLink = useMemo(() => buildPhonePeDeepLink({ amountRupees: payRupees, transactionNote: note }, activeAccount), [activeAccount, payRupees, note])
  const paytmLink = useMemo(() => buildPaytmDeepLink({ amountRupees: payRupees, transactionNote: note }, activeAccount), [activeAccount, payRupees, note])
  const genericUpiLink = useMemo(() => buildGenericUpiLink({ amountRupees: payRupees, transactionNote: note }, activeAccount), [activeAccount, payRupees, note])
  const upiUri = genericUpiLink

  const handleLaunchApp = async (app: 'gpay' | 'phonepe' | 'paytm' | 'generic') => {
    let url = genericUpiLink
    let name = 'UPI App'
    if (app === 'gpay') {
      url = gpayLink
      name = 'Google Pay'
    } else if (app === 'phonepe') {
      url = phonepeLink
      name = 'PhonePe'
    } else if (app === 'paytm') {
      url = paytmLink
      name = 'Paytm'
    }
    try {
      if (studentId) {
        await savePendingUpi({
          studentId,
          target: { paymentId, month, year, monthsList, amountPaise: dueAmountPaise, label: paymentLabel },
          paidAmount,
          accountIndex: activeAccountIndex,
        })
      }
      await openUpiLink(url)
    } catch {
      toast.error(`Could not launch ${name}. Please scan QR or copy UPI ID.`)
    }
  }

  const handleCopy = async (textToCopy: string, field: 'upi' | 'phone') => {
    await Clipboard.setStringAsync(textToCopy)
    setCopiedField(field)
    toast.success('Copied to clipboard')
    setTimeout(() => setCopiedField(null), 2000)
  }

  const copyUpi = () => handleCopy(activeAccount.upiId, 'upi')
  const copyPhone = () => handleCopy(activeAccount.phone, 'phone')

  const handleAttachProof = async (source: 'camera' | 'library') => {
    try {
      const file = await pickImage(source)
      if (!file) return
      setProofFile(file)
      setUploadingProof(true)
      // `<student_id>/...` is the payment-proofs path convention Storage RLS keys access on.
      const res = await uploadFile(file, 'payment_proof', studentId || 'general')
      setProofUrl(res.url)
      toast.success('Screenshot uploaded successfully')
    } catch (e) {
      if (e instanceof UploadCancelledError) return
      toast.error(e instanceof Error ? e.message : 'Could not upload screenshot')
    } finally {
      setUploadingProof(false)
    }
  }

  const handlePickProof = () => handleAttachProof('library')

  const handleShareWhatsApp = async () => {
    const period = paymentLabel || 'Tuition Fee'
    const student = studentLabel || 'Student'
    const utrText = transactionId.trim() ? `\nUTR: ${transactionId.trim()}` : ''
    const text = `Hi SVR Tuition, I have paid the tuition fee of ₹${payRupees} for ${student} (${period}) to ${activeAccount.upiId}.${utrText}\nPlease verify and clear the bill. Thank you!`
    const ok = await openWhatsApp(activeAccount.phone, text)
    if (!ok) toast.error('Could not open WhatsApp.')
  }

  const onConfirmPayment = async () => {
    const txn = transactionId.trim()
    const enteredRupees = parseFloat(paidAmount)
    if (Number.isNaN(enteredRupees) || enteredRupees <= 0) {
      toast.error('Please enter a valid payment amount.')
      return
    }

    setSaving(true)
    try {
      const paidAt = new Date(`${paidDate}T${paidTime || '12:00'}:00`)
      const notesParts = [
        `Via UPI to ${activeAccount.label} (${activeAccount.upiId})`,
        `Amount: INR ${enteredRupees.toLocaleString('en-IN')}`,
      ]
      if (txn) notesParts.push(`UTR: ${txn}`)

      const finalTxn = txn ? `${txn}${activeAccountIndex > 0 ? ' (Backup UPI)' : ''}` : `UPI-${activeAccount.id.toUpperCase()}`
      const amountPaise = Math.round(enteredRupees * 100)

      if (monthsList && monthsList.length > 0 && studentId) {
        // Multi-month or bulk dues payment: submit each month with the same transaction & proof
        let submittedAny = false
        const failedMonths: string[] = []
        for (const item of monthsList) {
          try {
            // supabase.rpc resolves with { error } instead of throwing: check it, or failures count as success.
            const { error: itemRpcErr } = await (supabase.rpc as any)('submit_student_payment', {
              p_student_id: studentId,
              p_month: item.month,
              p_year: item.year,
              p_amount: item.amountPaise,
              p_transaction_id: finalTxn,
              p_proof_url: proofUrl || null,
              p_paid_at: paidAt.toISOString(),
              p_notes: `${paymentLabel} • ${notesParts.join(' • ')}`,
            })
            if (itemRpcErr) throw itemRpcErr
            submittedAny = true
          } catch (itemErr) {
            console.warn(`[PaymentModal] submit failed for ${item.month}/${item.year}:`, itemErr)
            failedMonths.push(`${item.month}/${item.year}`)
          }
        }
        if (!submittedAny) {
          throw new Error('Failed to record fee submission')
        }
        if (failedMonths.length) {
          // Some months are recorded, some are not: say exactly which, instead of "Payment submitted!" for all.
          throw new Error(`Recorded ${monthsList.length - failedMonths.length} of ${monthsList.length} months. Not recorded: ${failedMonths.join(', ')}. Please submit those months again.`)
        }
      } else if (paymentId) {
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
          // fallback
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
        toast.error('Unable to match fee period.')
        return
      }

      toast.success('Payment submitted! Awaiting verification.')
      await clearPendingUpi()
      onClose()
      onSaved()
    } catch (e) {
      toast.error(e instanceof ApiError ? e.message : e instanceof Error ? e.message : 'Failed to save payment')
    } finally {
      setSaving(false)
    }
  }

  return (
    <Sheet visible={visible} onClose={saving || uploadingProof ? () => {} : close} title="Pay Tuition Fee">
      {/* Sleek Modern Header Card */}
      <View style={[styles.heroCard, { backgroundColor: isDark ? 'rgba(30, 41, 59, 0.7)' : '#ffffff', borderColor: isDark ? 'rgba(51, 65, 85, 0.7)' : '#e2e8f0' }]}>
        <View style={styles.heroRow}>
          <View style={{ flex: 1 }}>
            <Text variant="label" style={{ fontSize: 13, fontWeight: '700' }} numberOfLines={1}>
              {paymentLabel}
            </Text>
            {studentLabel ? (
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 4, marginTop: 2 }}>
                <User size={12} color={colors.mutedForeground} />
                <Text variant="caption" tone="muted">{studentLabel}</Text>
              </View>
            ) : null}
          </View>
          <View style={styles.amountWrap}>
            <Text style={[styles.amountText, { color: isDark ? palette.emerald[400] : palette.emerald[600] }]}>
              ₹{rupees.toLocaleString('en-IN')}
            </Text>
          </View>
        </View>

        {/* Minimalist Account Row */}
        <View style={[styles.accountBar, { borderTopColor: isDark ? 'rgba(51, 65, 85, 0.5)' : '#f1f5f9' }]}>
          <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>
            To: <Text variant="caption" style={{ fontWeight: '700', fontFamily: 'monospace' }}>{activeAccount.upiId}</Text>
          </Text>
          {accounts.length > 1 ? (
            <Tap onPress={toggleAccount} style={styles.accountSwitchPill}>
              <RefreshCw size={11} color={palette.blue[600]} />
              <Text variant="caption" style={{ color: palette.blue[600], fontWeight: '700', fontSize: 11 }}>
                Switch Account
              </Text>
            </Tap>
          ) : null}
        </View>
      </View>

      {/* Clean Mode Switcher */}
      <View style={[styles.tabBar, { backgroundColor: isDark ? 'rgba(30, 41, 59, 0.7)' : palette.slate[100] }]}>
        {[
          { key: 'apps', label: '1-Tap Pay' },
          { key: 'qr', label: 'Scan QR' },
          { key: 'details', label: 'UPI ID' },
        ].map((tab) => {
          const isActive = activeTab === tab.key
          return (
            <Tap
              key={tab.key}
              onPress={() => setActiveTab(tab.key as PayTab)}
              style={[
                styles.tabItem,
                isActive && [styles.tabItemActive, { backgroundColor: colors.card }],
              ]}
            >
              <Text
                variant="label"
                style={{
                  fontSize: 12,
                  fontWeight: isActive ? '700' : '500',
                  color: isActive ? colors.foreground : colors.mutedForeground,
                }}
              >
                {tab.label}
              </Text>
            </Tap>
          )
        })}
      </View>

      {/* Tab 1: 1-Tap UPI Apps with REAL Official Logos */}
      {activeTab === 'apps' ? (
        <View style={styles.appsGrid}>
          {/* Row 1: Google Pay & PhonePe */}
          <View style={styles.gridRow}>
            {/* Google Pay */}
            <Tap
              onPress={() => handleLaunchApp('gpay')}
              style={[styles.appTile, { backgroundColor: '#ffffff', borderColor: isDark ? 'rgba(255,255,255,0.1)' : '#e2e8f0' }]}
            >
              <Image source={GPAY_LOGO} style={styles.logoImage} resizeMode="contain" />
              <ArrowUpRight size={15} color="#64748b" style={styles.tileArrow} />
            </Tap>

            {/* PhonePe */}
            <Tap
              onPress={() => handleLaunchApp('phonepe')}
              style={[styles.appTile, { backgroundColor: '#ffffff', borderColor: isDark ? 'rgba(255,255,255,0.1)' : '#e2e8f0' }]}
            >
              <Image source={PHONEPE_LOGO} style={styles.logoImage} resizeMode="contain" />
              <ArrowUpRight size={15} color="#64748b" style={styles.tileArrow} />
            </Tap>
          </View>

          {/* Row 2: Paytm & Official UPI */}
          <View style={styles.gridRow}>
            {/* Paytm */}
            <Tap
              onPress={() => handleLaunchApp('paytm')}
              style={[styles.appTile, { backgroundColor: '#ffffff', borderColor: isDark ? 'rgba(255,255,255,0.1)' : '#e2e8f0' }]}
            >
              <Image source={PAYTM_LOGO} style={styles.logoImage} resizeMode="contain" />
              <ArrowUpRight size={15} color="#64748b" style={styles.tileArrow} />
            </Tap>

            {/* NPCI UPI */}
            <Tap
              onPress={() => handleLaunchApp('generic')}
              style={[styles.appTile, { backgroundColor: '#ffffff', borderColor: isDark ? 'rgba(255,255,255,0.1)' : '#e2e8f0' }]}
            >
              <Image source={UPI_LOGO} style={styles.logoImage} resizeMode="contain" />
              <ArrowUpRight size={15} color="#64748b" style={styles.tileArrow} />
            </Tap>
          </View>
        </View>
      ) : null}

      {/* Tab 2: Scan QR */}
      {activeTab === 'qr' ? (
        <View style={styles.qrContainer}>
          <View style={[styles.qrCard, { backgroundColor: '#ffffff', borderColor: colors.border }]}>
            <QRCode
              value={upiUri}
              size={180}
              color="#0f172a"
              backgroundColor="#ffffff"
            />
          </View>
          <View style={{ alignItems: 'center', gap: 2 }}>
            <Text variant="heading" style={{ fontWeight: '800', color: isDark ? palette.emerald[400] : palette.emerald[600] }}>
              ₹{rupees.toLocaleString('en-IN')}
            </Text>
            <Text variant="caption" tone="muted" style={{ fontFamily: 'monospace', fontSize: 11 }}>
              {activeAccount.upiId}
            </Text>
          </View>
          <Button
            title={copiedField === 'upi' ? 'Copied UPI ID! ✓' : 'Copy UPI ID'}
            variant="outline"
            size="sm"
            onPress={copyUpi}
            icon={copiedField === 'upi' ? <Check size={13} color={palette.emerald[600]} /> : <Copy size={13} color={colors.foreground} />}
            style={{ width: 160 }}
          />
        </View>
      ) : null}

      {/* Tab 3: UPI ID Details */}
      {activeTab === 'details' ? (
        <View style={{ gap: spacing.sm }}>
          <View style={[styles.detailRow, { borderColor: colors.border, backgroundColor: colors.surface }]}>
            <View style={{ flex: 1 }}>
              <Text variant="caption" tone="muted" style={{ fontSize: 10, fontWeight: '600' }}>UPI ID (VPA)</Text>
              <Text variant="body" style={{ fontWeight: '700', fontFamily: 'monospace' }}>
                {activeAccount.upiId}
              </Text>
            </View>
            <Button
              title={copiedField === 'upi' ? 'Copied!' : 'Copy'}
              size="sm"
              variant={copiedField === 'upi' ? 'primary' : 'outline'}
              onPress={copyUpi}
              icon={copiedField === 'upi' ? <Check size={12} color={palette.white} /> : <Copy size={12} color={colors.foreground} />}
            />
          </View>

          <View style={[styles.detailRow, { borderColor: colors.border, backgroundColor: colors.surface }]}>
            <View style={{ flex: 1 }}>
              <Text variant="caption" tone="muted" style={{ fontSize: 10, fontWeight: '600' }}>Mobile Number</Text>
              <Text variant="body" style={{ fontWeight: '700', fontFamily: 'monospace' }}>
                {activeAccount.phone}
              </Text>
            </View>
            <Button
              title={copiedField === 'phone' ? 'Copied!' : 'Copy'}
              size="sm"
              variant={copiedField === 'phone' ? 'primary' : 'outline'}
              onPress={copyPhone}
              icon={copiedField === 'phone' ? <Check size={12} color={palette.white} /> : <Copy size={12} color={colors.foreground} />}
            />
          </View>
        </View>
      ) : null}

      {/* Discreet Backup Switcher */}
      {accounts.length > 1 ? (
        <View style={styles.troubleWrap}>
          {activeAccountIndex === 0 ? (
            <Tap onPress={toggleAccount} style={styles.troubleLink}>
              <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>
                Having trouble? <Text variant="caption" style={{ color: palette.blue[600], fontWeight: '700' }}>Switch to {accounts[1].label}</Text>
              </Text>
            </Tap>
          ) : (
            <View style={[styles.backupActiveRow, { backgroundColor: isDark ? 'rgba(16,185,129,0.1)' : '#ecfdf5' }]}>
              <CheckCircle2 size={13} color={palette.emerald[600]} />
              <Text variant="caption" style={{ color: palette.emerald[700], fontWeight: '600', flex: 1, fontSize: 11 }}>
                Using {activeAccount.label}
              </Text>
              <Tap onPress={() => setActiveAccountIndex(0)}>
                <Text variant="caption" style={{ color: palette.blue[600], fontWeight: '700', fontSize: 11 }}>
                  Revert
                </Text>
              </Tap>
            </View>
          )}
        </View>
      ) : null}

      {/* Confirmation & Verification */}
      <View style={[styles.confirmSection, { borderTopColor: colors.border }]}>
        <Text variant="label" style={{ fontWeight: '700', fontSize: 13 }}>
          Confirm Payment
        </Text>

        {/* Screenshot Uploader or Preview */}
        {proofFile && proofUrl ? (
          <View style={[styles.receiptPreview, { borderColor: palette.emerald[500], backgroundColor: isDark ? 'rgba(16,185,129,0.1)' : '#ecfdf5' }]}>
            <Image source={{ uri: proofFile.uri }} style={styles.receiptThumb} />
            <View style={{ flex: 1 }}>
              <Text variant="label" numberOfLines={1} style={{ color: palette.emerald[700], fontWeight: '700', fontSize: 12 }}>
                Receipt Attached
              </Text>
              <Text variant="caption" tone="muted" numberOfLines={1} style={{ fontSize: 11 }}>{proofFile.name}</Text>
            </View>
            <IconButton label="Remove" onPress={() => { setProofFile(null); setProofUrl(null) }} size={32}>
              <Trash2 size={15} color={colors.destructive} />
            </IconButton>
          </View>
        ) : (
          <Button
            title={uploadingProof ? 'Uploading Receipt...' : 'Attach Receipt Screenshot (Optional)'}
            variant="outline"
            size="sm"
            onPress={handlePickProof}
            disabled={uploadingProof || saving}
            loading={uploadingProof}
            icon={<Camera size={14} color={colors.foreground} />}
          />
        )}

        <Input
          placeholder="12-digit UTR Number"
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

        <View style={{ gap: spacing.xs, marginTop: spacing.xs }}>
          <Button
            title={saving ? 'Submitting...' : `I've Paid ₹${rupees.toLocaleString('en-IN')}`}
            onPress={onConfirmPayment}
            loading={saving}
            disabled={saving || uploadingProof}
            icon={<CheckCircle2 size={16} color={palette.white} />}
            style={{ minHeight: 46, backgroundColor: palette.emerald[600] }}
          />

          <View style={{ flexDirection: 'row', justifyContent: 'center', marginTop: 2 }}>
            <Tap onPress={handleShareWhatsApp} style={styles.waRow}>
              <Image source={WHATSAPP_LOGO} style={{ width: 16, height: 16 }} resizeMode="contain" />
              <Text variant="caption" style={{ color: palette.emerald[700], fontWeight: '600', fontSize: 11 }}>
                Share receipt on WhatsApp
              </Text>
            </Tap>
          </View>
        </View>
      </View>
    </Sheet>
  )
}

const styles = StyleSheet.create({
  heroCard: {
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: spacing.sm,
  },
  heroRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.sm,
  },
  amountWrap: {
    alignItems: 'flex-end',
  },
  amountText: {
    fontSize: 26,
    fontWeight: '900',
    letterSpacing: -0.5,
  },
  accountBar: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingTop: spacing.xs + 2,
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  accountSwitchPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: spacing.xs + 2,
    paddingVertical: 2,
  },
  tabBar: {
    flexDirection: 'row',
    padding: 3,
    borderRadius: radius.lg,
    gap: 3,
  },
  tabItem: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    minHeight: 34,
    borderRadius: radius.md,
  },
  tabItemActive: {
    elevation: 1,
    shadowColor: '#000',
    shadowOpacity: 0.08,
    shadowRadius: 3,
  },
  appsGrid: {
    gap: spacing.sm,
  },
  gridRow: {
    flexDirection: 'row',
    gap: spacing.sm,
  },
  appTile: {
    flex: 1,
    height: 60,
    borderRadius: radius.xl,
    borderWidth: 1,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: spacing.md,
    position: 'relative',
    elevation: 1,
    shadowColor: '#0f172a',
    shadowOpacity: 0.04,
    shadowRadius: 4,
    shadowOffset: { width: 0, height: 2 },
  },
  logoImage: {
    width: '78%',
    height: 32,
  },
  tileArrow: {
    position: 'absolute',
    top: 6,
    right: 8,
  },
  qrContainer: {
    alignItems: 'center',
    gap: spacing.sm,
    paddingVertical: spacing.xs,
  },
  qrCard: {
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
  },
  detailRow: {
    flexDirection: 'row',
    alignItems: 'center',
    padding: spacing.md,
    borderRadius: radius.lg,
    borderWidth: 1,
    gap: spacing.md,
  },
  troubleWrap: {
    alignItems: 'center',
    paddingVertical: 2,
  },
  troubleLink: {
    paddingVertical: 4,
  },
  backupActiveRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingHorizontal: spacing.sm,
    paddingVertical: 4,
    borderRadius: radius.full,
    width: '100%',
  },
  confirmSection: {
    marginTop: spacing.sm,
    paddingTop: spacing.md,
    borderTopWidth: StyleSheet.hairlineWidth,
    gap: spacing.sm,
  },
  receiptPreview: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    padding: spacing.xs + 2,
    borderRadius: radius.md,
    borderWidth: 1,
  },
  receiptThumb: {
    width: 36,
    height: 36,
    borderRadius: radius.sm,
  },
  waRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingVertical: 4,
  },
})
