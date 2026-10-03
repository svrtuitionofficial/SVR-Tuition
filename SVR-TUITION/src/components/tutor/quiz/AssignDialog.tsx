'use client'

import { useEffect, useMemo, useState } from 'react'
import { CheckCircle2, Send } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import { SelectField } from '@/components/ui/select-field'
import { ListSkeleton } from '@/components/ui/skeleton'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { cn } from '@/lib/utils'
import type { BatchLite } from './types'

type Target = 'batch' | 'students'
type RosterStudent = { id: string; name: string }

interface Props {
  open: boolean
  onClose: () => void
  batches: BatchLite[]
  initialBatch: string
  onBatchChanged: (id: string) => void
  subtitle: string
  /** Resolves true when created (the dialog closes only then). */
  onCreate: (batch: BatchLite, studentIds: string[] | null) => Promise<boolean>
}

/** Assign sheet: batch / all-or-selected students + roster (Flutter `_AssignSheet`, cache `quiz-roster:<batch>`). */
export function AssignDialog({ open, onClose, batches, initialBatch, onBatchChanged, subtitle, onCreate }: Props) {
  const supabase = useMemo(() => createClient(), [])
  const [target, setTarget] = useState<Target>('batch')
  const [assignBatch, setAssignBatch] = useState(initialBatch)
  const [selected, setSelected] = useState<string[]>([])
  const [creating, setCreating] = useState(false)
  const [roster, setRoster] = useState<RosterStudent[] | null>(null)
  const [rosterLoading, setRosterLoading] = useState(false)

  useEffect(() => {
    if (open) {
      setAssignBatch(initialBatch)
      setTarget('batch')
      setSelected([])
    }
  }, [open, initialBatch])

  useEffect(() => {
    setSelected([])
  }, [assignBatch])

  useEffect(() => {
    if (!open || !assignBatch) return
    let cancelled = false
    const key = `offline:quiz-roster:${assignBatch}`
    ;(async () => {
      setRosterLoading(true)
      const cached = await readOfflineCache<RosterStudent[]>(key)
      if (cached && !cancelled) setRoster(cached)
      try {
        const { data: enr, error } = await supabase.from('enrollments').select('student_id').eq('batch_id', assignBatch).eq('is_active', true)
        if (error) throw error
        const ids = ((enr || []) as { student_id: string }[]).map((e) => e.student_id)
        let list: RosterStudent[] = []
        if (ids.length) {
          const { data: profs } = await supabase.from('profiles').select('id, full_name, email').in('id', ids).order('full_name')
          list = ((profs || []) as { id: string; full_name: string | null; email: string }[]).map((p) => ({ id: p.id, name: p.full_name || p.email }))
        }
        if (!cancelled) setRoster(list)
        await writeOfflineCache(key, list, 20 * 60 * 1000)
      } catch {
        if (!cancelled && !cached) setRoster([])
      } finally {
        if (!cancelled) setRosterLoading(false)
      }
    })()
    return () => {
      cancelled = true
    }
  }, [open, assignBatch, supabase])

  async function create() {
    const batch = batches.find((b) => b.id === assignBatch)
    if (!batch) {
      toast.error('Select batch')
      return
    }
    const ids = target === 'students' ? selected : null
    if (ids && !ids.length) {
      toast.error('Pick students')
      return
    }
    setCreating(true)
    try {
      const ok = await onCreate(batch, ids)
      if (ok) onClose()
    } finally {
      setCreating(false)
    }
  }

  const list = roster || []

  return (
    <DialogBase open={open} onOpenChange={(o) => { if (!o && !creating) onClose() }} title="Assign" description={subtitle} size="md">
      <div className="space-y-4">
        <div className="space-y-1.5">
          <label htmlFor="assign-batch" className="text-sm font-medium">Batch</label>
          <SelectField
            id="assign-batch"
            value={assignBatch}
            onChange={(e) => {
              setAssignBatch(e.target.value)
              onBatchChanged(e.target.value)
            }}
          >
            {batches.map((b) => (
              <option key={b.id} value={b.id}>
                {b.name} · {b.subject}
              </option>
            ))}
          </SelectField>
        </div>

        <div className="grid grid-cols-2 gap-1 rounded-xl bg-muted p-1" role="tablist" aria-label="Assign to">
          {(
            [
              { value: 'batch', label: 'All students' },
              { value: 'students', label: selected.length ? `Selected (${selected.length})` : 'Selected' },
            ] as { value: Target; label: string }[]
          ).map((o) => (
            <button
              key={o.value}
              type="button"
              role="tab"
              aria-selected={target === o.value}
              onClick={() => setTarget(o.value)}
              className={cn('h-9 rounded-lg text-sm font-medium transition-colors', target === o.value ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground')}
            >
              {o.label}
            </button>
          ))}
        </div>

        {target === 'students' ? (
          rosterLoading && roster === null ? (
            <ListSkeleton items={3} />
          ) : !list.length ? (
            <p className="text-sm text-muted-foreground">No students found.</p>
          ) : (
            <div className="space-y-1.5">
              <div className="flex justify-end">
                <Button type="button" variant="ghost" size="sm" onClick={() => setSelected(selected.length === list.length ? [] : list.map((s) => s.id))}>
                  {selected.length === list.length ? 'Clear all' : 'Select all'}
                </Button>
              </div>
              <div className="max-h-[40vh] space-y-1.5 overflow-y-auto pr-1">
                {list.map((s) => {
                  const on = selected.includes(s.id)
                  return (
                    <button
                      key={s.id}
                      type="button"
                      role="checkbox"
                      aria-checked={on}
                      onClick={() => setSelected((p) => (on ? p.filter((x) => x !== s.id) : [...p, s.id]))}
                      className={cn(
                        'flex min-h-12 w-full items-center gap-3 rounded-lg border px-3 py-2 text-left text-sm transition-colors',
                        on ? 'border-violet-500 bg-violet-50 dark:bg-violet-500/15' : 'border-border bg-muted/30 hover:bg-muted/60'
                      )}
                    >
                      <span className={cn('flex h-[22px] w-[22px] shrink-0 items-center justify-center rounded-md border-2', on ? 'border-violet-600 bg-violet-600 text-white' : 'border-border')}>
                        {on ? <CheckCircle2 className="h-3.5 w-3.5" /> : null}
                      </span>
                      <span className="truncate">{s.name}</span>
                    </button>
                  )
                })}
              </div>
            </div>
          )
        ) : null}

        <Button type="button" onClick={create} disabled={creating} className="w-full bg-violet-600 text-white hover:bg-violet-600/90">
          <Send className="h-4 w-4" />
          {creating ? 'Assigning…' : 'Assign'}
        </Button>
      </div>
    </DialogBase>
  )
}
