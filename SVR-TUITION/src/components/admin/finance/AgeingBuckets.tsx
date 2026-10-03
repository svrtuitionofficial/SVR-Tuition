'use client'

import { cn } from '@/lib/utils'
import { rupees, type AgeBucket } from '@/lib/finance-math'

const tints = [
  { text: 'text-amber-600', selected: 'border-amber-600 bg-amber-600/10' },
  { text: 'text-orange-600', selected: 'border-orange-600 bg-orange-600/10' },
  { text: 'text-rose-600', selected: 'border-rose-600 bg-rose-600/10' },
]

/** Overdue ageing: one tappable tile per bucket (count + amount). `onTap` null hides the tap affordance. */
export function AgeingBuckets({ buckets, onTap, selected }: { buckets: AgeBucket[]; onTap?: ((index: number) => void) | null; selected?: number | null }) {
  return (
    <div className="grid grid-cols-1 gap-2 sm:grid-cols-3">
      {buckets.map((b, i) => {
        const tint = tints[i] ?? tints[2]
        const body = (
          <>
            <p className="truncate text-xs text-muted-foreground">{b.label}</p>
            <p className={cn('truncate text-base font-extrabold tabular-nums', tint.text)}>{rupees(b.amount)}</p>
            <p className="text-xs tabular-nums text-muted-foreground">
              {b.count} payment{b.count === 1 ? '' : 's'} · {b.students.length} student{b.students.length === 1 ? '' : 's'}
            </p>
          </>
        )
        const cls = cn('flex min-h-11 flex-col items-start rounded-xl border p-2 text-left', selected === i ? tint.selected : 'border-transparent bg-muted')
        return onTap ? (
          <button key={b.label} type="button" onClick={() => onTap(i)} aria-label={`Overdue ${b.label}: ${b.count} payments`} className={cn(cls, 'transition-colors hover:border-border focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40')}>
            {body}
          </button>
        ) : (
          <div key={b.label} className={cls}>
            {body}
          </div>
        )
      })}
    </div>
  )
}
