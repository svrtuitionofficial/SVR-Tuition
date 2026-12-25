'use client'

import Link from 'next/link'
import { useCallback, useEffect, useMemo, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { PageState } from '@/components/ui/PageState'
import { ConfirmHost, useConfirm } from '@/components/admin/ConfirmDialog'
import { SearchableSelect } from '@/components/admin/SearchableSelect'
import { ShowMore } from '@/components/admin/ShowMore'
import { useAdminScope } from '@/hooks/use-admin-scope'
import { useDebouncedValue } from '@/hooks/use-debounced-search'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { adminCanOpen } from '@/lib/admin-scope'
import { selectAll } from '@/lib/select-all'
import { useWindowed } from '@/lib/use-windowed'
import { toast } from 'sonner'
import { Link2, Users, GraduationCap, UserPlus, Trash2, AlertTriangle, Wrench, ArrowRight, ShieldAlert } from 'lucide-react'

type BasicProfile = { id: string; full_name: string | null; email: string; role?: string }
type BatchItem = { id: string; name: string; subject: string }
type EnrollmentItem = { id: string; student_id: string; batch_id: string }
type BatchTutorItem = { id: string; batch_id: string; tutor_id: string; is_primary: boolean }
type ParentStudentItem = { id: string; parent_id: string; student_id: string; relationship: string; is_primary: boolean }

interface LinkingData {
  students: BasicProfile[]
  tutors: BasicProfile[]
  parents: BasicProfile[]
  batches: BatchItem[]
  enrollments: EnrollmentItem[]
  batchTutors: BatchTutorItem[]
  parentLinks: ParentStudentItem[]
  warnings: string[]
  parentLinkingAvailable: boolean
}

const profileLabel = (p: BasicProfile | undefined) => (!p ? 'Unknown' : p.full_name || p.email)
const errMsg = (e: unknown, fallback = 'unknown error') => (e && typeof e === 'object' && 'message' in e && typeof (e as { message: unknown }).message === 'string' ? (e as { message: string }).message : fallback)

async function settle<T>(p: PromiseLike<T>): Promise<{ data: T | null; error: unknown }> {
  try {
    return { data: await p, error: null }
  } catch (error) {
    return { data: null, error }
  }
}

async function loadLinking(): Promise<LinkingData> {
  const supabase = createClient()
  // One round trip, 5 requests: the three per-role profile lists are one `role in (...)` select, split
  // client-side. Only rendered columns; growing tables page past PostgREST's 1000-row cap.
  const [profileRes, batchRes, enrollmentRes, batchTutorRes, parentLinkRes] = await Promise.all([
    settle(selectAll<BasicProfile>((f, t) => supabase.from('profiles').select('id, full_name, email, role').in('role', ['student', 'tutor', 'parent']).eq('is_active', true).order('full_name', { ascending: true }).order('id').range(f, t))),
    settle(
      (async (): Promise<BatchItem[]> => {
        const r = await supabase.from('batches').select('id, name, subject').eq('is_active', true).order('name', { ascending: true })
        if (r.error) throw r.error
        return (r.data ?? []) as BatchItem[]
      })()
    ),
    settle(selectAll<EnrollmentItem>((f, t) => supabase.from('enrollments').select('id, student_id, batch_id').eq('is_active', true).order('enrolled_at', { ascending: false }).order('id').range(f, t))),
    settle(selectAll<BatchTutorItem>((f, t) => supabase.from('batch_tutors').select('id, batch_id, tutor_id, is_primary').order('assigned_at', { ascending: false }).order('id').range(f, t))),
    settle(selectAll<ParentStudentItem>((f, t) => supabase.from('parent_student').select('id, parent_id, student_id, relationship, is_primary').order('created_at', { ascending: false }).order('id').range(f, t))),
  ])
  const required: [string, unknown][] = [
    ['Profiles', profileRes.error],
    ['Batches', batchRes.error],
    ['Enrollments', enrollmentRes.error],
    ['Batch tutors', batchTutorRes.error],
  ]
  const failed = required.filter(([, e]) => e)
  if (failed.length > 0) throw new Error(`Failed to load linking data: ${failed.map(([n, e]) => `${n}: ${errMsg(e)}`).join(' | ')}`)
  const warnings: string[] = []
  let parentLinkingAvailable = true
  if (parentLinkRes.error) {
    warnings.push(`Parent links unavailable: ${errMsg(parentLinkRes.error)}`)
    parentLinkingAvailable = false
  }
  const profiles = profileRes.data ?? []
  return {
    students: profiles.filter((p) => p.role === 'student'),
    tutors: profiles.filter((p) => p.role === 'tutor'),
    parents: profiles.filter((p) => p.role === 'parent'),
    batches: batchRes.data ?? [],
    enrollments: enrollmentRes.data ?? [],
    batchTutors: batchTutorRes.data ?? [],
    parentLinks: parentLinkRes.error ? [] : (parentLinkRes.data ?? []),
    warnings,
    parentLinkingAvailable,
  }
}

export default function AdminLinkingPage() {
  const supabase = createClient()
  const scope = useAdminScope()
  const { confirm, host } = useConfirm()

  const [data, setData] = useState<LinkingData | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [submitting, setSubmitting] = useState(false)
  const [repairMode, setRepairMode] = useState(false)

  // Deliberately unseeded, and "primary" defaults off: pre-filling these selects with the first
  // student / tutor / parent / batch meant one stray tap on Apply linked the wrong people and demoted a real
  // guardian. The admin picks every value explicitly.
  const [enrollStudent, setEnrollStudent] = useState('')
  const [enrollBatch, setEnrollBatch] = useState('')
  const [tutor, setTutor] = useState('')
  const [tutorBatch, setTutorBatch] = useState('')
  const [isPrimaryTutor, setIsPrimaryTutor] = useState(false)
  const [parent, setParent] = useState('')
  const [parentStudent, setParentStudent] = useState('')
  const [relationship, setRelationship] = useState('parent')
  const [isPrimaryParent, setIsPrimaryParent] = useState(false)

  const [searchInput, setSearchInput] = useState('')
  // The field owns keystrokes; three audit lists re-filter only after the typing pause.
  const q = useDebouncedValue(searchInput, 300).trim().toLowerCase()

  const load = useCallback(async () => {
    try {
      setData(await loadLinking())
      setError(null)
    } catch (e) {
      console.error(e)
      setError(e instanceof Error ? e.message : 'Failed to load linking data')
    } finally {
      setLoading(false)
    }
  }, [])
  useEffect(() => {
    void load()
  }, [load])
  useOnlineSync(load)

  const d = data
  const maps = useMemo(
    () => ({
      student: new Map((d?.students ?? []).map((s) => [s.id, s])),
      tutor: new Map((d?.tutors ?? []).map((t) => [t.id, t])),
      parent: new Map((d?.parents ?? []).map((p) => [p.id, p])),
      batch: new Map((d?.batches ?? []).map((b) => [b.id, b])),
    }),
    [d]
  )
  const batchText = useCallback((id: string) => `${maps.batch.get(id)?.name || ''} ${maps.batch.get(id)?.subject || ''}`.toLowerCase(), [maps])

  const filteredEnrollments = useMemo(() => (d?.enrollments ?? []).filter((i) => !q || profileLabel(maps.student.get(i.student_id)).toLowerCase().includes(q) || batchText(i.batch_id).includes(q)), [d, maps, q, batchText])
  const filteredTutorLinks = useMemo(() => (d?.batchTutors ?? []).filter((i) => !q || profileLabel(maps.tutor.get(i.tutor_id)).toLowerCase().includes(q) || batchText(i.batch_id).includes(q)), [d, maps, q, batchText])
  const filteredParentLinks = useMemo(
    () => (d?.parentLinks ?? []).filter((i) => !q || profileLabel(maps.parent.get(i.parent_id)).toLowerCase().includes(q) || profileLabel(maps.student.get(i.student_id)).toLowerCase().includes(q) || (i.relationship || '').toLowerCase().includes(q)),
    [d, maps, q]
  )
  const enrollmentRows = useWindowed(filteredEnrollments)
  const tutorRows = useWindowed(filteredTutorLinks)
  const parentRows = useWindowed(filteredParentLinks)

  const audit = useMemo(() => {
    const enrollments = d?.enrollments ?? []
    const batchTutors = d?.batchTutors ?? []
    const parentLinks = d?.parentLinks ?? []
    const batches = d?.batches ?? []
    const enrollmentReferenceIssues = enrollments.filter((i) => !maps.student.has(i.student_id) || !maps.batch.has(i.batch_id)).length
    const tutorReferenceIssues = batchTutors.filter((i) => !maps.tutor.has(i.tutor_id) || !maps.batch.has(i.batch_id)).length
    const parentReferenceIssues = parentLinks.filter((i) => !maps.parent.has(i.parent_id) || !maps.student.has(i.student_id)).length
    const linkCount = new Map<string, number>()
    const primaryCount = new Map<string, number>()
    for (const bt of batchTutors) {
      linkCount.set(bt.batch_id, (linkCount.get(bt.batch_id) || 0) + 1)
      if (bt.is_primary) primaryCount.set(bt.batch_id, (primaryCount.get(bt.batch_id) || 0) + 1)
    }
    const batchesWithoutTutorLinks = batches.filter((b) => (linkCount.get(b.id) || 0) === 0).length
    const batchesWithMultiplePrimaryTutors = batches.filter((b) => (primaryCount.get(b.id) || 0) > 1).length
    return {
      enrollmentReferenceIssues,
      tutorReferenceIssues,
      parentReferenceIssues,
      batchesWithoutTutorLinks,
      batchesWithMultiplePrimaryTutors,
      total: enrollmentReferenceIssues + tutorReferenceIssues + parentReferenceIssues + batchesWithoutTutorLinks + batchesWithMultiplePrimaryTutors,
    }
  }, [d, maps])

  function guard(): boolean {
    if (!repairMode) {
      toast.error('Enable Repair Mode before making manual link changes')
      return false
    }
    return true
  }

  async function run(fn: () => Promise<void>, failMsg: string) {
    setSubmitting(true)
    try {
      await fn()
      await load()
    } catch (e) {
      console.error(e)
      toast.error(failMsg)
    } finally {
      setSubmitting(false)
    }
  }

  async function addEnrollment() {
    if (!guard()) return
    if (!enrollStudent || !enrollBatch) {
      toast.error('Select student and batch')
      return
    }
    await run(async () => {
      const { data: existing, error: e } = await supabase.from('enrollments').select('id, is_active').eq('student_id', enrollStudent).eq('batch_id', enrollBatch).maybeSingle()
      if (e) throw e
      if (existing?.is_active) {
        toast.info('Student is already enrolled in this batch')
        return
      }
      if (existing) {
        const { error } = await supabase.from('enrollments').update({ is_active: true, enrolled_at: new Date().toISOString() }).eq('id', existing.id)
        if (error) throw error
        toast.success('Enrollment reactivated')
      } else {
        const { error } = await supabase.from('enrollments').insert({ student_id: enrollStudent, batch_id: enrollBatch, is_active: true })
        if (error) throw error
        toast.success('Student enrolled successfully')
      }
    }, 'Failed to save enrollment link')
  }

  async function removeEnrollment(id: string) {
    if (!guard()) return
    if (!(await confirm({ message: 'Remove this enrollment? The student loses access to the batch.', confirmLabel: 'Remove', destructive: true }))) return
    await run(async () => {
      const { error } = await supabase.from('enrollments').update({ is_active: false }).eq('id', id)
      if (error) throw error
      toast.success('Enrollment removed')
    }, 'Failed to remove enrollment')
  }

  async function addTutorLink() {
    if (!guard()) return
    if (!tutor || !tutorBatch) {
      toast.error('Select tutor and batch')
      return
    }
    await run(async () => {
      let existingId: string | null = null
      try {
        const { data: existing } = await supabase.from('batch_tutors').select('id').eq('tutor_id', tutor).eq('batch_id', tutorBatch).maybeSingle()
        existingId = existing?.id ?? null
      } catch {
        // treated as a new link
      }
      if (existingId) {
        const { error } = await supabase.from('batch_tutors').update({ is_primary: isPrimaryTutor }).eq('id', existingId)
        if (error) throw error
      } else {
        const { error } = await supabase.from('batch_tutors').insert({ tutor_id: tutor, batch_id: tutorBatch, is_primary: isPrimaryTutor })
        if (error) throw error
      }
      // Demote the other tutors only after the new primary is on record: clearing first left the batch with no
      // primary at all when the write that followed failed.
      if (isPrimaryTutor) {
        await supabase.from('batch_tutors').update({ is_primary: false }).eq('batch_id', tutorBatch).neq('tutor_id', tutor)
      }
      toast.success(existingId ? 'Tutor link updated' : 'Tutor linked to batch')
    }, 'Failed to save tutor-batch link')
  }

  async function removeTutorLink(id: string) {
    if (!guard()) return
    if (!(await confirm({ message: 'Remove this tutor from the batch? This cannot be undone.', confirmLabel: 'Remove', destructive: true }))) return
    await run(async () => {
      const { error } = await supabase.from('batch_tutors').delete().eq('id', id)
      if (error) throw error
      toast.success('Tutor link removed')
    }, 'Failed to remove tutor-batch link')
  }

  async function addParentLink() {
    if (!guard()) return
    if (!d?.parentLinkingAvailable) {
      toast.error('Parent linking is unavailable in this database setup')
      return
    }
    if (!parent || !parentStudent) {
      toast.error('Select parent and student')
      return
    }
    await run(async () => {
      let existingId: string | null = null
      try {
        const { data: existing } = await supabase.from('parent_student').select('id').eq('parent_id', parent).eq('student_id', parentStudent).maybeSingle()
        existingId = existing?.id ?? null
      } catch {
        // treated as a new link
      }
      const rel = relationship.trim() || 'parent'
      if (existingId) {
        const { error } = await supabase.from('parent_student').update({ relationship: rel, is_primary: isPrimaryParent }).eq('id', existingId)
        if (error) throw error
      } else {
        const { error } = await supabase.from('parent_student').insert({ parent_id: parent, student_id: parentStudent, relationship: rel, is_primary: isPrimaryParent })
        if (error) throw error
      }
      // Demote the other guardians only after the new primary is on record (see addTutorLink).
      if (isPrimaryParent) {
        await supabase.from('parent_student').update({ is_primary: false }).eq('student_id', parentStudent).neq('parent_id', parent)
      }
      toast.success(existingId ? 'Parent-student link updated' : 'Parent linked to student')
    }, 'Failed to save parent-student link')
  }

  async function removeParentLink(id: string) {
    if (!guard()) return
    if (!(await confirm({ message: 'Unlink this parent from the student? The parent loses access to the child records.', confirmLabel: 'Unlink', destructive: true }))) return
    await run(async () => {
      const { error } = await supabase.from('parent_student').delete().eq('id', id)
      if (error) throw error
      toast.success('Parent-student link removed')
    }, 'Failed to remove parent-student link')
  }

  const studentOpts = useMemo(() => (d?.students ?? []).map((s) => ({ value: s.id, label: profileLabel(s) })), [d])
  const tutorOpts = useMemo(() => (d?.tutors ?? []).map((t) => ({ value: t.id, label: profileLabel(t) })), [d])
  const parentOpts = useMemo(() => (d?.parents ?? []).map((p) => ({ value: p.id, label: profileLabel(p) })), [d])
  const batchOpts = useMemo(() => (d?.batches ?? []).map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}` })), [d])

  const tile = (label: string, value: number) => (
    <div className="rounded-xl border border-border/60 bg-card p-3">
      <p className="text-xs text-muted-foreground">{label}</p>
      <p className={`mt-1 text-lg font-semibold ${value > 0 ? 'text-amber-700 dark:text-amber-400' : 'text-emerald-700 dark:text-emerald-400'}`}>{value}</p>
    </div>
  )

  const auditRow = (key: string, title: string, subtitle: string, extra: string | null, onRemove: () => void, label: string) => (
    <div key={key} className="flex items-start justify-between gap-3 rounded-lg border bg-card/60 p-3">
      <div className="min-w-0">
        <p className="truncate font-medium">{title}</p>
        <p className="truncate text-xs text-muted-foreground">{subtitle}</p>
        {extra && <p className="mt-1 text-[11px] text-emerald-600 dark:text-emerald-400">{extra}</p>}
      </div>
      <Button size="icon-sm" variant="outline" className="shrink-0 text-red-600 hover:text-red-700" disabled={!repairMode || submitting} onClick={onRemove} aria-label={label}>
        <Trash2 className="h-4 w-4" />
      </Button>
    </div>
  )

  if (loading && !d) return <PageState isLoading loadingMessage="Loading linking data..." />

  return (
    <div className="space-y-6">
      <ConfirmHost {...host} />
      <div className="space-y-4">
        <div>
          <h1 className="text-3xl font-bold text-foreground">Link Audit &amp; Repair Center</h1>
          <p className="mt-1 text-muted-foreground">This page is for exceptional repair cases only. Use the Batch Wizard for standard onboarding and assignment flows.</p>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          {adminCanOpen(scope, '/admin/batches') && (
            <Button asChild variant="outline">
              <Link href="/admin/batches">
                Open Batch Wizard
                <ArrowRight className="ml-1 h-4 w-4" />
              </Link>
            </Button>
          )}
          <Button variant={repairMode ? 'destructive' : 'secondary'} onClick={() => setRepairMode((v) => !v)} aria-pressed={repairMode}>
            <Wrench className="mr-2 h-4 w-4" />
            {repairMode ? 'Disable Repair Mode' : 'Enable Repair Mode'}
          </Button>
        </div>
      </div>

      {error && !d ? (
        <PageState isError error={error} onRetry={load} />
      ) : d ? (
        <>
          {d.warnings.length > 0 && (
            <Card className="border-amber-300/70 bg-amber-50/80 dark:border-amber-900/40 dark:bg-amber-950/20">
              <CardContent className="pt-6">
                <div className="flex items-start gap-3">
                  <AlertTriangle className="mt-0.5 h-5 w-5 text-amber-600 dark:text-amber-400" />
                  <div>
                    <p className="font-medium text-amber-800 dark:text-amber-200">Some optional linking data could not be loaded</p>
                    <ul className="mt-1 list-disc space-y-1 pl-4 text-sm text-amber-700 dark:text-amber-300">
                      {d.warnings.map((w) => (
                        <li key={w}>{w}</li>
                      ))}
                    </ul>
                  </div>
                </div>
              </CardContent>
            </Card>
          )}

          <Card className="border-border/60 bg-muted/30">
            <CardContent className="pt-6">
              <div className="flex flex-col gap-4 lg:flex-row lg:items-start lg:justify-between">
                <div className="space-y-1">
                  <p className="text-sm font-semibold">Audit Snapshot</p>
                  <p className="text-sm text-muted-foreground">Review these signals first. Manual repairs should only be used when records are inconsistent.</p>
                </div>
                <div
                  className={`inline-flex items-center gap-2 rounded-full px-3 py-1 text-sm font-medium ${
                    audit.total > 0 ? 'bg-amber-100 text-amber-700 dark:bg-amber-900/40 dark:text-amber-300' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-900/40 dark:text-emerald-300'
                  }`}
                >
                  <ShieldAlert className="h-4 w-4" />
                  {audit.total > 0 ? `${audit.total} issue signals detected` : 'No immediate issue signals'}
                </div>
              </div>
              <div className="mt-4 grid grid-cols-2 gap-3 text-sm md:grid-cols-5">
                {tile('Enrollment refs', audit.enrollmentReferenceIssues)}
                {tile('Tutor refs', audit.tutorReferenceIssues)}
                {tile('Parent refs', audit.parentReferenceIssues)}
                {tile('Batches without tutors', audit.batchesWithoutTutorLinks)}
                {tile('Multi-primary tutors', audit.batchesWithMultiplePrimaryTutors)}
              </div>
            </CardContent>
          </Card>

          <div className="max-w-md">
            <Input placeholder="Search audit records by name, batch, subject..." value={searchInput} onChange={(e) => setSearchInput(e.target.value)} aria-label="Search audit records" />
          </div>

          {repairMode ? (
            <div className="grid grid-cols-1 gap-6 xl:grid-cols-3">
              <Card>
                <CardHeader>
                  <CardTitle className="flex items-center gap-2 text-lg">
                    <Users className="h-5 w-5" />
                    Repair Student-Batch Link
                  </CardTitle>
                </CardHeader>
                <CardContent className="space-y-3">
                  <SearchableSelect label="Student" value={enrollStudent} onChange={setEnrollStudent} options={studentOpts} placeholder="Select student" />
                  <SearchableSelect label="Batch" value={enrollBatch} onChange={setEnrollBatch} options={batchOpts} placeholder="Select batch" />
                  <Button onClick={() => void addEnrollment()} disabled={submitting} className="w-full">
                    <UserPlus className="mr-2 h-4 w-4" />
                    Apply Enrollment Repair
                  </Button>
                </CardContent>
              </Card>

              <Card>
                <CardHeader>
                  <CardTitle className="flex items-center gap-2 text-lg">
                    <GraduationCap className="h-5 w-5" />
                    Repair Tutor-Batch Link
                  </CardTitle>
                </CardHeader>
                <CardContent className="space-y-3">
                  <SearchableSelect label="Tutor" value={tutor} onChange={setTutor} options={tutorOpts} placeholder="Select tutor" />
                  <SearchableSelect label="Batch" value={tutorBatch} onChange={setTutorBatch} options={batchOpts} placeholder="Select batch" />
                  <label className="flex items-center gap-2 text-sm">
                    <input type="checkbox" checked={isPrimaryTutor} onChange={(e) => setIsPrimaryTutor(e.target.checked)} className="h-4 w-4 rounded accent-primary" />
                    Set as primary tutor for this batch
                  </label>
                  <Button onClick={() => void addTutorLink()} disabled={submitting} className="w-full">
                    <Link2 className="mr-2 h-4 w-4" />
                    Apply Tutor Link Repair
                  </Button>
                </CardContent>
              </Card>

              {(d.parents.length > 0 || d.parentLinks.length > 0) && (
              <Card>
                <CardHeader>
                  <CardTitle className="flex items-center gap-2 text-lg">
                    <Users className="h-5 w-5" />
                    Repair Parent-Student Link
                  </CardTitle>
                </CardHeader>
                <CardContent className="space-y-3">
                  <SearchableSelect
                    label="Parent"
                    value={parent}
                    onChange={setParent}
                    options={parentOpts}
                    placeholder={parentOpts.length === 0 ? 'No parent profiles found' : 'Select parent'}
                    disabled={!d.parentLinkingAvailable}
                  />
                  <SearchableSelect label="Student" value={parentStudent} onChange={setParentStudent} options={studentOpts} placeholder="Select student" />
                  <Input value={relationship} onChange={(e) => setRelationship(e.target.value)} placeholder="Relationship (parent, guardian...)" disabled={!d.parentLinkingAvailable} aria-label="Relationship" />
                  <label className="flex items-center gap-2 text-sm">
                    <input type="checkbox" checked={isPrimaryParent} onChange={(e) => setIsPrimaryParent(e.target.checked)} disabled={!d.parentLinkingAvailable} className="h-4 w-4 rounded accent-primary" />
                    Set as primary guardian
                  </label>
                  <Button onClick={() => void addParentLink()} disabled={submitting || !d.parentLinkingAvailable} className="w-full">
                    <Link2 className="mr-2 h-4 w-4" />
                    Apply Parent Link Repair
                  </Button>
                </CardContent>
              </Card>
              )}
            </div>
          ) : (
            <Card className="border-blue-200/70 bg-blue-50/70 dark:border-blue-900/40 dark:bg-blue-950/20">
              <CardContent className="pt-6">
                <div className="flex items-start gap-3">
                  <Wrench className="mt-0.5 h-5 w-5 text-blue-600 dark:text-blue-300" />
                  <div>
                    <p className="font-medium text-blue-900 dark:text-blue-100">Repair mode is currently locked</p>
                    <p className="mt-1 text-sm text-blue-800/90 dark:text-blue-200/90">Keep manual mutation controls disabled during normal operations. Enable Repair Mode only when resolving data inconsistencies.</p>
                  </div>
                </div>
              </CardContent>
            </Card>
          )}

          <div className="grid grid-cols-1 gap-6 xl:grid-cols-3">
            <Card>
              <CardHeader>
                <CardTitle className="text-base">Enrollment Audit Records ({filteredEnrollments.length})</CardTitle>
              </CardHeader>
              <CardContent className="space-y-2">
                {filteredEnrollments.length === 0 && <p className="text-sm text-muted-foreground">No enrollment links</p>}
                {enrollmentRows.visible.map((l) =>
                  auditRow(l.id, profileLabel(maps.student.get(l.student_id)), `${maps.batch.get(l.batch_id)?.name ?? 'Unknown batch'} - ${maps.batch.get(l.batch_id)?.subject ?? ''}`, null, () => void removeEnrollment(l.id), 'Remove enrollment')
                )}
                <ShowMore remaining={enrollmentRows.remaining} pageSize={enrollmentRows.pageSize} onTap={enrollmentRows.showMore} />
              </CardContent>
            </Card>

            <Card>
              <CardHeader>
                <CardTitle className="text-base">Tutor Audit Records ({filteredTutorLinks.length})</CardTitle>
              </CardHeader>
              <CardContent className="space-y-2">
                {filteredTutorLinks.length === 0 && <p className="text-sm text-muted-foreground">No tutor links</p>}
                {tutorRows.visible.map((l) =>
                  auditRow(l.id, profileLabel(maps.tutor.get(l.tutor_id)), `${maps.batch.get(l.batch_id)?.name ?? 'Unknown batch'} - ${maps.batch.get(l.batch_id)?.subject ?? ''}`, l.is_primary ? 'Primary tutor' : null, () => void removeTutorLink(l.id), 'Remove tutor link')
                )}
                <ShowMore remaining={tutorRows.remaining} pageSize={tutorRows.pageSize} onTap={tutorRows.showMore} />
              </CardContent>
            </Card>

            {(d.parents.length > 0 || d.parentLinks.length > 0) && (
            <Card>
              <CardHeader>
                <CardTitle className="text-base">Parent Audit Records ({filteredParentLinks.length})</CardTitle>
              </CardHeader>
              <CardContent className="space-y-2">
                {filteredParentLinks.length === 0 && <p className="text-sm text-muted-foreground">No parent links</p>}
                {parentRows.visible.map((l) =>
                  auditRow(l.id, profileLabel(maps.parent.get(l.parent_id)), `${profileLabel(maps.student.get(l.student_id))} · ${l.relationship}${l.is_primary ? ' - Primary' : ''}`, null, () => void removeParentLink(l.id), 'Unlink parent')
                )}
                <ShowMore remaining={parentRows.remaining} pageSize={parentRows.pageSize} onTap={parentRows.showMore} />
              </CardContent>
            </Card>
            )}
          </div>
        </>
      ) : null}
    </div>
  )
}
