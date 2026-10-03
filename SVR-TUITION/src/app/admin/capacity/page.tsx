'use client'

import { useCallback, useMemo, useState } from 'react'
import Link from 'next/link'
import { useRouter } from 'next/navigation'
import { CalendarX, ChevronRight, Grid3x3 } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { DialogBase } from '@/components/ui/DialogBase'
import { PageState } from '@/components/ui/PageState'
import { useDataCache } from '@/hooks/use-data-cache'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { createClient } from '@/lib/supabase/client'
import { cn } from '@/lib/utils'
import {
  buildCapacityGrid,
  capacityBatchFromRow,
  capacityDays,
  capacityFill,
  capacityHourLabel,
  capacityTone,
  capacityTotals,
  formatPct,
  gridAt,
  rankCapacity,
  type CapacityBatch,
  type CapacityGrid,
  type CapacityTone,
} from '@/lib/batch-capacity'

// ---------------------------------------------------------------------------------------------------
// Data: two requests in one parallel round, no per-batch lookups.
// ---------------------------------------------------------------------------------------------------

async function loadCapacity(): Promise<CapacityBatch[]> {
  const supabase = createClient()
  const enrollments: Array<{ batch_id: string }> = []
  const pageEnrollments = async () => {
    const PAGE = 1000
    for (let from = 0; from < 50_000; from += PAGE) {
      const { data, error } = await supabase
        .from('enrollments')
        .select('batch_id')
        .eq('is_active', true)
        .order('id')
        .range(from, from + PAGE - 1)
      if (error) throw error
      enrollments.push(...((data as Array<{ batch_id: string }>) || []))
      if (!data || data.length < PAGE) break
    }
  }
  const [batchesRes] = await Promise.all([
    supabase.from('batches').select('id, name, subject, capacity, schedule').eq('is_active', true).order('name', { ascending: true }),
    pageEnrollments(),
  ])
  if (batchesRes.error) throw batchesRes.error
  const counts = new Map<string, number>()
  for (const r of enrollments) counts.set(r.batch_id, (counts.get(r.batch_id) ?? 0) + 1)
  return ((batchesRes.data as Record<string, unknown>[]) || []).map((r) => capacityBatchFromRow(r, counts.get(String(r.id)) ?? 0))
}

const toneText: Record<CapacityTone, string> = {
  red: 'text-red-600 dark:text-red-400',
  amber: 'text-amber-600 dark:text-amber-400',
  emerald: 'text-emerald-600 dark:text-emerald-400',
  blue: 'text-blue-600 dark:text-blue-400',
}
const toneBg: Record<CapacityTone, string> = {
  red: 'bg-red-500',
  amber: 'bg-amber-500',
  emerald: 'bg-emerald-500',
  blue: 'bg-blue-500',
}
const toneCell: Record<CapacityTone, string> = {
  red: 'border-red-500/50 bg-red-500',
  amber: 'border-amber-500/50 bg-amber-500',
  emerald: 'border-emerald-500/50 bg-emerald-500',
  blue: 'border-blue-500/50 bg-blue-500',
}

// ---------------------------------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------------------------------

