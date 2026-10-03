'use client'

import { useEffect, useState } from 'react'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import type { CsvMarkRow } from '@/lib/marks-csv'
import { cn } from '@/lib/utils'

const PAGE_SIZE = 30
const n = (v: number) => (Number.isInteger(v) ? String(v) : String(v))

interface Props {
  open: boolean
  title: string
  subtitle: string
  rows: CsvMarkRow[]
  onCancel: () => void
  onApply: (rows: CsvMarkRow[]) => void
}

/** "Review imported marks" sheet (Flutter `_CsvReviewSheet`): tap a row to exclude it; unmatched rows are skipped. */
export function CsvReviewDialog({ open, title, subtitle, rows: initial, onCancel, onApply }: Props) {
  const [rows, setRows] = useState<CsvMarkRow[]>(initial)
  const [visible, setVisible] = useState(PAGE_SIZE)

  useEffect(() => {
    setRows(initial)
    setVisible(PAGE_SIZE)
  }, [initial])

  const applyCount = rows.filter((r) => r.studentId && r.include && r.score !== null).length

  return (
    <DialogBase open={open} onOpenChange={(o) => { if (!o) onCancel() }} title={title} description={subtitle} size="md">
      <div className="max-h-[50vh] overflow-y-auto pr-1">
        {rows.slice(0, visible).map((r, i) => {
          const ok = !!r.studentId && r.score !== null
          return (
            <button
              key={`${r.raw}-${i}`}
              type="button"
              disabled={!ok}
              aria-pressed={ok ? r.include : undefined}
              onClick={() => setRows((prev) => prev.map((x, j) => (j === i ? { ...x, include: !x.include } : x)))}
              className={cn('flex w-full items-center gap-3 border-b border-border py-2 text-left', ok && r.include ? 'opacity-100' : 'opacity-50')}
            >
              <div className="min-w-0 flex-1">
                <p className="truncate text-sm font-medium">{r.studentName ?? r.raw}</p>
                <p className={cn('text-xs', ok ? 'text-muted-foreground' : 'text-destructive')}>
                  {!r.studentId ? 'No matching student' : r.score === null ? 'Invalid marks' : r.include ? 'Will apply' : 'Excluded'}
                </p>
              </div>
              <span className={cn('text-lg font-bold', ok ? 'text-green-600' : 'text-muted-foreground')}>{r.score === null ? '—' : n(r.score)}</span>
            </button>
          )
        })}
        {rows.length > visible ? (
          <Button type="button" variant="ghost" size="sm" className="mt-2 w-full" onClick={() => setVisible((v) => v + PAGE_SIZE)}>
            Show {Math.min(PAGE_SIZE, rows.length - visible)} more
          </Button>
        ) : null}
      </div>
      <div className="mt-4 flex gap-2">
        <Button type="button" variant="outline" className="flex-1" onClick={onCancel}>
          Cancel
        </Button>
        <Button type="button" className="flex-1" onClick={() => onApply(rows)}>
          Apply {applyCount}
        </Button>
      </div>
    </DialogBase>
  )
}
