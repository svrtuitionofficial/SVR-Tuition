'use client'

import { memo } from 'react'
import { BadgeCheck, CheckCircle2, Image as ImageIcon, IndianRupee, MessageCircle, Pencil, Receipt } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { formatRupees, MONTH_NAMES } from '@/lib/fee-format'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, normalizePaymentStatus } from '@/lib/payment-status'
import { familyPhone, nz, STATUS_VARIANT, type AdminStudent } from '@/lib/payments-admin'
import type { PaymentRow } from '@/lib/payments-common'
import { decodeHtml } from '@/lib/sanitize'
import { toWhatsAppNumber } from '@/lib/whatsapp'
import { cn } from '@/lib/utils'

interface Props {
  payment: PaymentRow
  student: AdminStudent | undefined
  isLast: boolean
  verifyingId: string | null
  onEdit: () => void
  onPreview: () => void
  onReceipt: () => void
  onVerify: (newStatus: 'paid' | 'failed') => void
  onWhatsApp: () => void
}

/** One payment in the "Payment Records" card. */
export const RecordRow = memo(function RecordRow({ payment: p, student: s, isLast, verifyingId, onEdit, onPreview, onReceipt, onVerify, onWhatsApp }: Props) {
  const status = normalizePaymentStatus(p.status) ?? ''
  const isPaid = isPaidLikePaymentStatus(p.status)
  const manualUnverified = nz(p.paid_by) && p.paid_by !== p.student_id && !nz(p.verified_by)
  const unverified = manualUnverified || (status === 'pending' && nz(p.proof_url))
  const busy = verifyingId !== null
  const mine = verifyingId === p.id
  const created = p.created_at ? new Date(p.created_at) : null
  const createdLabel = created && !Number.isNaN(created.getTime()) ? created.toLocaleDateString() : 'Invalid Date'

  return (
    <div className={cn('space-y-1.5 py-4', !isLast && 'border-b border-border')}>
      <div className="flex items-start justify-between gap-2">
        <div className="min-w-0 flex-1">
          <p className="truncate font-bold">{s && nz(s.full_name) ? s.full_name : 'Unknown Student'}</p>
          <p className="text-sm text-muted-foreground">{s?.email || 'No email'}</p>
        </div>
        <Button type="button" variant="ghost" size="icon-sm" onClick={onEdit} aria-label="Edit payment record" title="Edit payment record">
          <Pencil className="h-[15px] w-[15px]" />
        </Button>
      </div>
      <div className="flex items-center justify-between gap-2">
        <span className={cn('truncate text-xl font-bold', isPaid ? 'text-green-600' : 'text-foreground')}>{formatRupees(p.amount)}</span>
        <StatusBadge status={formatPaymentStatusLabel(p.status)} variant={STATUS_VARIANT[status] ?? 'neutral'} />
      </div>
      <p className="text-sm text-muted-foreground">
        Period: {p.month ? `${MONTH_NAMES[p.month - 1]} ${p.year}` : `${p.year}`} · Created: {createdLabel}
      </p>
      <div className="mt-1 space-y-2 rounded-xl bg-muted/50 p-4">
        {nz(p.description) ? <p className="whitespace-pre-wrap break-words text-sm">{decodeHtml(p.description)}</p> : <p className="text-sm italic text-muted-foreground">No description</p>}
        <div className="flex flex-wrap items-center gap-1 text-[11px] font-semibold uppercase tracking-wider text-muted-foreground">
          <span className="flex items-center gap-1 rounded-full border border-border/40 bg-background px-2 py-0.5">
            <Receipt className="h-3 w-3" aria-hidden="true" /> {nz(p.payment_method) ? p.payment_method : 'cash'}
          </span>
          {nz(p.transaction_id) && (
            <span className="flex max-w-[200px] items-center gap-1 truncate rounded-full border border-border/40 bg-background px-2 py-0.5 normal-case" title={p.transaction_id}>
              <IndianRupee className="h-3 w-3 shrink-0" aria-hidden="true" /> {p.transaction_id}
            </span>
          )}
          {unverified && <StatusBadge status="Needs Verification" variant="warning" />}
        </div>
        <div className="flex flex-wrap items-center gap-1 pt-1">
          {nz(p.proof_url) && (
            <Button type="button" size="sm" variant="outline" onClick={onPreview}>
              <ImageIcon className="h-3.5 w-3.5 text-blue-600" /> View Screenshot
            </Button>
          )}
          {isPaid && (
            <Button type="button" size="sm" variant="outline" onClick={onReceipt}>
              <Receipt className="h-3.5 w-3.5" /> Receipt
            </Button>
          )}
          {unverified || manualUnverified ? (
            <>
              <Button type="button" size="sm" className="bg-green-600 text-white hover:bg-green-700" onClick={() => onVerify('paid')} disabled={busy}>
                <BadgeCheck className="h-3.5 w-3.5" /> {mine ? 'Verifying...' : 'Verify'}
              </Button>
              <Button type="button" size="sm" variant="destructive" onClick={() => onVerify('failed')} disabled={busy}>
                Reject
              </Button>
            </>
          ) : (
            !isPaid && (
              <Button type="button" size="sm" variant="outline" onClick={() => onVerify('paid')} disabled={busy}>
                <CheckCircle2 className="h-3.5 w-3.5 text-green-600" /> {mine ? 'Marking...' : 'Mark Paid'}
              </Button>
            )
          )}
          {status === 'pending' && s && toWhatsAppNumber(familyPhone(s)) && (
            <Button type="button" size="sm" variant="outline" onClick={onWhatsApp}>
              <MessageCircle className="h-3.5 w-3.5 text-green-600" /> WhatsApp
            </Button>
          )}
        </div>
      </div>
    </div>
  )
})