export default function AdminCapacityPage() {
  const router = useRouter()
  const { data: batches, error, isLoading, mutate } = useDataCache(loadCapacity, { ttl: 60000, cacheKey: 'admin-capacity' })
  const refresh = useCallback(() => {
    void mutate()
  }, [mutate])
  useOnlineSync(refresh)

  const list = useMemo(() => batches ?? [], [batches])
  const grid = useMemo(() => buildCapacityGrid(list), [list])
  const ranks = useMemo(() => rankCapacity(list), [list])
  const totals = useMemo(() => capacityTotals(list), [list])
  const [sheet, setSheet] = useState<{ title: string; list: CapacityBatch[] } | null>(null)

  const openList = (title: string, items: CapacityBatch[]) => setSheet({ title, list: items })

  if (isLoading && !batches) {
    return <PageState isLoading loadingMessage="Loading batch capacity..." />
  }

  const header = (
    <div>
      <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Batch Capacity</h1>
      <p className="text-gray-500 dark:text-gray-400 mt-1">Fill rate of every active batch by weekday and start time.</p>
    </div>
  )

  if (error && !batches) {
    return (
      <div className="space-y-6">
        {header}
        <PageState isError error={error} onRetry={refresh} />
      </div>
    )
  }

  if (list.length === 0) {
    return (
      <div className="space-y-6">
        {header}
        <PageState
          isEmpty
          emptyTitle="No active batches"
          emptyDescription="Batch capacity shows here once a batch is active."
          emptyAction={{ label: 'Open Batches', onClick: () => router.push('/admin/batches'), icon: <Grid3x3 className="h-4 w-4" /> }}
        />
      </div>
    )
  }

  const sheetTotals = sheet ? capacityTotals(sheet.list) : null

  return (
    <div className="space-y-6">
      {header}

      <div className="grid grid-cols-2 gap-3 md:grid-cols-4 md:gap-4">
        <StatTile label="Active batches" value={String(list.length)} className="text-indigo-600 dark:text-indigo-400" />
        <StatTile label="Seats filled" value={`${totals.enrolled}/${totals.capacity}`} className="text-emerald-600 dark:text-emerald-400" />
        <StatTile label="Overall fill" value={formatPct(totals.fill)} className={toneText[capacityTone(totals.fill)]} />
        <StatTile label="Over 90% full" value={String(ranks.over.length)} className="text-red-600 dark:text-red-400" />
      </div>

      <Card>
        <CardHeader>
          <CardTitle>Weekly heatmap</CardTitle>
          <p className="text-sm text-muted-foreground">Seats filled per time slot. Tap a slot to see its batches.</p>
        </CardHeader>
        <CardContent className="space-y-3">
          {grid.rows.length === 0 ? (
            <p className="text-sm text-muted-foreground">No batch has class days set yet.</p>
          ) : (
            <CapacityHeatmap grid={grid} onCell={(hour, day, items) => openList(`${capacityDays[day]} · ${capacityHourLabel(hour)}`, items)} />
          )}
          <Legend />
          {grid.unplaced.length > 0 && (
            <div>
              <Button type="button" variant="ghost" size="sm" onClick={() => openList('No class days set', grid.unplaced)}>
                <CalendarX className="h-4 w-4 text-primary" />
                {grid.unplaced.length} without class days
              </Button>
            </div>
          )}
        </CardContent>
      </Card>

      <div className="grid grid-cols-1 gap-6 lg:grid-cols-2">
        <RankCard title="Over 90% full" empty="No batch is above 90% full." list={ranks.over} suggestion="Consider opening a new batch" />
        <RankCard title="Under 40% full" empty="Every batch is at least 40% full." list={ranks.under} suggestion="Consider merging or promoting this batch" />
      </div>

      <DialogBase
        open={sheet !== null}
        onOpenChange={(open) => {
          if (!open) setSheet(null)
        }}
        title={sheet?.title ?? ''}
        description={
          sheet && sheetTotals
            ? `${sheet.list.length} batch${sheet.list.length === 1 ? '' : 'es'} · ${sheetTotals.enrolled}/${sheetTotals.capacity} seats · ${formatPct(sheetTotals.fill)}`
            : undefined
        }
        size="lg"
      >
        <div className="divide-y divide-border/50">
          {sheet?.list.map((b) => (
            <CapacityBatchRow key={b.id} batch={b} onOpen={() => setSheet(null)} />
          ))}
        </div>
      </DialogBase>
    </div>
  )
}

function StatTile({ label, value, className }: { label: string; value: string; className?: string }) {
  return (
    <div className="rounded-2xl border border-border/50 bg-card p-4">
      <p className={cn('text-2xl font-bold tabular-nums', className)}>{value}</p>
      <p className="text-xs text-muted-foreground mt-1">{label}</p>
    </div>
  )
}

function RankCard({ title, empty, list, suggestion }: { title: string; empty: string; list: CapacityBatch[]; suggestion: string }) {
  return (
    <Card>
      <CardHeader>
        <CardTitle>
          {title} ({list.length})
        </CardTitle>
      </CardHeader>
      <CardContent>
        {list.length === 0 ? (
          <p className="text-sm text-muted-foreground">{empty}</p>
        ) : (
          <div className="divide-y divide-border/50">
            {list.map((b) => (
              <CapacityBatchRow key={b.id} batch={b} suggestion={suggestion} />
            ))}
          </div>
        )}
      </CardContent>
    </Card>
  )
}

