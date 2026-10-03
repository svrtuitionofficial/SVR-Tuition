'use client'

import { CheckCircle2, Clock } from 'lucide-react'
import { cn } from '@/lib/utils'
import { paymentMethodLabel } from '@/lib/payments-common'
import type { DuesPaymentRow, MonthDueState, StudentDuesSummary } from '@/lib/tuition-dues'

interface Props<P extends DuesPaymentRow> {
  dues: StudentDuesSummary<P>
  yearFilter: string
  onYearChanged: (year: string) => void
  onShowReceipt: (record: P) => void
  onPayMonth: (m: MonthDueState<P>) => void
}

const Dot = ({ className }: { className: string }) => <span className={cn('inline-block h-1.5 w-1.5 rounded-full', className)} aria-hidden="true" />

/** "Fee Tracker" card of the student Payments page: year pills, legend and the 12-month grid. */
export function FeeTrackerCard<P extends DuesPaymentRow>({ dues, yearFilter, onYearChanged, onShowReceipt, onPayMonth }: Props<P>) {
  function cell(state: MonthDueState<P>) {
    let box = 'bg-muted border-border text-foreground'
    let badge: React.ReactNode
    switch (state.status) {
      case 'paid':
        box = 'bg-emerald-50 border-emerald-200 text-emerald-800 dark:bg-emerald-500/10 dark:border-emerald-500/35 dark:text-emerald-300'
        badge = (
          <span className="flex items-center gap-1 text-[11px] font-bold text-emerald-700 dark:text-emerald-300">
            <CheckCircle2 className="h-3 w-3 text-emerald-600" aria-hidden="true" /> Paid
          </span>
        )
        break
      case 'verifying':
        box = 'bg-amber-50 border-amber-200 text-amber-800 dark:bg-amber-500/10 dark:border-amber-500/35 dark:text-amber-300'
        badge = (
          <span className="flex items-center gap-1 text-[11px] font-bold text-amber-700 dark:text-amber-300">
            <Clock className="h-3 w-3 text-amber-600" aria-hidden="true" /> Review
          </span>
        )
        break
      case 'overdue':
        box = 'bg-rose-50 border-rose-200 text-rose-700 dark:bg-rose-500/10 dark:border-rose-500/35 dark:text-rose-300'
        badge = (
          <span className="flex items-center gap-1 text-[11px] font-bold text-rose-700 dark:text-rose-300">
            <Dot className="bg-rose-500" /> Due
          </span>
        )
        break
      case 'due':
        box = 'bg-indigo-50 border-indigo-200 text-indigo-800 dark:bg-indigo-500/10 dark:border-indigo-500/45 dark:text-indigo-300'
        badge = (
          <span className="flex items-center gap-1 text-[11px] font-bold text-indigo-700 dark:text-indigo-300">
            <Dot className="bg-indigo-500" /> Current
          </span>
        )
        break
      case 'upcoming':
        box = 'bg-slate-50 border-slate-200 text-muted-foreground dark:bg-white/[0.02] dark:border-white/10'
        badge = <span className="text-[10px] font-semibold text-muted-foreground">Advance</span>
        break
      default:
        box = 'bg-muted border-transparent text-muted-foreground'
        badge = <span className="text-xs font-semibold text-muted-foreground">—</span>
    }

    const content = (
      <>
        <span className="text-xs font-extrabold tracking-wide">{state.shortMonthName}</span>
        {badge}
        {state.status === 'paid' && state.paymentRecord && (
          <span className="text-[9.5px] text-muted-foreground">{paymentMethodLabel((state.paymentRecord as { payment_method?: unknown }).payment_method)}</span>
        )}
      </>
    )
    const base = cn('flex min-h-[68px] w-full flex-col items-center justify-center gap-1 rounded-xl border-[1.5px] px-0.5 py-2 text-center transition', box)

    if (state.status === 'paid' && state.paymentRecord) {
      const record = state.paymentRecord
      return (
        <button key={state.month} type="button" className={cn(base, 'hover:brightness-95')} onClick={() => onShowReceipt(record)} aria-label={`${state.shortMonthName} paid, view receipt`}>
          {content}
        </button>
      )
    }
    if (state.canPay) {
      return (
        <button key={state.month} type="button" className={cn(base, 'hover:brightness-95')} onClick={() => onPayMonth(state)} aria-label={`Pay fee for ${state.shortMonthName}`}>
          {content}
        </button>
      )
    }
    return (
      <div key={state.month} className={base}>
        {content}
      </div>
    )
  }

  return (
    <div className="rounded-2xl border border-border bg-card p-4 text-card-foreground">
      <div className="flex items-center justify-between gap-3 px-1 pb-3 pt-1">
        <h2 className="truncate text-base font-extrabold">Fee Tracker</h2>
        <div className="flex max-w-[60%] gap-1 overflow-x-auto" role="tablist" aria-label="Year">
          {dues.availableYears.map((y) => {
            const selected = String(y) === yearFilter
            return (
              <button
                key={y}
                type="button"
                role="tab"
                aria-selected={selected}
                onClick={() => onYearChanged(String(y))}
                className={cn(
                  'shrink-0 rounded-full px-3 py-1 text-xs transition',
                  selected ? 'bg-primary font-extrabold text-primary-foreground' : 'bg-slate-100 font-semibold text-muted-foreground dark:bg-white/[0.06]'
                )}
              >
                {y}
              </button>
            )
          })}
        </div>
      </div>

      <div className="mb-1 flex flex-wrap justify-around gap-x-3 gap-y-1 border-b border-border px-1 pb-3 text-[11px] text-muted-foreground">
        <span className="flex items-center gap-1.5"><Dot className="h-[7px] w-[7px] bg-emerald-500" /> Paid</span>
        <span className="flex items-center gap-1.5"><Dot className="h-[7px] w-[7px] bg-rose-500" /> Due</span>
        <span className="flex items-center gap-1.5"><Dot className="h-[7px] w-[7px] bg-indigo-500" /> Current</span>
        <span className="flex items-center gap-1.5"><Dot className="h-[7px] w-[7px] bg-slate-400" /> Advance</span>
      </div>

      <div className="grid grid-cols-4 gap-2 pt-2">{dues.months.map(cell)}</div>
    </div>
  )
}
