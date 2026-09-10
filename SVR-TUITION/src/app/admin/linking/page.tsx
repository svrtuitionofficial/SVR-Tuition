'use client'

import Link from 'next/link'
import { useEffect, useMemo, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { toast } from 'sonner'
import { Link2, Users, GraduationCap, UserPlus, Trash2, RefreshCw, AlertTriangle, Wrench, ArrowRight, ShieldAlert } from 'lucide-react'

type BasicProfile = {
  id: string
  full_name: string | null
  email: string
}

type BatchItem = {
  id: string
  name: string
  subject: string
  is_active: boolean
}

type EnrollmentItem = {
  id: string
  student_id: string
  batch_id: string
  is_active: boolean
  enrolled_at: string
}

type BatchTutorItem = {
  id: string
  batch_id: string
  tutor_id: string
  is_primary: boolean
  assigned_at: string
}

type ParentStudentItem = {
  id: string
  parent_id: string
  student_id: string
  relationship: string
  is_primary: boolean
  created_at: string
}

export default function AdminLinkingPage() {
  const supabase = createClient()

  const [loading, setLoading] = useState(true)
  const [submitting, setSubmitting] = useState(false)
  const [loadWarnings, setLoadWarnings] = useState<string[]>([])
  const [parentLinkingAvailable, setParentLinkingAvailable] = useState(true)

  const [students, setStudents] = useState<BasicProfile[]>([])
  const [tutors, setTutors] = useState<BasicProfile[]>([])
  const [parents, setParents] = useState<BasicProfile[]>([])
  const [batches, setBatches] = useState<BatchItem[]>([])

  const [enrollments, setEnrollments] = useState<EnrollmentItem[]>([])
  const [batchTutors, setBatchTutors] = useState<BatchTutorItem[]>([])
  const [parentLinks, setParentLinks] = useState<ParentStudentItem[]>([])

  const [selectedEnrollmentStudent, setSelectedEnrollmentStudent] = useState('')
  const [selectedEnrollmentBatch, setSelectedEnrollmentBatch] = useState('')

  const [selectedTutor, setSelectedTutor] = useState('')
  const [selectedTutorBatch, setSelectedTutorBatch] = useState('')
  const [isPrimaryTutor, setIsPrimaryTutor] = useState(true)

  const [selectedParent, setSelectedParent] = useState('')
  const [selectedParentStudent, setSelectedParentStudent] = useState('')
  const [relationship, setRelationship] = useState('parent')
  const [isPrimaryParent, setIsPrimaryParent] = useState(true)

  const [search, setSearch] = useState('')
  const [repairModeEnabled, setRepairModeEnabled] = useState(false)

  const profileLabel = (profile: BasicProfile | undefined) => {
    if (!profile) return 'Unknown'
    return profile.full_name || profile.email
  }

  const studentMap = useMemo(() => new Map(students.map((s) => [s.id, s])), [students])
  const tutorMap = useMemo(() => new Map(tutors.map((t) => [t.id, t])), [tutors])
  const parentMap = useMemo(() => new Map(parents.map((p) => [p.id, p])), [parents])
  const batchMap = useMemo(() => new Map(batches.map((b) => [b.id, b])), [batches])

  useEffect(() => {
    loadData()
  }, [])

  async function loadData() {
    setLoading(true)
    setLoadWarnings([])
    try {
      const [studentRes, tutorRes, parentRes, batchRes, enrollmentRes, batchTutorRes, parentLinkRes] = await Promise.all([
        supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('full_name'),
        supabase.from('profiles').select('id, full_name, email').eq('role', 'tutor').eq('is_active', true).order('full_name'),
        supabase.from('profiles').select('id, full_name, email').eq('role', 'parent').eq('is_active', true).order('full_name'),
        supabase.from('batches').select('id, name, subject, is_active').eq('is_active', true).order('name'),
        supabase.from('enrollments').select('id, student_id, batch_id, is_active, enrolled_at').eq('is_active', true).order('enrolled_at', { ascending: false }),
        supabase.from('batch_tutors').select('id, batch_id, tutor_id, is_primary, assigned_at').order('assigned_at', { ascending: false }),
        supabase.from('parent_student').select('id, parent_id, student_id, relationship, is_primary, created_at').order('created_at', { ascending: false }),
      ])

      const requiredErrors = [
        ['students', studentRes.error],
        ['tutors', tutorRes.error],
        ['batches', batchRes.error],
        ['enrollments', enrollmentRes.error],
        ['batch_tutors', batchTutorRes.error],
      ].filter((entry) => Boolean(entry[1])) as [string, { message?: string }][]

      if (requiredErrors.length > 0) {
        const details = requiredErrors
          .map(([name, error]) => `${name}: ${error.message || 'unknown error'}`)
          .join(' | ')
        throw new Error(details)
      }

      const warnings: string[] = []
      if (parentRes.error) {
        warnings.push(`Parent profiles unavailable: ${parentRes.error.message}`)
      }
      if (parentLinkRes.error) {
        warnings.push(`Parent links unavailable: ${parentLinkRes.error.message}`)
      }

      setLoadWarnings(warnings)
      setParentLinkingAvailable(warnings.length === 0)

      setStudents((studentRes.data || []) as BasicProfile[])
      setTutors((tutorRes.data || []) as BasicProfile[])
      setParents((parentRes.data || []) as BasicProfile[])
      setBatches((batchRes.data || []) as BatchItem[])
      setEnrollments((enrollmentRes.data || []) as EnrollmentItem[])
      setBatchTutors((batchTutorRes.data || []) as BatchTutorItem[])
      setParentLinks((parentLinkRes.data || []) as ParentStudentItem[])

      if (!selectedEnrollmentStudent && studentRes.data?.[0]) setSelectedEnrollmentStudent(studentRes.data[0].id)
      if (!selectedEnrollmentBatch && batchRes.data?.[0]) setSelectedEnrollmentBatch(batchRes.data[0].id)
      if (!selectedTutor && tutorRes.data?.[0]) setSelectedTutor(tutorRes.data[0].id)
      if (!selectedTutorBatch && batchRes.data?.[0]) setSelectedTutorBatch(batchRes.data[0].id)
      if (!selectedParent && parentRes.data?.[0]) setSelectedParent(parentRes.data[0].id)
      if (!selectedParentStudent && studentRes.data?.[0]) setSelectedParentStudent(studentRes.data[0].id)
    } catch (error) {
      console.error(error)
      const message = error instanceof Error ? error.message : 'Unknown error'
      toast.error(`Failed to load linking data: ${message}`)
    } finally {
      setLoading(false)
    }
  }

  async function addEnrollmentLink() {
    if (!repairModeEnabled) {
      toast.error('Enable Repair Mode before making manual link changes')
      return
    }

    if (!selectedEnrollmentStudent || !selectedEnrollmentBatch) {
      toast.error('Select student and batch')
      return
    }

    setSubmitting(true)
    try {
      const { data: existing } = await supabase
        .from('enrollments')
        .select('id, is_active')
        .eq('student_id', selectedEnrollmentStudent)
        .eq('batch_id', selectedEnrollmentBatch)
        .maybeSingle()

      if (existing?.is_active) {
        toast.info('Student is already enrolled in this batch')
        return
      }

      if (existing && !existing.is_active) {
        const { error } = await supabase
          .from('enrollments')
          .update({ is_active: true, enrolled_at: new Date().toISOString() })
          .eq('id', existing.id)

        if (error) throw error
        toast.success('Enrollment reactivated')
      } else {
        const { error } = await supabase.from('enrollments').insert({
          student_id: selectedEnrollmentStudent,
          batch_id: selectedEnrollmentBatch,
          is_active: true,
        })

        if (error) throw error
        toast.success('Student enrolled successfully')
      }

      await loadData()
    } catch (error) {
      console.error(error)
      toast.error('Failed to save enrollment link')
    } finally {
      setSubmitting(false)
    }
  }

  async function removeEnrollmentLink(id: string) {
    if (!repairModeEnabled) {
      toast.error('Enable Repair Mode before making manual link changes')
      return
    }

    setSubmitting(true)
    try {
      const { error } = await supabase
        .from('enrollments')
        .update({ is_active: false })
        .eq('id', id)

      if (error) throw error
      toast.success('Enrollment removed')
      await loadData()
    } catch (error) {
      console.error(error)
      toast.error('Failed to remove enrollment')
    } finally {
      setSubmitting(false)
    }
  }

  async function addTutorBatchLink() {
    if (!repairModeEnabled) {
      toast.error('Enable Repair Mode before making manual link changes')
      return
    }

    if (!selectedTutor || !selectedTutorBatch) {
      toast.error('Select tutor and batch')
      return
    }

    setSubmitting(true)
    try {
      if (isPrimaryTutor) {
        await supabase
          .from('batch_tutors')
          .update({ is_primary: false })
          .eq('batch_id', selectedTutorBatch)
      }

      const { data: existing } = await supabase
        .from('batch_tutors')
        .select('id')
        .eq('tutor_id', selectedTutor)
        .eq('batch_id', selectedTutorBatch)
        .maybeSingle()

      if (existing?.id) {
        const { error } = await supabase
          .from('batch_tutors')
          .update({ is_primary: isPrimaryTutor })
          .eq('id', existing.id)
        if (error) throw error
        toast.success('Tutor link updated')
      } else {
        const { error } = await supabase.from('batch_tutors').insert({
          tutor_id: selectedTutor,
          batch_id: selectedTutorBatch,
          is_primary: isPrimaryTutor,
        })
        if (error) throw error
        toast.success('Tutor linked to batch')
      }

      await loadData()
    } catch (error) {
      console.error(error)
      toast.error('Failed to save tutor-batch link')
    } finally {
      setSubmitting(false)
    }
  }

  async function removeTutorBatchLink(id: string) {
    if (!repairModeEnabled) {
      toast.error('Enable Repair Mode before making manual link changes')
      return
    }

    setSubmitting(true)
    try {
      const { error } = await supabase.from('batch_tutors').delete().eq('id', id)
      if (error) throw error
      toast.success('Tutor link removed')
      await loadData()
    } catch (error) {
      console.error(error)
      toast.error('Failed to remove tutor-batch link')
    } finally {
      setSubmitting(false)
    }
  }

  async function addParentStudentLink() {
    if (!repairModeEnabled) {
      toast.error('Enable Repair Mode before making manual link changes')
      return
    }

    if (!parentLinkingAvailable) {
      toast.error('Parent linking is unavailable in this database setup')
      return
    }

    if (!selectedParent || !selectedParentStudent) {
      toast.error('Select parent and student')
      return
    }

    setSubmitting(true)
    try {
      if (isPrimaryParent) {
        await supabase
          .from('parent_student')
          .update({ is_primary: false })
          .eq('student_id', selectedParentStudent)
      }

      const { data: existing } = await supabase
        .from('parent_student')
        .select('id')
        .eq('parent_id', selectedParent)
        .eq('student_id', selectedParentStudent)
        .maybeSingle()

      if (existing?.id) {
        const { error } = await supabase
          .from('parent_student')
          .update({
            relationship: relationship || 'parent',
            is_primary: isPrimaryParent,
          })
          .eq('id', existing.id)
        if (error) throw error
        toast.success('Parent-student link updated')
      } else {
        const { error } = await supabase.from('parent_student').insert({
          parent_id: selectedParent,
          student_id: selectedParentStudent,
          relationship: relationship || 'parent',
          is_primary: isPrimaryParent,
        })
        if (error) throw error
        toast.success('Parent linked to student')
      }

      await loadData()
    } catch (error) {
      console.error(error)
      toast.error('Failed to save parent-student link')
    } finally {
      setSubmitting(false)
    }
  }

  async function removeParentStudentLink(id: string) {
    if (!repairModeEnabled) {
      toast.error('Enable Repair Mode before making manual link changes')
      return
    }

    setSubmitting(true)
    try {
      const { error } = await supabase.from('parent_student').delete().eq('id', id)
      if (error) throw error
      toast.success('Parent-student link removed')
      await loadData()
    } catch (error) {
      console.error(error)
      toast.error('Failed to remove parent-student link')
    } finally {
      setSubmitting(false)
    }
  }

  const query = search.trim().toLowerCase()

  const filteredEnrollments = enrollments.filter((item) => {
    if (!query) return true
    const student = profileLabel(studentMap.get(item.student_id)).toLowerCase()
    const batch = `${batchMap.get(item.batch_id)?.name || ''} ${batchMap.get(item.batch_id)?.subject || ''}`.toLowerCase()
    return student.includes(query) || batch.includes(query)
  })

  const filteredTutorLinks = batchTutors.filter((item) => {
    if (!query) return true
    const tutor = profileLabel(tutorMap.get(item.tutor_id)).toLowerCase()
    const batch = `${batchMap.get(item.batch_id)?.name || ''} ${batchMap.get(item.batch_id)?.subject || ''}`.toLowerCase()
    return tutor.includes(query) || batch.includes(query)
  })

  const filteredParentLinks = parentLinks.filter((item) => {
    if (!query) return true
    const parent = profileLabel(parentMap.get(item.parent_id)).toLowerCase()
    const student = profileLabel(studentMap.get(item.student_id)).toLowerCase()
    const relation = (item.relationship || '').toLowerCase()
    return parent.includes(query) || student.includes(query) || relation.includes(query)
  })

  const enrollmentReferenceIssues = enrollments.filter(
    (item) => !studentMap.has(item.student_id) || !batchMap.has(item.batch_id)
  ).length

  const tutorReferenceIssues = batchTutors.filter(
    (item) => !tutorMap.has(item.tutor_id) || !batchMap.has(item.batch_id)
  ).length

  const parentReferenceIssues = parentLinks.filter(
    (item) => !parentMap.has(item.parent_id) || !studentMap.has(item.student_id)
  ).length

  const tutorLinkCountByBatch = batchTutors.reduce((acc, item) => {
    acc.set(item.batch_id, (acc.get(item.batch_id) || 0) + 1)
    return acc
  }, new Map<string, number>())

  const primaryTutorCountByBatch = batchTutors.reduce((acc, item) => {
    if (!item.is_primary) return acc
    acc.set(item.batch_id, (acc.get(item.batch_id) || 0) + 1)
    return acc
  }, new Map<string, number>())

  const batchesWithoutTutorLinks = batches.filter((batch) => (tutorLinkCountByBatch.get(batch.id) || 0) === 0).length
  const batchesWithMultiplePrimaryTutors = Array.from(primaryTutorCountByBatch.values()).filter((count) => count > 1).length

  const totalAuditIssues =
    enrollmentReferenceIssues +
    tutorReferenceIssues +
    parentReferenceIssues +
    batchesWithoutTutorLinks +
    batchesWithMultiplePrimaryTutors

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-[320px]">
        <RefreshCw className="w-8 h-8 animate-spin text-primary" />
      </div>
    )
  }

  return (
    <div className="space-y-6">
      <div className="space-y-4">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Link Audit & Repair Center</h1>
          <p className="mt-1 text-gray-500 dark:text-gray-400">
            This page is for exceptional repair cases only. Use the Batch Wizard for standard onboarding and assignment flows.
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <Button asChild variant="outline">
            <Link href="/admin/batches">
              Open Batch Wizard
              <ArrowRight className="ml-1 h-4 w-4" />
            </Link>
          </Button>
          <Button
            variant={repairModeEnabled ? 'destructive' : 'secondary'}
            onClick={() => setRepairModeEnabled((prev) => !prev)}
          >
            <Wrench className="mr-2 h-4 w-4" />
            {repairModeEnabled ? 'Disable Repair Mode' : 'Enable Repair Mode'}
          </Button>
        </div>
      </div>

      {loadWarnings.length > 0 && (
        <Card className="border-amber-300/70 bg-amber-50/80 dark:border-amber-900/40 dark:bg-amber-950/20">
          <CardContent className="pt-6">
            <div className="flex items-start gap-3">
              <AlertTriangle className="mt-0.5 h-5 w-5 text-amber-600 dark:text-amber-400" />
              <div>
                <p className="font-medium text-amber-800 dark:text-amber-200">Some optional linking data could not be loaded</p>
                <ul className="mt-1 list-disc space-y-1 pl-4 text-sm text-amber-700 dark:text-amber-300">
                  {loadWarnings.map((warning) => (
                    <li key={warning}>{warning}</li>
                  ))}
                </ul>
              </div>
            </div>
          </CardContent>
        </Card>
      )}

      <Card className="border-slate-200/70 bg-slate-50/70 dark:border-slate-800 dark:bg-slate-900/40">
        <CardContent className="pt-6">
          <div className="flex flex-col gap-4 lg:flex-row lg:items-start lg:justify-between">
            <div className="space-y-1">
              <p className="text-sm font-semibold text-slate-800 dark:text-slate-100">Audit Snapshot</p>
              <p className="text-sm text-slate-600 dark:text-slate-300">
                Review these signals first. Manual repairs should only be used when records are inconsistent.
              </p>
            </div>
            <div className={`inline-flex items-center gap-2 rounded-full px-3 py-1 text-sm font-medium ${
              totalAuditIssues > 0
                ? 'bg-amber-100 text-amber-700 dark:bg-amber-900/40 dark:text-amber-300'
                : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-900/40 dark:text-emerald-300'
            }`}>
              <ShieldAlert className="h-4 w-4" />
              {totalAuditIssues > 0 ? `${totalAuditIssues} issue signals detected` : 'No immediate issue signals'}
            </div>
          </div>

          <div className="mt-4 grid grid-cols-2 gap-3 text-sm md:grid-cols-5">
            <div className="rounded-xl border border-slate-200 bg-white p-3 dark:border-slate-700 dark:bg-slate-950/60">
              <p className="text-xs text-muted-foreground">Enrollment refs</p>
              <p className="mt-1 text-lg font-semibold">{enrollmentReferenceIssues}</p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-3 dark:border-slate-700 dark:bg-slate-950/60">
              <p className="text-xs text-muted-foreground">Tutor refs</p>
              <p className="mt-1 text-lg font-semibold">{tutorReferenceIssues}</p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-3 dark:border-slate-700 dark:bg-slate-950/60">
              <p className="text-xs text-muted-foreground">Parent refs</p>
              <p className="mt-1 text-lg font-semibold">{parentReferenceIssues}</p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-3 dark:border-slate-700 dark:bg-slate-950/60">
              <p className="text-xs text-muted-foreground">Batches without tutors</p>
              <p className="mt-1 text-lg font-semibold">{batchesWithoutTutorLinks}</p>
            </div>
            <div className="rounded-xl border border-slate-200 bg-white p-3 dark:border-slate-700 dark:bg-slate-950/60">
              <p className="text-xs text-muted-foreground">Multi-primary tutors</p>
              <p className="mt-1 text-lg font-semibold">{batchesWithMultiplePrimaryTutors}</p>
            </div>
          </div>
        </CardContent>
      </Card>

      <div className="max-w-md">
        <Input
          placeholder="Search audit records by name, batch, subject..."
          value={search}
          onChange={(e) => setSearch(e.target.value)}
        />
      </div>

      {repairModeEnabled ? (
        <div className="grid grid-cols-1 gap-6 xl:grid-cols-3">
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2 text-lg">
                <Users className="h-5 w-5" />
                Repair Student-Batch Link
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-3">
              <select
                title="Select student"
                value={selectedEnrollmentStudent}
                onChange={(e) => setSelectedEnrollmentStudent(e.target.value)}
                className="w-full rounded-lg border bg-background px-3 py-2"
              >
                {students.map((student) => (
                  <option key={student.id} value={student.id}>
                    {profileLabel(student)}
                  </option>
                ))}
              </select>

              <select
                title="Select batch"
                value={selectedEnrollmentBatch}
                onChange={(e) => setSelectedEnrollmentBatch(e.target.value)}
                className="w-full rounded-lg border bg-background px-3 py-2"
              >
                {batches.map((batch) => (
                  <option key={batch.id} value={batch.id}>
                    {batch.name} - {batch.subject}
                  </option>
                ))}
              </select>

              <Button onClick={addEnrollmentLink} disabled={submitting} className="w-full">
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
              <select
                title="Select tutor"
                value={selectedTutor}
                onChange={(e) => setSelectedTutor(e.target.value)}
                className="w-full rounded-lg border bg-background px-3 py-2"
              >
                {tutors.map((tutor) => (
                  <option key={tutor.id} value={tutor.id}>
                    {profileLabel(tutor)}
                  </option>
                ))}
              </select>

              <select
                title="Select tutor batch"
                value={selectedTutorBatch}
                onChange={(e) => setSelectedTutorBatch(e.target.value)}
                className="w-full rounded-lg border bg-background px-3 py-2"
              >
                {batches.map((batch) => (
                  <option key={batch.id} value={batch.id}>
                    {batch.name} - {batch.subject}
                  </option>
                ))}
              </select>

              <label className="flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  checked={isPrimaryTutor}
                  onChange={(e) => setIsPrimaryTutor(e.target.checked)}
                />
                Set as primary tutor for this batch
              </label>

              <Button onClick={addTutorBatchLink} disabled={submitting} className="w-full">
                <Link2 className="mr-2 h-4 w-4" />
                Apply Tutor Link Repair
              </Button>
            </CardContent>
          </Card>

          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2 text-lg">
                <Users className="h-5 w-5" />
                Repair Parent-Student Link
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-3">
              <select
                title="Select parent"
                value={selectedParent}
                onChange={(e) => setSelectedParent(e.target.value)}
                disabled={!parentLinkingAvailable || parents.length === 0}
                className="w-full rounded-lg border bg-background px-3 py-2"
              >
                {parents.length === 0 && <option value="">No parent profiles found</option>}
                {parents.map((parent) => (
                  <option key={parent.id} value={parent.id}>
                    {profileLabel(parent)}
                  </option>
                ))}
              </select>

              <select
                title="Select linked student"
                value={selectedParentStudent}
                onChange={(e) => setSelectedParentStudent(e.target.value)}
                className="w-full rounded-lg border bg-background px-3 py-2"
              >
                {students.map((student) => (
                  <option key={student.id} value={student.id}>
                    {profileLabel(student)}
                  </option>
                ))}
              </select>

              <Input
                value={relationship}
                onChange={(e) => setRelationship(e.target.value)}
                placeholder="Relationship (parent, guardian...)"
                disabled={!parentLinkingAvailable}
              />

              <label className="flex items-center gap-2 text-sm">
                <input
                  type="checkbox"
                  checked={isPrimaryParent}
                  onChange={(e) => setIsPrimaryParent(e.target.checked)}
                  disabled={!parentLinkingAvailable}
                />
                Set as primary guardian
              </label>

              <Button onClick={addParentStudentLink} disabled={submitting || !parentLinkingAvailable || parents.length === 0} className="w-full">
                <Link2 className="mr-2 h-4 w-4" />
                Apply Parent Link Repair
              </Button>
            </CardContent>
          </Card>
        </div>
      ) : (
        <Card className="border-blue-200/70 bg-blue-50/70 dark:border-blue-900/40 dark:bg-blue-950/20">
          <CardContent className="pt-6">
            <div className="flex items-start gap-3">
              <Wrench className="mt-0.5 h-5 w-5 text-blue-600 dark:text-blue-300" />
              <div>
                <p className="font-medium text-blue-900 dark:text-blue-100">Repair mode is currently locked</p>
                <p className="mt-1 text-sm text-blue-800/90 dark:text-blue-200/90">
                  Keep manual mutation controls disabled during normal operations. Enable Repair Mode only when resolving data inconsistencies.
                </p>
              </div>
            </div>
          </CardContent>
        </Card>
      )}

      <div className="grid grid-cols-1 xl:grid-cols-3 gap-6">
        <Card>
          <CardHeader>
            <CardTitle className="text-base">Enrollment Audit Records ({filteredEnrollments.length})</CardTitle>
          </CardHeader>
          <CardContent className="space-y-2 max-h-[360px] overflow-y-auto">
            {filteredEnrollments.length === 0 && <p className="text-sm text-muted-foreground">No enrollment links</p>}
            {filteredEnrollments.map((link) => (
              <div key={link.id} className="p-3 rounded-lg border bg-card/60 flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <p className="font-medium truncate">{profileLabel(studentMap.get(link.student_id))}</p>
                  <p className="text-xs text-muted-foreground truncate">
                    {batchMap.get(link.batch_id)?.name} - {batchMap.get(link.batch_id)?.subject}
                  </p>
                </div>
                <Button
                  size="sm"
                  variant="outline"
                  className="text-red-600 hover:text-red-700"
                  disabled={!repairModeEnabled || submitting}
                  onClick={() => removeEnrollmentLink(link.id)}
                >
                  <Trash2 className="w-4 h-4" />
                </Button>
              </div>
            ))}
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle className="text-base">Tutor Audit Records ({filteredTutorLinks.length})</CardTitle>
          </CardHeader>
          <CardContent className="space-y-2 max-h-[360px] overflow-y-auto">
            {filteredTutorLinks.length === 0 && <p className="text-sm text-muted-foreground">No tutor links</p>}
            {filteredTutorLinks.map((link) => (
              <div key={link.id} className="p-3 rounded-lg border bg-card/60 flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <p className="font-medium truncate">{profileLabel(tutorMap.get(link.tutor_id))}</p>
                  <p className="text-xs text-muted-foreground truncate">
                    {batchMap.get(link.batch_id)?.name} - {batchMap.get(link.batch_id)?.subject}
                  </p>
                  {link.is_primary && (
                    <p className="text-[11px] text-emerald-600 mt-1">Primary tutor</p>
                  )}
                </div>
                <Button
                  size="sm"
                  variant="outline"
                  className="text-red-600 hover:text-red-700"
                  disabled={!repairModeEnabled || submitting}
                  onClick={() => removeTutorBatchLink(link.id)}
                >
                  <Trash2 className="w-4 h-4" />
                </Button>
              </div>
            ))}
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle className="text-base">Parent Audit Records ({filteredParentLinks.length})</CardTitle>
          </CardHeader>
          <CardContent className="space-y-2 max-h-[360px] overflow-y-auto">
            {filteredParentLinks.length === 0 && <p className="text-sm text-muted-foreground">No parent links</p>}
            {filteredParentLinks.map((link) => (
              <div key={link.id} className="p-3 rounded-lg border bg-card/60 flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <p className="font-medium truncate">{profileLabel(parentMap.get(link.parent_id))}</p>
                  <p className="text-xs text-muted-foreground truncate">
                    {profileLabel(studentMap.get(link.student_id))}
                  </p>
                  <p className="text-[11px] text-muted-foreground mt-1">
                    {link.relationship}
                    {link.is_primary ? ' - Primary' : ''}
                  </p>
                </div>
                <Button
                  size="sm"
                  variant="outline"
                  className="text-red-600 hover:text-red-700"
                  disabled={!repairModeEnabled || submitting}
                  onClick={() => removeParentStudentLink(link.id)}
                >
                  <Trash2 className="w-4 h-4" />
                </Button>
              </div>
            ))}
          </CardContent>
        </Card>
      </div>
    </div>
  )
}
