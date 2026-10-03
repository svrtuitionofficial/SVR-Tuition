'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import Link from 'next/link'
import { useParams, useRouter } from 'next/navigation'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { PageState } from '@/components/ui/PageState'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { ConfirmHost, useConfirm } from '@/components/admin/ConfirmDialog'
import { SearchableSelect } from '@/components/admin/SearchableSelect'
import { ShowMore } from '@/components/admin/ShowMore'
import { createClient } from '@/lib/supabase/client'
import { planBatchMove, seatsNeeded } from '@/lib/batch-move'
import { idChunks, selectAll } from '@/lib/select-all'
import { useWindowed } from '@/lib/use-windowed'
import { useDebouncedValue } from '@/hooks/use-debounced-search'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { ArrowLeft, Search, UserMinus, UserPlus, Users, X } from 'lucide-react'
import { toast } from 'sonner'

interface StudentProfile {
  id: string
  full_name: string | null
  email: string
  is_active?: boolean
  role?: string
}

interface BatchRow {
  id: string
  name: string
  subject: string
  capacity: number
  is_active: boolean
}

interface Enrolled {
  student: StudentProfile
  enrollmentId: string
  enrolledAt: string
}

interface RosterData {
  batch: BatchRow
  allBatches: BatchRow[]
  enrolled: Enrolled[]
  available: StudentProfile[]
}

const NOT_FOUND = 'Batch not found'
const labelOf = (p: StudentProfile | undefined) => (!p ? 'Unknown student' : p.full_name || p.email)
const plural = (n: number) => (n === 1 ? '' : 's')
const byLabel = (a: string, b: string) => a.toLowerCase().localeCompare(b.toLowerCase())
const matches = (s: StudentProfile, term: string) => {
  const t = term.trim().toLowerCase()
  return !t || labelOf(s).toLowerCase().includes(t) || s.email.toLowerCase().includes(t)
}
const toggleIn = (list: string[], id: string) => (list.includes(id) ? list.filter((x) => x !== id) : [...list, id])

type ProfileEmbed = StudentProfile | StudentProfile[] | null

/**
 * Only a genuine no-rows result is "Batch not found" — an offline/timeout/RLS failure must surface as an error
 * with retry instead of bouncing the admin back to the batch list. One parallel round: the roster embeds each
 * student's profile instead of downloading every student (active or not) to join client-side; the directory is
 * active students only.
 */
async function loadRoster(batchId: string): Promise<RosterData> {
  const supabase = createClient()
  const [batchRes, batchesRes, enrRows, profRows] = await Promise.all([
    supabase.from('batches').select('id, name, subject, capacity, is_active').eq('id', batchId).single(),
    (async (): Promise<BatchRow[]> => {
      const r = await supabase.from('batches').select('id, name, subject').eq('is_active', true).order('name', { ascending: true })
      return r.error ? [] : ((r.data ?? []) as BatchRow[])
    })(),
    selectAll<{ id: string; enrolled_at: string | null; student_id: string; profiles: ProfileEmbed }>((f, t) =>
      supabase.from('enrollments').select('id, enrolled_at, student_id, profiles:student_id(id, full_name, email, is_active, role)').eq('batch_id', batchId).eq('is_active', true).order('id').range(f, t)
    ).then(
      (r) => r,
      () => null
    ),
    selectAll<StudentProfile>((f, t) => supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('id').range(f, t)).then(
      (r) => r,
      () => null
    ),
  ])
  if (batchRes.error) {
    if (batchRes.error.code === 'PGRST116') throw new Error(NOT_FOUND)
    throw batchRes.error
  }
  if (!enrRows) throw new Error('Failed to load enrollments')
  if (!profRows) throw new Error('Failed to load available students')
  const enrolled: Enrolled[] = []
  for (const row of enrRows) {
    // Only rows whose profile is a student (deactivated ones included, badged in the list).
    const embed = Array.isArray(row.profiles) ? row.profiles[0] : row.profiles
    if (!embed || embed.role !== 'student') continue
    enrolled.push({ student: embed, enrollmentId: row.id, enrolledAt: row.enrolled_at ?? '' })
  }
  enrolled.sort((a, b) => byLabel(labelOf(a.student), labelOf(b.student)))
  const enrolledIds = new Set(enrRows.map((r) => r.student_id))
  const available = profRows.filter((p) => !enrolledIds.has(p.id)).sort((a, b) => byLabel(labelOf(a), labelOf(b)))
  const allBatches = [...batchesRes].sort((a, b) => byLabel(a.name, b.name))
  return { batch: batchRes.data as BatchRow, allBatches, enrolled, available }
}

