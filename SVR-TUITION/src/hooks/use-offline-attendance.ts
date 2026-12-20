'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { AttendanceStatus, Batch, Profile } from '@/types/database'
import { listOfflineQueue, readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { sendOrQueueRequest } from '@/lib/offline-queue'
import { getTodayIST } from '@/lib/date-utils'
import { toast } from 'sonner'

export interface StudentAttendance {
  id: string
  full_name: string | null
  email: string
  status: AttendanceStatus
  /** Parent phone (father → mother → own) for WhatsApp absentee nudges. */
  phone?: string | null
}

export type AttendanceFilter = 'all' | AttendanceStatus

interface UseOfflineAttendanceOptions {
  initialBatchId?: string | null
  initialDate?: string
  /** Dashboard "Quick mark" (`?preset=present`): pre-set everyone present once, tutor only unticks absentees. */
  preset?: string | null
  /** Runs after a successful online save (not a queued one) with the saved roster, e.g. to offer absentee alerts. */
  onSaved?: (students: StudentAttendance[], batchId: string, date: string) => void
}

type AttendanceCache = {
  students: StudentAttendance[]
  initialStatusByStudent: Record<string, AttendanceStatus>
  savedAt: string | null
  serverRows?: number
}

const str = (v: unknown) => (typeof v === 'string' && v ? v : null)

function buildStatusMap(students: StudentAttendance[]): Record<string, AttendanceStatus> {
  const statusMap: Record<string, AttendanceStatus> = {}

  for (const student of students) {
    statusMap[student.id] = student.status
  }

  return statusMap
}

export function formatSavedAt(savedAt: string | null, isPending: boolean, isFailed: boolean) {
  if (!savedAt) return 'Not saved yet'

  const parsed = new Date(savedAt)
  if (Number.isNaN(parsed.getTime())) return 'Saved just now'

  if (isPending) {
    return `Queued for sync at ${parsed.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`
  }

  if (isFailed) {
    return `Sync failed at ${parsed.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`
  }

  return `Last saved at ${parsed.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`
}

export function useOfflineAttendance(options: UseOfflineAttendanceOptions = {}) {
  const { initialBatchId, initialDate, preset, onSaved } = options
  const today = useMemo(() => getTodayIST(), [])
  const onSavedRef = useRef(onSaved)
  useEffect(() => {
    onSavedRef.current = onSaved
  }, [onSaved])
  const presetApplied = useRef(false)

  const [batches, setBatches] = useState<Batch[]>([])
  const [selectedBatch, setSelectedBatch] = useState<string>(initialBatchId || '')
  const [selectedDate, setSelectedDate] = useState(initialDate || today)
  const [students, setStudents] = useState<StudentAttendance[]>([])
  const [initialStatusByStudent, setInitialStatusByStudent] = useState<Record<string, AttendanceStatus>>({})
  const [selectedStudentIds, setSelectedStudentIds] = useState<string[]>([])
  const [searchQuery, setSearchQuery] = useState('')
  const [statusFilter, setStatusFilter] = useState<AttendanceFilter>('all')
  const [lastSavedAt, setLastSavedAt] = useState<string | null>(null)
  const [pendingSync, setPendingSync] = useState(false)
  const [syncFailure, setSyncFailure] = useState(false)
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [userId, setUserId] = useState<string | null>(null)
  // Rows already on the server for this batch+date. Zero rows + untouched roster = an all-absent day that was never saved.
  const [serverRows, setServerRows] = useState(0)

  const supabase = useMemo(() => createClient(), [])

  const fetchTutorBatches = useCallback(async () => {
    setLoading(true)

    const { data: { user } } = await supabase.auth.getUser()
    if (!user) {
      setBatches([])
      setSelectedBatch('')
      setStudents([])
      setLoading(false)
      return
    }

    setUserId(user.id)

    const { data: staffProfile } = await supabase.from('profiles').select('role').eq('id', user.id).single()
    const { data: batchTutors, error: batchTutorError } = staffProfile?.role === 'admin'
      ? await supabase.from('batches').select('batch_id:id').eq('is_active', true)
      : await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', user.id)

    if (batchTutorError) {
      toast.error('Unable to load your batch links')
      setLoading(false)
      return
    }

    if (!batchTutors || batchTutors.length === 0) {
      setBatches([])
      setSelectedBatch('')
      setStudents([])
      setLoading(false)
      return
    }

    if (batchTutors.length > 0) {
      const batchIds = batchTutors.map((bt: { batch_id: string }) => bt.batch_id)
      const { data: assignedBatches, error: batchesError } = await supabase
        .from('batches')
        .select('*')
        .in('id', batchIds)
        .eq('is_active', true)

      if (batchesError) {
        toast.error('Unable to load active batches')
        setLoading(false)
        return
      }

      const nextBatches = [...(assignedBatches || [])].sort((a, b) => a.name.localeCompare(b.name))
      setBatches(nextBatches)

      const hasSelectedBatch = selectedBatch
        ? nextBatches.some((batch) => batch.id === selectedBatch)
        : false

      if (!hasSelectedBatch && nextBatches.length > 0) {
        setSelectedBatch(nextBatches[0].id)
      }
    }

    setLoading(false)
  }, [supabase, selectedBatch])

  const fetchStudentsAndAttendance = useCallback(async () => {
    setLoading(true)
    // Every flag below describes one batch+date. Clear them first or the previous sheet's state leaks onto this one.
    setServerRows(0)
    setSyncFailure(false)
    const presetPending = preset === 'present' && !presetApplied.current && selectedBatch === initialBatchId && selectedDate === today
    const allPresent = (list: StudentAttendance[]) => list.map((s) => ({ ...s, status: 'present' as AttendanceStatus }))
    const presetDone = () => {
      presetApplied.current = true
      toast.message('Everyone marked present. Tap absentees, then save.')
    }
    // The queue itself is the truth after leaving and coming back.
    try {
      const queued = (await listOfflineQueue()).filter(entry => !entry.failed)
      setPendingSync(queued.some((e) => e.meta?.kind === 'attendance-save' && e.meta?.clientId === `${selectedBatch}:${selectedDate}`))
    } catch {
      setPendingSync(false)
    }

    const cacheKey = userId
      ? `offline:attendance:${userId}:${selectedBatch}:${selectedDate}`
      : null
    const cached = cacheKey ? await readOfflineCache<AttendanceCache>(cacheKey) : null

    if (cached?.students?.length) {
      setStudents(presetPending && !(cached.serverRows ?? 0) ? allPresent(cached.students) : cached.students)
      setInitialStatusByStudent(cached.initialStatusByStudent)
      setLastSavedAt(cached.savedAt || null)
      setServerRows(cached.serverRows ?? 0)
      setSelectedStudentIds([])
      setSearchQuery('')
      setStatusFilter('all')
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) {
        if (presetPending && !(cached.serverRows ?? 0)) presetDone()
        return
      }
    }

    const { data: enrollments } = await supabase
      .from('enrollments')
      .select('student_id')
      .eq('batch_id', selectedBatch)
      .eq('is_active', true)

    if (!enrollments || enrollments.length === 0) {
      setStudents([])
      setInitialStatusByStudent({})
      setSelectedStudentIds([])
      setLastSavedAt(null)
      setLoading(false)
      return
    }

    const studentIds = enrollments.map((e: { student_id: string }) => e.student_id)
    const { data: profiles } = await supabase
      .from('profiles')
      .select('*')
      .in('id', studentIds)

    if (!profiles) {
      setStudents([])
      setInitialStatusByStudent({})
      setSelectedStudentIds([])
      setLastSavedAt(null)
      setLoading(false)
      return
    }

    const { data: existingAttendance } = await supabase
      .from('attendance')
      .select('student_id, status')
      .eq('batch_id', selectedBatch)
      .eq('date', selectedDate)

    const attendanceMap = new Map(
      (existingAttendance || []).map((a: { student_id: string; status: AttendanceStatus }) => [a.student_id, a.status])
    )

    const studentList: StudentAttendance[] = profiles
      .map((p: Profile) => ({
        id: p.id,
        full_name: p.full_name,
        email: p.email,
        status: attendanceMap.get(p.id) || 'absent',
        phone: str(p.father_phone) ?? str(p.mother_phone) ?? str(p.phone),
      }))
      .sort((a: StudentAttendance, b: StudentAttendance) => {
        const aName = (a.full_name || a.email).toLowerCase()
        const bName = (b.full_name || b.email).toLowerCase()
        return aName.localeCompare(bName)
      })

    const nextStatusMap = buildStatusMap(studentList)
    setStudents(studentList)
    setInitialStatusByStudent(nextStatusMap)
    setServerRows(attendanceMap.size)
    setSelectedStudentIds([])
    setSearchQuery('')
    setStatusFilter('all')
    setLastSavedAt(null)
    if (cacheKey) {
      await writeOfflineCache(
        cacheKey,
        {
          students: studentList,
          initialStatusByStudent: nextStatusMap,
          savedAt: null,
          serverRows: attendanceMap.size,
        },
        20 * 60 * 1000
      )
    }
    if (presetPending) {
      if (attendanceMap.size === 0) {
        setStudents(allPresent(studentList))
        presetDone()
      } else {
        // Already saved today: never overwrite recorded absentees with the preset.
        presetApplied.current = true
        toast.message('Attendance already saved today. Review and update if needed.')
      }
    }
    setLoading(false)
  }, [supabase, userId, selectedBatch, selectedDate, preset, initialBatchId, today])

  useEffect(() => {
    void fetchTutorBatches()
  }, [fetchTutorBatches])

  useEffect(() => {
    if (selectedBatch && selectedDate) {
      void fetchStudentsAndAttendance()
    }
  }, [selectedBatch, selectedDate, fetchStudentsAndAttendance])

  const updateAttendance = useCallback((studentId: string, status: AttendanceStatus) => {
    setStudents((prev) =>
      prev.map((student) => (student.id === studentId ? { ...student, status } : student))
    )
  }, [])

  const toggleStudentSelection = useCallback((studentId: string) => {
    setSelectedStudentIds((prev) =>
      prev.includes(studentId)
        ? prev.filter((id) => id !== studentId)
        : [...prev, studentId]
    )
  }, [])

  const clearSelection = useCallback(() => {
    setSelectedStudentIds([])
  }, [])

  const filteredStudents = useMemo(() => {
    const normalizedQuery = searchQuery.trim().toLowerCase()

    return students.filter((student) => {
      const displayName = (student.full_name || student.email).toLowerCase()
      const matchesSearch =
        !normalizedQuery ||
        displayName.includes(normalizedQuery) ||
        student.email.toLowerCase().includes(normalizedQuery)

      const matchesStatus = statusFilter === 'all' || student.status === statusFilter

      return matchesSearch && matchesStatus
    })
  }, [searchQuery, statusFilter, students])

  const filteredStudentIds = useMemo(
    () => filteredStudents.map((student) => student.id),
    [filteredStudents]
  )

  const selectedStudentSet = useMemo(
    () => new Set(selectedStudentIds),
    [selectedStudentIds]
  )

  const unsavedStudentIds = useMemo(
    () =>
      students
        .filter((student) => initialStatusByStudent[student.id] !== student.status)
        .map((student) => student.id),
    [initialStatusByStudent, students]
  )

  const unsavedStudentSet = useMemo(
    () => new Set(unsavedStudentIds),
    [unsavedStudentIds]
  )

  const toggleSelectAllVisibleStudents = useCallback(() => {
    if (filteredStudentIds.length === 0) return

    setSelectedStudentIds((prev) => {
      const prevSet = new Set(prev)
      const allVisibleSelected = filteredStudentIds.every((studentId) => prevSet.has(studentId))

      if (allVisibleSelected) {
        return prev.filter((studentId) => !filteredStudentIds.includes(studentId))
      }

      for (const studentId of filteredStudentIds) {
        prevSet.add(studentId)
      }

      return Array.from(prevSet)
    })
  }, [filteredStudentIds])

  const applyBulkStatus = useCallback(
    (status: AttendanceStatus, target: 'selected' | 'visible' | 'all') => {
      const targetStudentIds =
        target === 'selected'
          ? selectedStudentIds
          : target === 'visible'
            ? filteredStudentIds
            : students.map((student) => student.id)

      if (targetStudentIds.length === 0) {
        toast.error(target === 'selected' ? 'Select at least one student first' : 'No students available for this action')
        return
      }

      const targetSet = new Set(targetStudentIds)

      setStudents((prev) =>
        prev.map((student) =>
          targetSet.has(student.id)
            ? { ...student, status }
            : student
        )
      )

      const targetLabel = target === 'selected' ? 'selected' : target === 'visible' ? 'visible' : 'all'
      toast.success(`Marked ${targetStudentIds.length} ${targetLabel} student${targetStudentIds.length === 1 ? '' : 's'} as ${status}`)
    },
    [filteredStudentIds, selectedStudentIds, students]
  )

  const discardChanges = useCallback(() => {
    if (unsavedStudentIds.length === 0) return

    setStudents((prev) =>
      prev.map((student) => ({
        ...student,
        status: initialStatusByStudent[student.id] || student.status,
      }))
    )

    toast.success('Unsaved changes discarded')
  }, [initialStatusByStudent, unsavedStudentIds])

  const saveAttendance = useCallback(async () => {
    if (!selectedBatch || students.length === 0) {
      toast.error('Select a batch with enrolled students')
      return
    }

    setSaving(true)

    try {
      const cacheKey = userId
        ? `offline:attendance:${userId}:${selectedBatch}:${selectedDate}`
        : null
      const payload = {
        batchId: selectedBatch,
        date: selectedDate,
        entries: students.map((student) => ({
          studentId: student.id,
          status: student.status,
        })),
      }

      const { queued, response } = await sendOrQueueRequest(
        '/api/tutor/attendance/save-sheet',
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
          },
          body: JSON.stringify(payload),
        },
        { meta: { kind: 'attendance-save', clientId: `${selectedBatch}:${selectedDate}` } }
      )

      if (queued) {
        const now = new Date().toISOString()
        const nextStatusMap = buildStatusMap(students)
        setInitialStatusByStudent(nextStatusMap)
        setLastSavedAt(now)
        setPendingSync(true)
        setSyncFailure(false)
        toast.message('You are offline. Attendance queued for sync.')
        if (cacheKey) {
          await writeOfflineCache(
            cacheKey,
            {
              students,
              initialStatusByStudent: nextStatusMap,
              savedAt: now,
              serverRows,
            },
            20 * 60 * 1000
          )
        }
        return
      }

      const result = (await response?.json().catch(() => null)) as {
        error?: string
        summary?: {
          changedRows?: number
          unchangedRows?: number
          savedAt?: string
        }
      } | null

      if (!response?.ok) {
        throw new Error(result?.error || 'Failed to save attendance sheet')
      }

      const savedAt = result?.summary?.savedAt || new Date().toISOString()
      const nextStatusMap = buildStatusMap(students)
      setInitialStatusByStudent(nextStatusMap)
      setLastSavedAt(savedAt)
      setPendingSync(false)
      setSyncFailure(false)
      setServerRows(students.length)

      if (cacheKey) {
        await writeOfflineCache(
          cacheKey,
          {
            students,
            initialStatusByStudent: nextStatusMap,
            savedAt,
            serverRows: students.length,
          },
          20 * 60 * 1000
        )
      }

      const changedRows = result?.summary?.changedRows ?? 0
      const unchangedRows = result?.summary?.unchangedRows ?? 0

      toast.success(`Attendance saved (${changedRows} updated, ${unchangedRows} unchanged)`)
      onSavedRef.current?.(students, selectedBatch, selectedDate)
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Failed to save attendance')
      console.error(error)
      setSyncFailure(true)
    } finally {
      setSaving(false)
    }
  }, [selectedBatch, selectedDate, students, userId, serverRows])

  useEffect(() => {
    if (typeof window === 'undefined') return

    const handleQueueFlush = (event: Event) => {
      const detail = (event as CustomEvent).detail as { meta?: { kind?: string; clientId?: string } } | undefined
      if (detail?.meta?.kind !== 'attendance-save') return
      if (detail.meta.clientId !== `${selectedBatch}:${selectedDate}`) return

      setPendingSync(false)
      setSyncFailure(false)
    }

    const handleQueueFailed = (event: Event) => {
      const detail = (event as CustomEvent).detail as { meta?: { kind?: string; clientId?: string } } | undefined
      if (detail?.meta?.kind !== 'attendance-save') return
      if (detail.meta.clientId !== `${selectedBatch}:${selectedDate}`) return

      setPendingSync(false)
      setSyncFailure(true)
      toast.error('Attendance sync failed. Please review and save again.')
    }

    window.addEventListener('offline-queue:flushed', handleQueueFlush)
    window.addEventListener('offline-queue:failed', handleQueueFailed)
    return () => {
      window.removeEventListener('offline-queue:flushed', handleQueueFlush)
      window.removeEventListener('offline-queue:failed', handleQueueFailed)
    }
  }, [selectedBatch, selectedDate])

  const presentCount = useMemo(
    () => students.filter((student) => student.status === 'present').length,
    [students]
  )
  const absentCount = useMemo(
    () => students.filter((student) => student.status === 'absent').length,
    [students]
  )
  const lateCount = useMemo(
    () => students.filter((student) => student.status === 'late').length,
    [students]
  )

  const allVisibleStudentsSelected = useMemo(
    () => filteredStudentIds.length > 0 && filteredStudentIds.every((studentId) => selectedStudentSet.has(studentId)),
    [filteredStudentIds, selectedStudentSet]
  )
  const selectedVisibleCount = useMemo(
    () => filteredStudentIds.filter((studentId) => selectedStudentSet.has(studentId)).length,
    [filteredStudentIds, selectedStudentSet]
  )
  const hasUnsavedChanges = unsavedStudentIds.length > 0
  // An all-absent roster that was never saved is still worth saving.
  const canSave = hasUnsavedChanges || syncFailure || (students.length > 0 && serverRows === 0 && !pendingSync)

  const refresh = useCallback(async () => {
    await fetchTutorBatches()
    if (selectedBatch && selectedDate) await fetchStudentsAndAttendance()
  }, [fetchTutorBatches, fetchStudentsAndAttendance, selectedBatch, selectedDate])

  return {
    today,
    batches,
    selectedBatch,
    setSelectedBatch,
    selectedDate,
    setSelectedDate,
    students,
    filteredStudents,
    filteredStudentIds,
    selectedStudentIds,
    selectedStudentSet,
    unsavedStudentIds,
    unsavedStudentSet,
    searchQuery,
    setSearchQuery,
    statusFilter,
    setStatusFilter,
    lastSavedAt,
    pendingSync,
    syncFailure,
    loading,
    saving,
    presentCount,
    absentCount,
    lateCount,
    allVisibleStudentsSelected,
    selectedVisibleCount,
    hasUnsavedChanges,
    canSave,
    updateAttendance,
    toggleStudentSelection,
    toggleSelectAllVisibleStudents,
    clearSelection,
    applyBulkStatus,
    discardChanges,
    saveAttendance,
    serverRows,
    refresh,
  }
}
