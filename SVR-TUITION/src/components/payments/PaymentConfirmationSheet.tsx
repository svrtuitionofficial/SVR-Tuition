'use client'

import { useEffect, useMemo, useRef, useState } from 'react'
import { QRCodeSVG } from 'qrcode.react'
import { Camera, Check, CheckCircle2, Copy, MessageCircle, RefreshCw, Trash2, User, ArrowUpRight } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import { Input } from '@/components/ui/input'
import { createClient } from '@/lib/supabase/client'
import { bundleReference, extractUtr, feeReference } from '@/lib/bank-statement'
import { getISTDateParts, getTodayIST } from '@/lib/date-utils'
import { cn } from '@/lib/utils'
import { openWhatsApp } from '@/lib/whatsapp'
import { uploadPaymentProof } from '@/lib/payment-proof-upload'
import { errorMessage, formatIndianNumber, isNetworkError, numStr } from '@/lib/payments-common'
import {
  DEFAULT_UPI_ACCOUNTS,
  buildGPayDeepLinkFor,
  buildGenericUpiLinkFor,
  buildPaytmDeepLinkFor,
  buildPhonePeDeepLinkFor,
  clearPendingUpi,
  getPendingUpi,
  loadUpiAccounts,
  openUpiLink,
  savePendingUpi,
  type PendingUpiMonth,
  type UpiAccount,
} from '@/lib/upi-accounts'

export interface PaymentConfirmationSheetProps {
  open: boolean
  onClose: () => void
  paymentId?: string | null
  studentId?: string | null
  month?: number | null
  year?: number | null
  monthsList?: PendingUpiMonth[] | null
  installmentsAllowed?: boolean
  paymentLabel: string
  dueAmountPaise: number
  studentLabel?: string | null
  /** Called after a submission succeeds (after the sheet has closed). */
  onSaved: () => void
}

type PayTab = 'apps' | 'qr' | 'details'
type CopyField = 'upi' | 'phone'
type UpiApp = 'gpay' | 'phonepe' | 'paytm' | 'generic'

const pad = (n: number) => String(n).padStart(2, '0')
const hhmm = (d: Date) => {
  const parts = getISTDateParts(d)
  return `${pad(parts.hour)}:${pad(parts.minute)}`
}