/** Activates (stamping enrolled_at, as every reactivation did) or deactivates enrollments, 200 ids per request. */
async function setActive(ids: string[], active: boolean) {
  const supabase = createClient()
  const results = await Promise.all(
    idChunks(ids).map((c) => supabase.from('enrollments').update(active ? { is_active: true, enrolled_at: new Date().toISOString() } : { is_active: false }).in('id', c))
  )
  for (const r of results) if (r.error) throw r.error
}

/** Existing enrollment rows (any state) of `studentIds` in `batchId`, 200 ids per request. */
async function existingIn(batchId: string, studentIds: string[]) {
  const supabase = createClient()
  const results = await Promise.all(idChunks(studentIds).map((c) => supabase.from('enrollments').select('id, student_id, is_active').eq('batch_id', batchId).in('student_id', c)))
  const rows: { id: string; student_id: string; is_active: boolean }[] = []
  for (const r of results) {
    if (r.error) throw r.error
    rows.push(...((r.data ?? []) as typeof rows))
  }
  return rows
}

async function insertEnrollments(batchId: string, studentIds: string[]): Promise<string[]> {
  if (studentIds.length === 0) return []
  const { data, error } = await createClient()
    .from('enrollments')
    .insert(studentIds.map((student_id) => ({ student_id, batch_id: batchId, is_active: true })))
    .select('id')
  if (error) throw error
  return ((data ?? []) as { id: string }[]).map((r) => r.id)
}

const localDate = (v: string) => {
  const d = new Date(v)
  return Number.isNaN(d.getTime()) ? v : d.toLocaleDateString()
}

