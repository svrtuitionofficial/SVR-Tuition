import React, { useState } from 'react'
import { Image, StyleSheet, View } from 'react-native'
import * as Clipboard from 'expo-clipboard'
import * as Print from 'expo-print'
import * as Sharing from 'expo-sharing'
import { Copy, Download, Share2, ShieldCheck } from 'lucide-react-native'
import { Badge, Button, Sheet, Tap, Text, useToast } from '../ui'
import { palette, radius, spacing, useTheme } from '../../theme'
import { shareText } from '../../lib/share'
import { MONTH_NAMES } from '../../lib/date-utils'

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
  if (!month || !year) return 'Tuition Fee'
  return `${new Date(year, month - 1, 1).toLocaleString('en-IN', { month: 'long' })} ${year}`
}

export function buildReceiptText(r: ReceiptData): string {
  const isOnline = r.paymentMethod && r.paymentMethod.toLowerCase() !== 'cash'
  const rupees = (r.amountPaise / 100).toLocaleString('en-IN')
  return [
    `========================================`,
    `       SVR TUITION ACADEMY              `,
    `          FEE RECEIPT                   `,
    `========================================`,
    `Receipt ID   : ${r.receiptNumber}`,
    `Date & Time  : ${formatReceiptDate(r.paidAt ?? r.createdAt)}`,
    `Student Name : ${r.studentName}`,
    `Billing Month: ${getBillingPeriod(r.month, r.year)}`,
    `Amount Paid  : ₹${rupees} (${formatAmount(r.amountPaise)})`,
    `Payment Mode : ${(r.paymentMethod ?? 'UPI').toUpperCase()}`,
    isOnline && r.transactionId ? `Transaction  : ${r.transactionId}` : null,
    `Status       : PAID ✓`,
    `========================================`,
    `Computer-Generated Receipt`,
    `Thank you for your payment.`,
  ]
    .filter(Boolean)
    .join('\n')
}

