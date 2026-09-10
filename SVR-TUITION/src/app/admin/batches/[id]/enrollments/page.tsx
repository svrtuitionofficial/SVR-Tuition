'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { useParams, useRouter } from 'next/navigation'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { createClient } from '@/lib/supabase/client'
import { Batch, Profile } from '@/types/database'
import { ArrowLeft, RefreshCw, Search, UserMinus, UserPlus, Users } from 'lucide-react'
import { toast } from 'sonner'
import { useDebouncedSearch } from '@/hooks/use-debounced-search'

interface EnrolledStudent extends Profile {
  enrollment_id: string
  enrolled_at: string
}

interface EnrollmentRecord {
  id: string
  student_id: string
  enrolled_at: string
  is_active: boolean
}

interface TargetEnrollmentRecord {
  id: string
  student_id: string
  is_active: boolean
}

function profileLabel(profile: Profile | undefined) {
  if (!profile) return 'Unknown student'
  return profile.full_name || profile.email
}

export default function BatchEnrollmentsPage() {
  const params = useParams()
  const router = useRouter()
  const batchId = params.id as string | undefined

  const [batch, setBatch] = useState<Batch | null>(null)
  const [allBatches, setAllBatches] = useState<Batch[]>([])
  const [enrolledStudents, setEnrolledStudents] = useState<EnrolledStudent[]>([])
  const [availableStudents, setAvailableStudents] = useState<Profile[]>([])

  const [loading, setLoading] = useState(true)
  const [processing, setProcessing] = useState(false)

  const [showAddModal, setShowAddModal] = useState(false)

  const [selectedEnrollmentIds, setSelectedEnrollmentIds] = useState<string[]>([])
  const [selectedAvailableStudentIds, setSelectedAvailableStudentIds] = useState<string[]>([])
  const [targetBatchId, setTargetBatchId] = useState('')

  const supabase = createClient()

  const enrolledStudentFilter = useCallback((student: EnrolledStudent, term: string) => {
    const query = term.trim().toLowerCase()
    const displayName = (student.full_name || student.email).toLowerCase()
    return displayName.includes(query) || student.email.toLowerCase().includes(query)
  }, [])

  const availableStudentFilter = useCallback((student: Profile, term: string) => {
    const query = term.trim().toLowerCase()
    const displayName = (student.full_name || student.email).toLowerCase()
    return displayName.includes(query) || student.email.toLowerCase().includes(query)
  }, [])

  const {
    searchTerm: rosterSearchTerm,
    setSearchTerm: setRosterSearchTerm,
    filteredItems: filteredEnrolledStudents,
    isPending: isRosterSearchPending,
  } = useDebouncedSearch(enrolledStudents, enrolledStudentFilter)

  const {
    searchTerm: availableSearchTerm,
    setSearchTerm: setAvailableSearchTerm,
    filteredItems: filteredAvailableStudents,
    isPending: isAvailableSearchPending,
  } = useDebouncedSearch(availableStudents, availableStudentFilter)

  useEffect(() => {
    if (batchId) {
      setSelectedEnrollmentIds([])
      setSelectedAvailableStudentIds([])
      setTargetBatchId('')
      setShowAddModal(false)
      setRosterSearchTerm('')
      setAvailableSearchTerm('')
      void loadInitialData()
    }
  }, [batchId, setAvailableSearchTerm, setRosterSearchTerm])

  async function loadInitialData() {
    await Promise.all([fetchBatchMeta(), fetchEnrollments(true)])
  }

  async function fetchBatchMeta() {
    if (!batchId) return

    const [batchRes, batchesRes] = await Promise.all([
      supabase.from('batches').select('id, name, subject, capacity, is_active').eq('id', batchId).single(),
      supabase.from('batches').select('id, name').eq('is_active', true).order('name'),
    ])

    if (batchRes.error || !batchRes.data) {
      toast.error('Batch not found')
      router.push('/admin/batches')
      return
    }

    const nextBatch = batchRes.data as Batch
    setBatch(nextBatch)

    const nextBatches = ((batchesRes.data || []) as Batch[]).sort((a, b) => a.name.localeCompare(b.name))
    setAllBatches(nextBatches)

    if (!targetBatchId) {
      const defaultTarget = nextBatches.find((item) => item.id !== nextBatch.id)?.id || ''
      setTargetBatchId(defaultTarget)
    }
  }

  async function fetchEnrollments(showLoader: boolean) {
    if (!batchId) return

    if (showLoader) setLoading(true)

    const [
      { data: enrollments, error: enrollmentError },
      { data: allStudentProfiles, error: allStudentsError },
    ] = await Promise.all([
      supabase
        .from('enrollments')
        .select('id, enrolled_at, student_id, is_active')
        .eq('batch_id', batchId)
        .eq('is_active', true),
      supabase
        .from('profiles')
        .select('id, full_name, email, is_active')
        .eq('role', 'student'),
    ])

    if (enrollmentError) {
      console.error('Error fetching enrollments:', enrollmentError)
      toast.error('Failed to load enrollments')
      if (showLoader) setLoading(false)
      return
    }

    if (allStudentsError) {
      console.error('Error fetching student profiles:', allStudentsError)
      toast.error('Failed to load available students')
      if (showLoader) setLoading(false)
      return
    }

    const enrollmentRows = (enrollments || []) as EnrollmentRecord[]
    const allProfiles = (allStudentProfiles || []) as Profile[]
    const profileMap = new Map(allProfiles.map((profile: Profile) => [profile.id, profile]))

    if (enrollmentRows.length > 0) {
      const nextEnrolledStudents = enrollmentRows
        .map((row) => {
          const profile = profileMap.get(row.student_id)
          if (!profile) return null

          return {
            ...(profile as Profile),
            enrollment_id: row.id,
            enrolled_at: row.enrolled_at,
          } as EnrolledStudent
        })
        .filter((student): student is EnrolledStudent => Boolean(student))
        .sort((a, b) => profileLabel(a).localeCompare(profileLabel(b)))

      setEnrolledStudents(nextEnrolledStudents)
    } else {
      setEnrolledStudents([])
    }

    const enrolledStudentIds = new Set(enrollmentRows.map((row) => row.student_id))
    const nextAvailableStudents = allProfiles
      .filter((profile) => profile.is_active && !enrolledStudentIds.has(profile.id))
      .sort((a, b) => profileLabel(a).localeCompare(profileLabel(b)))

    setAvailableStudents(nextAvailableStudents)
    setSelectedEnrollmentIds([])
    setSelectedAvailableStudentIds([])

    if (showLoader) setLoading(false)
  }

  async function undoDeactivateEnrollments(enrollmentIds: string[], successMessage: string) {
    if (enrollmentIds.length === 0) return

    setProcessing(true)
    try {
      const { error } = await supabase
        .from('enrollments')
        .update({
          is_active: true,
          enrolled_at: new Date().toISOString(),
        })
        .in('id', enrollmentIds)

      if (error) throw error

      toast.success(successMessage)
      await fetchEnrollments(false)
    } catch (error) {
      console.error(error)
      toast.error('Failed to undo change')
    } finally {
      setProcessing(false)
    }
  }

  async function enrollStudents(studentIds: string[], options?: { closeModal?: boolean }) {
    if (!batchId || !batch) return

    const uniqueStudentIds = Array.from(new Set(studentIds.filter(Boolean)))
    if (uniqueStudentIds.length === 0) {
      toast.error('Select at least one student')
      return
    }

    setProcessing(true)

    try {
      const { data: existingRows, error: existingError } = await supabase
        .from('enrollments')
        .select('id, student_id, is_active')
        .eq('batch_id', batchId)
        .in('student_id', uniqueStudentIds)

      if (existingError) throw existingError

      const existingByStudent = new Map(
        ((existingRows || []) as TargetEnrollmentRecord[]).map((row) => [row.student_id, row])
      )

      const toReactivateIds: string[] = []
      const toInsertStudentIds: string[] = []
      let alreadyActiveCount = 0

      for (const studentId of uniqueStudentIds) {
        const existing = existingByStudent.get(studentId)

        if (!existing) {
          toInsertStudentIds.push(studentId)
          continue
        }

        if (existing.is_active) {
          alreadyActiveCount += 1
          continue
        }

        toReactivateIds.push(existing.id)
      }

      const seatsNeeded = toReactivateIds.length + toInsertStudentIds.length
      if (enrolledStudents.length + seatsNeeded > batch.capacity) {
        toast.error('Not enough seats in this batch for the selected add operation')
        return
      }

      if (seatsNeeded === 0) {
        toast.info('All selected students are already enrolled')
        return
      }

      if (toReactivateIds.length > 0) {
        const { error: reactivateError } = await supabase
          .from('enrollments')
          .update({
            is_active: true,
            enrolled_at: new Date().toISOString(),
          })
          .in('id', toReactivateIds)

        if (reactivateError) throw reactivateError
      }

      let insertedIds: string[] = []

      if (toInsertStudentIds.length > 0) {
        const { data: insertedRows, error: insertError } = await supabase
          .from('enrollments')
          .insert(
            toInsertStudentIds.map((studentId) => ({
              student_id: studentId,
              batch_id: batchId,
              is_active: true,
            }))
          )
          .select('id')

        if (insertError) throw insertError
        insertedIds = (insertedRows || []).map((row: { id: string }) => row.id)
      }

      await fetchEnrollments(false)
      setSelectedAvailableStudentIds([])
      if (options?.closeModal) {
        setShowAddModal(false)
      }

      const addedCount = seatsNeeded
      const unchangedText = alreadyActiveCount > 0 ? `, ${alreadyActiveCount} already active` : ''

      toast.success(`Added ${addedCount} student${addedCount === 1 ? '' : 's'}${unchangedText}`, {
        action: {
          label: 'Undo',
          onClick: () => {
            const undoIds = [...toReactivateIds, ...insertedIds]
            void (async () => {
              if (undoIds.length === 0) return

              setProcessing(true)
              try {
                const { error: undoError } = await supabase
                  .from('enrollments')
                  .update({ is_active: false })
                  .in('id', undoIds)

                if (undoError) throw undoError

                toast.success('Bulk add reverted')
                await fetchEnrollments(false)
              } catch (error) {
                console.error(error)
                toast.error('Failed to undo add operation')
              } finally {
                setProcessing(false)
              }
            })()
          },
        },
      })
    } catch (error) {
      console.error(error)
      toast.error('Failed to add selected students')
    } finally {
      setProcessing(false)
    }
  }

  async function removeEnrollments(enrollmentIds: string[]) {
    if (enrollmentIds.length === 0) {
      toast.error('Select at least one enrollment')
      return
    }

    const message =
      enrollmentIds.length === 1
        ? 'Remove this student from the batch?'
        : `Remove ${enrollmentIds.length} selected students from the batch?`

    if (!window.confirm(message)) {
      return
    }

    setProcessing(true)
    try {
      const { error } = await supabase
        .from('enrollments')
        .update({ is_active: false })
        .in('id', enrollmentIds)

      if (error) throw error

      await fetchEnrollments(false)
      setSelectedEnrollmentIds([])

      toast.success(`Removed ${enrollmentIds.length} student${enrollmentIds.length === 1 ? '' : 's'} from batch`, {
        action: {
          label: 'Undo',
          onClick: () => {
            void undoDeactivateEnrollments(enrollmentIds, 'Bulk removal reverted')
          },
        },
      })
    } catch (error) {
      console.error(error)
      toast.error('Failed to remove selected students')
    } finally {
      setProcessing(false)
    }
  }

  async function reassignEnrollments(enrollmentIds: string[]) {
    if (!batchId || !targetBatchId || !batch) {
      toast.error('Select a target batch before moving students')
      return
    }

    if (targetBatchId === batchId) {
      toast.error('Target batch must be different from the current batch')
      return
    }

    if (enrollmentIds.length === 0) {
      toast.error('Select at least one student to move')
      return
    }

    const targetBatch = allBatches.find((item) => item.id === targetBatchId)
    if (!targetBatch) {
      toast.error('Target batch not available')
      return
    }

    if (!window.confirm(`Move ${enrollmentIds.length} selected student(s) to ${targetBatch.name}?`)) {
      return
    }

    const selectedRows = enrolledStudents.filter((student) => enrollmentIds.includes(student.enrollment_id))
    const studentIds = selectedRows.map((student) => student.id)

    if (studentIds.length === 0) {
      toast.error('No valid selected students found for move')
      return
    }

    setProcessing(true)

    try {
      const [targetActiveCountRes, targetExistingRes] = await Promise.all([
        supabase
          .from('enrollments')
          .select('id', { count: 'exact', head: true })
          .eq('batch_id', targetBatchId)
          .eq('is_active', true),
        supabase
          .from('enrollments')
          .select('id, student_id, is_active')
          .eq('batch_id', targetBatchId)
          .in('student_id', studentIds),
      ])

      if (targetActiveCountRes.error) throw targetActiveCountRes.error
      if (targetExistingRes.error) throw targetExistingRes.error

      const targetExistingByStudent = new Map(
        ((targetExistingRes.data || []) as TargetEnrollmentRecord[]).map((row) => [row.student_id, row])
      )

      const toReactivateTargetIds: string[] = []
      const toInsertTargetStudentIds: string[] = []
      let alreadyActiveTargetCount = 0

      for (const studentId of studentIds) {
        const existing = targetExistingByStudent.get(studentId)

        if (!existing) {
          toInsertTargetStudentIds.push(studentId)
          continue
        }

        if (existing.is_active) {
          alreadyActiveTargetCount += 1
          continue
        }

        toReactivateTargetIds.push(existing.id)
      }

      const seatsNeeded = toReactivateTargetIds.length + toInsertTargetStudentIds.length
      const targetActiveCount = targetActiveCountRes.count || 0

      if (targetActiveCount + seatsNeeded > targetBatch.capacity) {
        toast.error('Target batch does not have enough capacity for this move')
        return
      }

      const sourceEnrollmentIds = selectedRows.map((student) => student.enrollment_id)

      const { error: deactivateSourceError } = await supabase
        .from('enrollments')
        .update({ is_active: false })
        .in('id', sourceEnrollmentIds)

      if (deactivateSourceError) throw deactivateSourceError

      if (toReactivateTargetIds.length > 0) {
        const { error: reactivateTargetError } = await supabase
          .from('enrollments')
          .update({
            is_active: true,
            enrolled_at: new Date().toISOString(),
          })
          .in('id', toReactivateTargetIds)

        if (reactivateTargetError) throw reactivateTargetError
      }

      let insertedTargetIds: string[] = []

      if (toInsertTargetStudentIds.length > 0) {
        const { data: insertedRows, error: insertTargetError } = await supabase
          .from('enrollments')
          .insert(
            toInsertTargetStudentIds.map((studentId) => ({
              student_id: studentId,
              batch_id: targetBatchId,
              is_active: true,
            }))
          )
          .select('id')

        if (insertTargetError) throw insertTargetError
        insertedTargetIds = (insertedRows || []).map((row: { id: string }) => row.id)
      }

      await fetchEnrollments(false)
      setSelectedEnrollmentIds([])

      const movedCount = sourceEnrollmentIds.length
      const unchangedText = alreadyActiveTargetCount > 0 ? `, ${alreadyActiveTargetCount} already active in target` : ''

      toast.success(`Moved ${movedCount} student${movedCount === 1 ? '' : 's'} to ${targetBatch.name}${unchangedText}`, {
        action: {
          label: 'Undo',
          onClick: () => {
            void (async () => {
              setProcessing(true)
              try {
                const { error: restoreSourceError } = await supabase
                  .from('enrollments')
                  .update({
                    is_active: true,
                    enrolled_at: new Date().toISOString(),
                  })
                  .in('id', sourceEnrollmentIds)

                if (restoreSourceError) throw restoreSourceError

                const targetUndoIds = [...toReactivateTargetIds, ...insertedTargetIds]
                if (targetUndoIds.length > 0) {
                  const { error: deactivateTargetError } = await supabase
                    .from('enrollments')
                    .update({ is_active: false })
                    .in('id', targetUndoIds)

                  if (deactivateTargetError) throw deactivateTargetError
                }

                toast.success('Bulk move reverted')
                await fetchEnrollments(false)
              } catch (error) {
                console.error(error)
                toast.error('Failed to undo bulk move')
              } finally {
                setProcessing(false)
              }
            })()
          },
        },
      })
    } catch (error) {
      console.error(error)
      toast.error('Failed to move selected students')
    } finally {
      setProcessing(false)
    }
  }

  const filteredEnrollmentIds = filteredEnrolledStudents.map((student) => student.enrollment_id)
  const filteredAvailableStudentIds = filteredAvailableStudents.map((student) => student.id)

  const selectedEnrollmentSet = useMemo(() => new Set(selectedEnrollmentIds), [selectedEnrollmentIds])
  const selectedAvailableSet = useMemo(() => new Set(selectedAvailableStudentIds), [selectedAvailableStudentIds])

  const allFilteredEnrollmentsSelected =
    filteredEnrollmentIds.length > 0 &&
    filteredEnrollmentIds.every((enrollmentId) => selectedEnrollmentSet.has(enrollmentId))

  const allFilteredAvailableSelected =
    filteredAvailableStudentIds.length > 0 &&
    filteredAvailableStudentIds.every((studentId) => selectedAvailableSet.has(studentId))

  const reassignTargets = allBatches.filter((item) => item.id !== batchId)

  const isBusy = loading || processing
  const remainingSeats = batch ? Math.max(batch.capacity - enrolledStudents.length, 0) : 0

  function toggleSelectedEnrollment(enrollmentId: string) {
    setSelectedEnrollmentIds((prev) =>
      prev.includes(enrollmentId)
        ? prev.filter((id) => id !== enrollmentId)
        : [...prev, enrollmentId]
    )
  }

  function toggleSelectAllFilteredEnrollments() {
    if (filteredEnrollmentIds.length === 0) return

    setSelectedEnrollmentIds((prev) => {
      const prevSet = new Set(prev)
      const shouldClear = filteredEnrollmentIds.every((id) => prevSet.has(id))

      if (shouldClear) {
        return prev.filter((id) => !filteredEnrollmentIds.includes(id))
      }

      for (const id of filteredEnrollmentIds) {
        prevSet.add(id)
      }

      return Array.from(prevSet)
    })
  }

  function toggleSelectedAvailableStudent(studentId: string) {
    setSelectedAvailableStudentIds((prev) =>
      prev.includes(studentId)
        ? prev.filter((id) => id !== studentId)
        : [...prev, studentId]
    )
  }

  function toggleSelectAllFilteredAvailableStudents() {
    if (filteredAvailableStudentIds.length === 0) return

    setSelectedAvailableStudentIds((prev) => {
      const prevSet = new Set(prev)
      const shouldClear = filteredAvailableStudentIds.every((id) => prevSet.has(id))

      if (shouldClear) {
        return prev.filter((id) => !filteredAvailableStudentIds.includes(id))
      }

      for (const id of filteredAvailableStudentIds) {
        prevSet.add(id)
      }

      return Array.from(prevSet)
    })
  }

  if (loading && !batch) {
    return (
      <div className="flex min-h-[320px] items-center justify-center">
        <RefreshCw className="h-8 w-8 animate-spin text-primary" />
      </div>
    )
  }

  if (!batch) {
    return <div className="py-8 text-center">Batch not found</div>
  }

  return (
    <div className="space-y-6">
      <div className="flex items-center gap-4">
        <Button variant="ghost" onClick={() => router.push('/admin/batches')}>
          <ArrowLeft className="mr-2 h-4 w-4" />
          Back
        </Button>
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Batch Roster Manager</h1>
          <p className="mt-1 text-gray-500 dark:text-gray-400">
            {batch.name} - {batch.subject} - Capacity {enrolledStudents.length}/{batch.capacity}
          </p>
        </div>
      </div>

      <Card>
        <CardContent className="pt-6">
          <div className="grid grid-cols-2 gap-3 md:grid-cols-4">
            <div className="rounded-xl border border-slate-200 p-3 dark:border-slate-800">
              <p className="text-xs text-muted-foreground">Enrolled</p>
              <p className="mt-1 text-2xl font-semibold">{enrolledStudents.length}</p>
            </div>
            <div className="rounded-xl border border-slate-200 p-3 dark:border-slate-800">
              <p className="text-xs text-muted-foreground">Available</p>
              <p className="mt-1 text-2xl font-semibold">{availableStudents.length}</p>
            </div>
            <div className="rounded-xl border border-slate-200 p-3 dark:border-slate-800">
              <p className="text-xs text-muted-foreground">Remaining Seats</p>
              <p className="mt-1 text-2xl font-semibold">{remainingSeats}</p>
            </div>
            <div className="rounded-xl border border-slate-200 p-3 dark:border-slate-800">
              <p className="text-xs text-muted-foreground">Selected</p>
              <p className="mt-1 text-2xl font-semibold">{selectedEnrollmentIds.length}</p>
            </div>
          </div>
        </CardContent>
      </Card>

      <div className="flex gap-4">
        <div className="relative flex-1">
          <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 transform text-gray-400" />
          <Input
            placeholder="Search enrolled students..."
            value={rosterSearchTerm}
            onChange={(e) => setRosterSearchTerm(e.target.value)}
            className="pl-10"
          />
        </div>
        <Button onClick={() => setShowAddModal(true)} disabled={isBusy || remainingSeats === 0}>
          <UserPlus className="mr-2 h-4 w-4" />
          Add Students
        </Button>
      </div>
      {isRosterSearchPending && (
        <p className="text-xs text-muted-foreground">Updating roster results...</p>
      )}

      <Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2">
            <Users className="h-5 w-5" />
            Enrolled Students ({filteredEnrolledStudents.length})
          </CardTitle>
        </CardHeader>
        <CardContent>
          <div className="mb-4 space-y-3 rounded-xl border border-slate-200 p-3 dark:border-slate-800">
            <div className="flex flex-wrap items-center gap-2">
              <Button
                size="sm"
                variant="outline"
                onClick={toggleSelectAllFilteredEnrollments}
                disabled={isBusy || filteredEnrollmentIds.length === 0}
              >
                {allFilteredEnrollmentsSelected ? 'Unselect Filtered' : 'Select Filtered'}
              </Button>
              <Button
                size="sm"
                variant="outline"
                className="text-red-600 hover:text-red-700"
                onClick={() => void removeEnrollments(selectedEnrollmentIds)}
                disabled={isBusy || selectedEnrollmentIds.length === 0}
              >
                <UserMinus className="mr-1 h-4 w-4" />
                Remove Selected
              </Button>
            </div>

            <div className="flex flex-col gap-2 sm:flex-row">
              <select
                title="Select target batch"
                value={targetBatchId}
                onChange={(event) => setTargetBatchId(event.target.value)}
                className="h-10 w-full rounded-lg border bg-background px-3 text-sm"
              >
                <option value="">Select target batch for move</option>
                {reassignTargets.map((target) => (
                  <option key={target.id} value={target.id}>
                    {target.name} - {target.subject}
                  </option>
                ))}
              </select>
              <Button
                size="sm"
                onClick={() => void reassignEnrollments(selectedEnrollmentIds)}
                disabled={isBusy || selectedEnrollmentIds.length === 0 || !targetBatchId}
              >
                Move Selected
              </Button>
            </div>
          </div>

          {loading ? (
            <div className="py-8 text-center">Loading...</div>
          ) : filteredEnrolledStudents.length === 0 ? (
            <div className="py-8 text-center text-gray-500">No students found for this search</div>
          ) : (
            <div className="divide-y">
              {filteredEnrolledStudents.map((student) => (
                <div key={student.id} className="flex items-center justify-between gap-3 py-3">
                  <div className="flex min-w-0 flex-1 items-center gap-3">
                    <input
                      type="checkbox"
                      checked={selectedEnrollmentSet.has(student.enrollment_id)}
                      onChange={() => toggleSelectedEnrollment(student.enrollment_id)}
                      className="h-4 w-4 rounded border-slate-300"
                      aria-label={`Select ${student.full_name || student.email}`}
                      disabled={isBusy}
                    />
                    <div className="min-w-0">
                      <p className="truncate font-medium">{student.full_name || 'No name'}</p>
                      <p className="truncate text-sm text-gray-500">{student.email}</p>
                      <p className="text-xs text-gray-400">
                        Enrolled: {new Date(student.enrolled_at).toLocaleDateString()}
                      </p>
                    </div>
                  </div>
                  <Button
                    variant="ghost"
                    size="sm"
                    className="text-red-500 hover:text-red-700"
                    onClick={() => void removeEnrollments([student.enrollment_id])}
                    disabled={isBusy}
                  >
                    <UserMinus className="mr-1 h-4 w-4" />
                    Remove
                  </Button>
                </div>
              ))}
            </div>
          )}
        </CardContent>
      </Card>

      {showAddModal && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/50">
          <div className="mx-4 flex max-h-[85vh] w-full max-w-2xl flex-col overflow-hidden rounded-lg bg-white p-6 dark:bg-gray-800">
            <div className="mb-4 flex items-center justify-between">
              <div>
                <h2 className="text-xl font-bold">Add Students to Batch</h2>
                <p className="mt-1 text-sm text-gray-500 dark:text-gray-400">
                  Remaining seats: {remainingSeats}
                </p>
              </div>
              <Button variant="ghost" size="sm" onClick={() => setShowAddModal(false)} disabled={isBusy}>
                ×
              </Button>
            </div>

            <div className="relative mb-4">
              <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 transform text-gray-400" />
              <Input
                placeholder="Search available students..."
                value={availableSearchTerm}
                onChange={(e) => setAvailableSearchTerm(e.target.value)}
                className="pl-10"
              />
            </div>
            {isAvailableSearchPending && (
              <p className="mb-3 text-xs text-muted-foreground">Updating available student matches...</p>
            )}

            <div className="mb-4 flex flex-wrap items-center gap-2 rounded-xl border border-slate-200 p-3 dark:border-slate-700">
              <Button
                size="sm"
                variant="outline"
                onClick={toggleSelectAllFilteredAvailableStudents}
                disabled={isBusy || filteredAvailableStudentIds.length === 0}
              >
                {allFilteredAvailableSelected ? 'Unselect Filtered' : 'Select Filtered'}
              </Button>
              <Button
                size="sm"
                onClick={() => void enrollStudents(selectedAvailableStudentIds, { closeModal: false })}
                disabled={isBusy || selectedAvailableStudentIds.length === 0 || remainingSeats === 0}
              >
                <UserPlus className="mr-1 h-4 w-4" />
                Add Selected ({selectedAvailableStudentIds.length})
              </Button>
            </div>

            <div className="flex-1 overflow-y-auto">
              {filteredAvailableStudents.length === 0 ? (
                <p className="py-4 text-center text-gray-500">No available students</p>
              ) : (
                <div className="divide-y">
                  {filteredAvailableStudents.map((student) => (
                    <div key={student.id} className="flex items-center justify-between gap-3 py-3">
                      <div className="flex min-w-0 flex-1 items-center gap-3">
                        <input
                          type="checkbox"
                          checked={selectedAvailableSet.has(student.id)}
                          onChange={() => toggleSelectedAvailableStudent(student.id)}
                          className="h-4 w-4 rounded border-slate-300"
                          aria-label={`Select ${student.full_name || student.email}`}
                          disabled={isBusy}
                        />
                        <div className="min-w-0">
                          <p className="truncate font-medium">{student.full_name || 'No name'}</p>
                          <p className="truncate text-sm text-gray-500">{student.email}</p>
                        </div>
                      </div>
                      <Button
                        size="sm"
                        onClick={() => void enrollStudents([student.id], { closeModal: false })}
                        disabled={isBusy || remainingSeats === 0}
                      >
                        <UserPlus className="mr-1 h-4 w-4" />
                        Add
                      </Button>
                    </div>
                  ))}
                </div>
              )}
            </div>

            <div className="mt-4 flex items-center justify-end gap-2 border-t border-slate-200 pt-4 dark:border-slate-700">
              <Button variant="outline" onClick={() => setShowAddModal(false)} disabled={isBusy}>
                Close
              </Button>
            </div>
          </div>
        </div>
      )}
    </div>
  )
}