/** Days across, hour slots down. Scrolls sideways on narrow screens. */
function CapacityHeatmap({ grid, onCell }: { grid: CapacityGrid; onCell: (hour: number | null, day: number, batches: CapacityBatch[]) => void }) {
  return (
    <div className="overflow-x-auto -mx-2 px-2">
      <table className="w-full min-w-[430px] border-separate border-spacing-1">
        <thead>
          <tr>
            <th className="w-16" />
            {capacityDays.map((d) => (
              <th key={d} className="text-xs font-medium text-muted-foreground text-center pb-1">
                {d}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {grid.rows.map((hour) => (
            <tr key={hour === null ? 'x' : hour}>
              <th scope="row" className="text-xs font-medium text-muted-foreground text-left pr-2 whitespace-nowrap">
                {capacityHourLabel(hour)}
              </th>
              {capacityDays.map((_, day) => {
                const items = gridAt(grid, hour, day)
                if (items.length === 0) {
                  return (
                    <td key={day} aria-label={`${capacityDays[day]} ${capacityHourLabel(hour)}: no batches`} className="h-12">
                      <div className="h-12 rounded-lg border border-border flex items-center justify-center text-xs text-muted-foreground">–</div>
                    </td>
                  )
                }
                const t = capacityTotals(items)
                const tone = capacityTone(t.fill)
                return (
                  <td key={day} className="h-12">
                    <button
                      type="button"
                      onClick={() => onCell(hour, day, items)}
                      aria-label={`${capacityDays[day]} ${capacityHourLabel(hour)}: ${t.enrolled} of ${t.capacity} seats filled`}
                      className={cn('h-12 w-full rounded-lg border flex flex-col items-center justify-center text-xs transition hover:brightness-110', toneCell[tone])}
                      style={{ opacity: 0.35 + 0.65 * Math.min(1, Math.max(0, t.fill)) }}
                    >
                      <span className="font-semibold tabular-nums text-foreground">
                        {t.enrolled}/{t.capacity}
                      </span>
                      <span className="tabular-nums text-foreground/80">{formatPct(t.fill)}</span>
                    </button>
                  </td>
                )
              })}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}

function Legend() {
  const items: Array<[string, number]> = [
    ['< 40%', 0],
    ['40–74%', 0.5],
    ['75–89%', 0.8],
    ['≥ 90%', 0.95],
  ]
  return (
    <div className="flex flex-wrap gap-x-4 gap-y-1">
      {items.map(([label, f]) => (
        <span key={label} className="inline-flex items-center gap-1 text-xs text-muted-foreground">
          <span className={cn('inline-block h-2.5 w-2.5 rounded-full', toneBg[capacityTone(f)])} />
          {label}
        </span>
      ))}
    </div>
  )
}

/** One batch with its fill bar; optional suggestion line and roster link. */
function CapacityBatchRow({ batch, suggestion, onOpen }: { batch: CapacityBatch; suggestion?: string; onOpen?: () => void }) {
  const fill = capacityFill(batch)
  const tone = capacityTone(fill)
  return (
    <div className="flex items-center gap-3 py-3">
      <div className="min-w-0 flex-1 space-y-1">
        <p className="font-medium text-sm leading-snug">{batch.name}</p>
        <p className="text-xs text-muted-foreground tabular-nums">
          {batch.subject ? `${batch.subject} · ` : ''}
          {batch.enrolled}/{batch.capacity} seats · {formatPct(fill)}
        </p>
        <div className="h-1.5 w-full rounded-full bg-muted overflow-hidden">
          <div className={cn('h-full rounded-full', toneBg[tone])} style={{ width: `${Math.min(1, Math.max(0, fill)) * 100}%` }} />
        </div>
        {suggestion && <p className={cn('text-xs', toneText[tone])}>{suggestion}</p>}
      </div>
      <Link
        href={`/admin/batches/${batch.id}/enrollments`}
        onClick={onOpen}
        aria-label={`Open ${batch.name} roster`}
        className="shrink-0 inline-flex h-11 w-11 items-center justify-center rounded-xl text-muted-foreground hover:bg-accent"
      >
        <ChevronRight className="h-5 w-5" />
      </Link>
    </div>
  )
}
