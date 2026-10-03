'use client'

import { Input } from '@/components/ui/input'
import { cn } from '@/lib/utils'
import { periodKinds, periodLabels, rangeLabel, type DateRange, type PeriodKind } from '@/lib/finance-math'

/** Period chips + custom range inputs + the resolved range label (Flutter `FinancePeriodBar`). */
export function FinancePeriodBar({
  kind,
  range,
  today,
  onChange,
}: {
  kind: PeriodKind
  range: DateRange
  today: string
  onChange: (kind: PeriodKind, custom: DateRange | null) => void
}) {
  return (
    <div className="space-y-2">
      <div className="-mx-4 flex gap-2 overflow-x-auto px-4 pb-1 lg:mx-0 lg:px-0" role="radiogroup" aria-label="Period">
        {periodKinds.map((k) => (
          <button
            key={k}
            type="button"
            role="radio"
            aria-checked={kind === k}
            onClick={() => onChange(k, k === 'custom' ? range : null)}
            className={cn(
              'h-9 shrink-0 rounded-full border px-4 text-sm font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40',
              kind === k ? 'border-primary bg-primary text-primary-foreground' : 'border-border bg-card text-foreground hover:bg-muted'
            )}
          >
            {periodLabels[k]}
          </button>
        ))}
      </div>
      {kind === 'custom' && (
        <div className="grid grid-cols-2 gap-2">
          <label className="space-y-1">
            <span className="text-xs font-medium text-muted-foreground">From</span>
            <Input type="date" value={range.start} max={today} onChange={(e) => e.target.value && onChange('custom', { start: e.target.value, end: range.end })} />
          </label>
          <label className="space-y-1">
            <span className="text-xs font-medium text-muted-foreground">To</span>
            <Input type="date" value={range.end} max={today} onChange={(e) => e.target.value && onChange('custom', { start: range.start, end: e.target.value })} />
          </label>
        </div>
      )}
      <p className="text-sm text-muted-foreground">{rangeLabel(range)}</p>
    </div>
  )
}