export function buildReceiptHtml(r: ReceiptData): string {
  const rupees = (r.amountPaise / 100).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
  const isOnline = r.paymentMethod && r.paymentMethod.toLowerCase() !== 'cash'
  const billingMonth = getBillingPeriod(r.month, r.year)
  const paidDate = formatReceiptDate(r.paidAt ?? r.createdAt)

  return `
<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8" />
  <title>Receipt ${r.receiptNumber}</title>
  <style>
    body {
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
      color: #0f172a;
      margin: 0;
      padding: 36px 32px;
      background: #ffffff;
      font-size: 14px;
      line-height: 1.5;
    }
    .header {
      border-bottom: 2px solid #0f172a;
      padding-bottom: 16px;
      margin-bottom: 24px;
      display: flex;
      justify-content: space-between;
      align-items: flex-start;
    }
    .brand-title {
      font-size: 22px;
      font-weight: 800;
      color: #0f172a;
      letter-spacing: 0.5px;
      margin: 0;
    }
    .brand-sub {
      font-size: 12px;
      color: #64748b;
      margin-top: 2px;
    }
    .voucher-title {
      text-align: right;
    }
    .voucher-title h2 {
      margin: 0;
      font-size: 18px;
      font-weight: 700;
      color: #2563eb;
    }
    .voucher-no {
      font-family: monospace;
      font-size: 13px;
      font-weight: 700;
      color: #334155;
      margin-top: 4px;
    }
    .grid {
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 16px;
      margin-bottom: 28px;
    }
    .card {
      border: 1px solid #e2e8f0;
      border-radius: 8px;
      padding: 12px 14px;
      background: #f8fafc;
    }
    .label {
      font-size: 11px;
      text-transform: uppercase;
      color: #64748b;
      font-weight: 700;
      letter-spacing: 0.5px;
      margin-bottom: 2px;
    }
    .val {
      font-size: 14px;
      font-weight: 700;
      color: #0f172a;
    }
    .subval {
      font-size: 12px;
      color: #64748b;
    }
    table {
      width: 100%;
      border-collapse: collapse;
      margin-bottom: 28px;
    }
    th {
      background: #f1f5f9;
      color: #334155;
      font-weight: 700;
      font-size: 12px;
      text-transform: uppercase;
      letter-spacing: 0.5px;
      padding: 10px 14px;
      text-align: left;
      border-top: 1px solid #cbd5e1;
      border-bottom: 1px solid #cbd5e1;
    }
    td {
      padding: 12px 14px;
      border-bottom: 1px solid #e2e8f0;
      font-size: 13px;
    }
    .total-row {
      font-weight: 800;
      background: #f8fafc;
    }
    .total-row td {
      border-top: 2px solid #0f172a;
      border-bottom: 2px solid #0f172a;
      font-size: 15px;
    }
    .footer {
      margin-top: 36px;
      border-top: 1px solid #e2e8f0;
      padding-top: 16px;
      display: flex;
      justify-content: space-between;
      align-items: flex-end;
    }
    .footer-note {
      font-size: 11px;
      color: #64748b;
      max-width: 360px;
    }
    .sign-box {
      text-align: right;
    }
    .sign-line {
      font-weight: 700;
      font-size: 12px;
      color: #0f172a;
    }
    .sign-desk {
      font-size: 11px;
      color: #64748b;
    }
  </style>
</head>
<body>
  <div class="header">
    <div>
      <h1 class="brand-title">SVR TUITION ACADEMY</h1>
      <div class="brand-sub">Academic Mentorship & Board Coaching</div>
    </div>
    <div class="voucher-title">
      <h2>FEE RECEIPT</h2>
      <div class="voucher-no">ID: ${r.receiptNumber}</div>
    </div>
  </div>

  <div class="grid">
    <div class="card">
      <div class="label">Student Name</div>
      <div class="val">${r.studentName}</div>
      ${r.studentEmail ? `<div class="subval">${r.studentEmail}</div>` : ''}
    </div>
    <div class="card">
      <div class="label">Payment Date & Time</div>
      <div class="val">${paidDate}</div>
      <div class="subval">Timestamp</div>
    </div>
    <div class="card">
      <div class="label">Payment Mode</div>
      <div class="val">${(r.paymentMethod || 'UPI').toUpperCase()}</div>
      ${isOnline ? `<div class="subval">Online Banking / UPI</div>` : ''}
    </div>
    <div class="card">
      <div class="label">Transaction / UTR Reference</div>
      <div class="val" style="font-family: monospace;">${r.transactionId || 'N/A'}</div>
      <div class="subval">Status: Paid</div>
    </div>
  </div>

  <table>
    <thead>
      <tr>
        <th>Fee Particulars</th>
        <th style="text-align: center;">Billing Month</th>
        <th style="text-align: right;">Amount (INR)</th>
      </tr>
    </thead>
    <tbody>
      <tr>
        <td>
          <strong>Tuition & Academic Mentoring</strong>
        </td>
        <td style="text-align: center;">${billingMonth}</td>
        <td style="text-align: right; font-weight: 700;">₹${rupees}</td>
      </tr>
      <tr class="total-row">
        <td colspan="2">Amount Paid</td>
        <td style="text-align: right; color: #047857;">₹${rupees}</td>
      </tr>
    </tbody>
  </table>

  <div class="footer">
    <div class="footer-note">
      This is a system-generated tuition fee receipt from SVR Tuition Academy. Valid for academic records.
    </div>
    <div class="sign-box">
      <div class="sign-line">Accounts Desk</div>
      <div class="sign-desk">SVR Tuition Academy</div>
    </div>
  </div>
</body>
</html>
  `
}

