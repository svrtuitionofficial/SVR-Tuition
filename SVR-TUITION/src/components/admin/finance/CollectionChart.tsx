'use client'

import { monthNames, rupees, type FeeMonth } from '@/lib/finance-math'

const W = 600
const H = 120

/** Collected vs expected per fee month: paired bars, month labels and a legend below (Flutter `CollectionChart`). */
export function CollectionChart({ months }: { months: FeeMonth[] }) {
  const summary = months.map((m) => `${monthNames[m.month - 1]}: ${rupees(m.collected)} of ${rupees(m.expected)}`).join('; ')
  const top = months.reduce((mx, x) => Math.max(mx, x.expected, x.collected), 1)
  const slot = months.length > 0 ? W / months.length : W
  const bar = Math.min(16, slot * 0.3)
  const h = (v: number) => (H * v) / top
  return (
    <figure className="space-y-1" aria-label={`Collected versus expected fees. ${summary}`}>
      <svg viewBox={`0 0 ${W} ${H}`} className="h-[120px] w-full" preserveAspectRatio="none" role="img" aria-hidden="true">
        {months.map((m, i) => {
          const cx = slot * i + slot / 2
          const he = h(m.expected)
          const hc = h(m.collected)
          return (
            <g key={`${m.year}-${m.month}`}>
              <title>{`${monthNames[m.month - 1]} ${m.year}: collected ${rupees(m.collected)}, expected ${rupees(m.expected)}`}</title>
              {he > 0 && <rect x={cx - bar - 1} y={H - he} width={bar} height={he} rx={3} className="fill-muted-foreground/35" />}
              {hc > 0 && <rect x={cx + 1} y={H - hc} width={bar} height={hc} rx={3} className="fill-emerald-500" />}
            </g>
          )
        })}
        <line x1={0} x2={W} y1={H - 0.5} y2={H - 0.5} className="stroke-border" strokeWidth={1} />
      </svg>
      <div className="flex" aria-hidden="true">
        {months.map((m) => (
          <span key={`${m.year}-${m.month}`} className="flex-1 truncate text-center text-xs text-muted-foreground">
            {monthNames[m.month - 1].slice(0, 3)}
          </span>
        ))}
      </div>
      <figcaption className="flex flex-wrap gap-x-4 gap-y-1 text-xs text-muted-foreground">
        <span className="inline-flex items-center gap-1.5">
          <span className="inline-block h-2.5 w-2.5 rounded-sm bg-emerald-500" aria-hidden="true" />
          Collected
        </span>
        <span className="inline-flex items-center gap-1.5">
          <span className="inline-block h-2.5 w-2.5 rounded-sm bg-muted-foreground/35" aria-hidden="true" />
          Expected
        </span>
      </figcaption>
    </figure>
  )
}
