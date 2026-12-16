'use client'

import { useState } from 'react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { attendanceDateRange } from '@/lib/attendance-dates'
import type { StudentAttendance } from '@/hooks/use-offline-attendance'

export function MultiDayAttendance({
  batchId,
  students,
  today,
  onSaved,
}: {
  batchId: string
  students: StudentAttendance[]
  today: string
  onSaved: () => void
}) {
  const [start, setStart] = useState(today)
  const [end, setEnd] = useState(today)
  const [skipSundays, setSkipSundays] = useState(true)
  const [dates, setDates] = useState<string[]>([])
  const [saving, setSaving] = useState(false)
  const [progress, setProgress] = useState('')

  function add(range: boolean) {
    try {
      const added = attendanceDateRange(start, range ? end : start, today, {
        skipSundays: range ? skipSundays : false,
      })
      const next = [...new Set([...dates, ...added])].sort()
      if (next.length > 31) throw new Error('Select at most 31 days per save.')
      setDates(next)
      setProgress('')
    } catch (e) {
      toast.error((e as Error).message)
    }
  }

  async function save() {
    if (
      !window.confirm(
        `Apply the displayed attendance statuses for ${students.length} student${students.length === 1 ? '' : 's'} to ${dates.length} day${dates.length === 1 ? '' : 's'}? Existing attendance on those days will be replaced.`
      )
    ) {
      return
    }
    setSaving(true)
    const failed: string[] = []
    let savedCount = 0
    for (const [i, date] of dates.entries()) {
      setProgress(`Saving ${i + 1}/${dates.length}: ${date}`)
      try {
        const res = await fetch('/api/tutor/attendance/save-sheet', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            batchId,
            date,
            entries: students.map((s) => ({
              studentId: s.id,
              status: s.status,
              lateMinutes: null,
            })),
          }),
        })
        const data = await res.json().catch(() => ({}))
        if (!res.ok) throw new Error(data.error || 'Save failed')
        savedCount++
      } catch (e) {
        failed.push(date)
        toast.error(`${date}: ${(e as Error).message}`)
      }
    }
    setDates(failed)
    setProgress(
      failed.length
        ? `${savedCount} saved; ${failed.length} failed. Only failed days remain selected for retry.`
        : `All ${savedCount} selected day${savedCount === 1 ? '' : 's'} saved.`
    )
    setSaving(false)
    if (savedCount > 0) {
      toast.success(`Saved attendance for ${savedCount} day${savedCount === 1 ? '' : 's'}`)
      onSaved()
    }
  }

  return (
    <details className="rounded-2xl border border-border bg-card p-4">
      <summary className="cursor-pointer font-semibold text-sm">
        Mark multiple days {dates.length > 0 ? `(${dates.length} selected)` : ''}
      </summary>
      <p className="my-2 text-xs sm:text-sm text-muted-foreground">
        Apply the displayed roster statuses ({students.length} student{students.length === 1 ? '' : 's'}) to a range or individual dates. Remove any holidays before saving. Existing entries will be replaced.
      </p>
      <fieldset disabled={saving} className="space-y-3">
        <div className="flex flex-wrap items-end gap-2">
          <label className="text-xs font-medium space-y-1">
            <span>From / single date</span>
            <Input type="date" max={today} value={start} onChange={(e) => setStart(e.target.value)} />
          </label>
          <label className="text-xs font-medium space-y-1">
            <span>To (range)</span>
            <Input type="date" max={today} value={end} onChange={(e) => setEnd(e.target.value)} />
          </label>
          <Button type="button" variant="outline" onClick={() => add(false)}>
            Add date
          </Button>
          <Button type="button" variant="outline" onClick={() => add(true)}>
            Add range
          </Button>
          {dates.length > 0 && (
            <Button type="button" variant="ghost" onClick={() => setDates([])}>
              Clear
            </Button>
          )}
        </div>
        <label className="inline-flex items-center gap-2 text-xs text-muted-foreground cursor-pointer">
          <input
            type="checkbox"
            checked={skipSundays}
            onChange={(e) => setSkipSundays(e.target.checked)}
            className="rounded border-border"
          />
          Skip Sundays when adding a date range
        </label>
        {dates.length > 0 && (
          <div className="flex flex-wrap gap-1.5">
            {dates.map((d) => (
              <Button
                key={d}
                type="button"
                size="sm"
                variant="outline"
                onClick={() => setDates(dates.filter((x) => x !== d))}
                aria-label={`Remove ${d}`}
              >
                {d} ×
              </Button>
            ))}
          </div>
        )}
        <Button type="button" disabled={!dates.length || !students.length || !batchId} onClick={save}>
          Save {dates.length} day{dates.length === 1 ? '' : 's'} · {students.length} student{students.length === 1 ? '' : 's'}
        </Button>
      </fieldset>
      {progress && (
        <p role="status" className="mt-2 text-xs text-muted-foreground">
          {progress}
        </p>
      )}
    </details>
  )
}