export function ReceiptSheet({ receipt, visible, onClose }: { receipt: ReceiptData | null; visible: boolean; onClose: () => void }) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const [downloading, setDownloading] = useState(false)

  if (!receipt) return null

  const isPaid = ['paid', 'completed', 'success'].includes(receipt.paymentStatus.toLowerCase())
  const isOnline = receipt.paymentMethod && receipt.paymentMethod.toLowerCase() !== 'cash'
  const amountRupees = Math.round(receipt.amountPaise / 100)
  const billingPeriod = getBillingPeriod(receipt.month, receipt.year)

  const copyTxn = async (val: string) => {
    await Clipboard.setStringAsync(val)
    toast.success('Transaction ID copied')
  }

  const copyReceiptNo = async (val: string) => {
    await Clipboard.setStringAsync(val)
    toast.success('Receipt voucher copied')
  }

  const handleDownloadPdf = async () => {
    try {
      setDownloading(true)
      const html = buildReceiptHtml(receipt)
      const { uri } = await Print.printToFileAsync({ html })
      const isSharingAvailable = await Sharing.isAvailableAsync()
      if (isSharingAvailable) {
        await Sharing.shareAsync(uri, {
          UTI: '.pdf',
          mimeType: 'application/pdf',
          dialogTitle: `SVR-Receipt-${receipt.receiptNumber}.pdf`,
        })
      } else {
        toast.success('PDF receipt created')
      }
    } catch (err) {
      toast.error('Could not generate PDF receipt')
    } finally {
      setDownloading(false)
    }
  }

  return (
    <Sheet
      visible={visible}
      onClose={onClose}
      title="Tuition Fee Receipt"
      subtitle={`ID: ${receipt.receiptNumber}`}
      footer={
        <View style={{ flexDirection: 'row', gap: spacing.sm, flex: 1 }}>
          <Button title="Close" variant="outline" onPress={onClose} style={{ flex: 1 }} />
          <Button
            title={downloading ? 'Preparing...' : 'Download PDF'}
            onPress={handleDownloadPdf}
            disabled={downloading}
            icon={<Download size={15} color={palette.white} />}
            style={{ flex: 1.5 }}
          />
          <Button
            title="Share"
            variant="outline"
            onPress={() => shareText(buildReceiptText(receipt), `Receipt ${receipt.receiptNumber}`)}
            icon={<Share2 size={15} color={colors.foreground} />}
            style={{ flex: 1 }}
          />
        </View>
      }
    >
      <View style={{ gap: spacing.md }}>
        {/* Institutional Header Banner with SVR Logo */}
        <View style={[styles.instHeader, { backgroundColor: isDark ? '#0f172a' : '#1e293b' }]}>
          <View style={styles.instLogoWrap}>
            <Image
              source={require('../../../assets/svr-logo.jpeg')}
              style={styles.instLogo}
              resizeMode="cover"
            />
          </View>
          <View style={{ flex: 1 }}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
              <Text variant="heading" style={{ color: '#ffffff', fontWeight: '900', letterSpacing: 0.8 }}>
                SVR TUITION
              </Text>
              <Badge
                label="PAID"
                tone="success"
                icon={<ShieldCheck size={11} color={palette.emerald[300]} />}
              />
            </View>
            <Text variant="caption" style={{ color: '#94a3b8', fontSize: 11, marginTop: 1 }}>
              Tuition & Academic Mentorship
            </Text>
            <Tap onPress={() => copyReceiptNo(receipt.receiptNumber)} style={{ flexDirection: 'row', alignItems: 'center', gap: 4, marginTop: 3 }}>
              <Text variant="caption" style={{ color: '#38bdf8', fontSize: 11, fontFamily: 'monospace', fontWeight: '700' }}>
                ID: {receipt.receiptNumber}
              </Text>
              <Copy size={11} color="#38bdf8" />
            </Tap>
          </View>
        </View>

        {/* Minimal Highlighted Clearance & Amount Header */}
        <View
          style={[
            styles.amountCard,
            {
              backgroundColor: isPaid ? (isDark ? 'rgba(16,185,129,0.1)' : '#f0fdf4') : (isDark ? 'rgba(245,158,11,0.1)' : '#fffbeb'),
              borderColor: isPaid ? (isDark ? 'rgba(16,185,129,0.25)' : palette.emerald[200]) : (isDark ? 'rgba(245,158,11,0.25)' : palette.amber[200]),
            },
          ]}
        >
          <View style={styles.rowBetween}>
            <View style={{ flex: 1 }}>
              <Text variant="caption" style={{ color: isPaid ? palette.emerald[700] : palette.amber[700], fontWeight: '700', letterSpacing: 0.8 }}>
                FEE PERIOD
              </Text>
              <Text variant="heading" style={{ color: isPaid ? (isDark ? palette.emerald[300] : palette.emerald[800]) : (isDark ? palette.amber[300] : palette.amber[800]), fontWeight: '900', fontSize: 18, marginTop: 2 }}>
                {billingPeriod}
              </Text>
            </View>
            <View style={{ alignItems: 'flex-end' }}>
              <Text variant="caption" style={{ color: isPaid ? palette.emerald[700] : palette.amber[700], fontWeight: '700', letterSpacing: 0.8 }}>
                AMOUNT PAID
              </Text>
              <Text variant="display" style={{ color: isPaid ? (isDark ? palette.emerald[300] : palette.emerald[700]) : (isDark ? palette.amber[300] : palette.amber[700]), fontWeight: '900', fontSize: 24, marginTop: 2 }}>
                ₹{amountRupees.toLocaleString('en-IN')}
              </Text>
            </View>
          </View>
        </View>

        {/* Structured 4-Point Metadata Grid */}
        <View style={styles.metaGrid}>
          <View style={[styles.metaTile, { borderColor: colors.cardBorder, backgroundColor: colors.surface }]}>
            <Text variant="caption" tone="muted" style={styles.metaLabel}>Student Name</Text>
            <Text variant="label" style={{ fontWeight: '800', marginTop: 2 }}>{receipt.studentName}</Text>
            {receipt.studentEmail ? <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>{receipt.studentEmail}</Text> : null}
          </View>

          <View style={[styles.metaTile, { borderColor: colors.cardBorder, backgroundColor: colors.surface }]}>
            <Text variant="caption" tone="muted" style={styles.metaLabel}>Payment Date & Time</Text>
            <Text variant="label" style={{ fontWeight: '800', marginTop: 2 }}>{formatReceiptDate(receipt.paidAt ?? receipt.createdAt)}</Text>
            <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>Timestamp</Text>
          </View>

          <View style={[styles.metaTile, { borderColor: colors.cardBorder, backgroundColor: colors.surface }]}>
            <Text variant="caption" tone="muted" style={styles.metaLabel}>Payment Method</Text>
            <Text variant="label" style={{ fontWeight: '800', marginTop: 2 }}>
              {(receipt.paymentMethod || 'UPI').toUpperCase()}
            </Text>
            {isOnline ? (
              <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>
                Direct UPI / NetBanking
              </Text>
            ) : null}
          </View>

          <View style={[styles.metaTile, { borderColor: colors.cardBorder, backgroundColor: colors.surface }]}>
            <Text variant="caption" tone="muted" style={styles.metaLabel}>Transaction / UTR</Text>
            {isOnline && receipt.transactionId ? (
              <Tap onPress={() => copyTxn(receipt.transactionId!)} style={styles.txnCopyRow}>
                <Text variant="caption" style={styles.monoTxn} numberOfLines={1}>
                  {receipt.transactionId}
                </Text>
                <Copy size={13} color={colors.primary} />
              </Tap>
            ) : (
              <Text variant="label" style={{ fontWeight: '700', marginTop: 2 }}>
                Cash / Offline Receipt
              </Text>
            )}
            {isOnline && receipt.transactionId ? (
              <Text variant="caption" tone="muted" style={{ fontSize: 11 }}>
                Tap to copy UTR
              </Text>
            ) : null}
          </View>
        </View>

        {/* Itemized Statement Table */}
        <View style={[styles.tableWrap, { borderColor: colors.cardBorder }]}>
          <View style={[styles.tableHead, { backgroundColor: isDark ? colors.muted : '#f8fafc' }]}>
            <Text variant="caption" style={{ flex: 3, fontWeight: '700', letterSpacing: 0.5 }}>FEE PARTICULARS</Text>
            <Text variant="caption" style={{ flex: 1, fontWeight: '700', textAlign: 'center', letterSpacing: 0.5 }}>MONTH</Text>
            <Text variant="caption" style={{ flex: 2, fontWeight: '700', textAlign: 'right', letterSpacing: 0.5 }}>AMOUNT</Text>
          </View>
          <View style={styles.tableBodyRow}>
            <View style={{ flex: 3 }}>
              <Text variant="small" style={{ fontWeight: '700' }}>Tuition & Academic Mentoring</Text>
            </View>
            <Text variant="small" style={{ flex: 1, textAlign: 'center', fontWeight: '700' }}>
              {receipt.month ? MONTH_NAMES[receipt.month - 1].slice(0, 3) : 'Term'}
            </Text>
            <Text variant="small" style={{ flex: 2, textAlign: 'right', fontWeight: '800' }}>
              ₹{amountRupees.toLocaleString('en-IN')}
            </Text>
          </View>
          <View style={[styles.tableFooter, { backgroundColor: isDark ? 'rgba(0,0,0,0.15)' : '#f8fafc', borderTopColor: colors.cardBorder }]}>
            <Text variant="small" style={{ flex: 3, fontWeight: '800' }}>Amount Paid</Text>
            <Text variant="heading" style={{ flex: 3, textAlign: 'right', fontWeight: '900', color: palette.emerald[600] }}>
              ₹{amountRupees.toLocaleString('en-IN')}
            </Text>
          </View>
        </View>
      </View>
    </Sheet>
  )
}

