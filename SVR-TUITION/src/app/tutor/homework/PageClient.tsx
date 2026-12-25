'use client'

import { useState, useEffect, useCallback, useMemo } from 'react'
import { usePathname } from 'next/navigation'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { toast } from 'sonner'
import { BookOpen, Plus, Edit, Trash2, Clock, FileText, Users, Eye, Search, AlertTriangle, CheckCircle2, Calendar, UserPlus, BellRing } from 'lucide-react'
import { Batch, Homework, Profile } from '@/types/database'
import { uploadFile } from '@/lib/upload-file'
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { CardSkeleton } from '@/components/ui/skeleton'
import { cn } from '@/lib/utils'
import { getTodayIST, formatDateIST } from '@/lib/date-utils'

type StudentOption = Pick<Profile, 'id' | 'full_name' | 'email'>

export default function TutorHomeworkPage() {
  const supabase = createClient()
  const pathname = usePathname()
  const basePath = pathname?.startsWith('/admin') ? '/admin' : '/tutor'
  const [batches, setBatches] = useState<Batch[]>([])
  const [homework, setHomework] = useState<(Homework & { batch?: Batch; submission_count?: number })[]>([])
  const [studentsByBatch, setStudentsByBatch] = useState<Record<string, StudentOption[]>>({})
  const [loading, setLoading] = useState(true)
  const [showModal, setShowModal] = useState(false)
  const [editingHomework, setEditingHomework] = useState<Homework | null>(null)
  const [selectedBatch, setSelectedBatch] = useState<string>('all')
  const [assignmentMode, setAssignmentMode] = useState<'batch' | 'individual'>('batch')
  const [uploading, setUploading] = useState(false)
  const [searchQuery, setSearchQuery] = useState('')
  const [dueFilter, setDueFilter] = useState<'all' | 'upcoming' | 'overdue' | 'undated'>('all')
  const [followUpHomework, setFollowUpHomework] = useState<(Homework & { batch?: Batch }) | null>(null)
  const [followUpPending, setFollowUpPending] = useState<StudentOption[]>([])
  const [followUpLoading, setFollowUpLoading] = useState(false)
  const [followUpSending, setFollowUpSending] = useState(false)

  const openFollowUp = useCallback(async (hw: Homework & { batch?: Batch }) => {
    setFollowUpHomework(hw)
    setFollowUpPending([])
    setFollowUpLoading(true)
    try {
      const batchRoster = studentsByBatch[hw.batch_id] || []
      const roster = hw.student_id
        ? batchRoster.filter((s) => s.id === hw.student_id)
        : batchRoster
      const { data: subs, error } = await supabase
        .from('homework_submissions')
        .select('student_id')
        .eq('homework_id', hw.id)
      if (error) throw error
      const done = new Set((subs || []).map((s: { student_id: string }) => s.student_id))
      setFollowUpPending(roster.filter((s) => !done.has(s.id)))
    } catch {
      toast.error('Could not load pending students')
    } finally {
      setFollowUpLoading(false)
    }
  }, [studentsByBatch, supabase])

  const remindAllPending = async () => {
    if (!followUpHomework || followUpPending.length === 0 || followUpSending) return
    setFollowUpSending(true)
    try {
      const due = followUpHomework.due_date ? formatDateIST(followUpHomework.due_date) : null
      const res = await fetch('/api/notifications/send', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          title: `Homework reminder: ${followUpHomework.title}`,
          message: `Please submit "${followUpHomework.title}"${due ? ` (due ${due})` : ''}.`,
          type: 'homework',
          priority: 'high',
          relatedId: followUpHomework.id,
          recipients: followUpPending.map((s) => s.id),
        }),
      })
      if (!res.ok) {
        const err = await res.json().catch(() => null)
        throw new Error(err?.error || 'Failed to send reminders')
      }
      toast.success(`Reminder sent to ${followUpPending.length} student${followUpPending.length === 1 ? '' : 's'}`)
      setFollowUpHomework(null)
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Could not send reminders')
    } finally {
      setFollowUpSending(false)
    }
  }
  
  const [formData, setFormData] = useState({
    title: '',
    description: '',
    batch_id: '',
    student_id: '',
    due_date: '',
    homework_type: 'study' as 'study' | 'write',
    file: null as File | null,
  })

  const fetchData = useCallback(async () => {
    const {
      data: { user },
    } = await supabase.auth.getUser()

    if (!user) {
      setBatches([])
      setHomework([])
      setStudentsByBatch({})
      setLoading(false)
      return
    }

    const cacheKey = `offline:tutor-homework:${user.id}`
    const cached = await readOfflineCache<{
      batches: Batch[]
      homework: (Homework & { batch?: Batch; submission_count?: number })[]
      studentsByBatch: Record<string, StudentOption[]>
    }>(cacheKey)
    if (cached) {
      setBatches(cached.batches)
      setHomework(cached.homework)
      setStudentsByBatch(cached.studentsByBatch)
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) {
        return
      }
    }

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single()

    let batchIds: string[] = []
    if (profile?.role === 'admin') {
      const { data: allBatches } = await supabase
        .from('batches')
        .select('id')
        .eq('is_active', true)
      batchIds = (allBatches || []).map((b: { id: string }) => b.id)
    } else {
      const { data: batchTutors } = await supabase
        .from('batch_tutors')
        .select('batch_id')
        .eq('tutor_id', user.id)
      batchIds = (batchTutors || []).map((bt: { batch_id: string }) => bt.batch_id)
    }

    if (batchIds.length === 0) {
      setBatches([])
      setHomework([])
      setStudentsByBatch({})
      setLoading(false)
      return
    }

    const [batchesResult, homeworkResult, enrollmentsResult] = await Promise.all([
      supabase
        .from('batches')
        .select('*')
        .in('id', batchIds)
        .eq('is_active', true),
      supabase
        .from('homework')
        .select('*')
        .in('batch_id', batchIds)
        .order('due_date', { ascending: false }),
      supabase
        .from('enrollments')
        .select('batch_id, student_id')
        .in('batch_id', batchIds)
        .eq('is_active', true),
    ])

    const batchesData = batchesResult.data || []
    const homeworkData = homeworkResult.data || []
    const enrollments = enrollmentsResult.data || []

    let nextStudentsByBatch: Record<string, StudentOption[]> = {}

    setBatches(batchesData)

    if (enrollments.length > 0) {
      const uniqueStudentIds = Array.from(new Set(enrollments.map((row: { student_id: string }) => row.student_id)))
      const { data: students } = await supabase
        .from('profiles')
        .select('id, full_name, email')
        .in('id', uniqueStudentIds)
        .eq('role', 'student')
        .eq('is_active', true)

      const studentsById = new Map<string, StudentOption>()
      for (const student of ((students || []) as StudentOption[])) {
        studentsById.set(student.id, student)
      }

      for (const row of enrollments as Array<{ batch_id: string; student_id: string }>) {
        const student = studentsById.get(row.student_id)
        if (!student) continue

        const batchStudents = nextStudentsByBatch[row.batch_id] || []
        if (!nextStudentsByBatch[row.batch_id]) {
          nextStudentsByBatch[row.batch_id] = batchStudents
        }

        const exists = batchStudents.some((item) => item.id === student.id)
        if (!exists) {
          batchStudents.push(student)
        }
      }

      for (const batchId of Object.keys(nextStudentsByBatch)) {
        nextStudentsByBatch[batchId].sort((a, b) => {
          const left = (a.full_name || a.email).toLowerCase()
          const right = (b.full_name || b.email).toLowerCase()
          return left.localeCompare(right)
        })
      }

      setStudentsByBatch(nextStudentsByBatch)
    } else {
      nextStudentsByBatch = {}
      setStudentsByBatch({})
    }

    if (homeworkData.length === 0) {
      setHomework([])
      setLoading(false)
      return
    }

    const batchMap = new Map(batchesData.map((batch: Batch) => [batch.id, batch]))
    const homeworkIds = homeworkData.map((item: Homework) => item.id)

    const { data: submissions } = await supabase
      .from('homework_submissions')
      .select('homework_id')
      .in('homework_id', homeworkIds)

    const submissionCounts = new Map<string, number>()
    submissions?.forEach((submission: { homework_id: string }) => {
      submissionCounts.set(submission.homework_id, (submissionCounts.get(submission.homework_id) || 0) + 1)
    })

    const homeworkWithBatch = homeworkData.map((item: Homework) => ({
      ...item,
      batch: batchMap.get(item.batch_id),
      submission_count: submissionCounts.get(item.id) || 0,
    }))

    setHomework(homeworkWithBatch)
    await writeOfflineCache(
      cacheKey,
      { batches: batchesData, homework: homeworkWithBatch, studentsByBatch: nextStudentsByBatch },
      20 * 60 * 1000
    )
    setLoading(false)
  }, [supabase])

  useEffect(() => {
    fetchData()
  }, [fetchData])

  const selectedBatchStudents = useMemo(
    () => (formData.batch_id ? studentsByBatch[formData.batch_id] || [] : []),
    [formData.batch_id, studentsByBatch]
  )

  const studentLabelById = useMemo(() => {
    const labelMap = new Map<string, string>()

    Object.values(studentsByBatch).forEach((students) => {
      students.forEach((student) => {
        if (!labelMap.has(student.id)) {
          labelMap.set(student.id, student.full_name || student.email)
        }
      })
    })

    return labelMap
  }, [studentsByBatch])

  function handleBatchSelection(nextBatchId: string) {
    setFormData((prev) => {
      const nextStudents = studentsByBatch[nextBatchId] || []
      const keepStudent = prev.student_id && nextStudents.some((student) => student.id === prev.student_id)

      return {
        ...prev,
        batch_id: nextBatchId,
        student_id: keepStudent ? prev.student_id : nextStudents[0]?.id || '',
      }
    })
  }

  useEffect(() => {
    if (assignmentMode !== 'individual' || !formData.batch_id) return

    if (selectedBatchStudents.length === 0) {
      if (formData.student_id) {
        setFormData((prev) => ({
          ...prev,
          student_id: '',
        }))
      }
      return
    }

    const studentExists = selectedBatchStudents.some((student) => student.id === formData.student_id)
    if (!studentExists) {
      setFormData((prev) => ({
        ...prev,
        student_id: selectedBatchStudents[0].id,
      }))
    }
  }, [assignmentMode, formData.batch_id, formData.student_id, selectedBatchStudents])

  function openAddModal() {
    const defaultBatchId = batches[0]?.id || ''
    const defaultStudents = defaultBatchId ? studentsByBatch[defaultBatchId] || [] : []

    setAssignmentMode('batch')
    setEditingHomework(null)
    setFormData({
      title: '',
      description: '',
      batch_id: defaultBatchId,
      student_id: defaultStudents[0]?.id || '',
      due_date: '',
      homework_type: 'study',
      file: null,
    })
    setShowModal(true)
  }

  function openEditModal(hw: Homework) {
    const isIndividualAssignment = Boolean(hw.student_id)
    const batchStudents = studentsByBatch[hw.batch_id] || []
    const fallbackStudentId = batchStudents[0]?.id || ''

    setAssignmentMode(isIndividualAssignment ? 'individual' : 'batch')
    setEditingHomework(hw)
    setFormData({
      title: hw.title,
      description: hw.description || '',
      batch_id: hw.batch_id,
      student_id: isIndividualAssignment ? hw.student_id || fallbackStudentId : '',
      due_date: hw.due_date ? formatDateIST(hw.due_date) : '',
      homework_type: (hw as any).homework_type || 'study',
      file: null,
    })
    setShowModal(true)
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault()

    const normalizedTitle = formData.title.trim()
    if (!normalizedTitle) {
      toast.error('Homework title is required')
      return
    }

    if (!formData.batch_id) {
      toast.error('Please select a batch')
      return
    }

    const selectedStudentId = assignmentMode === 'individual' ? formData.student_id : ''
    if (assignmentMode === 'individual' && !selectedStudentId) {
      toast.error('Please select a student')
      return
    }

    setUploading(true)

    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) throw new Error('Not authenticated')

      let fileUrl = editingHomework?.file_url || null

      // Upload file if provided
      if (formData.file) {
        const batch = batches.find(b => b.id === formData.batch_id)
        const batchName = (batch?.name ?? 'general').replace(/[^a-zA-Z0-9 _-]/g, '')
        const { url } = await uploadFile(formData.file, 'homework', batchName)
        fileUrl = url
      }

      if (editingHomework) {
        const { error } = await supabase
          .from('homework')
          .update({
            title: normalizedTitle,
            description: formData.description || null,
            batch_id: formData.batch_id,
            student_id: assignmentMode === 'individual' ? selectedStudentId : null,
            due_date: formData.due_date || null,
            homework_type: formData.homework_type,
            file_url: fileUrl,
          })
          .eq('id', editingHomework.id)

        if (error) throw error
        toast.success('Homework updated successfully')
      } else {
        const response = await fetch('/api/tutor/homework', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            title: normalizedTitle,
            description: formData.description,
            batchId: formData.batch_id,
            studentId: assignmentMode === 'individual' ? selectedStudentId : null,
            dueDate: formData.due_date,
            homeworkType: formData.homework_type,
            fileUrl,
          }),
        })

        const result = await response.json().catch(() => ({}))
        if (!response.ok) {
          throw new Error(result.error || 'Failed to create homework')
        }

        toast.success('Homework created successfully')
      }

      setShowModal(false)
      fetchData()
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Failed to save homework'

      if (message.toLowerCase().includes('google drive is required')) {
        toast.error('Google Drive is not configured. Add GOOGLE_SERVICE_ACCOUNT_EMAIL and GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY in .env.local, then restart the server.')
      } else {
        toast.error(message)
      }

      if (process.env.NODE_ENV === 'development') {
        console.warn('Homework save warning:', message)
      }
    }

    setUploading(false)
  }

  async function handleDelete(hw: Homework) {
    if (!confirm('Are you sure you want to delete this homework?')) return

    try {
      const { error } = await supabase
        .from('homework')
        .delete()
        .eq('id', hw.id)

      if (error) throw error
      toast.success('Homework deleted')
      fetchData()
    } catch (error) {
      console.error('Delete error:', error)
      toast.error('Failed to delete homework')
    }
  }

  const today = getTodayIST()

  const stats = useMemo(() => {
    const totalAssignments = homework.length
    const dueToday = homework.filter((h) => h.due_date === today).length
    const overdue = homework.filter((h) => h.due_date && h.due_date < today).length
    const totalSubmissions = homework.reduce((sum, h) => sum + (h.submission_count || 0), 0)

    return {
      totalAssignments,
      dueToday,
      overdue,
      totalSubmissions,
    }
  }, [homework, today])

  const filteredHomework = useMemo(() => {
    const normalizedQuery = searchQuery.trim().toLowerCase()

    return homework.filter((h) => {
      const matchesBatch = selectedBatch === 'all' || h.batch_id === selectedBatch

      const matchesQuery =
        normalizedQuery.length === 0 ||
        h.title.toLowerCase().includes(normalizedQuery) ||
        (h.description || '').toLowerCase().includes(normalizedQuery) ||
        (h.batch?.name || '').toLowerCase().includes(normalizedQuery) ||
        (h.batch?.subject || '').toLowerCase().includes(normalizedQuery)

      const isOverdue = Boolean(h.due_date && h.due_date < today)
      const isUndated = !h.due_date
      const matchesDueFilter =
        dueFilter === 'all' ||
        (dueFilter === 'overdue' && isOverdue) ||
        (dueFilter === 'undated' && isUndated) ||
        (dueFilter === 'upcoming' && !isOverdue && !isUndated)

      return matchesBatch && matchesQuery && matchesDueFilter
    })
  }, [homework, selectedBatch, searchQuery, dueFilter, today])

  if (loading) {
    return (
      <div className="space-y-4">
        <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
          {Array.from({ length: 4 }).map((_, index) => (
            <CardSkeleton key={index} />
          ))}
        </div>
        <CardSkeleton />
      </div>
    )
  }

  return (
    <div className="space-y-6">
      <div className="flex flex-col gap-4 md:flex-row md:items-center md:justify-between">
        <div>
          <h1 className="text-3xl font-bold tracking-tight">Homework Workspace</h1>
          <p className="text-muted-foreground mt-1">
            Create assignments, track due dates, and review submissions faster.
          </p>
        </div>
        <Button onClick={openAddModal} disabled={batches.length === 0} className="h-11 md:min-w-44">
          <Plus className="h-4 w-4 mr-2" />
          Add Homework
        </Button>
      </div>

      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        <Card className="hover:-translate-y-0">
          <CardContent className="p-5">
            <p className="text-xs text-muted-foreground uppercase tracking-wide">Assignments</p>
            <p className="text-3xl font-bold mt-2">{stats.totalAssignments}</p>
          </CardContent>
        </Card>
        <Card className="hover:-translate-y-0">
          <CardContent className="p-5">
            <p className="text-xs text-muted-foreground uppercase tracking-wide">Due Today</p>
            <p className="text-3xl font-bold mt-2 text-amber-600 dark:text-amber-400">{stats.dueToday}</p>
          </CardContent>
        </Card>
        <Card className="hover:-translate-y-0">
          <CardContent className="p-5">
            <p className="text-xs text-muted-foreground uppercase tracking-wide">Overdue</p>
            <p className="text-3xl font-bold mt-2 text-red-600 dark:text-red-400">{stats.overdue}</p>
          </CardContent>
        </Card>
        <Card className="hover:-translate-y-0">
          <CardContent className="p-5">
            <p className="text-xs text-muted-foreground uppercase tracking-wide">Submissions</p>
            <p className="text-3xl font-bold mt-2 text-emerald-600 dark:text-emerald-400">{stats.totalSubmissions}</p>
          </CardContent>
        </Card>
      </div>

      {batches.length === 0 ? (
        <Card>
          <CardContent className="text-center py-12">
            <BookOpen className="h-12 w-12 mx-auto mb-4 text-gray-400" />
            <p className="text-gray-500">No batches assigned yet</p>
          </CardContent>
        </Card>
      ) : (
        <>
          <Card className="hover:-translate-y-0">
            <CardContent className="p-4 lg:p-5">
              <div className="grid gap-3 lg:grid-cols-3">
                <div className="relative lg:col-span-1">
                  <Search className="absolute left-3 top-1/2 -translate-y-1/2 h-4 w-4 text-muted-foreground" />
                  <Input
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                    placeholder="Search title, description, batch..."
                    className="pl-10"
                  />
                </div>

                <select
                  title="Filter by batch"
                  value={selectedBatch}
                  onChange={(e) => setSelectedBatch(e.target.value)}
                  className="h-11 rounded-xl border-2 border-border/50 bg-background px-3 text-sm"
                >
                  <option value="all">All Batches</option>
                  {batches.map((batch) => (
                    <option key={batch.id} value={batch.id}>
                      {batch.name} - {batch.subject}
                    </option>
                  ))}
                </select>

                <select
                  title="Filter by due date"
                  value={dueFilter}
                  onChange={(e) => setDueFilter(e.target.value as 'all' | 'upcoming' | 'overdue' | 'undated')}
                  className="h-11 rounded-xl border-2 border-border/50 bg-background px-3 text-sm"
                >
                  <option value="all">All Due States</option>
                  <option value="upcoming">Upcoming</option>
                  <option value="overdue">Overdue</option>
                  <option value="undated">No Due Date</option>
                </select>
              </div>
            </CardContent>
          </Card>

          {/* Homework List */}
          {filteredHomework.length === 0 ? (
            <Card>
              <CardContent className="text-center py-12">
                <BookOpen className="h-12 w-12 mx-auto mb-4 text-muted-foreground" />
                <p className="text-muted-foreground">No assignments match your current filters.</p>
                <Button onClick={openAddModal} variant="outline" className="mt-4">
                  Create First Assignment
                </Button>
              </CardContent>
            </Card>
          ) : (
            <div
              className="grid grid-cols-1 md:grid-cols-2 gap-4"
              style={{ contentVisibility: 'auto', containIntrinsicSize: '1px 700px' }}
            >
              {filteredHomework.map(hw => {
                const isOverdue = hw.due_date && hw.due_date < today
                const isDueSoon = hw.due_date && !isOverdue && 
                  new Date(hw.due_date).getTime() - new Date().getTime() < 2 * 24 * 60 * 60 * 1000
                const isDueToday = hw.due_date === today
                const studentTargetLabel = hw.student_id
                  ? studentLabelById.get(hw.student_id) || 'Individual student'
                  : null

                return (
                  <Card
                    key={hw.id}
                    className={cn(
                      'hover:-translate-y-0',
                      isOverdue && 'border-red-300/80 dark:border-red-800/80'
                    )}
                  >
                    <CardHeader className="pb-3">
                      <div className="flex items-start justify-between">
                        <div>
                          <CardTitle className="text-lg">{hw.title}</CardTitle>
                          {hw.batch && (
                            <p className="text-sm text-emerald-600 dark:text-emerald-400 mt-1">
                              {hw.batch.name} - {hw.batch.subject}
                            </p>
                          )}
                          {studentTargetLabel && (
                            <p className="mt-1 inline-flex items-center gap-1 text-xs font-medium text-cyan-700 dark:text-cyan-300">
                              <UserPlus className="h-3 w-3" />
                              Student: {studentTargetLabel}
                            </p>
                          )}
                          <div className="flex flex-wrap gap-2 mt-2">
                            {hw.homework_type === 'write' ? (
                              <span className="inline-flex items-center gap-1 rounded-full bg-blue-100 px-2 py-0.5 text-xs font-medium text-blue-800 dark:bg-blue-900/30 dark:text-blue-300">
                                <FileText className="h-3 w-3" />
                                Write
                              </span>
                            ) : (
                              <span className="inline-flex items-center gap-1 rounded-full bg-indigo-100 px-2 py-0.5 text-xs font-medium text-indigo-800 dark:bg-indigo-900/30 dark:text-indigo-300">
                                <BookOpen className="h-3 w-3" />
                                Study
                              </span>
                            )}
                          </div>
                        </div>
                        <div className="flex gap-1">
                          <Button
                            type="button"
                            variant="ghost"
                            size="icon-sm"
                            onClick={() => openEditModal(hw)}
                            title="Edit homework"
                            aria-label="Edit homework"
                          >
                            <Edit className="h-4 w-4" />
                          </Button>
                          <Button
                            type="button"
                            variant="ghost"
                            size="icon-sm"
                            onClick={() => handleDelete(hw)}
                            className="text-red-600 hover:bg-red-50 dark:text-red-400 dark:hover:bg-red-900/20"
                            title="Delete homework"
                            aria-label="Delete homework"
                          >
                            <Trash2 className="h-4 w-4" />
                          </Button>
                        </div>
                      </div>
                    </CardHeader>
                    <CardContent className="space-y-3">
                      {hw.description && (
                        <p className="text-sm text-muted-foreground line-clamp-2">{hw.description}</p>
                      )}
                      
                      <div className="flex items-center gap-4 text-sm">
                        {hw.due_date && (
                          <span className={`flex items-center gap-1 ${
                            isOverdue 
                              ? 'text-red-600' 
                              : isDueSoon 
                                ? 'text-orange-600' 
                                : isDueToday
                                  ? 'text-blue-600 dark:text-blue-400'
                                  : 'text-muted-foreground'
                          }`}>
                            <Clock className="h-4 w-4" />
                            Due: {new Date(hw.due_date).toLocaleDateString()}
                            {isOverdue && ' (Overdue)'}
                            {isDueToday && ' (Today)'}
                          </span>
                        )}
                        {!hw.due_date && (
                          <span className="inline-flex items-center gap-1 rounded-full bg-muted px-2 py-1 text-xs text-muted-foreground">
                            <Calendar className="h-3 w-3" />
                            No due date
                          </span>
                        )}
                        <span className="flex items-center gap-1 text-muted-foreground">
                          <Users className="h-4 w-4" />
                          {hw.submission_count} submissions
                        </span>
                      </div>

                      {isOverdue && (
                        <div className="flex items-center gap-2 rounded-xl border border-red-300/70 bg-red-50 px-3 py-2 text-sm text-red-700 dark:border-red-900/60 dark:bg-red-950/30 dark:text-red-300">
                          <AlertTriangle className="h-4 w-4" />
                          Overdue assignment. Follow up with students.
                        </div>
                      )}

                      {isDueToday && !isOverdue && (
                        <div className="flex items-center gap-2 rounded-xl border border-blue-300/70 bg-blue-50 px-3 py-2 text-sm text-blue-700 dark:border-blue-900/60 dark:bg-blue-950/30 dark:text-blue-300">
                          <CheckCircle2 className="h-4 w-4" />
                          Due today. Consider sending a reminder.
                        </div>
                      )}

                        <div className="flex flex-wrap gap-2 pt-2">
                        {hw.file_url && (
                          <a
                            href={`/api/tutor/homework/${hw.id}/material`}
                            target="_blank"
                            rel="noopener noreferrer"
                            className="flex items-center gap-1 px-3 py-1.5 text-sm bg-secondary text-secondary-foreground rounded-lg hover:bg-secondary/80"
                          >
                            <FileText className="h-4 w-4" />
                            View File
                          </a>
                        )}
                        <button
                          type="button"
                          onClick={() => void openFollowUp(hw)}
                          className="flex items-center gap-1 px-3 py-1.5 text-sm bg-amber-100 dark:bg-amber-900/30 text-amber-800 dark:text-amber-300 rounded-lg hover:bg-amber-200 dark:hover:bg-amber-900/50"
                        >
                          <BellRing className="h-4 w-4" />
                          Remind
                        </button>
                        <a
                          href={`${basePath}/homework/${hw.id}/submissions`}
                          className="flex items-center gap-1 px-3 py-1.5 text-sm bg-emerald-100 dark:bg-emerald-900/30 text-emerald-700 dark:text-emerald-300 rounded-lg hover:bg-emerald-200 dark:hover:bg-emerald-900/50"
                        >
                          <Eye className="h-4 w-4" />
                          View Submissions
                        </a>
                      </div>
                    </CardContent>
                  </Card>
                )
              })}
            </div>
          )}
        </>
      )}

      <Dialog open={showModal} onOpenChange={setShowModal}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{editingHomework ? 'Edit Homework' : 'Create Homework'}</DialogTitle>
            <DialogDescription>
              Add assignment details and publish to a full batch or one student.
            </DialogDescription>
          </DialogHeader>

          <form onSubmit={handleSubmit} className="space-y-4">
            <div>
              <Label htmlFor="title">Title *</Label>
              <Input
                id="title"
                value={formData.title}
                onChange={(e) => setFormData({ ...formData, title: e.target.value })}
                placeholder="e.g., Chapter 5 Exercises"
                required
              />
            </div>
 
            <div>
              <Label htmlFor="homework_type">Homework Type *</Label>
              <select
                id="homework_type"
                value={formData.homework_type}
                onChange={(e) => setFormData({ ...formData, homework_type: e.target.value as 'study' | 'write' })}
                className="mt-1 h-11 w-full rounded-xl border-2 border-border/50 bg-background px-3 text-sm font-medium"
                required
              >
                <option value="study">Study (No submission needed)</option>
                <option value="write">Write (Student must submit)</option>
              </select>
            </div>

            <div>
              <Label htmlFor="description">Description</Label>
              <textarea
                id="description"
                value={formData.description}
                onChange={(e) => setFormData({ ...formData, description: e.target.value })}
                placeholder="Instructions or details..."
                className="mt-1 w-full resize-none rounded-xl border-2 border-border/50 bg-background px-4 py-3 text-sm"
                rows={4}
              />
            </div>

            <div>
              <Label>Assign To</Label>
              <div className="mt-2 grid grid-cols-2 gap-2 rounded-xl border border-border/60 bg-muted/30 p-1">
                <button
                  type="button"
                  onClick={() => setAssignmentMode('batch')}
                  className={cn(
                    'rounded-lg px-3 py-2 text-sm font-medium transition-colors',
                    assignmentMode === 'batch'
                      ? 'bg-background text-emerald-700 shadow-sm dark:text-emerald-300'
                      : 'text-muted-foreground hover:text-foreground'
                  )}
                >
                  <span className="inline-flex items-center gap-2">
                    <Users className="h-4 w-4" />
                    Batch
                  </span>
                </button>
                <button
                  type="button"
                  onClick={() => setAssignmentMode('individual')}
                  className={cn(
                    'rounded-lg px-3 py-2 text-sm font-medium transition-colors',
                    assignmentMode === 'individual'
                      ? 'bg-background text-cyan-700 shadow-sm dark:text-cyan-300'
                      : 'text-muted-foreground hover:text-foreground'
                  )}
                >
                  <span className="inline-flex items-center gap-2">
                    <UserPlus className="h-4 w-4" />
                    Individual
                  </span>
                </button>
              </div>
            </div>

            <div>
              <Label htmlFor="batch">Batch *</Label>
              <select
                id="batch"
                title="Select batch"
                value={formData.batch_id}
                onChange={(e) => handleBatchSelection(e.target.value)}
                className="mt-1 h-11 w-full rounded-xl border-2 border-border/50 bg-background px-3 text-sm"
                required
              >
                <option value="">Select batch</option>
                {batches.map((batch) => (
                  <option key={batch.id} value={batch.id}>
                    {batch.name} - {batch.subject}
                  </option>
                ))}
              </select>
            </div>

            {assignmentMode === 'individual' && (
              <div>
                <Label htmlFor="student">Student *</Label>
                <select
                  id="student"
                  title="Select student"
                  value={formData.student_id}
                  onChange={(e) => setFormData({ ...formData, student_id: e.target.value })}
                  className="mt-1 h-11 w-full rounded-xl border-2 border-border/50 bg-background px-3 text-sm"
                  required
                >
                  <option value="">Select student</option>
                  {selectedBatchStudents.map((student) => (
                    <option key={student.id} value={student.id}>
                      {student.full_name || student.email}
                    </option>
                  ))}
                </select>
                {formData.batch_id && selectedBatchStudents.length === 0 && (
                  <p className="mt-1 text-xs text-muted-foreground">
                    No active students found in this batch.
                  </p>
                )}
              </div>
            )}

            <div>
              <Label htmlFor="due_date">Due Date</Label>
              <Input
                id="due_date"
                type="date"
                value={formData.due_date}
                onChange={(e) => setFormData({ ...formData, due_date: e.target.value })}
              />
            </div>

            <div>
              <Label htmlFor="file">Attachment (PDF)</Label>
              <Input
                id="file"
                type="file"
                accept=".pdf"
                onChange={(e) => setFormData({ ...formData, file: e.target.files?.[0] || null })}
                className="mt-1"
              />
              {editingHomework?.file_url && !formData.file && (
                <p className="mt-1 text-xs text-muted-foreground">
                  Current file will be kept unless you upload a replacement.
                </p>
              )}
            </div>

            <DialogFooter>
              <Button
                type="button"
                variant="outline"
                onClick={() => setShowModal(false)}
                disabled={uploading}
              >
                Cancel
              </Button>
              <Button type="submit" disabled={uploading}>
                {uploading ? 'Saving...' : editingHomework ? 'Update Homework' : 'Create Homework'}
              </Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>

      <Dialog open={Boolean(followUpHomework)} onOpenChange={(open) => !open && !followUpSending && setFollowUpHomework(null)}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2">
              <BellRing className="h-5 w-5 text-amber-600" />
              Not Submitted — Remind Students
            </DialogTitle>
            <DialogDescription>
              {followUpHomework?.title}
            </DialogDescription>
          </DialogHeader>
          <div className="max-h-64 overflow-y-auto space-y-2 py-2">
            {followUpLoading ? (
              <p className="text-sm text-muted-foreground">Loading pending students...</p>
            ) : followUpPending.length === 0 ? (
              <p className="text-sm font-medium text-emerald-600 dark:text-emerald-400">Everyone has submitted.</p>
            ) : (
              followUpPending.map((student) => (
                <div key={student.id} className="flex items-center justify-between rounded-lg border px-3 py-2 text-sm">
                  <span className="truncate font-medium">{student.full_name || student.email}</span>
                </div>
              ))
            )}
          </div>
          <DialogFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => setFollowUpHomework(null)}
              disabled={followUpSending}
            >
              Close
            </Button>
            {followUpPending.length > 0 && (
              <Button
                type="button"
                onClick={() => void remindAllPending()}
                disabled={followUpSending}
                className="gap-1.5 bg-amber-600 text-white hover:bg-amber-700"
              >
                <BellRing className="h-4 w-4" />
                {followUpSending ? 'Sending...' : `Remind all ${followUpPending.length}`}
              </Button>
            )}
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  )
}