/** JS `parseFloat`: leading numeric prefix, else null (NaN). */
function parseFloatPrefix(s: string): number | null {
  const m = /^\s*[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?/.exec(s)
  if (!m) return null
  const v = Number.parseFloat(m[0].trim())
  return Number.isFinite(v) ? v : null
}

/**
 * "Pay Tuition Fee" sheet (port of the Flutter app's PaymentConfirmationModal): UPI app chooser, QR, UPI-ID
 * copy, proof screenshot upload, UTR entry and the submit flow (RPC for multi-month, /api/payments/attempt
 * for an existing record), plus the pending-UPI resume marker.
 */
export function PaymentConfirmationSheet(props: PaymentConfirmationSheetProps) {
  const [busy, setBusy] = useState(false)
  return (
    <DialogBase
      open={props.open}
      onOpenChange={(open) => {
        // A save/upload in flight blocks every close path (same as the RN/Flutter sheet).
        if (!open && !busy) {
          clearPendingUpi()
          props.onClose()
        }
      }}
      title="Pay Tuition Fee"
      size="md"
    >
      {props.open && <SheetBody {...props} onBusyChange={setBusy} />}
    </DialogBase>
  )
}

function SheetBody({
  onClose,
  paymentId,
  studentId,
  month,
  year,
  monthsList,
  installmentsAllowed,
  paymentLabel,
  dueAmountPaise,
  studentLabel,
  onSaved,
  onBusyChange,
}: PaymentConfirmationSheetProps & { onBusyChange: (busy: boolean) => void }) {
  const supabase = useMemo(() => createClient(), [])
  const rupees = dueAmountPaise > 0 ? dueAmountPaise / 100 : 0
  const rupeesLabel = formatIndianNumber(rupees)

  const [activeTab, setActiveTab] = useState<PayTab>('apps')
  const [transactionId, setTransactionId] = useState('')
  const [paidAmount, setPaidAmount] = useState(rupees > 0 ? numStr(rupees) : '')
  const [paidDate, setPaidDate] = useState(getTodayIST)
  const [paidTime, setPaidTime] = useState(() => hhmm(new Date()))
  const [saving, setSaving] = useState(false)
  const [uploadingProof, setUploadingProof] = useState(false)
  const [proofFile, setProofFile] = useState<{ name: string; previewUrl: string } | null>(null)
  const [proofUrl, setProofUrl] = useState<string | null>(null)
  const [accounts, setAccounts] = useState<UpiAccount[]>(DEFAULT_UPI_ACCOUNTS)
  const [activeAccountIndex, setActiveAccountIndex] = useState(0)
  const [copiedField, setCopiedField] = useState<CopyField | null>(null)
  const copyTimer = useRef<ReturnType<typeof setTimeout> | null>(null)
  const fileInput = useRef<HTMLInputElement | null>(null)

  const busy = saving || uploadingProof
  useEffect(() => onBusyChange(busy), [busy, onBusyChange])

  // Admin-configured UPI accounts (chat_settings.payment_upi_config); defaults otherwise.
  useEffect(() => {
    let active = true
    loadUpiAccounts(supabase).then((list) => {
      if (active && list.length > 0) setAccounts(list)
    })
    return () => {
      active = false
    }
  }, [supabase])

  // Came back after the UPI app took over: restore the same amount/account.
  useEffect(() => {
    const p = getPendingUpi(studentId)
    if (!p || p.target.label !== paymentLabel) return
    if (p.paidAmount) setPaidAmount(p.paidAmount)
    setActiveAccountIndex(p.accountIndex)
    toast.info('Finish your payment', { description: 'Enter the UPI transaction ID (UTR) and submit.' })
  }, [])

  useEffect(
    () => () => {
      if (copyTimer.current) clearTimeout(copyTimer.current)
      if (proofFile?.previewUrl) URL.revokeObjectURL(proofFile.previewUrl)
    },
    []
  )

  const activeAccount = activeAccountIndex < accounts.length ? accounts[activeAccountIndex] : DEFAULT_UPI_ACCOUNTS[0]
  const months = monthsList?.length ? monthsList : month && year ? [{ month, year, amountPaise: dueAmountPaise }] : []
  const reference = studentId ? bundleReference(studentId, months) : ''
  const canEditAmount = !!installmentsAllowed && months.length === 1

  function toggleAccount() {
    const next = (activeAccountIndex + 1) % accounts.length
    setActiveAccountIndex(next)
    toast.info(`Switched to ${accounts[next].label}`)
  }

  // Generate deep links with the real amount
  const custom = parseFloatPrefix(paidAmount)
  const payRupees = canEditAmount && custom !== null && custom > 0 && custom <= rupees ? custom : rupees
  const note = reference || `Fee - ${paymentLabel}`
  const opts = { amountRupees: payRupees, transactionNote: note }
  const links: Record<UpiApp, { url: string; name: string }> = {
    gpay: { url: buildGPayDeepLinkFor(opts, activeAccount), name: 'Google Pay' },
    phonepe: { url: buildPhonePeDeepLinkFor(opts, activeAccount), name: 'PhonePe' },
    paytm: { url: buildPaytmDeepLinkFor(opts, activeAccount), name: 'Paytm' },
    generic: { url: buildGenericUpiLinkFor(opts, activeAccount), name: 'UPI App' },
  }
  const upiUri = links.generic.url

  function handleLaunchApp(app: UpiApp) {
    const { url, name } = links[app]
    try {
      if (studentId) {
        savePendingUpi({
          studentId,
          target: { paymentId, month, year, monthsList, amountPaise: dueAmountPaise, label: paymentLabel },
          paidAmount,
          accountIndex: activeAccountIndex,
        })
      }
      if (!openUpiLink(url)) throw new Error('launch failed')
    } catch {
      toast.error(`Could not launch ${name}. Please scan QR or copy UPI ID.`)
    }
  }

  async function handleCopy(text: string, field: CopyField) {
    try {
      await navigator.clipboard.writeText(text)
      setCopiedField(field)
      toast.success('Copied to clipboard')
      if (copyTimer.current) clearTimeout(copyTimer.current)
      copyTimer.current = setTimeout(() => setCopiedField(null), 2000)
    } catch {
      toast.error('Could not copy. Long-press the text to copy it.')
    }
  }
  const copyUpi = () => handleCopy(activeAccount.upiId, 'upi')
  const copyPhone = () => handleCopy(activeAccount.phone, 'phone')

  async function handleAttachProof(file: File | undefined) {
    if (!file) return
    const previewUrl = URL.createObjectURL(file)
    setProofFile({ name: file.name, previewUrl })
    setUploadingProof(true)
    try {
      // `<student_id>/...` is the payment-proofs path convention Storage RLS keys access on.
      const res = await uploadPaymentProof(supabase, file, studentId || 'general')
      setProofUrl(res.url)
      toast.success('Screenshot uploaded successfully')
    } catch (e) {
      setProofFile(null)
      URL.revokeObjectURL(previewUrl)
      toast.error(errorMessage(e, 'Could not upload screenshot'))
    } finally {
      setUploadingProof(false)
      if (fileInput.current) fileInput.current.value = ''
    }
  }

  function removeProof() {
    if (proofFile?.previewUrl) URL.revokeObjectURL(proofFile.previewUrl)
    setProofFile(null)
    setProofUrl(null)
  }

  function handleShareWhatsApp() {
    const period = paymentLabel || 'Tuition Fee'
    const student = studentLabel || 'Student'
    const txn = transactionId.trim()
    const utrText = txn ? `\nUTR: ${txn}` : ''
    const text = `Hi SVR Tuition, I have paid the tuition fee of ₹${numStr(payRupees)} for ${student} (${period}) to ${activeAccount.upiId}.${utrText}\nPlease verify and clear the bill. Thank you!`
    if (!openWhatsApp(activeAccount.phone, text)) toast.error('Could not open WhatsApp.')
  }

  async function onConfirmPayment() {
    const raw = transactionId.trim()
    const txn = extractUtr(raw) ?? ''
    const enteredRupees = parseFloatPrefix(paidAmount)
    if (enteredRupees === null || enteredRupees <= 0) {
      toast.error('Please enter a valid payment amount.')
      return
    }
    if ((raw && !txn) || (!txn && !proofUrl)) {
      toast.error('Enter a valid 12-digit UTR or attach your payment screenshot.')
      return
    }
    const amountPaise = Math.round(enteredRupees * 100)
    if (amountPaise > dueAmountPaise || (!canEditAmount && amountPaise !== dueAmountPaise)) {
      toast.error('Enter an amount that matches the selected fees.')
      return
    }

    setSaving(true)
    try {
      const paidAt = new Date(`${paidDate}T${paidTime || '12:00'}:00+05:30`)
      const paidAtIso = (Number.isNaN(paidAt.getTime()) ? new Date() : paidAt).toISOString()
      const notesParts = [`Via UPI to ${activeAccount.label} (${activeAccount.upiId})`, `Amount: INR ${formatIndianNumber(enteredRupees)}`]
      if (txn) notesParts.push(`UTR: ${txn}`)

      const finalTxn = txn || null
      const hasMonthYear = !!month && !!year
      const paidMonths = months.length === 1 ? [{ ...months[0], amountPaise }] : months

      const submitRpc = async (m: number, y: number, amount: number, notes: string) => {
        const { error } = await supabase.rpc('submit_student_payment', {
          p_student_id: studentId,
          p_month: m,
          p_year: y,
          p_amount: amount,
          p_transaction_id: finalTxn,
          p_proof_url: proofUrl || null,
          p_paid_at: paidAtIso,
          p_notes: notes,
        })
        if (error) throw new Error(error.message || 'Failed to record fee submission')
      }

      let bundled = false
      if (paidMonths.length && studentId) {
        const { error } = await supabase.rpc('submit_fee_payment', {
          p_student_id: studentId,
          p_items: paidMonths.map(item => ({ month: item.month, year: item.year, amount: item.amountPaise, ref: feeReference(studentId, item.month, item.year) })),
          p_bundle_ref: paidMonths.length > 1 ? reference : null,
          p_transaction_id: finalTxn,
          p_proof_url: proofUrl || null,
          p_paid_at: paidAtIso,
          p_notes: `${paymentLabel} • ${notesParts.join(' • ')}`,
        })
        if (error && !['42883', 'PGRST202'].includes(error.code ?? '')) throw new Error(error.message)
        bundled = !error
      }
      if (bundled) {
        // All selected fee months were recorded in the same database transaction.
      } else if (monthsList && paidMonths.length > 0 && studentId) {
        // Multi-month or bulk dues payment: submit each month with the same transaction & proof
        let submittedAny = false
        const failedMonths: string[] = []
        for (const item of paidMonths) {
          try {
            await submitRpc(item.month, item.year, item.amountPaise, `${paymentLabel} • ${notesParts.join(' • ')}`)
            submittedAny = true
          } catch (itemErr) {
            console.warn(`[PaymentSheet] submit failed for ${item.month}/${item.year}:`, itemErr)
            failedMonths.push(`${item.month}/${item.year}`)
          }
        }
        if (!submittedAny) throw new Error('Failed to record fee submission')
        if (failedMonths.length > 0) {
          // Some months are recorded, some are not: say exactly which, instead of "Payment submitted!" for all.
          throw new Error(
            `Recorded ${paidMonths.length - failedMonths.length} of ${paidMonths.length} months. Not recorded: ${failedMonths.join(', ')}. Please submit those months again.`
          )
        }
      } else if (paymentId) {
        try {
          const response = await fetch('/api/payments/attempt', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
              paymentId,
              ...(finalTxn ? { transactionId: finalTxn } : {}),
              amountPaid: amountPaise,
              paidAt: paidAtIso,
              ...(proofUrl ? { proofUrl } : {}),
            }),
          })
          if (!response.ok) {
            const result = await response.json().catch(() => ({}))
            throw new Error(result.error || 'Failed to submit payment details')
          }
        } catch (e) {
          // Only an unreachable server falls back to the RPC. A 4xx is the server rejecting this attempt
          // (duplicate, wrong amount, locked account); replaying it through the RPC would file a second
          // pending row and still toast "Payment submitted!". Surface the server's own message instead.
          if (!isNetworkError(e) || !studentId || !hasMonthYear) throw e
          await submitRpc(month as number, year as number, amountPaise, notesParts.join(' • '))
        }
      } else if (studentId && hasMonthYear) {
        await submitRpc(month as number, year as number, amountPaise, notesParts.join(' • '))
      } else {
        toast.error('Unable to match fee period.')
        return
      }

      toast.success('Payment submitted! Awaiting verification.')
      clearPendingUpi()
      onClose()
      onSaved()
    } catch (e) {
      toast.error(errorMessage(e, 'Failed to save payment'))
    } finally {
      setSaving(false)
    }
  }

  const appTile = (app: UpiApp, label: React.ReactNode, aria: string) => (
    <button
      type="button"
      onClick={() => handleLaunchApp(app)}
      aria-label={aria}
      className="relative flex h-[60px] flex-1 items-center justify-center rounded-2xl border border-slate-200 bg-white px-4 shadow-sm transition hover:border-slate-300 dark:border-white/10"
    >
      {label}
      <ArrowUpRight className="absolute right-2 top-1.5 h-[15px] w-[15px] text-slate-500" aria-hidden="true" />
    </button>
  )

  const detailRow = (label: string, value: string, field: CopyField, onCopy: () => void) => {
    const copied = copiedField === field
    return (
      <div className="flex items-center gap-4 rounded-2xl border border-border bg-muted/40 p-4">
        <div className="min-w-0 flex-1">
          <p className="text-[10px] font-semibold text-muted-foreground">{label}</p>
          <p className="truncate font-mono font-bold">{value}</p>
        </div>
        <Button type="button" size="sm" variant={copied ? 'default' : 'outline'} onClick={onCopy}>
          {copied ? <Check className="h-3 w-3" /> : <Copy className="h-3 w-3" />}
          {copied ? 'Copied!' : 'Copy'}
        </Button>
      </div>
    )
  }

  const tabs: { key: PayTab; label: string }[] = [
    { key: 'apps', label: '1-Tap Pay' },
    { key: 'qr', label: 'Scan QR' },
    { key: 'details', label: 'UPI ID' },
  ]

  return (
    <div className="space-y-4">
      {/* Header card */}
      <div className="rounded-2xl border border-slate-200 bg-background p-4 dark:border-slate-700/70 dark:bg-slate-800/70">
        <div className="flex items-start gap-3">
          <div className="min-w-0 flex-1">
            <p className="truncate text-[13px] font-bold">{paymentLabel}</p>
            {studentLabel && (
              <p className="mt-0.5 flex items-center gap-1 truncate text-xs text-muted-foreground">
                <User className="h-3 w-3" aria-hidden="true" /> {studentLabel}
              </p>
            )}
          </div>
          <span className="text-[26px] font-black tracking-tight text-emerald-600 dark:text-emerald-400">₹{rupeesLabel}</span>
        </div>
        <div className="mt-2 flex items-center justify-between gap-2 border-t border-slate-100 pt-2 dark:border-slate-700/50">
          <p className="truncate text-[11px] text-muted-foreground">
            To: <span className="font-mono font-bold text-foreground">{activeAccount.upiId}</span>
          </p>
          {accounts.length > 1 && (
            <button type="button" onClick={toggleAccount} className="flex shrink-0 items-center gap-1 px-1.5 text-[11px] font-bold text-blue-600">
              <RefreshCw className="h-[11px] w-[11px]" aria-hidden="true" /> Switch Account
            </button>
          )}
        </div>
      </div>

      {/* Mode switcher */}
      <div className="flex gap-[3px] rounded-xl bg-slate-100 p-[3px] dark:bg-slate-800/70" role="tablist">
        {tabs.map((t) => (
          <button
            key={t.key}
            type="button"
            role="tab"
            aria-selected={activeTab === t.key}
            onClick={() => setActiveTab(t.key)}
            className={cn(
              'min-h-[34px] flex-1 rounded-lg text-xs transition',
              activeTab === t.key ? 'bg-card font-bold text-foreground shadow-sm' : 'font-medium text-muted-foreground'
            )}
          >
            {t.label}
          </button>
        ))}
      </div>

      {activeTab === 'apps' && (
        <div className="space-y-2">
          <div className="flex gap-2">
            {appTile(
              'gpay',
              <span className="text-lg font-black tracking-tight">
                <span className="text-[#4285F4]">G</span>
                <span className="text-[#EA4335]">P</span>
                <span className="text-[#FBBC04]">a</span>
                <span className="text-[#34A853]">y</span>
              </span>,
              'Pay with Google Pay'
            )}
            {appTile('phonepe', <span className="text-base font-black text-[#5F259F]">PhonePe</span>, 'Pay with PhonePe')}
          </div>
          <div className="flex gap-2">
            {appTile('paytm', <span className="text-base font-black text-[#00BAF2]">Paytm</span>, 'Pay with Paytm')}
            {appTile('generic', <span className="text-base font-black text-slate-800">Any UPI App</span>, 'Pay with any UPI app')}
          </div>
        </div>
      )}

      {activeTab === 'qr' && (
        <div className="flex flex-col items-center gap-2 py-1">
          <div className="rounded-2xl border border-border bg-white p-4">
            <QRCodeSVG value={upiUri} size={180} level="M" fgColor="#0f172a" bgColor="#ffffff" />
          </div>
          <p className="text-lg font-extrabold text-emerald-600 dark:text-emerald-400">₹{rupeesLabel}</p>
          <p className="font-mono text-[11px] text-muted-foreground">{activeAccount.upiId}</p>
          <Button type="button" size="sm" variant="outline" className="w-40" onClick={copyUpi}>
            {copiedField === 'upi' ? <Check className="h-3 w-3 text-emerald-600" /> : <Copy className="h-3 w-3" />}
            {copiedField === 'upi' ? 'Copied UPI ID! ✓' : 'Copy UPI ID'}
          </Button>
        </div>
      )}

      {activeTab === 'details' && (
        <div className="space-y-2">
          {detailRow('UPI ID (VPA)', activeAccount.upiId, 'upi', copyUpi)}
          {detailRow('Mobile Number', activeAccount.phone, 'phone', copyPhone)}
        </div>
      )}

      {/* Backup switcher */}
      {accounts.length > 1 &&
        (activeAccountIndex === 0 ? (
          <p className="text-center text-[11px] text-muted-foreground">
            Having trouble?{' '}
            <button type="button" onClick={toggleAccount} className="font-bold text-blue-600">
              Switch to {accounts[1].label}
            </button>
          </p>
        ) : (
          <div className="flex items-center gap-1.5 rounded-full bg-emerald-50 px-3 py-1 dark:bg-emerald-500/10">
            <CheckCircle2 className="h-[13px] w-[13px] text-emerald-600" aria-hidden="true" />
            <span className="flex-1 truncate text-[11px] font-semibold text-emerald-700">Using {activeAccount.label}</span>
            <button type="button" onClick={() => setActiveAccountIndex(0)} className="text-[11px] font-bold text-blue-600">
              Revert
            </button>
          </div>
        ))}

      {/* Confirm Payment */}
      <div className="space-y-2 border-t border-border pt-4">
        <p className="text-[13px] font-bold">Confirm Payment</p>

        {proofFile && proofUrl ? (
          <div className="flex items-center gap-2 rounded-xl border border-emerald-500 bg-emerald-50 p-2 dark:bg-emerald-500/10">
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img src={proofFile.previewUrl} alt="" className="h-9 w-9 rounded-md object-cover" />
            <div className="min-w-0 flex-1">
              <p className="truncate text-xs font-bold text-emerald-700">Receipt Attached</p>
              <p className="truncate text-[11px] text-muted-foreground">{proofFile.name}</p>
            </div>
            <Button type="button" variant="ghost" size="icon-sm" onClick={removeProof} aria-label="Remove">
              <Trash2 className="h-[15px] w-[15px] text-destructive" />
            </Button>
          </div>
        ) : (
          <>
            <input ref={fileInput} type="file" accept="image/jpeg,image/png,image/webp" className="hidden" onChange={(e) => handleAttachProof(e.target.files?.[0])} />
            <Button type="button" variant="outline" size="sm" className="w-full" disabled={busy} onClick={() => fileInput.current?.click()}>
              <Camera className="h-3.5 w-3.5" />
              {uploadingProof ? 'Uploading Receipt...' : 'Attach Receipt Screenshot (Optional)'}
            </Button>
          </>
        )}

        {canEditAmount && <label className="block space-y-1 text-sm font-medium">Amount paid (₹)
          <Input type="number" inputMode="decimal" min="0.01" max={rupees} step="0.01" value={paidAmount} onChange={event => setPaidAmount(event.target.value)} disabled={busy} />
        </label>}
        {!!reference && <p className="select-all text-xs text-muted-foreground">UPI note: {reference}</p>}
        <Input
          placeholder="12-digit UTR Number"
          value={transactionId}
          onChange={(e) => setTransactionId(e.target.value.toUpperCase())}
          disabled={busy}
          aria-label="UTR number"
          inputMode="numeric"
          className="uppercase"
        />

        <div className="flex gap-2">
          <Input type="date" value={paidDate} max={getTodayIST()} onChange={(e) => setPaidDate(e.target.value)} disabled={saving} aria-label="Paid date (India time)" />
          <Input type="time" value={paidTime} onChange={(e) => setPaidTime(e.target.value)} disabled={saving} aria-label="Paid time (India time)" />
        </div>

        <div className="space-y-1 pt-1">
          <Button type="button" className="w-full bg-emerald-600 text-white hover:bg-emerald-700" disabled={busy} onClick={onConfirmPayment}>
            <CheckCircle2 className="h-4 w-4" />
            {saving ? 'Submitting...' : `I've Paid ₹${formatIndianNumber(payRupees)}`}
          </Button>
          <button type="button" onClick={handleShareWhatsApp} className="mx-auto flex items-center gap-1.5 py-1 text-[11px] font-semibold text-emerald-700">
            <MessageCircle className="h-4 w-4" aria-hidden="true" /> Share receipt on WhatsApp
          </button>
        </div>
      </div>
    </div>
  )
}
