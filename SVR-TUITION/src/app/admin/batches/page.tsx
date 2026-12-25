'use client'

import { useState, useEffect, useCallback, useMemo } from 'react'
import Link from 'next/link'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { PageState } from '@/components/ui/PageState'
import { ConfirmHost, useConfirm } from '@/components/admin/ConfirmDialog'
import { ShowMore } from '@/components/admin/ShowMore'
import { createClient } from '@/lib/supabase/client'
import { selectAll } from '@/lib/select-all'
import { useWindowed } from '@/lib/use-windowed'
import { Plus, Search, Edit, Users, X, Trash2, RotateCcw, ArrowLeft, ArrowRight, CheckCircle2, UserCog, CalendarCheck2 } from 'lucide-react'
import { toast } from 'sonner'
import { useDebouncedSearch } from '@/hooks/use-debounced-search'
import { useDataCache } from '@/hooks/use-data-cache'
import { useOnlineSync } from '@/hooks/useOnlineSync'

interface BasicProfile {
  id: string
  full_name: string | null
  email: string
}

interface BatchRow {
  id: string
  name: string
  subject: string
  description: string | null
  capacity: number
  schedule: unknown
  is_active: boolean
}

interface BatchWithCounts extends BatchRow {
  student_count: number
  tutor_count: number
  tutors: BasicProfile[]
}

interface BatchesData {
  batches: BatchWithCounts[]
  tutors: BasicProfile[]
  students: BasicProfile[]
}

const BATCH_CACHE_KEY = 'admin-batches-list'
const STEPS = ['Details', 'Mentor', 'Students', 'Review']

const label = (p: BasicProfile) => p.full_name || p.email

/** Starts the query now; a failure resolves to null instead of surfacing before it is awaited. */
function settle<T>(p: PromiseLike<T>): Promise<T | null> {
  return Promise.resolve(p).then(
    (v) => v,
    () => null
  )
}

function rows<T>(q: PromiseLike<{ data: T[] | null; error: unknown }>): Promise<T[]> {
  return Promise.resolve(q).then((r) => {
    if (r.error) throw r.error
    return r.data ?? []
  })
}

/**
 * Port of the Flutter `lib/screens/admin/batches_screen.dart` loader: one parallel round, growing tables page past
 * PostgREST's 1000-row cap, tutor names come embedded on the link rows, and the student count only includes
 * students who still have an active profile (the roster screen and the edit wizard both drop deactivated ones).
 */
async function loadBatches(): Promise<BatchesData> {
  const supabase = createClient()
  const tutorsF = settle(rows<BasicProfile>(supabase.from('profiles').select('id, full_name, email').eq('role', 'tutor').eq('is_active', true)))
  const studentsF = settle(selectAll<BasicProfile>((f, t) => supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('id').range(f, t)))
  const batchesF = settle(rows<BatchRow>(supabase.from('batches').select('id, name, subject, description, capacity, schedule, is_active').order('created_at', { ascending: false })))
  const enrollmentsF = settle(selectAll<{ batch_id: string; student_id: string }>((f, t) => supabase.from('enrollments').select('batch_id, student_id').eq('is_active', true).order('id').range(f, t)))
  const linksF = settle(selectAll<{ batch_id: string; tutor_id: string; profiles: BasicProfile | BasicProfile[] | null }>((f, t) => supabase.from('batch_tutors').select('batch_id, tutor_id, profiles:tutor_id(id, full_name, email)').order('id').range(f, t)))
  const batchRows = await batchesF
  if (!batchRows) throw new Error('Failed to fetch batches')
  const enrollmentRows = await enrollmentsF
  const tutorLinks = await linksF
  if (batchRows.length > 0 && (!enrollmentRows || !tutorLinks)) throw new Error('Failed to fetch batches')
  const tutors = await tutorsF
  if (!tutors) throw new Error('Failed to fetch tutors')
  const students = await studentsF
  if (!students) throw new Error('Failed to fetch students')

  const activeStudentIds = new Set(students.map((s) => s.id))
  const studentCount = new Map<string, number>()
  for (const e of enrollmentRows ?? []) {
    if (!activeStudentIds.has(e.student_id)) continue
    studentCount.set(e.batch_id, (studentCount.get(e.batch_id) ?? 0) + 1)
  }
  const tutorsByBatch = new Map<string, BasicProfile[]>()
  for (const l of tutorLinks ?? []) {
    const p = Array.isArray(l.profiles) ? l.profiles[0] : l.profiles
    if (!p) continue
    const arr = tutorsByBatch.get(l.batch_id) ?? []
    arr.push(p)
    tutorsByBatch.set(l.batch_id, arr)
  }
  return {
    batches: batchRows.map((b) => {
      const bt = tutorsByBatch.get(b.id) ?? []
      return { ...b, student_count: studentCount.get(b.id) ?? 0, tutor_count: bt.length, tutors: bt }
    }),
    tutors,
    students,
  }
}

