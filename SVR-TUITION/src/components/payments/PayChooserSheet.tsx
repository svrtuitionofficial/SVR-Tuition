'use client'

import { ArrowRight } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import { formatRupees } from '@/lib/fee-format'
import { cn } from '@/lib/utils'
import type { DuesPaymentRow, MonthDueState, StudentDuesSummary } from '@/lib/tuition-dues'

interface Props<P extends DuesPaymentRow> {
  open: boolean
  onOpenChange: (open: boolean) => void
  /** Student: "Choose Fee Period"; parent: "Select Tuition Period". */
  title: string
  dues: StudentDuesSummary<P>
  onPayTotalOutstanding: () => void
  onPayBackDues: () => void
  onPayMonth: (m: MonthDueState<P>) => void
}

/** Quick-pay chooser sheet. Each option closes the sheet first, then hands off to the payment modal. */
export function PayChooserSheet<P extends DuesPaymentRow>({ open, onOpenChange, title, dues, onPayTotalOutstanding, onPayBackDues, onPayMonth }: Props<P>) {
  const pick = (action: () => void) => {
    onOpenChange(false)
    action()
  }

  const current = dues.currentMonthState
  const oldest = dues.oldestUnpaidMonth
  const next = dues.nextMonthState
  const overdueCount = dues.unpaidMonths.filter((m) => m.status === 'overdue').length

  function option(opts: { key: string; box: string; dot: string; pillClass: string; pill: string; title: string; amount: string; amountClass: string; button: React.ReactNode; onClick: () => void }) {
    return (
      <div
        key={opts.key}
        role="button"
        tabIndex={0}
        onClick={opts.onClick}
        onKeyDown={(e) => {
          if (e.key === 'Enter' || e.key === ' ') {
            e.preventDefault()
            opts.onClick()
          }
        }}
        className={cn('flex cursor-pointer items-center gap-4 rounded-2xl border-[1.5px] p-4 transition hover:brightness-[0.98]', opts.box)}
      >
        <div className="min-w-0 flex-1">
          <div className={cn('flex items-center gap-1.5 text-[11px] font-bold tracking-wide', opts.pillClass)}>
            <span className={cn('h-1.5 w-1.5 shrink-0 rounded-full', opts.dot)} aria-hidden="true" />
            <span className="truncate">{opts.pill}</span>
          </div>
          <p className="mt-1 text-lg font-extrabold leading-tight">{opts.title}</p>
        </div>
        <div className="flex shrink-0 flex-col items-end gap-1.5">
          <span className={cn('text-lg font-extrabold', opts.amountClass)}>{opts.amount}</span>
          {opts.button}
        </div>
      </div>
    )
  }

  const options: React.ReactNode[] = []

  // Option 1: Total Outstanding Dues (Bulk)
  if (dues.unpaidMonths.length > 1) {
    options.push(
      option({
        key: 'total',
        box: 'border-rose-500 bg-rose-50 dark:border-rose-500/50 dark:bg-rose-500/10',
        dot: 'bg-rose-600',
        pillClass: 'text-rose-700 dark:text-rose-300',
        pill: `All Outstanding (${dues.unpaidMonths.length} Months)`,
        title: 'Clear Total Balance',
        amount: formatRupees(dues.totalDuePaise),
        amountClass: 'text-rose-600',
        onClick: () => pick(onPayTotalOutstanding),
        button: (
          <Button type="button" size="sm" className="rounded-full bg-rose-600 px-3.5 text-white hover:bg-rose-700" onClick={(e) => { e.stopPropagation(); pick(onPayTotalOutstanding) }}>
            Pay All <ArrowRight className="h-3.5 w-3.5" />
          </Button>
        ),
      })
    )
  }

  // Option 2: Past Back Dues Only
  if (dues.previousDuesPaise > 0 && dues.previousDuesPaise !== dues.totalDuePaise) {
    options.push(
      option({
        key: 'back',
        box: 'border-amber-200 bg-amber-50 dark:border-amber-500/50 dark:bg-amber-500/10',
        dot: 'bg-amber-600',
        pillClass: 'text-amber-800 dark:text-amber-300',
        pill: `Back Dues (${overdueCount} Months)`,
        title: 'Past Arrears Only',
        amount: formatRupees(dues.previousDuesPaise),
        amountClass: 'text-amber-600',
        onClick: () => pick(onPayBackDues),
        button: (
          <Button type="button" size="sm" className="rounded-full bg-amber-600 px-3.5 text-white hover:bg-amber-700" onClick={(e) => { e.stopPropagation(); pick(onPayBackDues) }}>
            Pay Back Dues <ArrowRight className="h-3.5 w-3.5" />
          </Button>
        ),
      })
    )
  }

  // Option 3: Current Month
  if (current && current.status === 'due') {
    options.push(
      option({
        key: 'current',
        box: 'border-indigo-200 bg-indigo-50 dark:border-indigo-500/40 dark:bg-indigo-500/10',
        dot: 'bg-indigo-600',
        pillClass: 'text-indigo-700 dark:text-indigo-300',
        pill: 'Current Month',
        title: `${current.monthName} ${current.year}`,
        amount: formatRupees(current.amountPaise),
        amountClass: 'text-indigo-600',
        onClick: () => pick(() => onPayMonth(current)),
        button: (
          <Button type="button" size="sm" className="rounded-full bg-indigo-600 px-3.5 text-white hover:bg-indigo-700" onClick={(e) => { e.stopPropagation(); pick(() => onPayMonth(current)) }}>
            Pay This Mo
          </Button>
        ),
      })
    )
  }

  // Option 4: Oldest Single Due Month
  if (oldest && oldest !== current && dues.unpaidMonths.length > 1) {
    options.push(
      option({
        key: 'oldest',
        box: 'border-border bg-card',
        dot: 'bg-slate-500',
        pillClass: 'text-muted-foreground',
        pill: 'Oldest Single Month',
        title: `${oldest.monthName} ${oldest.year}`,
        amount: formatRupees(oldest.amountPaise),
        amountClass: 'text-foreground',
        onClick: () => pick(() => onPayMonth(oldest)),
        button: (
          <Button type="button" size="sm" variant="outline" className="rounded-full px-3.5" onClick={(e) => { e.stopPropagation(); pick(() => onPayMonth(oldest)) }}>
            Pay 1 Month
          </Button>
        ),
      })
    )
  }

  // Option 5: Next Month Advance
  if (next && next.status !== 'paid' && next.status !== 'verifying') {
    options.push(
      option({
        key: 'next',
        box: 'border-border bg-card',
        dot: 'bg-slate-500',
        pillClass: 'text-muted-foreground',
        pill: 'Advance Payment',
        title: `${next.monthName} ${next.year}`,
        amount: formatRupees(next.amountPaise),
        amountClass: 'text-foreground',
        onClick: () => pick(() => onPayMonth(next)),
        button: (
          <Button type="button" size="sm" variant="outline" className="rounded-full px-3.5" onClick={(e) => { e.stopPropagation(); pick(() => onPayMonth(next)) }}>
            Pay Advance
          </Button>
        ),
      })
    )
  }

  return (
    <DialogBase open={open} onOpenChange={onOpenChange} title={title} size="md">
      {options.length === 0 ? (
        <div className="py-6 text-center">
          <p className="font-semibold">Nothing to pay right now</p>
          <p className="mt-1 text-sm text-muted-foreground">Every month up to next month is cleared. New dues show up here automatically.</p>
        </div>
      ) : (
        <div className="space-y-4 pt-1">{options}</div>
      )}
    </DialogBase>
  )
}