const styles = StyleSheet.create({
  instHeader: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    padding: spacing.md,
    borderRadius: radius.xl,
  },
  instLogoWrap: {
    width: 48,
    height: 48,
    borderRadius: radius.full,
    borderWidth: 2,
    borderColor: '#38bdf8',
    overflow: 'hidden',
    backgroundColor: '#ffffff',
  },
  instLogo: {
    width: '100%',
    height: '100%',
  },
  amountCard: {
    padding: spacing.md,
    borderRadius: radius.lg,
    borderWidth: 1,
    gap: spacing.xs,
  },
  rowBetween: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.sm,
  },
  metaGrid: {
    flexDirection: 'row',
    flexWrap: 'wrap',
    gap: spacing.sm,
  },
  metaTile: {
    flexBasis: '48%',
    flexGrow: 1,
    padding: spacing.sm,
    borderRadius: radius.md,
    borderWidth: 1,
    gap: 2,
  },
  metaLabel: {
    textTransform: 'uppercase',
    letterSpacing: 0.6,
    fontSize: 10,
    fontWeight: '700',
  },
  txnCopyRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    marginTop: 2,
  },
  monoTxn: {
    fontFamily: 'monospace',
    fontWeight: '700',
    fontSize: 12,
    flex: 1,
  },
  tableWrap: {
    borderWidth: 1,
    borderRadius: radius.lg,
    overflow: 'hidden',
  },
  tableHead: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingHorizontal: spacing.md,
    paddingVertical: spacing.xs,
  },
  tableBodyRow: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingHorizontal: spacing.md,
    paddingVertical: spacing.sm,
  },
  tableFooter: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingHorizontal: spacing.md,
    paddingVertical: spacing.sm,
    borderTopWidth: StyleSheet.hairlineWidth,
  },
})
