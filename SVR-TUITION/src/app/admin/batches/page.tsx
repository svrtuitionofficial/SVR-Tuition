'use client'

import { useState, useEffect, useCallback, useMemo } from 'react'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { createClient } from '@/lib/supabase/client'
import { Batch, Profile } from '@/types/database'
import { Plus, Search, Edit, Users, X, Trash2, RotateCcw, ArrowLeft, ArrowRight, CheckCircle2 } from 'lucide-react'
import { toast } from 'sonner'
import { useDebouncedSearch } from '@/hooks/use-debounced-search'
import { useDataCache } from '@/hooks/use-data-cache'

interface BatchWithCounts extends Batch {
  student_count?: number
  tutor_count?: number
  tutors?: Profile[]
}

const BATCH_CACHE_KEY = 'admin-batches-list'
const TUTOR_CACHE_KEY = 'admin-batch-form-tutors'
const STUDENT_CACHE_KEY = 'admin-batch-form-students'

export default function BatchesPage() {
  const [showModal, setShowModal] = useState(false)
  const [wizardStep, setWizardStep] = useState(1)
  const [editingBatch, setEditingBatch] = useState<BatchWithCounts | null>(null)
  const [formData, setFormData] = useState({
    name: '',
    standard: '',
    description: '',
    capacity: 30,
    tutor_ids: [] as string[],
    student_ids: [] as string[],
  })
  const [submitting, setSubmitting] = useState(false)

  const supabase = useMemo(() => createClient(), [])

  const totalWizardSteps = 4

  const fetchBatchesData = useCallback(async () => {
    const { data: batchesData, error } = await supabase
      .from('batches')
      .select('id, name, subject, description, capacity, schedule, is_active, created_at')
      .order('created_at', { ascending: false })

    if (error) throw error

    const nextBatches = (batchesData || []) as Batch[]
    if (nextBatches.length === 0) {
      return []
    }

    const batchIds = nextBatches.map((batch) => batch.id)
    const [enrollmentsResult, batchTutorsResult] = await Promise.all([
      supabase
        .from('enrollments')
        .select('batch_id')
        .in('batch_id', batchIds)
        .eq('is_active', true),
      supabase
        .from('batch_tutors')
        .select('batch_id, tutor_id')
        .in('batch_id', batchIds),
    ])

    if (enrollmentsResult.error) throw enrollmentsResult.error
    if (batchTutorsResult.error) throw batchTutorsResult.error

    const enrollmentCountMap = new Map<string, number>()
    for (const row of enrollmentsResult.data || []) {
      const count = enrollmentCountMap.get(row.batch_id) || 0
      enrollmentCountMap.set(row.batch_id, count + 1)
    }

    const tutorIdsByBatch = new Map<string, string[]>()
    const allTutorIds = new Set<string>()

    for (const row of batchTutorsResult.data || []) {
      const tutorIds = tutorIdsByBatch.get(row.batch_id) || []
      tutorIds.push(row.tutor_id)
      tutorIdsByBatch.set(row.batch_id, tutorIds)
      allTutorIds.add(row.tutor_id)
    }

    const tutorProfileMap = new Map<string, Profile>()
    if (allTutorIds.size > 0) {
      const { data: tutorProfiles, error: tutorProfilesError } = await supabase
        .from('profiles')
        .select('id, full_name, email')
        .in('id', Array.from(allTutorIds))

      if (tutorProfilesError) throw tutorProfilesError

      for (const profile of tutorProfiles || []) {
        tutorProfileMap.set(profile.id, profile as Profile)
      }
    }

    return nextBatches.map((batch) => {
      const tutorIds = tutorIdsByBatch.get(batch.id) || []
      const tutorProfiles = tutorIds
        .map((tutorId) => tutorProfileMap.get(tutorId))
        .filter((profile): profile is Profile => Boolean(profile))

      return {
        ...batch,
        student_count: enrollmentCountMap.get(batch.id) || 0,
        tutor_count: tutorIds.length,
        tutors: tutorProfiles,
      } satisfies BatchWithCounts
    })
  }, [supabase])

  const fetchTutorsData = useCallback(async () => {
    const { data, error } = await supabase
      .from('profiles')
      .select('id, full_name, email')
      .eq('role', 'tutor')
      .eq('is_active', true)

    if (error) throw error
    return (data || []) as Profile[]
  }, [supabase])

  const fetchStudentsData = useCallback(async () => {
    const { data, error } = await supabase
      .from('profiles')
      .select('id, full_name, email')
      .eq('role', 'student')
      .eq('is_active', true)

    if (error) throw error
    return (data || []) as Profile[]
  }, [supabase])

  const {
    data: batchesData,
    error: batchesError,
    isLoading: batchesLoading,
    isValidating: batchesValidating,
    mutate: refreshBatches,
  } = useDataCache(fetchBatchesData, {
    ttl: 60000,
    cacheKey: BATCH_CACHE_KEY,
  })

  const {
    data: tutorsData,
    error: tutorsError,
    isLoading: tutorsLoading,
  } = useDataCache(fetchTutorsData, {
    ttl: 60000,
    cacheKey: TUTOR_CACHE_KEY,
  })

  const {
    data: studentsData,
    error: studentsError,
    isLoading: studentsLoading,
  } = useDataCache(fetchStudentsData, {
    ttl: 60000,
    cacheKey: STUDENT_CACHE_KEY,
  })

  const batches = batchesData || []
  const tutors = tutorsData || []
  const students = studentsData || []
  const loading = batchesLoading || tutorsLoading || studentsLoading
  const activeTutorIds = useMemo(() => new Set(tutors.map((tutor) => tutor.id)), [tutors])
  const activeStudentIds = useMemo(() => new Set(students.map((student) => student.id)), [students])

  useEffect(() => {
    if (batchesError) {
      console.error(batchesError)
      toast.error('Failed to fetch batches')
    }
  }, [batchesError])

  useEffect(() => {
    if (tutorsError) {
      console.error(tutorsError)
      toast.error('Failed to fetch tutors')
    }
  }, [tutorsError])

  useEffect(() => {
    if (studentsError) {
      console.error(studentsError)
      toast.error('Failed to fetch students')
    }
  }, [studentsError])

  const batchFilterFn = useCallback(
    (batch: BatchWithCounts, term: string) => {
      const normalizedTerm = term.trim().toLowerCase()
      return (
        batch.name.toLowerCase().includes(normalizedTerm) ||
        batch.subject.toLowerCase().includes(normalizedTerm)
      )
    },
    []
  )

  const studentFilterFn = useCallback(
    (student: Profile, term: string) => {
      const normalizedTerm = term.trim().toLowerCase()
      return (
        (student.full_name || '').toLowerCase().includes(normalizedTerm) ||
        student.email.toLowerCase().includes(normalizedTerm)
      )
    },
    []
  )

  const {
    searchTerm,
    setSearchTerm,
    filteredItems: filteredBatches,
    isPending: isSearchPending,
  } = useDebouncedSearch(batches, batchFilterFn)

  const {
    searchTerm: studentSearchTerm,
    setSearchTerm: setStudentSearchTerm,
    filteredItems: filteredStudents,
    isPending: isStudentSearchPending,
  } = useDebouncedSearch(students, studentFilterFn)

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault()
    setSubmitting(true)

    try {
      const validTutorIds = formData.tutor_ids.filter((id) => activeTutorIds.has(id))
      const validStudentIds = formData.student_ids.filter((id) => activeStudentIds.has(id))

      if (validTutorIds.length === 0) {
        toast.error('Assign at least one active mentor before saving')
        return
      }

      const removedTutorCount = formData.tutor_ids.length - validTutorIds.length
      const removedStudentCount = formData.student_ids.length - validStudentIds.length

      if (removedTutorCount > 0) {
        toast.warning(`${removedTutorCount} missing/inactive mentor(s) were removed before saving`)
      }

      if (removedStudentCount > 0) {
        toast.warning(`${removedStudentCount} missing/inactive student(s) were removed before saving`)
      }

      const effectiveCapacity = Math.max(formData.capacity, validStudentIds.length, 1)

      if (removedTutorCount > 0 || removedStudentCount > 0) {
        setFormData((prev) => ({
          ...prev,
          tutor_ids: validTutorIds,
          student_ids: validStudentIds,
          capacity: effectiveCapacity,
        }))
      }

      const payload = {
        id: editingBatch?.id,
        name: formData.name,
        standard: formData.standard,
        description: formData.description,
        capacity: effectiveCapacity,
        tutorIds: validTutorIds,
        studentIds: validStudentIds,
      }

      const response = await fetch('/api/admin/batches/with-links', {
        method: editingBatch ? 'PATCH' : 'POST',
        headers: {
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(payload),
      })

      const result = await response.json().catch(() => ({}))

      if (!response.ok) {
        throw new Error(result.error || 'Failed to save batch')
      }

      if (Array.isArray(result.skippedStudentIds) && result.skippedStudentIds.length > 0) {
        toast.warning(`${result.skippedStudentIds.length} inactive/missing student(s) were skipped during save`)
      }

      toast.success(result.message || (editingBatch ? 'Batch updated successfully' : 'Batch created successfully'))

      setShowModal(false)
      setEditingBatch(null)
      resetForm()
      await refreshBatches()
    } catch (error: unknown) {
      const errorMessage = error instanceof Error ? error.message : 'Operation failed'
      toast.error(errorMessage)
    } finally {
      setSubmitting(false)
    }
  }

  async function toggleBatchStatus(batch: BatchWithCounts) {
    const newStatus = !batch.is_active
    const { error } = await supabase
      .from('batches')
      .update({ is_active: newStatus })
      .eq('id', batch.id)

    if (error) {
      toast.error('Failed to update status')
    } else {
      toast.success(`Batch ${newStatus ? 'activated' : 'deactivated'}`)
      await refreshBatches()
    }
  }

  function resetForm() {
    setFormData({
      name: '',
      standard: '',
      description: '',
      capacity: 30,
      tutor_ids: [],
      student_ids: [],
    })
    setStudentSearchTerm('')
    setWizardStep(1)
  }

  async function openEditModal(batch: BatchWithCounts) {
    setEditingBatch(batch)

    const { data: enrollmentRows, error: enrollmentError } = await supabase
      .from('enrollments')
      .select('student_id')
      .eq('batch_id', batch.id)
      .eq('is_active', true)

    if (enrollmentError) {
      toast.error('Failed to load enrolled students for this batch')
    }

    const studentIds: string[] = (enrollmentRows || []).map((item: { student_id: string }) => item.student_id)
    const validStudentIds = studentIds.filter((id: string) => activeStudentIds.has(id))
    const rawTutorIds = batch.tutors?.map((tutor) => tutor.id) || []
    const validTutorIds = rawTutorIds.filter((id) => activeTutorIds.has(id))

    const removedStudentCount = studentIds.length - validStudentIds.length
    const removedTutorCount = rawTutorIds.length - validTutorIds.length

    if (removedStudentCount > 0) {
      toast.warning(`${removedStudentCount} inactive/missing student(s) were hidden from this edit view`)
    }

    if (removedTutorCount > 0) {
      toast.warning(`${removedTutorCount} inactive/missing mentor(s) were hidden from this edit view`)
    }

    setFormData({
      name: batch.name,
      standard: batch.subject,
      description: batch.description || '',
      capacity: Math.max(batch.capacity, validStudentIds.length, 1),
      tutor_ids: validTutorIds,
      student_ids: validStudentIds,
    })

    setStudentSearchTerm('')
    setWizardStep(1)
    setShowModal(true)
  }

  function openCreateModal() {
    setEditingBatch(null)
    resetForm()
    setWizardStep(1)
    setShowModal(true)
  }

  function closeModal() {
    setShowModal(false)
    setWizardStep(1)
  }

  function toggleTutor(tutorId: string) {
    setFormData(prev => ({
      ...prev,
      tutor_ids: prev.tutor_ids.includes(tutorId)
        ? prev.tutor_ids.filter(id => id !== tutorId)
        : [...prev.tutor_ids, tutorId],
    }))
  }

  function toggleStudent(studentId: string) {
    setFormData(prev => ({
      ...prev,
      student_ids: prev.student_ids.includes(studentId)
        ? prev.student_ids.filter(id => id !== studentId)
        : [...prev.student_ids, studentId],
    }))
  }

  const allFilteredStudentsSelected =
    filteredStudents.length > 0 &&
    filteredStudents.every((student) => formData.student_ids.includes(student.id))

  function toggleAllFilteredStudents() {
    if (allFilteredStudentsSelected) {
      const filteredIds = new Set(filteredStudents.map((student) => student.id))
      setFormData((prev) => ({
        ...prev,
        student_ids: prev.student_ids.filter((studentId) => !filteredIds.has(studentId)),
      }))
      return
    }

    const combinedIds = new Set([...formData.student_ids, ...filteredStudents.map((student) => student.id)])
    setFormData((prev) => ({
      ...prev,
      student_ids: Array.from(combinedIds),
    }))
  }

  function goToNextStep() {
    if (wizardStep === 1) {
      if (!formData.name.trim() || !formData.standard.trim()) {
        toast.error('Batch name and standard are required')
        return
      }
    }

    if (wizardStep === 2 && formData.tutor_ids.length === 0) {
      toast.error('Assign at least one mentor before continuing')
      return
    }

    setWizardStep((prev) => Math.min(prev + 1, totalWizardSteps))
  }

  function goToPreviousStep() {
    setWizardStep((prev) => Math.max(prev - 1, 1))
  }

  const selectedTutorProfiles = tutors.filter((tutor) => formData.tutor_ids.includes(tutor.id))
  const selectedStudentProfiles = students.filter((student) => formData.student_ids.includes(student.id))

  return (
    <div className="space-y-6">
      <div className="flex justify-between items-center">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Batches</h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1">
            Manage standard-based batches, mentors, and student groups
          </p>
        </div>
        <Button onClick={openCreateModal}>
          <Plus className="h-4 w-4 mr-2" />
          Create Batch
        </Button>
      </div>

      {/* Search */}
      <div className="relative">
        <Search className="absolute left-3 top-1/2 transform -translate-y-1/2 h-4 w-4 text-gray-400" />
        <Input
          placeholder="Search by batch name or standard..."
          value={searchTerm}
          onChange={(e) => setSearchTerm(e.target.value)}
          className="pl-10"
        />
      </div>
      {(isSearchPending || batchesValidating) && (
        <p className="text-xs text-muted-foreground">Updating batch results...</p>
      )}

      {/* Batches Grid */}
      {loading ? (
        <div className="text-center py-8">Loading...</div>
      ) : filteredBatches.length === 0 ? (
        <div className="text-center py-8 text-gray-500">No batches found</div>
      ) : (
        <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
          {filteredBatches.map((batch) => {
            return (
              <Card key={batch.id} className={!batch.is_active ? 'opacity-60' : ''}>
                <CardHeader className="pb-2">
                  <div className="flex justify-between items-start">
                    <CardTitle className="text-lg">{batch.name}</CardTitle>
                    <span
                      className={`px-2 py-1 rounded-full text-xs font-medium ${
                        batch.is_active
                          ? 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400'
                          : 'bg-red-100 text-red-700 dark:bg-red-900/30 dark:text-red-400'
                      }`}
                    >
                      {batch.is_active ? 'Active' : 'Inactive'}
                    </span>
                  </div>
                </CardHeader>
                <CardContent className="space-y-3">
                  <p className="text-sm font-medium text-indigo-600 dark:text-indigo-400">
                    Standard: {batch.subject}
                  </p>
                  {batch.description && (
                    <p className="text-sm text-gray-500 dark:text-gray-400 line-clamp-2">
                      {batch.description}
                    </p>
                  )}
                  <div className="flex items-center gap-4 text-sm text-gray-500">
                    <span className="flex items-center gap-1">
                      <Users className="h-4 w-4" />
                      {batch.student_count} student(s)
                    </span>
                    <span>{batch.tutor_count} mentor(s)</span>
                  </div>
                  <div className="grid grid-cols-[minmax(0,1fr)_auto_auto] items-center gap-2 pt-2">
                    <a
                      href={`/admin/batches/${batch.id}/enrollments`}
                      className="min-w-0"
                    >
                      <Button
                        variant="outline"
                        size="sm"
                        className="w-full justify-center gap-1 px-2"
                      >
                        <Users className="h-4 w-4 mr-1" />
                        Students
                      </Button>
                    </a>
                    <Button
                      variant="outline"
                      size="icon"
                      className="h-8 w-8 shrink-0"
                      onClick={() => openEditModal(batch)}
                      aria-label="Edit batch"
                    >
                      <Edit className="h-4 w-4" />
                    </Button>
                    <Button
                      variant="outline"
                      size="icon"
                      className="h-8 w-8 shrink-0"
                      onClick={() => toggleBatchStatus(batch)}
                      aria-label={batch.is_active ? 'Deactivate batch' : 'Restore batch'}
                    >
                      {batch.is_active ? <Trash2 className="h-4 w-4" /> : <RotateCcw className="h-4 w-4" />}
                    </Button>
                  </div>
                </CardContent>
              </Card>
            )
          })}
        </div>
      )}

      {/* Modal */}
      {showModal && (
        <div className="fixed inset-0 bg-black/50 flex items-center justify-center z-50 overflow-y-auto">
          <div className="bg-white dark:bg-gray-800 rounded-lg p-6 w-full max-w-3xl mx-4 my-8">
            <div className="flex justify-between items-center mb-4">
              <h2 className="text-xl font-bold">
                {editingBatch ? 'Edit Batch' : 'Create New Batch'}
              </h2>
              <Button variant="ghost" size="sm" onClick={closeModal}>
                <X className="h-4 w-4" />
              </Button>
            </div>

            <div className="mb-5 grid grid-cols-4 gap-2">
              {['Details', 'Mentor', 'Students', 'Review'].map((label, index) => {
                const step = index + 1
                const isActive = step === wizardStep
                const isDone = step < wizardStep

                return (
                  <div
                    key={label}
                    className={`rounded-lg border px-3 py-2 text-xs text-center transition-colors ${
                      isDone
                        ? 'border-emerald-300 bg-emerald-50 text-emerald-700 dark:border-emerald-900/40 dark:bg-emerald-950/20 dark:text-emerald-300'
                        : isActive
                        ? 'border-indigo-300 bg-indigo-50 text-indigo-700 dark:border-indigo-900/40 dark:bg-indigo-950/20 dark:text-indigo-300'
                        : 'border-border text-muted-foreground'
                    }`}
                  >
                    <div className="font-medium">Step {step}</div>
                    <div>{label}</div>
                  </div>
                )
              })}
            </div>

            <form onSubmit={handleSubmit} className="space-y-4">
              {wizardStep === 1 && (
                <>
                  <div>
                    <Label htmlFor="name">Batch Name</Label>
                    <Input
                      id="name"
                      value={formData.name}
                      onChange={(e) => setFormData({ ...formData, name: e.target.value })}
                      placeholder="e.g., Class 10 - A"
                      required
                    />
                  </div>
                  <div>
                    <Label htmlFor="standard">Standard</Label>
                    <Input
                      id="standard"
                      value={formData.standard}
                      onChange={(e) => setFormData({ ...formData, standard: e.target.value })}
                      placeholder="e.g., 10th Standard"
                      required
                    />
                  </div>
                  <div>
                    <Label htmlFor="description">Description</Label>
                    <Input
                      id="description"
                      value={formData.description}
                      onChange={(e) => setFormData({ ...formData, description: e.target.value })}
                      placeholder="Brief description..."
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
                  <div className="mt-2 max-h-72 overflow-y-auto border rounded-lg p-2">
                    {tutors.length === 0 ? (
                      <p className="text-sm text-gray-500">No mentors available</p>
                    ) : (
                      tutors.map((tutor) => (
                        <label
                          key={tutor.id}
                          className="flex items-center gap-2 p-2 hover:bg-gray-50 dark:hover:bg-gray-700 rounded cursor-pointer"
                        >
                          <input
                            type="checkbox"
                            checked={formData.tutor_ids.includes(tutor.id)}
                            onChange={() => toggleTutor(tutor.id)}
                            className="rounded"
                          />
                          <span className="text-sm">{tutor.full_name || tutor.email}</span>
                        </label>
                      ))
                    )}
                  </div>
                  <p className="text-xs text-muted-foreground mt-2">
                    The first selected mentor is saved as primary mentor for this batch.
                  </p>
                </div>
              )}

              {wizardStep === 3 && (
                <div>
                  <div className="flex items-center justify-between">
                    <Label>Assign Students</Label>
                    <span className="text-xs text-muted-foreground">
                      {formData.student_ids.length} selected
                    </span>
                  </div>
                  <div className="mt-2 space-y-2">
                    <Input
                      value={studentSearchTerm}
                      onChange={(e) => setStudentSearchTerm(e.target.value)}
                      placeholder="Search students by name or email"
                    />
                    {isStudentSearchPending && (
                      <p className="text-xs text-muted-foreground">Updating student matches...</p>
                    )}
                    <div className="flex items-center justify-between text-xs text-muted-foreground">
                      <span>{filteredStudents.length} matching students</span>
                      <button
                        type="button"
                        onClick={toggleAllFilteredStudents}
                        className="underline-offset-2 hover:underline"
                      >
                        {allFilteredStudentsSelected ? 'Unselect filtered' : 'Select filtered'}
                      </button>
                    </div>
                    <div className="max-h-72 overflow-y-auto border rounded-lg p-2">
                      {filteredStudents.length === 0 ? (
                        <p className="text-sm text-gray-500">No students match this search</p>
                      ) : (
                        filteredStudents.map((student) => (
                          <label
                            key={student.id}
                            className="flex items-center gap-2 p-2 hover:bg-gray-50 dark:hover:bg-gray-700 rounded cursor-pointer"
                          >
                            <input
                              type="checkbox"
                              checked={formData.student_ids.includes(student.id)}
                              onChange={() => toggleStudent(student.id)}
                              className="rounded"
                            />
                            <span className="text-sm">{student.full_name || student.email}</span>
                          </label>
                        ))
                      )}
                    </div>
                  </div>
                </div>
              )}

              {wizardStep === 4 && (
                <div className="space-y-4">
                  <div className="rounded-lg border p-4 space-y-1">
                    <p className="text-sm font-semibold">Batch Details</p>
                    <p className="text-sm">{formData.name}</p>
                    <p className="text-xs text-muted-foreground">Standard: {formData.standard}</p>
                    {formData.description && <p className="text-xs text-muted-foreground">{formData.description}</p>}
                  </div>

                  <div className="rounded-lg border p-4 space-y-2">
                    <p className="text-sm font-semibold">Mentors ({selectedTutorProfiles.length})</p>
                    {selectedTutorProfiles.length === 0 ? (
                      <p className="text-xs text-red-600">No mentors selected</p>
                    ) : (
                      <ul className="space-y-1 text-xs text-muted-foreground">
                        {selectedTutorProfiles.map((tutor, index) => (
                          <li key={tutor.id}>
                            {tutor.full_name || tutor.email}
                            {index === 0 ? ' (Primary)' : ''}
                          </li>
                        ))}
                      </ul>
                    )}
                  </div>

                  <div className="rounded-lg border p-4 space-y-2">
                    <p className="text-sm font-semibold">Students ({selectedStudentProfiles.length})</p>
                    {selectedStudentProfiles.length === 0 ? (
                      <p className="text-xs text-muted-foreground">No students selected</p>
                    ) : (
                      <ul className="space-y-1 text-xs text-muted-foreground max-h-40 overflow-y-auto">
                        {selectedStudentProfiles.map((student) => (
                          <li key={student.id}>
                            {student.full_name || student.email}
                          </li>
                        ))}
                      </ul>
                    )}
                  </div>

                  {formData.tutor_ids.length > 0 ? (
                    <p className="text-xs text-emerald-600 flex items-center gap-1">
                      <CheckCircle2 className="h-4 w-4" />
                      Ready to save this batch configuration.
                    </p>
                  ) : null}
                </div>
              )}

              <div className="flex gap-2 justify-end pt-4">
                <Button type="button" variant="outline" onClick={closeModal}>
                  Cancel
                </Button>
                {wizardStep > 1 && (
                  <Button type="button" variant="outline" onClick={goToPreviousStep}>
                    <ArrowLeft className="h-4 w-4 mr-2" />
                    Back
                  </Button>
                )}
                {wizardStep < totalWizardSteps ? (
                  <Button type="button" onClick={goToNextStep}>
                    Next
                    <ArrowRight className="h-4 w-4 ml-2" />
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