/** Port of the Flutter `lib/screens/admin/batch_enrollments_screen.dart`. */
export default function BatchEnrollmentsPage() {
  const params = useParams()
  const router = useRouter()
  const batchId = params.id as string | undefined
  const { confirm, host } = useConfirm()

  const [data, setData] = useState<RosterData | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [processing, setProcessing] = useState(false)
  const [showAddModal, setShowAddModal] = useState(false)
  const [selected, setSelected] = useState<string[]>([])
  const [selectedAvailable, setSelectedAvailable] = useState<string[]>([])
  const [targetBatchId, setTargetBatchId] = useState('')
  const [rosterSearch, setRosterSearch] = useState('')
  const [addSearch, setAddSearch] = useState('')
  const rq = useDebouncedValue(rosterSearch, 300)
  const aq = useDebouncedValue(addSearch, 300)
  // Latest payload for the async actions: they read it fresh instead of the values captured when they started.
  const latest = useRef<RosterData | null>(null)

  const load = useCallback(async () => {
    if (!batchId) return
    try {
      const d = await loadRoster(batchId)
      latest.current = d
      setData(d)
      setError(null)
    } catch (e) {
      const msg = e instanceof Error ? e.message : 'Failed to load batch roster'
      if (msg === NOT_FOUND) {
        toast.error(NOT_FOUND)
        router.push('/admin/batches')
        return
      }
      console.error(e)
      setError(msg)
    } finally {
      setLoading(false)
    }
  }, [batchId, router])

  useEffect(() => {
    setSelected([])
    setSelectedAvailable([])
    setTargetBatchId('')
    setShowAddModal(false)
    setRosterSearch('')
    setAddSearch('')
    setLoading(true)
    void load()
  }, [load])
  useOnlineSync(load)

  useEffect(() => {
    if (data && !targetBatchId) setTargetBatchId(data.allBatches.find((b) => b.id !== data.batch.id)?.id ?? '')
  }, [data, targetBatchId])

  const batch = data?.batch
  const enrolled = useMemo(() => data?.enrolled ?? [], [data])
  const available = useMemo(() => data?.available ?? [], [data])
  const remainingSeats = batch ? Math.max(batch.capacity - enrolled.length, 0) : 0

  const filteredEnrolled = useMemo(() => enrolled.filter((s) => matches(s.student, rq)), [enrolled, rq])
  const filteredAvailable = useMemo(() => available.filter((s) => matches(s, aq)), [available, aq])
  const enrolledRows = useWindowed(filteredEnrolled)
  const availableRows = useWindowed(filteredAvailable)

  async function reloadQuiet() {
    await load()
    setSelected([])
    setSelectedAvailable([])
  }

  function offerUndo(message: string, run: () => Promise<void>) {
    toast.success(message, {
      action: {
        label: 'Undo',
        onClick: () => {
          void (async () => {
            setProcessing(true)
            try {
              await run()
            } finally {
              setProcessing(false)
            }
          })()
        },
      },
    })
  }

  /** Returns true when students were added (the sheet closes on that). */
  async function enrollStudents(studentIds: string[]): Promise<boolean> {
    const d = latest.current
    if (!d || !batchId) return false
    const unique = [...new Set(studentIds.filter(Boolean))]
    if (unique.length === 0) {
      toast.error('Select at least one student')
      return false
    }
    setProcessing(true)
    try {
      const plan = planBatchMove(unique, await existingIn(batchId, unique))
      const needed = seatsNeeded(plan)
      if (d.enrolled.length + needed > d.batch.capacity) {
        toast.error('Not enough seats in this batch for the selected add operation')
        return false
      }
      if (needed === 0) {
        toast.info('All selected students are already enrolled')
        return false
      }
      if (plan.reactivate.length > 0) await setActive(plan.reactivate, true)
      const inserted = await insertEnrollments(batchId, plan.insert)
      await reloadQuiet()
      const undoIds = [...plan.reactivate, ...inserted]
      const message = `Added ${needed} student${plural(needed)}${plan.alreadyActive > 0 ? `, ${plan.alreadyActive} already active` : ''}`
      if (undoIds.length === 0) toast.success(message)
      else
        offerUndo(message, async () => {
          try {
            await setActive(undoIds, false)
          } catch {
            toast.error('Failed to undo add operation')
            return
          }
          toast.success('Bulk add reverted')
          await reloadQuiet()
        })
      return true
    } catch (e) {
      console.error(e)
      toast.error('Failed to add selected students')
      return false
    } finally {
      setProcessing(false)
    }
  }

  async function removeEnrollments(ids: string[]) {
    if (ids.length === 0) {
      toast.error('Select at least one enrollment')
      return
    }
    const ok = await confirm({ message: ids.length === 1 ? 'Remove this student from the batch?' : `Remove ${ids.length} selected students from the batch?`, confirmLabel: 'Remove', destructive: true })
    if (!ok) return
    setProcessing(true)
    try {
      await setActive(ids, false)
      await reloadQuiet()
      offerUndo(`Removed ${ids.length} student${plural(ids.length)} from batch`, async () => {
        try {
          await setActive(ids, true)
        } catch {
          toast.error('Failed to undo change')
          return
        }
        toast.success('Bulk removal reverted')
        await reloadQuiet()
      })
    } catch (e) {
      console.error(e)
      toast.error('Failed to remove selected students')
    } finally {
      setProcessing(false)
    }
  }

  async function reassignEnrollments(ids: string[]) {
    const d = latest.current
    const targetId = targetBatchId
    if (!d || !batchId || !targetId) {
      toast.error('Select a target batch before moving students')
      return
    }
    if (targetId === batchId) {
      toast.error('Target batch must be different from the current batch')
      return
    }
    if (ids.length === 0) {
      toast.error('Select at least one student to move')
      return
    }
    const target = d.allBatches.find((b) => b.id === targetId)
    if (!target) {
      toast.error('Target batch not available')
      return
    }
    if (!(await confirm({ message: `Move ${ids.length} selected student(s) to ${target.name}?`, confirmLabel: 'Move' }))) return
    const rows = d.enrolled.filter((s) => ids.includes(s.enrollmentId))
    const studentIds = rows.map((s) => s.student.id)
    if (studentIds.length === 0) {
      toast.error('No valid selected students found for move')
      return
    }
    setProcessing(true)
    try {
      const supabase = createClient()
      const [countRes, existing, capRes] = await Promise.all([
        supabase.from('enrollments').select('id', { count: 'exact', head: true }).eq('batch_id', targetId).eq('is_active', true),
        existingIn(targetId, studentIds),
        supabase.from('batches').select('capacity').eq('id', targetId).maybeSingle(),
      ])
      if (countRes.error) throw countRes.error
      if (capRes.error) throw capRes.error
      const plan = planBatchMove(studentIds, existing)
      const needed = seatsNeeded(plan)
      const targetCapacity = (capRes.data as { capacity?: number | null } | null)?.capacity ?? Number.MAX_SAFE_INTEGER
      if ((countRes.count ?? 0) + needed > targetCapacity) {
        toast.error('Target batch does not have enough capacity for this move')
        return
      }
      const sourceIds = rows.map((s) => s.enrollmentId)
      // Target first: if the insert fails the students stay in the source batch. Deactivating the source first
      // meant a failed insert dropped them out of both batches.
      if (plan.reactivate.length > 0) await setActive(plan.reactivate, true)
      const inserted = await insertEnrollments(targetId, plan.insert)
      try {
        await setActive(sourceIds, false)
      } catch (e) {
        // Source still active: undo the target side so the students are not enrolled twice.
        const targetUndo = [...plan.reactivate, ...inserted]
        if (targetUndo.length > 0) {
          try {
            await setActive(targetUndo, false)
          } catch (e2) {
            console.error(e2)
          }
        }
        throw e
      }
      await reloadQuiet()
      offerUndo(`Moved ${sourceIds.length} student${plural(sourceIds.length)} to ${target.name}${plan.alreadyActive > 0 ? `, ${plan.alreadyActive} already active in target` : ''}`, async () => {
        try {
          await setActive(sourceIds, true)
          const targetUndo = [...plan.reactivate, ...inserted]
          if (targetUndo.length > 0) await setActive(targetUndo, false)
          toast.success('Bulk move reverted')
          await reloadQuiet()
        } catch (e) {
          console.error(e)
          toast.error('Failed to undo bulk move')
        }
      })
    } catch (e) {
      console.error(e)
      toast.error('Failed to move selected students')
    } finally {
      setProcessing(false)
    }
  }

  const allFilteredSelected = filteredEnrolled.length > 0 && filteredEnrolled.every((s) => selected.includes(s.enrollmentId))
  const allAvailSelected = filteredAvailable.length > 0 && filteredAvailable.every((s) => selectedAvailable.includes(s.id))
  const targetOptions = useMemo(
    () => (data?.allBatches ?? []).filter((b) => b.id !== batchId).map((b) => ({ value: b.id, label: `${b.name}${b.subject ? ` - ${b.subject}` : ''}` })),
    [data, batchId]
  )

  if (loading && !data) return <PageState isLoading loadingMessage="Loading batch roster..." />
  if (error && !data) return <PageState isError error={error} onRetry={load} />
  if (!batch) return <div className="py-8 text-center">Batch not found</div>

  return (
    <div className="space-y-6">
      <ConfirmHost {...host} />
      <div>
        <Button asChild variant="ghost" size="sm" className="-ml-2">
          <Link href="/admin/batches">
            <ArrowLeft className="mr-2 h-4 w-4" />
            Back to Batches
          </Link>
        </Button>
        <h1 className="mt-2 text-3xl font-bold text-foreground">Batch Roster Manager</h1>
        <p className="mt-1 text-muted-foreground">
          {batch.name} - {batch.subject} - Capacity {enrolled.length}/{batch.capacity}
        </p>
      </div>

      <Card>
        <CardContent className="pt-6">
          <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
            {[
              ['Enrolled', enrolled.length, 'text-indigo-600 dark:text-indigo-400'],
              ['Available', available.length, 'text-emerald-600 dark:text-emerald-400'],
              ['Remaining Seats', remainingSeats, 'text-amber-600 dark:text-amber-400'],
              ['Selected', selected.length, 'text-blue-600 dark:text-blue-400'],
            ].map(([l, v, c]) => (
              <div key={String(l)} className="rounded-xl border border-border/60 p-3">
                <p className="text-xs text-muted-foreground">{l}</p>
                <p className={`mt-1 text-2xl font-semibold tabular-nums ${c}`}>{v}</p>
              </div>
            ))}
          </div>
        </CardContent>
      </Card>

      <div className="flex flex-col gap-3 sm:flex-row">
        <div className="relative flex-1">
          <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
          <Input placeholder="Search enrolled students..." value={rosterSearch} onChange={(e) => setRosterSearch(e.target.value)} className="pl-10" aria-label="Search enrolled students" />
        </div>
        <Button
          onClick={() => {
            setSelectedAvailable([])
            setShowAddModal(true)
          }}
          disabled={processing || remainingSeats === 0}
        >
          <UserPlus className="mr-2 h-4 w-4" />
          Add Students
        </Button>
      </div>
      {rosterSearch !== rq && <p className="text-xs text-muted-foreground">Updating roster results...</p>}

      <Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2">
            <Users className="h-5 w-5" />
            Enrolled Students ({enrolled.length})
          </CardTitle>
        </CardHeader>
        <CardContent>
          <div className="mb-4 space-y-3 rounded-xl border border-border/60 p-3">
            <div className="flex flex-wrap items-center gap-2">
              <Button
                size="sm"
                variant="outline"
                disabled={processing || filteredEnrolled.length === 0}
                onClick={() => setSelected(allFilteredSelected ? selected.filter((id) => !filteredEnrolled.some((s) => s.enrollmentId === id)) : [...new Set([...selected, ...filteredEnrolled.map((s) => s.enrollmentId)])])}
              >
                {allFilteredSelected ? 'Unselect Filtered' : 'Select Filtered'}
              </Button>
              <Button size="sm" variant="destructive" onClick={() => void removeEnrollments(selected)} disabled={processing || selected.length === 0}>
                <UserMinus className="mr-1 h-4 w-4" />
                Remove Selected
              </Button>
            </div>
            <div className="flex flex-col gap-2 sm:flex-row sm:items-end">
              <div className="flex-1">
                <SearchableSelect value={targetBatchId} onChange={setTargetBatchId} options={targetOptions} placeholder="Select target batch for move" label="Move to" />
              </div>
              <Button size="sm" onClick={() => void reassignEnrollments(selected)} disabled={processing || selected.length === 0 || !targetBatchId}>
                <Users className="mr-1 h-4 w-4" />
                Move Selected
              </Button>
            </div>
          </div>

          {filteredEnrolled.length === 0 ? (
            <div className="py-8 text-center text-muted-foreground">No students found for this search</div>
          ) : (
            <>
              <div className="divide-y">
                {enrolledRows.visible.map((s) => (
                  <div key={s.enrollmentId} className="flex items-center justify-between gap-3 py-3">
                    <label className="flex min-w-0 flex-1 cursor-pointer items-center gap-3">
                      <input
                        type="checkbox"
                        checked={selected.includes(s.enrollmentId)}
                        onChange={() => setSelected(toggleIn(selected, s.enrollmentId))}
                        className="h-4 w-4 rounded accent-primary"
                        aria-label={`Select ${labelOf(s.student)}`}
                        disabled={processing}
                      />
                      <span className="min-w-0">
                        <span className="block truncate font-medium">{s.student.full_name?.trim() ? s.student.full_name : 'No name'}</span>
                        <span className="block truncate text-sm text-muted-foreground">
                          {s.student.email} · Enrolled: {localDate(s.enrolledAt)}
                        </span>
                        {s.student.is_active === false && (
                          <span className="mt-1 inline-block">
                            <StatusBadge status="Deactivated" variant="error" />
                          </span>
                        )}
                      </span>
                    </label>
                    <Button variant="ghost" size="sm" className="shrink-0 text-red-500 hover:text-red-700" onClick={() => void removeEnrollments([s.enrollmentId])} disabled={processing}>
                      <UserMinus className="mr-1 h-4 w-4" />
                      Remove
                    </Button>
                  </div>
                ))}
              </div>
              <ShowMore remaining={enrolledRows.remaining} pageSize={enrolledRows.pageSize} onTap={enrolledRows.showMore} />
            </>
          )}
        </CardContent>
      </Card>

      <DialogBase open={showAddModal} onOpenChange={(o) => !o && !processing && setShowAddModal(false)} title="Add Students to Batch" description={`Remaining seats: ${remainingSeats}`} size="xl">
        <div className="space-y-4">
          <div className="relative">
            <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
            <Input placeholder="Search available students..." value={addSearch} onChange={(e) => setAddSearch(e.target.value)} className="pl-10" aria-label="Search available students" />
          </div>
          {addSearch !== aq && <p className="text-xs text-muted-foreground">Updating available student matches...</p>}
          <div className="flex flex-wrap items-center gap-2 rounded-xl border border-border/60 p-3">
            <Button
              size="sm"
              variant="outline"
              disabled={processing || filteredAvailable.length === 0}
              onClick={() => setSelectedAvailable(allAvailSelected ? selectedAvailable.filter((id) => !filteredAvailable.some((s) => s.id === id)) : [...new Set([...selectedAvailable, ...filteredAvailable.map((s) => s.id)])])}
            >
              {allAvailSelected ? 'Unselect Filtered' : 'Select Filtered'}
            </Button>
            <Button
              size="sm"
              disabled={processing || selectedAvailable.length === 0}
              onClick={() => {
                void enrollStudents(selectedAvailable).then((ok) => ok && setShowAddModal(false))
              }}
            >
              <UserPlus className="mr-1 h-4 w-4" />
              {processing ? 'Adding...' : `Add Selected (${selectedAvailable.length})`}
            </Button>
          </div>
          <div className="max-h-[45vh] overflow-y-auto">
            {filteredAvailable.length === 0 ? (
              <p className="py-4 text-center text-muted-foreground">No available students</p>
            ) : (
              <>
                <div className="divide-y">
                  {availableRows.visible.map((s) => (
                    <div key={s.id} className="flex items-center justify-between gap-3 py-3">
                      <label className="flex min-w-0 flex-1 cursor-pointer items-center gap-3">
                        <input type="checkbox" checked={selectedAvailable.includes(s.id)} onChange={() => setSelectedAvailable(toggleIn(selectedAvailable, s.id))} className="h-4 w-4 rounded accent-primary" aria-label={`Select ${labelOf(s)}`} disabled={processing} />
                        <span className="min-w-0">
                          <span className="block truncate font-medium">{labelOf(s)}</span>
                          <span className="block truncate text-sm text-muted-foreground">{s.email}</span>
                        </span>
                      </label>
                      <Button size="sm" variant="ghost" onClick={() => void enrollStudents([s.id])} disabled={processing}>
                        <UserPlus className="mr-1 h-4 w-4" />
                        Add
                      </Button>
                    </div>
                  ))}
                </div>
                <ShowMore remaining={availableRows.remaining} pageSize={availableRows.pageSize} onTap={availableRows.showMore} />
              </>
            )}
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setShowAddModal(false)} disabled={processing} className="w-full">
              <X className="mr-1 h-4 w-4" />
              Close
            </Button>
          </DialogFooter>
        </div>
      </DialogBase>
    </div>
  )
}
