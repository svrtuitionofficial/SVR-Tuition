'use client'

import { memo } from 'react'
import { Calendar, Image as ImageIcon, MessageCircle, Plus } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { formatRupees, MONTH_NAMES } from '@/lib/fee-format'
import { isPendingPaymentStatus } from '@/lib/payment-status'
import { familyPhone, nz, studentLabel, type StudentDuesItem } from '@/lib/payments-admin'
import type { PaymentRow } from '@/lib/payments-common'
import { cn } from '@/lib/utils'

interface Props {
  item: StudentDuesItem
  isLast: boolean
  onRecord: (studentId: string, month: number | undefined, year: number | undefined, amountPaise: number | undefined) => void
  onReviewProof: (payment: PaymentRow, studentName: string) => void
  onSetStartMonth: () => void
  onRemind: () => void
}

/** One student in the "Student Dues Ledger" card. */
export const LedgerRow = memo(function LedgerRow({ item, isLast, onRecord, onReviewProof, onSetStartMonth, onRemind }: Props) {
  const s = item.student
  const dues = item.dues
  const hasDues = dues.totalDuePaise > 0
  const pendingVerification = item.payments.find((p) => isPendingPaymentStatus(p.status) && (nz(p.proof_url) || nz(p.transaction_id)))
  const joined = s.created_at ? new Date(s.created_at) : null
  const joinedLabel = joined && !Number.isNaN(joined.getTime()) ? joined.toLocaleDateString('en-IN', { month: 'short', year: 'numeric' }) : 'Invalid Date'
  const now = new Date()

  return (
    <div className={cn('space-y-1 py-4', !isLast && 'border-b border-border')}>
      <div className="flex items-center gap-2">
        <UserAvatar name={studentLabel(s)} size="md" />
        <div className="min-w-0 flex-1">
          <p className="truncate font-extrabold">{studentLabel(s)}</p>
          <p className="text-xs text-muted-foreground">
            {familyPhone(s) ?? s.email} • Joined {joinedLabel}
          </p>
        </div>
        <div className="flex shrink-0 flex-col items-end gap-0.5">
          {pendingVerification && <StatusBadge status="Needs Verification" variant="warning" />}
          <StatusBadge status={hasDues ? `${formatRupees(dues.totalDuePaise)} Due` : 'Cleared ✓'} variant={hasDues ? 'error' : 'success'} />
        </div>
      </div>

      {dues.unpaidMonths.length > 0 ? (
        <div className="space-y-1 pt-1">
          <p className="text-xs text-muted-foreground">Unpaid Months (tap chip to record payment):</p>
          <div className="flex flex-wrap gap-1">
            {dues.unpaidMonths.map((m) => {
              const overdue = m.status === 'overdue'
              return (
                <button
                  key={`${m.year}-${m.month}`}
                  type="button"
                  onClick={() => onRecord(s.id, m.month, m.year, m.amountPaise)}
                  className={cn(
                    'rounded-md border px-2 py-1 text-xs font-bold transition hover:brightness-95',
                    overdue
                      ? 'border-red-500 bg-red-50 text-red-700 dark:bg-red-500/20'
                      : 'border-indigo-400 bg-indigo-50 text-indigo-700 dark:bg-indigo-500/20'
                  )}
                >
                  {m.shortMonthName} {m.year}: {formatRupees(m.amountPaise)}
                </button>
              )
            })}
          </div>
        </div>
      ) : (
        <p className="pt-0.5 text-xs text-emerald-600">✓ All tuition fees paid up to date through {MONTH_NAMES[now.getMonth()]}</p>
      )}

      <div className="flex flex-wrap items-center justify-end gap-1 pt-1.5">
        {pendingVerification && (
          <Button
            type="button"
            size="sm"
            className="bg-amber-600 text-white hover:bg-amber-700"
            onClick={() => onReviewProof(pendingVerification, nz(s.full_name) ? s.full_name : s.email || 'Student')}
          >
            <ImageIcon className="h-3.5 w-3.5" /> Review Proof
          </Button>
        )}
        <Button type="button" size="sm" onClick={() => onRecord(s.id, dues.oldestUnpaidMonth?.month, dues.oldestUnpaidMonth?.year, dues.oldestUnpaidMonth?.amountPaise)}>
          <Plus className="h-3.5 w-3.5" /> Record Payment
        </Button>
        <Button type="button" size="sm" variant="outline" onClick={onSetStartMonth}>
          <Calendar className="h-3.5 w-3.5" /> Set Start Month
        </Button>
        {hasDues && familyPhone(s) && (
          <Button type="button" size="sm" variant="outline" onClick={onRemind}>
            <MessageCircle className="h-3.5 w-3.5 text-green-600" /> Remind (WhatsApp)
          </Button>
        )}
      </div>
    </div>
  )
})