interface FormState {
  name: string
  standard: string
  description: string
  capacity: number
  tutor_ids: string[]
  student_ids: string[]
}

const emptyForm = (): FormState => ({ name: '', standard: '', description: '', capacity: 30, tutor_ids: [], student_ids: [] })

export default function BatchesPage() {
  const { confirm, host } = useConfirm()
  const [showModal, setShowModal] = useState(false)
  const [wizardStep, setWizardStep] = useState(1)
  const [editingBatch, setEditingBatch] = useState<BatchWithCounts | null>(null)
  const [formData, setFormData] = useState<FormState>(emptyForm)
  const [submitting, setSubmitting] = useState(false)
  const [togglingId, setTogglingId] = useState<string | null>(null)

  const supabase = useMemo(() => createClient(), [])

  const { data, error: loadError, isLoading: loading, isValidating, mutate: refresh } = useDataCache(loadBatches, { ttl: 60000, cacheKey: BATCH_CACHE_KEY })
  useOnlineSync(() => void refresh())

  const batches = useMemo(() => data?.batches ?? [], [data])
  const tutors = useMemo(() => data?.tutors ?? [], [data])
  const students = useMemo(() => data?.students ?? [], [data])
  const activeTutorIds = useMemo(() => new Set(tutors.map((t) => t.id)), [tutors])
  const activeStudentIds = useMemo(() => new Set(students.map((s) => s.id)), [students])

  useEffect(() => {
    if (loadError) {
      console.error(loadError)
      toast.error(loadError.message || 'Failed to fetch batches')
    }
  }, [loadError])

  const batchFilterFn = useCallback((batch: BatchWithCounts, term: string) => {
    const t = term.trim().toLowerCase()
    return batch.name.toLowerCase().includes(t) || batch.subject.toLowerCase().includes(t)
  }, [])
  const studentFilterFn = useCallback((student: BasicProfile, term: string) => {
    const t = term.trim().toLowerCase()
    return (student.full_name || '').toLowerCase().includes(t) || student.email.toLowerCase().includes(t)
  }, [])

  const { searchTerm, setSearchTerm, filteredItems: filteredBatches, isPending: isSearchPending } = useDebouncedSearch(batches, batchFilterFn)
  const { searchTerm: studentSearchTerm, setSearchTerm: setStudentSearchTerm, filteredItems: filteredStudents, isPending: isStudentSearchPending } = useDebouncedSearch(students, studentFilterFn)
  const batchRows = useWindowed(filteredBatches)
  // A batch can hold hundreds of students: page the check rows inside the wizard.
  const studentRows = useWindowed(filteredStudents)

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault()
    if (!formData.name.trim() || !formData.standard.trim()) {
      toast.error('Batch name and standard are required')
      return
    }
    const validTutorIds = formData.tutor_ids.filter((id) => activeTutorIds.has(id))
    const validStudentIds = formData.student_ids.filter((id) => activeStudentIds.has(id))
    if (validTutorIds.length === 0) {
      toast.error('Assign at least one active mentor before saving')
      return
    }
    const removedTutorCount = formData.tutor_ids.length - validTutorIds.length
    const removedStudentCount = formData.student_ids.length - validStudentIds.length
    if (removedTutorCount > 0) toast.info(`${removedTutorCount} missing/inactive mentor(s) were removed before saving`)
    if (removedStudentCount > 0) toast.info(`${removedStudentCount} missing/inactive student(s) were removed before saving`)

    setSubmitting(true)
    try {
      const payload: Record<string, unknown> = {
        id: editingBatch?.id,
        name: formData.name.trim(),
        standard: formData.standard.trim(),
        description: formData.description.trim(),
        capacity: Math.max(formData.capacity, validStudentIds.length, 1),
        tutorIds: validTutorIds,
        studentIds: validStudentIds,
      }
      // The route rewrites `schedule` on every PATCH; send the stored one back so an edit here does not wipe the
      // class days/time the capacity heatmap reads.
      if (editingBatch?.schedule != null) payload.schedule = editingBatch.schedule

      const response = await fetch('/api/admin/batches/with-links', {
        method: editingBatch ? 'PATCH' : 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload),
      })
      const result = await response.json().catch(() => ({}))
      if (!response.ok) throw new Error(result.error || 'Failed to save batch')
      if (Array.isArray(result.skippedStudentIds) && result.skippedStudentIds.length > 0) {
        toast.info(`${result.skippedStudentIds.length} inactive/missing student(s) were skipped during save`)
      }
      toast.success(result.message || (editingBatch ? 'Batch updated successfully' : 'Batch created successfully'))
      setShowModal(false)
      setEditingBatch(null)
      resetForm()
      await refresh()
    } catch (err: unknown) {
      toast.error(err instanceof Error ? err.message : 'Failed to save batch')
    } finally {
      setSubmitting(false)
    }
  }

  async function toggleBatchStatus(batch: BatchWithCounts) {
    // Deactivating pulls the batch out from under its students; every other destructive action confirms first.
    if (batch.is_active) {
      const ok = await confirm({
        title: 'Deactivate batch',
        message: `Deactivate "${batch.name}"? Its ${batch.student_count} student(s) lose access to this batch until it is restored.`,
        confirmLabel: 'Deactivate',
        destructive: true,
      })
      if (!ok) return
    }
    setTogglingId(batch.id)
    const newStatus = !batch.is_active
    const { error } = await supabase.from('batches').update({ is_active: newStatus }).eq('id', batch.id)
    setTogglingId(null)
    if (error) {
      toast.error('Failed to update status')
      return
    }
    toast.success(`Batch ${newStatus ? 'activated' : 'deactivated'}`)
    await refresh()
  }

  function resetForm() {
    setFormData(emptyForm())
    setStudentSearchTerm('')
    setWizardStep(1)
  }

  async function openEditModal(batch: BatchWithCounts) {
    const { data: enrollmentRows, error: enrollmentError } = await supabase.from('enrollments').select('student_id').eq('batch_id', batch.id).eq('is_active', true)
    if (enrollmentError) {
      toast.error('Failed to load enrolled students for this batch')
      return
    }
    const rawStudentIds: string[] = (enrollmentRows || []).map((item: { student_id: string }) => item.student_id)
    const validStudentIds = rawStudentIds.filter((id) => activeStudentIds.has(id))
    const rawTutorIds = batch.tutors.map((t) => t.id)
    const validTutorIds = rawTutorIds.filter((id) => activeTutorIds.has(id))
    if (rawStudentIds.length - validStudentIds.length > 0) toast.info(`${rawStudentIds.length - validStudentIds.length} inactive/missing student(s) were hidden from this edit view`)
    if (rawTutorIds.length - validTutorIds.length > 0) toast.info(`${rawTutorIds.length - validTutorIds.length} inactive/missing mentor(s) were hidden from this edit view`)

    setEditingBatch(batch)
    setFormData({ name: batch.name, standard: batch.subject, description: batch.description || '', capacity: batch.capacity, tutor_ids: validTutorIds, student_ids: validStudentIds })
    setStudentSearchTerm('')
    setWizardStep(1)
    setShowModal(true)
  }

  function openCreateModal() {
    setEditingBatch(null)
    resetForm()
    setShowModal(true)
  }

  function closeModal() {
    if (submitting) return
    setShowModal(false)
    setWizardStep(1)
  }

  function toggleId(kind: 'tutor_ids' | 'student_ids', id: string) {
    setFormData((prev) => ({ ...prev, [kind]: prev[kind].includes(id) ? prev[kind].filter((x) => x !== id) : [...prev[kind], id] }))
  }

  const allFilteredStudentsSelected = filteredStudents.length > 0 && filteredStudents.every((s) => formData.student_ids.includes(s.id))

  function toggleAllFilteredStudents() {
    const filteredIds = filteredStudents.map((s) => s.id)
    setFormData((prev) => ({
      ...prev,
      student_ids: allFilteredStudentsSelected ? prev.student_ids.filter((id) => !filteredIds.includes(id)) : Array.from(new Set([...prev.student_ids, ...filteredIds])),
    }))
  }

  function goToNextStep() {
    if (wizardStep === 1 && (!formData.name.trim() || !formData.standard.trim())) {
      toast.error('Batch name and standard are required')
      return
    }
    if (wizardStep === 2 && formData.tutor_ids.length === 0) {
      toast.error('Assign at least one mentor before continuing')
      return
    }
    setWizardStep((prev) => Math.min(prev + 1, STEPS.length))
  }

  const selectedTutorProfiles = formData.tutor_ids.map((id) => tutors.find((t) => t.id === id)).filter((t): t is BasicProfile => Boolean(t))
  const selectedStudentProfiles = formData.student_ids.map((id) => students.find((s) => s.id === id)).filter((s): s is BasicProfile => Boolean(s))

  return (
    <div className="space-y-6">
      <ConfirmHost {...host} />
      <div className="flex items-center justify-between gap-3">
        <div>
          <h1 className="text-3xl font-bold text-foreground">Batches</h1>
          <p className="mt-1 text-muted-foreground">Manage standard-based batches, mentors, and student groups</p>
        </div>
        <Button onClick={openCreateModal}>
          <Plus className="h-4 w-4 sm:mr-2" />
          <span className="hidden sm:inline">Create Batch</span>
        </Button>
      </div>

      <div className="relative">
        <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
        <Input placeholder="Search by batch name or standard..." value={searchTerm} onChange={(e) => setSearchTerm(e.target.value)} className="pl-10" aria-label="Search batches" />
      </div>
      {(isSearchPending || isValidating) && <p className="text-xs text-muted-foreground">Updating batch results...</p>}

      {loading && !data ? (
        <PageState isLoading loadingMessage="Loading batches..." />
      ) : loadError && !data ? (
        <PageState isError error={loadError.message} onRetry={() => void refresh()} />
      ) : filteredBatches.length === 0 ? (
        <div className="py-8 text-center text-muted-foreground">No batches found</div>
      ) : (
        <>
          <div className="grid grid-cols-1 gap-6 md:grid-cols-2 lg:grid-cols-3">
            {batchRows.visible.map((batch) => (
              <Card key={batch.id} className={!batch.is_active ? 'opacity-60' : ''}>
                <CardHeader className="pb-2">
                  <div className="flex items-start justify-between gap-2">
                    <CardTitle className="truncate text-lg">{batch.name}</CardTitle>
                    <span className={`shrink-0 rounded-full px-2 py-1 text-xs font-medium ${batch.is_active ? 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400' : 'bg-red-100 text-red-700 dark:bg-red-900/30 dark:text-red-400'}`}>
                      {batch.is_active ? 'Active' : 'Inactive'}
                    </span>
                  </div>
                </CardHeader>
                <CardContent className="space-y-3">
                  <p className="text-sm font-medium text-indigo-600 dark:text-indigo-400">Standard: {batch.subject}</p>
                  {batch.description && <p className="line-clamp-2 text-sm text-muted-foreground">{batch.description}</p>}
                  <div className="flex items-center gap-4 text-sm text-muted-foreground">
                    <span className="flex items-center gap-1">
                      <Users className="h-4 w-4" />
                      {batch.student_count} student(s)
                    </span>
                    <span className="flex items-center gap-1">
                      <UserCog className="h-4 w-4" />
                      {batch.tutor_count} mentor(s)
                    </span>
                  </div>
                  <div className="grid grid-cols-[minmax(0,1fr)_auto_auto] items-center gap-2 pt-2">
                    <Button asChild variant="outline" size="sm" className="w-full justify-center gap-1 px-2">
                      <Link href={`/admin/batches/${batch.id}/enrollments`}>
                        <Users className="mr-1 h-4 w-4" />
                        Students
                      </Link>
                    </Button>
                    <Button variant="outline" size="icon" className="h-8 w-8 shrink-0" onClick={() => void openEditModal(batch)} aria-label="Edit batch">
                      <Edit className="h-4 w-4" />
                    </Button>
                    <Button
                      variant="outline"
                      size="icon"
                      className="h-8 w-8 shrink-0"
                      onClick={() => void toggleBatchStatus(batch)}
                      disabled={togglingId === batch.id}
                      aria-label={batch.is_active ? 'Deactivate batch' : 'Restore batch'}
                    >
                      {batch.is_active ? <Trash2 className="h-4 w-4 text-red-600" /> : <RotateCcw className="h-4 w-4 text-emerald-600" />}
                    </Button>
                  </div>
                  <Button asChild variant="outline" size="sm" className="w-full justify-center gap-1.5">
                    <Link href={`/admin/work-done?batchId=${batch.id}`}>
                      <CalendarCheck2 className="h-4 w-4 text-sky-600" />
                      Schedule &amp; Work Done
                    </Link>
                  </Button>
                </CardContent>
              </Card>
            ))}
          </div>
          <ShowMore remaining={batchRows.remaining} pageSize={batchRows.pageSize} onTap={batchRows.showMore} />
        </>
      )}

      {showModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-black/50 p-4" role="dialog" aria-modal="true" aria-labelledby="batch-wizard-title">
          <div className="my-8 w-full max-w-3xl rounded-2xl border border-border/60 bg-card p-6 text-card-foreground shadow-2xl">
            <div className="mb-4 flex items-center justify-between">
              <div>
                <h2 id="batch-wizard-title" className="text-xl font-bold">
                  {editingBatch ? 'Edit Batch' : 'Create New Batch'}
                </h2>
                <p className="text-xs text-muted-foreground">
                  Step {wizardStep} of {STEPS.length} · {STEPS[wizardStep - 1]}
                </p>
              </div>
              <Button variant="ghost" size="icon-sm" onClick={closeModal} aria-label="Close" disabled={submitting}>
                <X className="h-4 w-4" />
              </Button>
            </div>

            <div className="mb-5 grid grid-cols-4 gap-2">
              {STEPS.map((stepLabel, index) => {
                const step = index + 1
                const isActive = step === wizardStep
                const isDone = step < wizardStep
                return (
                  <div
                    key={stepLabel}
                    className={`rounded-lg border px-2 py-2 text-center text-xs transition-colors ${
                      isDone
                        ? 'border-emerald-300 bg-emerald-50 text-emerald-700 dark:border-emerald-900/40 dark:bg-emerald-950/20 dark:text-emerald-300'
                        : isActive
                          ? 'border-indigo-300 bg-indigo-50 text-indigo-700 dark:border-indigo-900/40 dark:bg-indigo-950/20 dark:text-indigo-300'
                          : 'border-border text-muted-foreground'
                    }`}
                  >
                    <div className="font-medium">Step {step}</div>
                    <div>{stepLabel}</div>
                  </div>
                )
              })}
            </div>

            <form onSubmit={handleSubmit} className="space-y-4">
              {wizardStep === 1 && (
                <>
                  <div>
                    <Label htmlFor="name">Batch Name *</Label>
                    <Input id="name" value={formData.name} onChange={(e) => setFormData({ ...formData, name: e.target.value })} placeholder="e.g., Class 10 - A" required />
                  </div>
                  <div>
                    <Label htmlFor="standard">Standard *</Label>
                    <Input id="standard" value={formData.standard} onChange={(e) => setFormData({ ...formData, standard: e.target.value })} placeholder="e.g., 10th Standard" required />
                  </div>
                  <div>
                    <Label htmlFor="description">Description</Label>
                    <textarea
                      id="description"
                      value={formData.description}
                      onChange={(e) => setFormData({ ...formData, description: e.target.value })}
                      placeholder="Brief description..."
                      rows={3}
                      className="w-full rounded-xl border-2 border-border/60 bg-background/80 px-4 py-3 text-sm placeholder:text-muted-foreground/80 outline-none transition-[border-color,background-color,box-shadow] duration-200 ease-out focus-visible:border-primary focus-visible:ring-2 focus-visible:ring-primary/30"
                    />
                  </div>
                  <div>
                    <Label htmlFor="capacity">Capacity</Label>
                    <Input
                      id="capacity"
                      type="number"
                      min="1"
                      inputMode="numeric"
                      value={formData.capacity}
                      onChange={(e) => setFormData({ ...formData, capacity: parseInt((e.target.value.trim().match(/^\d+/) ?? [''])[0], 10) || 0 })}
                    />
                  </div>
                </>
              )}

              {wizardStep === 2 && (
                <div>
                  <div className="flex items-center justify-between">
                    <Label>Assign Mentors</Label>
                    <span className="text-xs text-muted-foreground">{formData.tutor_ids.length} selected</span>
                  </div>
                  <div className="mt-2 max-h-72 overflow-y-auto rounded-lg border p-2">
                    {tutors.length === 0 ? (
                      <p className="text-sm text-muted-foreground">No mentors available</p>
                    ) : (
                      tutors.map((tutor) => (
                        <label key={tutor.id} className="flex cursor-pointer items-center gap-2 rounded p-2 hover:bg-muted">
                          <input type="checkbox" checked={formData.tutor_ids.includes(tutor.id)} onChange={() => toggleId('tutor_ids', tutor.id)} className="h-4 w-4 rounded accent-primary" />
                          <span className="min-w-0">
                            <span className="block text-sm">{label(tutor)}</span>
                            <span className="block truncate text-xs text-muted-foreground">{tutor.email}</span>
                          </span>
                        </label>
                      ))
                    )}
                  </div>
                  <p className="mt-2 text-xs text-muted-foreground">The first selected mentor is saved as primary mentor for this batch.</p>
                </div>
              )}

              {wizardStep === 3 && (
                <div>
                  <div className="flex items-center justify-between">
                    <Label>Assign Students</Label>
                    <span className="text-xs text-muted-foreground">{formData.student_ids.length} selected</span>
                  </div>
                  <div className="mt-2 space-y-2">
                    <Input value={studentSearchTerm} onChange={(e) => setStudentSearchTerm(e.target.value)} placeholder="Search students by name or email" aria-label="Search students" />
                    {isStudentSearchPending && <p className="text-xs text-muted-foreground">Updating student matches...</p>}
                    <div className="flex items-center justify-between text-xs text-muted-foreground">
                      <span>
                        {filteredStudents.length} matching students · {formData.student_ids.length} selected
                      </span>
                      {filteredStudents.length > 0 && (
                        <button type="button" onClick={toggleAllFilteredStudents} className="font-medium text-primary underline-offset-2 hover:underline">
                          {allFilteredStudentsSelected ? 'Unselect filtered' : 'Select filtered'}
                        </button>
                      )}
                    </div>
                    <div className="max-h-72 overflow-y-auto rounded-lg border p-2">
                      {filteredStudents.length === 0 ? (
                        <p className="text-sm text-muted-foreground">No students match this search</p>
                      ) : (
                        <>
                          {studentRows.visible.map((student) => (
                            <label key={student.id} className="flex cursor-pointer items-center gap-2 rounded p-2 hover:bg-muted">
                              <input type="checkbox" checked={formData.student_ids.includes(student.id)} onChange={() => toggleId('student_ids', student.id)} className="h-4 w-4 rounded accent-primary" />
                              <span className="min-w-0">
                                <span className="block text-sm">{label(student)}</span>
                                <span className="block truncate text-xs text-muted-foreground">{student.email}</span>
                              </span>
                            </label>
                          ))}
                          <ShowMore remaining={studentRows.remaining} pageSize={studentRows.pageSize} onTap={studentRows.showMore} />
                        </>
                      )}
                    </div>
                  </div>
                </div>
              )}

              {wizardStep === 4 && (
                <div className="space-y-4">
                  <div className="space-y-1 rounded-lg border p-4">
                    <p className="text-sm font-semibold">Batch Details</p>
                    <p className="text-sm">{formData.name}</p>
                    <p className="text-xs text-indigo-600 dark:text-indigo-400">Standard: {formData.standard}</p>
                    {formData.description && <p className="text-xs text-muted-foreground">{formData.description}</p>}
                  </div>
                  <div className="space-y-2 rounded-lg border p-4">
                    <p className="text-sm font-semibold">Mentors ({selectedTutorProfiles.length})</p>
                    {selectedTutorProfiles.length === 0 ? (
                      <p className="text-xs text-red-600">No mentors selected</p>
                    ) : (
                      <ul className="space-y-1 text-xs text-muted-foreground">
                        {selectedTutorProfiles.map((tutor, index) => (
                          <li key={tutor.id}>
                            {label(tutor)}
                            {index === 0 ? ' (Primary)' : ''}
                          </li>
                        ))}
                      </ul>
                    )}
                  </div>
                  <div className="space-y-2 rounded-lg border p-4">
                    <p className="text-sm font-semibold">Students ({selectedStudentProfiles.length})</p>
                    {selectedStudentProfiles.length === 0 ? (
                      <p className="text-xs text-muted-foreground">No students selected</p>
                    ) : (
                      <ul className="max-h-40 space-y-1 overflow-y-auto text-xs text-muted-foreground">
                        {selectedStudentProfiles.map((student) => (
                          <li key={student.id}>{label(student)}</li>
                        ))}
                      </ul>
                    )}
                  </div>
                  {selectedTutorProfiles.length > 0 && (
                    <p className="flex items-center gap-1 text-xs text-emerald-600 dark:text-emerald-400">
                      <CheckCircle2 className="h-4 w-4" />
                      Ready to save this batch configuration.
                    </p>
                  )}
                </div>
              )}

              <div className="flex flex-wrap justify-end gap-2 pt-4">
                <Button type="button" variant="ghost" onClick={closeModal} disabled={submitting}>
                  Cancel
                </Button>
                {wizardStep > 1 && (
                  <Button type="button" variant="outline" onClick={() => setWizardStep((p) => Math.max(p - 1, 1))} disabled={submitting}>
                    <ArrowLeft className="mr-2 h-4 w-4" />
                    Back
                  </Button>
                )}
                {wizardStep < STEPS.length ? (
                  <Button type="button" onClick={goToNextStep}>
                    Next
                    <ArrowRight className="ml-2 h-4 w-4" />
                  </Button>
                ) : (
                  <Button type="submit" disabled={submitting}>
                    {submitting ? 'Saving...' : editingBatch ? 'Update Batch' : 'Create Batch'}
                  </Button>
                )}
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  )
}
