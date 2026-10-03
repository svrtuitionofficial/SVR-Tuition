'use client'

import { ArrowDownLeft, ArrowUpRight } from 'lucide-react'
import { formatDisplayDateIST } from '@/lib/date-utils'
import { categoryLabel, methodLabel, rupees, txnIsIn, type FinanceTxn } from '@/lib/finance-math'

/** One cashbook line (Flutter `FinanceTxnRow`). */
export function FinanceTxnRow({ txn }: { txn: FinanceTxn }) {
  const isIn = txnIsIn(txn)
  const meta = [categoryLabel(txn.category), methodLabel(txn.method), formatDisplayDateIST(txn.date), ...(txn.entry?.paidTo ? [txn.entry.paidTo] : [])].join(' · ')
  const Icon = isIn ? ArrowDownLeft : ArrowUpRight
  return (
    <div className="flex min-h-11 items-center gap-2 py-1">
      <span className={`flex h-9 w-9 shrink-0 items-center justify-center rounded-full ${isIn ? 'bg-emerald-600/10' : 'bg-rose-600/10'}`}>
        <Icon className={`h-4 w-4 ${isIn ? 'text-emerald-600' : 'text-rose-600'}`} aria-hidden="true" />
      </span>
      <div className="min-w-0 flex-1">
        <p className="truncate text-sm font-semibold text-foreground">{txn.title !== '' ? txn.title : categoryLabel(txn.category)}</p>
        <p className="truncate text-xs text-muted-foreground">{meta}</p>
      </div>
      <span className={`shrink-0 text-sm font-bold tabular-nums ${isIn ? 'text-emerald-600' : 'text-rose-600'}`}>
        {isIn ? '+' : '−'}
        {rupees(txn.amount)}
      </span>
    </div>
  )
}
