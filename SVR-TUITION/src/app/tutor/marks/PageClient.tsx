'use client'

import { useState, useEffect, useMemo, useRef } from 'react'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Textarea } from '@/components/ui/textarea'
import { DialogBase } from '@/components/ui/DialogBase'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { sendOrQueueRequest } from '@/lib/offline-queue'
import { uploadFile } from '@/lib/upload-file'
import { toast } from 'sonner'
import { ClipboardCheck, ClipboardPaste, Save, Users, Calendar, Award, Upload, FileImage, FileSpreadsheet, Trash2, Camera, Pencil } from 'lucide-react'
import { Batch, Exam, Profile } from '@/types/database'
import { getTodayIST } from '@/lib/date-utils'
import { marksInputError, parseMarksCsv, parsePastedMarksColumn, parseTypedMarks, readTextFile, type CsvMarkRow } from '@/lib/marks-csv'
import { CsvReviewDialog } from '@/components/tutor/marks/CsvReviewDialog'
import { TotalMarksDialog } from '@/components/tutor/marks/TotalMarksDialog'
import { useConfirm } from '@/components/tutor/confirm/use-confirm'

interface StudentMark {
  student_id: string
  full_name: string | null
  email: string
  score: number | null
  remarks: string
  marksheet_url: string | null
  marksheet_file_name: string | null
  marksheet_photos: Array<{ url: string; name: string }>
}

interface TestPaperSyncRow {
  id: string
  title: string
  description: string | null
  batch_id: string | null
  student_id: string | null
  test_date: string
  test_type: string
}

const LINKED_TEST_PAPER_PREFIX = '[TP:'

function getLinkedTestPaperId(description: string | null | undefined): string | null {
  if (!description) return null

  // Support both [TP:ID] and [linked_test_paper:ID]
  const markerStart = description.includes('[TP:') 
    ? description.indexOf('[TP:') + '[TP:'.length
    : description.includes('[linked_test_paper:')
      ? description.indexOf('[linked_test_paper:') + '[linked_test_paper:'.length
      : -1

  if (markerStart === -1) return null

  const end = description.indexOf(']', markerStart)
  if (end === -1) return null

  const id = description.slice(markerStart, end).trim()
  return id || null
}

function toSafeSegment(value: string): string {
  const sanitized = value.replace(/[^a-zA-Z0-9 _-]/g, ' ').replace(/\s+/g, ' ').trim()
  return sanitized || 'general'
}

const fmtScore = (v: number) => (Number.isInteger(v) ? String(v) : String(v))

type CsvReview = { title: string; subtitle: string; rows: CsvMarkRow[] }

export default function TutorMarksPage() {
  const supabase = createClient()
  const [batches, setBatches] = useState<Batch[]>([])
  const [exams, setExams] = useState<Exam[]>([])
  const [students, setStudents] = useState<StudentMark[]>([])
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [deleting, setDeleting] = useState(false)
  const [uploadingStudentId, setUploadingStudentId] = useState<string | null>(null)
  const [selectedBatch, setSelectedBatch] = useState<string>('all')
  const [selectedExam, setSelectedExam] = useState<string>('')
  const [currentExam, setCurrentExam] = useState<Exam | null>(null)
  const [editingScores, setEditingScores] = useState<Record<string, string>>({})
  const [userId, setUserId] = useState<string | null>(null)
  const [pendingSync, setPendingSync] = useState(false)
  const [syncFailure, setSyncFailure] = useState(false)
  const [lastSavedAt, setLastSavedAt] = useState<string | null>(null)
  // Students whose typed marks are out of range / unparseable; Save stays disabled while any remain.
  const [invalidIds, setInvalidIds] = useState<Set<string>>(new Set())
  const [csvReview, setCsvReview] = useState<CsvReview | null>(null)
  const [pasteOpen, setPasteOpen] = useState(false)
  const [pasteText, setPasteText] = useState('')
  const [totalOpen, setTotalOpen] = useState(false)
  const csvInputRef = useRef<HTMLInputElement | null>(null)
  const { confirm, dialog: confirmDialog } = useConfirm()

  const batchMap = useMemo(() => {
    return new Map(batches.map((batch) => [batch.id, batch]))
  }, [batches])

  useEffect(() => {
    fetchBatches()
  }, [])

  useEffect(() => {
    if (batches.length > 0) {
      fetchExams()
    }
  }, [selectedBatch, batches])

  useEffect(() => {
    if (selectedExam) {
      fetchStudentsAndMarks()
    }
  }, [selectedExam])

  async function fetchBatches() {
    const { data: { user } } = await supabase.auth.getUser()
    if (!user) {
      setLoading(false)
      return
    }

    setUserId(user.id)
    const baseCacheKey = `offline:tutor-marks:base:${user.id}`
    const cachedBase = await readOfflineCache<{
      batches: Batch[]
      selectedBatch?: string
      exams?: Exam[]
      selectedExam?: string
    }>(baseCacheKey)
    if (cachedBase?.batches?.length) {
      setBatches(cachedBase.batches)
      if (cachedBase.selectedBatch && selectedBatch === 'all') {
        setSelectedBatch(cachedBase.selectedBatch)
      }
      if (cachedBase.exams) {
        setExams(cachedBase.exams)
      }
      if (cachedBase.selectedExam && !selectedExam) {
        setSelectedExam(cachedBase.selectedExam)
      }
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) {
        return
      }
    }

    // Fetch tutor's assigned batch IDs
    const { data: batchTutors, error: batchTutorError } = await supabase
      .from('batch_tutors')
      .select('batch_id')
      .eq('tutor_id', user.id)

    if (batchTutorError) {
      toast.error(batchTutorError.message)
      setLoading(false)
      return
    }

    if (batchTutors && batchTutors.length > 0) {
      const batchIds = batchTutors.map((bt: { batch_id: string }) => bt.batch_id)
      
      const { data: batchesData, error: batchesError } = await supabase
        .from('batches')
        .select('*')
        .in('id', batchIds)
        .eq('is_active', true)

      if (batchesError) {
        toast.error(batchesError.message)
        setLoading(false)
        return
      }

      setBatches(batchesData || [])
    }
    
    setLoading(false)
  }

  async function fetchExams() {
    if (batches.length === 0) {
      setExams([])
      setSelectedExam('')
      setStudents([])
      setCurrentExam(null)
      return
    }

    const cacheKey = userId ? `offline:tutor-marks:exams:${userId}:${selectedBatch}` : null
    const baseCacheKey = userId ? `offline:tutor-marks:base:${userId}` : null
    if (cacheKey) {
      const cached = await readOfflineCache<{ exams: Exam[]; selectedExam?: string }>(cacheKey)
      if (cached?.exams?.length) {
        setExams(cached.exams)
        if (cached.selectedExam && !selectedExam) {
          setSelectedExam(cached.selectedExam)
        }
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }
    }

    const batchIds = batches.map((batch) => batch.id)
    const today = getTodayIST()
    const { data: { user } } = await supabase.auth.getUser()

    let examQuery = supabase
      .from('exams')
      .select('*')
      .in('batch_id', batchIds)
      .lte('exam_date', today)
      .order('exam_date', { ascending: false })

    if (selectedBatch !== 'all') {
      examQuery = examQuery.eq('batch_id', selectedBatch)
    }

    const { data: examData, error } = await examQuery

    if (error) {
      toast.error(error.message)
      setExams([])
      setSelectedExam('')
      setStudents([])
      setCurrentExam(null)
      return
    }

    let nextExams = (examData || []) as Exam[]

    let testPaperQuery = supabase
      .from('test_papers')
      .select('id, title, description, batch_id, student_id, test_date, test_type')
      .in('batch_id', batchIds)
      .is('student_id', null)
      .lte('test_date', today)
      .order('test_date', { ascending: false })

    if (selectedBatch !== 'all') {
      testPaperQuery = testPaperQuery.eq('batch_id', selectedBatch)
    }

    const { data: testPaperData, error: testPaperError } = await testPaperQuery

    if (!testPaperError && testPaperData && testPaperData.length > 0) {
      const linkedPaperIds = new Set(
        nextExams
          .map((exam) => getLinkedTestPaperId(exam.description))
          .filter((id): id is string => Boolean(id))
      )

      const examKeySet = new Set(
        nextExams.map((exam) => `${exam.batch_id}::${exam.exam_date}::${exam.name.toLowerCase().trim()}`)
      )

      const missingRows = (testPaperData as TestPaperSyncRow[]).filter((paper) => {
        if (!paper.batch_id) return false
        if (linkedPaperIds.has(paper.id)) return false

        const key = `${paper.batch_id}::${paper.test_date}::${paper.title.toLowerCase().trim()}`
        return !examKeySet.has(key)
      })

      if (missingRows.length > 0) {
        const rowsToInsert = missingRows.map((paper) => {
          const linkedDescription = `${LINKED_TEST_PAPER_PREFIX}${paper.id}] ${paper.description || ''}`.trim()

          return {
            name: paper.title,
            description: linkedDescription,
            batch_id: paper.batch_id,
            category: paper.test_type === 'tuition' ? 'tuition' : 'school',
            exam_date: paper.test_date,
            total_marks: 100,
            created_by: user?.id || null,
          }
        })

        const { error: createExamError } = await supabase
          .from('exams')
          .insert(rowsToInsert)

        if (createExamError) {
          console.error('Failed to sync test papers into exams:', createExamError)
          toast.error('Some tests could not be prepared for marks entry')
        } else {
          let refreshedExamQuery = supabase
            .from('exams')
            .select('*')
            .in('batch_id', batchIds)
            .lte('exam_date', today)
            .order('exam_date', { ascending: false })

          if (selectedBatch !== 'all') {
            refreshedExamQuery = refreshedExamQuery.eq('batch_id', selectedBatch)
          }

          const { data: refreshedExams, error: refreshedExamsError } = await refreshedExamQuery
          if (!refreshedExamsError) {
            nextExams = (refreshedExams || []) as Exam[]
          }
        }
      }
    }

    setExams(nextExams)

    const hasCurrentSelection = nextExams.some((exam) => exam.id === selectedExam)
    if (hasCurrentSelection) {
      if (cacheKey) {
        await writeOfflineCache(cacheKey, { exams: nextExams, selectedExam }, 20 * 60 * 1000)
      }
      if (baseCacheKey) {
        await writeOfflineCache(
          baseCacheKey,
          { batches, selectedBatch, exams: nextExams, selectedExam },
          20 * 60 * 1000
        )
      }
      return
    }

    const nextExamId = nextExams[0]?.id || ''
    setSelectedExam(nextExamId)

    if (!nextExamId) {
      setCurrentExam(null)
    }

    setEditingScores({})
    setStudents([])

    if (cacheKey) {
      await writeOfflineCache(cacheKey, { exams: nextExams, selectedExam: nextExamId }, 20 * 60 * 1000)
    }
    if (baseCacheKey) {
      await writeOfflineCache(
        baseCacheKey,
        { batches, selectedBatch, exams: nextExams, selectedExam: nextExamId },
        20 * 60 * 1000
      )
    }
  }

  async function fetchStudentsAndMarks() {
    setLoading(true)

    // Get exam details
    const exam = exams.find(e => e.id === selectedExam)
    setCurrentExam(exam || null)

    const cacheKey = userId ? `offline:tutor-marks:students:${userId}:${selectedExam}` : null
    if (cacheKey) {
      const cached = await readOfflineCache<{ students: StudentMark[]; exam: Exam | null }>(cacheKey)
      if (cached?.students?.length) {
        setStudents(cached.students)
        if (cached.exam) {
          setCurrentExam(cached.exam)
        }
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }
    }

    if (!exam?.batch_id) {
      setStudents([])
      setLoading(false)
      return
    }

    // Fetch enrolled students
    const { data: enrollments, error: enrollmentsError } = await supabase
      .from('enrollments')
      .select('student_id')
      .eq('batch_id', exam.batch_id)
      .eq('is_active', true)

    if (enrollmentsError) {
      toast.error(enrollmentsError.message)
      setStudents([])
      setLoading(false)
      return
    }

    if (!enrollments || enrollments.length === 0) {
      setStudents([])
      setLoading(false)
      return
    }

    const studentIds = enrollments.map((e: { student_id: string }) => e.student_id)

    // Fetch student profiles
    const { data: profiles, error: profilesError } = await supabase
      .from('profiles')
      .select('*')
      .in('id', studentIds)

    if (profilesError) {
      toast.error(profilesError.message)
      setStudents([])
      setLoading(false)
      return
    }

    // Fetch existing marks
    const { data: existingMarks, error: marksError } = await supabase
      .from('marks')
      .select('student_id, score, remarks, marksheet_url, marksheet_file_name, marksheet_photos')
      .eq('exam_id', selectedExam)

    if (marksError) {
      toast.error(marksError.message)
      setStudents([])
      setLoading(false)
      return
    }

    const marksMap = new Map<
      string,
      { 
        score: number; 
        remarks: string; 
        marksheet_url: string | null; 
        marksheet_file_name: string | null;
        marksheet_photos: Array<{ url: string; name: string }>;
      }
    >(
      (existingMarks || []).map(
        (m: {
          student_id: string
          score: number
          remarks: string | null
          marksheet_url: string | null
          marksheet_file_name: string | null
          marksheet_photos: any
        }) => [
          m.student_id,
          {
            score: m.score,
            remarks: m.remarks || '',
            marksheet_url: m.marksheet_url || null,
            marksheet_file_name: m.marksheet_file_name || null,
            marksheet_photos: Array.isArray(m.marksheet_photos) ? m.marksheet_photos : [],
          },
        ]
      )
    )

    const studentList: StudentMark[] = (profiles || []).map((p: Profile) => ({
      student_id: p.id,
      full_name: p.full_name,
      email: p.email,
      score: marksMap.get(p.id)?.score ?? null,
      remarks: marksMap.get(p.id)?.remarks || '',
      marksheet_url: marksMap.get(p.id)?.marksheet_url || null,
      marksheet_file_name: marksMap.get(p.id)?.marksheet_file_name || null,
      marksheet_photos: marksMap.get(p.id)?.marksheet_photos || [],
    }))

    // Stable alphabetical order (as attendance): "Paste column" fills rows by position.
    studentList.sort((a, b) => (a.full_name || a.email).toLowerCase().localeCompare((b.full_name || b.email).toLowerCase()))
    setStudents(studentList)
    setEditingScores({})
    setInvalidIds(new Set())
    if (exam) {
      (exam as any).initialMarks = existingMarks || []
      setCurrentExam(exam)
    }
    if (cacheKey) {
      await writeOfflineCache(cacheKey, { students: studentList, exam: exam || null }, 15 * 60 * 1000)
    }
    setLoading(false)
  }

  function updateMark(
    studentId: string,
    field: keyof StudentMark,
    value: any
  ) {
    setStudents(prev =>
      prev.map(s =>
        s.student_id === studentId
          ? { ...s, [field]: value }
          : s
      )
    )
  }

  async function uploadMarksheet(student: StudentMark, file: File) {
    if (!currentExam) {
      toast.error('Select an exam first')
      return
    }

    if (!file.type.startsWith('image/')) {
      toast.error('Please upload an image for marksheet')
      return
    }

    const maxBytes = 10 * 1024 * 1024
    if (file.size > maxBytes) {
      toast.error('Marksheet image must be 10MB or smaller')
      return
    }

    const batchName = currentExam.batch_id ? (batchMap.get(currentExam.batch_id)?.name || 'batch') : 'batch'
    const studentName = student.full_name || student.email || student.student_id.slice(0, 8)
    const subPath = `${toSafeSegment(batchName)}/${toSafeSegment(currentExam.name)}/${toSafeSegment(studentName)}`

    setUploadingStudentId(student.student_id)

    try {
      const { url, fileName } = await uploadFile(file, 'marksheet', subPath)

      setStudents((prev) =>
        prev.map((entry) =>
          entry.student_id === student.student_id
            ? {
                ...entry,
                marksheet_photos: [...entry.marksheet_photos, { url, name: fileName || file.name }],
              }
            : entry
        )
      )

      toast.success('Marksheet photo added')
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Failed to upload photo'
      toast.error(message)
    } finally {
      setUploadingStudentId(null)
    }
  }

  const totalMarksOf = (exam: Exam | null) => (!exam || exam.total_marks === 0 ? 100 : exam.total_marks)

  function applyCsv(csvRows: CsvMarkRow[]) {
    const rows = csvRows.filter((r) => r.studentId && r.include && r.score !== null)
    const byId = new Map(rows.map((r) => [r.studentId as string, r.score as number]))
    setStudents((prev) => prev.map((s) => (byId.has(s.student_id) ? { ...s, score: byId.get(s.student_id) as number } : s)))
    setEditingScores({})
    setInvalidIds(new Set())
    setCsvReview(null)
    toast.success(`${rows.length} mark${rows.length === 1 ? '' : 's'} filled in. Review and tap Save Marks.`)
  }

  async function importCsvFile(file: File) {
    if (!currentExam) {
      toast.error('Select an exam first')
      return
    }
    let rows: CsvMarkRow[]
    try {
      const text = await readTextFile(file)
      rows = parseMarksCsv(text, students.map((s) => ({ id: s.student_id, full_name: s.full_name, email: s.email })), totalMarksOf(currentExam))
      if (!rows.length) {
        toast.error('No rows found. Expected columns: name or email, marks')
        return
      }
    } catch (error) {
      toast.error(error instanceof Error && error.message ? error.message : 'Could not read CSV file')
      return
    }
    setCsvReview({ title: 'Review imported marks', subtitle: 'Tap a row to exclude it. Unmatched names are skipped.', rows })
  }

  /** "Paste column": a column of marks copied from a spreadsheet fills the roster top to bottom, after a preview. */
  function applyPastedColumn(text: string) {
    if (!currentExam || !students.length) return
    const cells = parsePastedMarksColumn(text, totalMarksOf(currentExam))
    // Marks have no "absent" state (the API takes a score or nothing), so blank / A / AB cells leave that
    // student untouched; they still consume a row so later values stay aligned.
    const rows: CsvMarkRow[] = []
    for (let i = 0; i < cells.length && i < students.length; i++) {
      if (cells[i].absent) continue
      rows.push({ raw: cells[i].raw, studentId: students[i].student_id, studentName: students[i].full_name || students[i].email, score: cells[i].score, include: cells[i].score !== null })
    }
    const fill = rows.filter((r) => r.include).length
    if (!fill) {
      toast.error('No marks found on the clipboard', { description: 'Copy a column of marks from your spreadsheet, then tap Paste column.' })
      return
    }
    const skipped = cells.slice(0, students.length).filter((c) => c.absent).length
    const extra = cells.length - students.length
    setPasteOpen(false)
    setPasteText('')
    setCsvReview({
      title: `Fill ${fill} student${fill === 1 ? '' : 's'}?`,
      subtitle: ['Filled in roster order. Tap a row to exclude it.', skipped > 0 ? `${skipped} blank/AB cell${skipped === 1 ? '' : 's'} skipped.` : '', extra > 0 ? `${extra} extra value${extra === 1 ? '' : 's'} ignored.` : '']
        .filter(Boolean)
        .join(' '),
      rows,
    })
  }

  async function pasteColumn() {
    if (!currentExam || !students.length) return
    // Browsers that allow reading the clipboard skip the paste box; the rest (and a denied prompt) get a textarea.
    try {
      const text = await navigator.clipboard.readText()
      if (text.trim()) {
        applyPastedColumn(text)
        return
      }
    } catch {
      // fall through to the manual paste box
    }
    setPasteText('')
    setPasteOpen(true)
  }

  /**
   * Exams auto-created from a test paper default to 100 marks (the paper carries no total), which makes
   * every percentage on a 20-mark paper wrong. Let the tutor fix the exam total in place.
   */
  async function saveTotalMarks(next: number) {
    const exam = currentExam
    setTotalOpen(false)
    if (!exam || next <= 0 || next === exam.total_marks) return
    const { error } = await supabase.from('exams').update({ total_marks: next }).eq('id', exam.id)
    if (error) {
      toast.error(error.message || 'Could not update total marks')
      return
    }
    const updated = { ...exam, total_marks: next } as Exam
    setExams((prev) => prev.map((e) => (e.id === exam.id ? { ...e, total_marks: next } : e)))
    setCurrentExam(updated)
    setInvalidIds(new Set(students.filter((s) => marksInputError(editingScores[s.student_id] ?? '', next) !== null).map((s) => s.student_id)))
    toast.success(`Total marks updated to ${next}`)
    // Keep the caches in step, or the next cache paint (Save refetch, reopen) snaps back to the old total.
    if (userId) {
      const studentsKey = `offline:tutor-marks:students:${userId}:${exam.id}`
      const sc = await readOfflineCache<{ students: StudentMark[]; exam: Exam | null }>(studentsKey)
      if (sc) await writeOfflineCache(studentsKey, { ...sc, exam: updated }, 15 * 60 * 1000)
    }
  }

  function removePhoto(studentId: string, url: string) {
    setStudents((prev) =>
      prev.map((entry) =>
        entry.student_id === studentId
          ? {
              ...entry,
              marksheet_photos: entry.marksheet_photos.filter(p => p.url !== url),
            }
          : entry
      )
    )
  }

  function clearMarksheet(studentId: string) {
    setStudents((prev) =>
      prev.map((entry) =>
        entry.student_id === studentId
          ? {
              ...entry,
              marksheet_url: null,
              marksheet_file_name: null,
            }
          : entry
      )
    )
  }

  async function saveMarks() {
    if (!selectedExam) {
      toast.error('Please select an exam')
      return
    }

    if (invalidIds.size > 0) {
      toast.error(`Fix ${invalidIds.size} invalid mark${invalidIds.size === 1 ? '' : 's'} to save`)
      return
    }

    setSaving(true)
    setSyncFailure(false)

    try {
      // Prepare upsert data
      const marksToSave = students
        .filter(s => s.score !== null && s.score !== undefined)
        .map(s => ({
          studentId: s.student_id,
          score: s.score,
          remarks: s.remarks || null,
          marksheetUrl: s.marksheet_url,
          marksheetFileName: s.marksheet_file_name,
          marksheetPhotos: s.marksheet_photos,
        }))

      // Identify student IDs that had marks but now have null score (deleted marks)
      const deletedStudentIds = students
        .filter(s => {
          const hadMark = (currentExam as any)?.initialMarks?.some((m: any) => m.student_id === s.student_id)
          return hadMark && (s.score === null || s.score === undefined)
        })
        .map(s => s.student_id)

      if (marksToSave.length === 0 && deletedStudentIds.length === 0) {
        toast.error('Please enter at least one mark or keep existing ones')
        setSaving(false)
        return
      }

      const { queued, response } = await sendOrQueueRequest(
        '/api/tutor/marks',
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            examId: selectedExam,
            marks: marksToSave,
            deletedStudentIds: deletedStudentIds,
          }),
        },
        { meta: { kind: 'marks-save', clientId: selectedExam } }
      )

      if (queued) {
        setPendingSync(true)
        setSyncFailure(false)
        setLastSavedAt(null)
        toast.info('Marks queued for sync. They will upload when you are back online.')
        return
      }

      const payload = await response?.json().catch(() => ({ error: 'Failed to save marks' }))
      if (!response || !response.ok) {
        throw new Error(payload.error || 'Failed to save marks')
      }

      toast.success('Marks saved successfully')
      setPendingSync(false)
      setSyncFailure(false)
      setLastSavedAt(new Date().toISOString())
      await fetchStudentsAndMarks()
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Failed to save marks'
      console.error('Save error:', error)
      toast.error(message)
      setSyncFailure(true)
    } finally {
      setSaving(false)
    }
  }

  async function deleteExam() {
    if (!selectedExam || !currentExam) return
    
    const isLinkedTest = getLinkedTestPaperId(currentExam.description) || getLinkedTestPaperId(currentExam.name)
    let message = `Are you sure you want to delete this result? All student marks for this test will be permanently removed.`
    
    if (isLinkedTest) {
      message += `\n\nNote: This result is linked to a test paper. If you keep the test paper, this result entry will be automatically recreated next time you view this batch.`
    }

    if (!(await confirm(message, { destructive: true, confirmLabel: 'Delete' }))) return

    setDeleting(true)
    try {
      // If it's a linked test, ask if they want to delete the paper too
      const deleteTestPaper = isLinkedTest
        ? await confirm('Delete the source test paper as well to prevent auto-recreation?', { destructive: true, confirmLabel: 'Delete paper too', cancelLabel: 'Keep paper' })
        : false
      
      const response = await fetch(`/api/tutor/marks?examId=${selectedExam}&deleteTestPaper=${deleteTestPaper}`, {
        method: 'DELETE',
      })

      if (!response.ok) {
        const data = await response.json()
        throw new Error(data.error || 'Failed to delete result')
      }

      toast.success('Result deleted successfully')
      setSelectedExam('')
      setStudents([])
      await fetchExams()
    } catch (error) {
      console.error('Delete error:', error)
      toast.error(error instanceof Error ? error.message : 'Failed to delete')
    } finally {
      setDeleting(false)
    }
  }

  useEffect(() => {
    if (typeof window === 'undefined') return

    const handleQueueFlush = (event: Event) => {
      const detail = (event as CustomEvent).detail as { meta?: { kind?: string; clientId?: string } } | undefined
      if (detail?.meta?.kind !== 'marks-save') return
      if (detail.meta.clientId !== selectedExam) return

      setPendingSync(false)
      setSyncFailure(false)
      setLastSavedAt(new Date().toISOString())
    }

    const handleQueueFailed = (event: Event) => {
      const detail = (event as CustomEvent).detail as { meta?: { kind?: string; clientId?: string } } | undefined
      if (detail?.meta?.kind !== 'marks-save') return
      if (detail.meta.clientId !== selectedExam) return

      setPendingSync(false)
      setSyncFailure(true)
      toast.error('Marks sync failed. Please review and save again.')
    }

    window.addEventListener('offline-queue:flushed', handleQueueFlush)
    window.addEventListener('offline-queue:failed', handleQueueFailed)
    return () => {
      window.removeEventListener('offline-queue:flushed', handleQueueFlush)
      window.removeEventListener('offline-queue:failed', handleQueueFailed)
    }
  }, [selectedExam])

  if (loading && batches.length === 0) {
    return (
      <div className="flex items-center justify-center min-h-[400px]">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-indigo-600 mx-auto"></div>
      </div>
    )
  }

  return (
    <div className="space-y-6">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-amber-50 via-white to-cyan-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-cyan-500/10 blur-3xl" />
        <div className="absolute -left-8 -bottom-8 h-32 w-32 rounded-full bg-amber-500/10 blur-3xl" />
        <div className="relative">
          <div className="mb-3 inline-flex items-center gap-2 rounded-full border border-slate-200 bg-white/80 px-3 py-1 text-xs font-semibold tracking-wide text-slate-600 dark:border-slate-700 dark:bg-slate-900/70 dark:text-slate-300">
            <Award className="h-3.5 w-3.5" />
            Results Desk
          </div>
          <h1 className="text-3xl font-semibold tracking-tight text-slate-900 dark:text-slate-100 lg:text-4xl">Previous Tests & Results</h1>
          <p className="mt-2 text-sm text-slate-600 dark:text-slate-300 lg:text-base">
            Open any completed test, enter marks and remarks, and optionally upload marksheet photos per student.
          </p>
        </div>
      </section>

      {batches.length === 0 ? (
        <Card>
          <CardContent className="text-center py-12">
            <ClipboardCheck className="h-12 w-12 mx-auto mb-4 text-gray-400" />
            <p className="text-gray-500">No batches assigned yet</p>
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-6">
          {/* Selection Controls */}
          <Card>
            <CardContent className="pt-6">
              <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                <div>
                  <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-2">
                    Filter Batch
                  </label>
                  <select
                    value={selectedBatch}
                    onChange={(e) => setSelectedBatch(e.target.value)}
                    className="w-full px-3 py-2 border border-gray-300 dark:border-gray-700 rounded-lg bg-white dark:bg-gray-800"
                  >
                    <option value="all">All Assigned Batches</option>
                    {batches.map(batch => (
                      <option key={batch.id} value={batch.id}>
                        {batch.name} - {batch.subject}
                      </option>
                    ))}
                  </select>
                </div>
                  <div className="flex items-end gap-2">
                    <div className="flex-1">
                      <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-2">
                        Select Previous Test
                      </label>
                      <select
                        value={selectedExam}
                        onChange={(e) => setSelectedExam(e.target.value)}
                        className="w-full px-3 py-2 border border-gray-300 dark:border-gray-700 rounded-lg bg-white dark:bg-gray-800"
                        disabled={exams.length === 0 || deleting}
                      >
                        <option value="">Select an exam</option>
                        {exams.map(exam => (
                          <option key={exam.id} value={exam.id}>
                            {exam.name} ({new Date(exam.exam_date).toLocaleDateString()})
                            {exam.batch_id ? ` - ${batchMap.get(exam.batch_id)?.name || 'Batch'}` : ''}
                          </option>
                        ))}
                      </select>
                    </div>
                    {selectedExam && (
                      <Button 
                        variant="outline" 
                        className="text-red-600 border-red-200 hover:bg-red-50 hover:text-red-700 dark:border-red-900/30 dark:hover:bg-red-900/20"
                        onClick={deleteExam}
                        disabled={deleting || saving}
                        title="Delete this result"
                      >
                        <Trash2 className="h-4 w-4" />
                      </Button>
                    )}
                  </div>
              </div>
              {exams.length === 0 && (
                <p className="mt-3 text-sm text-gray-500">No completed tests found for the selected filter.</p>
              )}
            </CardContent>
          </Card>

          {/* Marks Entry */}
          {selectedExam && (
            <Card>
              <CardHeader className="flex flex-row items-center justify-between">
                <div>
                  <CardTitle className="flex items-center gap-2">
                    <Award className="h-5 w-5" />
                    {currentExam?.name}
                  </CardTitle>
                  <div className="flex items-center gap-4 mt-2 text-sm text-gray-500">
                    <span className="flex items-center gap-1">
                      <Calendar className="h-4 w-4" />
                      {currentExam && new Date(currentExam.exam_date).toLocaleDateString()}
                    </span>
                    <button type="button" onClick={() => setTotalOpen(true)} className="inline-flex items-center gap-1 rounded-md underline-offset-2 hover:text-foreground hover:underline" aria-label="Edit total marks">
                      <Award className="h-4 w-4" />
                      Total Marks: {currentExam?.total_marks} (edit)
                      <Pencil className="h-3 w-3" />
                    </button>
                    <span className="flex items-center gap-1">
                      <Users className="h-4 w-4" />
                      {students.length} students
                    </span>
                  </div>
                </div>
                <div className="flex flex-col items-end gap-1">
                  <div className="flex flex-wrap justify-end gap-2">
                    <Button variant="outline" onClick={() => csvInputRef.current?.click()} disabled={saving || students.length === 0}>
                      <FileSpreadsheet className="h-4 w-4" />
                      Import CSV
                    </Button>
                    <input
                      ref={csvInputRef}
                      type="file"
                      accept=".csv,.txt,.tsv,text/csv,text/plain"
                      className="hidden"
                      aria-label="Import marks CSV"
                      onChange={(event) => {
                        const file = event.target.files?.[0]
                        if (file) void importCsvFile(file)
                        event.target.value = ''
                      }}
                    />
                    <Button variant="outline" onClick={pasteColumn} disabled={saving || students.length === 0}>
                      <ClipboardPaste className="h-4 w-4" />
                      Paste column
                    </Button>
                    <Button onClick={saveMarks} disabled={saving || loading || students.length === 0 || invalidIds.size > 0 || (pendingSync && !syncFailure)}>
                      <Save className="h-4 w-4" />
                      {saving ? 'Saving...' : syncFailure ? 'Retry Save' : pendingSync ? 'Queued' : 'Save Marks'}
                    </Button>
                  </div>
                  {students.length > 0 && (() => {
                    const entered = students.filter((s) => s.score !== null && s.score !== undefined).length
                    return (
                      <div className="flex w-full max-w-xs items-center gap-2">
                        <div className="h-1 flex-1 overflow-hidden rounded-full bg-muted">
                          <div className={`h-full rounded-full ${entered === students.length ? 'bg-green-500' : 'bg-primary'}`} style={{ width: `${(entered / students.length) * 100}%` }} />
                        </div>
                        <span className="text-xs text-muted-foreground tabular-nums">{entered} / {students.length} entered</span>
                      </div>
                    )
                  })()}
                  {invalidIds.size > 0 && (
                    <span className="text-xs text-red-600 dark:text-red-400">Fix {invalidIds.size} invalid mark{invalidIds.size === 1 ? '' : 's'} to save</span>
                  )}
                  {pendingSync && !syncFailure && (
                    <span className="text-xs text-amber-600 dark:text-amber-400">Queued for sync</span>
                  )}
                  {syncFailure && (
                    <span className="text-xs text-red-600 dark:text-red-400">Sync failed. Review and save again.</span>
                  )}
                  {!pendingSync && !syncFailure && lastSavedAt && (
                    <span className="text-xs text-gray-500 dark:text-gray-400">
                      Saved {new Date(lastSavedAt).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' })}
                    </span>
                  )}
                </div>
              </CardHeader>
              <CardContent>
                {loading ? (
                  <div className="text-center py-8">
                    <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-indigo-600 mx-auto"></div>
                  </div>
                ) : students.length === 0 ? (
                  <div className="text-center py-8 text-gray-500">
                    <Users className="h-12 w-12 mx-auto mb-4 text-gray-400" />
                    <p>No students enrolled in this batch</p>
                  </div>
                ) : (
                  <div
                    className="overflow-x-auto"
                    style={{ contentVisibility: 'auto', containIntrinsicSize: '1px 700px' }}
                  >
                    <table className="w-full min-w-[920px]">
                      <thead>
                        <tr className="border-b border-gray-200 dark:border-gray-700">
                          <th className="text-left py-3 px-4 font-medium text-gray-500">Student</th>
                          <th className="text-left py-3 px-4 font-medium text-gray-500 w-32">
                            Marks (/{currentExam?.total_marks})
                          </th>
                          <th className="text-left py-3 px-4 font-medium text-gray-500">Remarks</th>
                          <th className="text-left py-3 px-4 font-medium text-gray-500 w-72">Marksheet (Optional)</th>
                        </tr>
                      </thead>
                      <tbody>
                        {students.map(student => {
                          const total = totalMarksOf(currentExam)
                          const percentage = student.score !== null && currentExam
                            ? ((student.score / total) * 100).toFixed(1)
                            : null
                          const isPassing = percentage !== null && parseFloat(percentage) >= 40
                          const isUploading = uploadingStudentId === student.student_id

                          return (
                            <tr key={student.student_id} className="border-b border-gray-100 dark:border-gray-800">
                              <td className="py-3 px-4">
                                <div>
                                  <p className="font-medium text-gray-900 dark:text-white">
                                    {student.full_name || 'N/A'}
                                  </p>
                                  <p className="text-sm text-gray-500">{student.email}</p>
                                </div>
                              </td>
                              <td className="py-3 px-4">
                                <div className="flex items-center gap-2">
                                  <Input
                                    type="text"
                                    inputMode="numeric"
                                    aria-label={`Marks for ${student.full_name || student.email}`}
                                    aria-invalid={invalidIds.has(student.student_id) || undefined}
                                    value={editingScores[student.student_id] ?? (student.score ?? '')}
                                    onChange={(e) => {
                                      const val = e.target.value
                                      setEditingScores(prev => ({ ...prev, [student.student_id]: val }))
                                      const bad = marksInputError(val, total) !== null
                                      setInvalidIds((prev) => {
                                        if (bad === prev.has(student.student_id)) return prev
                                        const next = new Set(prev)
                                        if (bad) next.add(student.student_id)
                                        else next.delete(student.student_id)
                                        return next
                                      })
                                      // Live percentage for a valid value; invalid text keeps the old score until fixed.
                                      if (!bad) updateMark(student.student_id, 'score', parseTypedMarks(val, total))
                                    }}
                                    onBlur={() => {
                                      const raw = editingScores[student.student_id]
                                      if (raw === undefined) return
                                      const parsed = parseTypedMarks(raw, total)
                                      // Invalid: keep the text and its inline error; Save stays disabled until the tutor fixes it.
                                      if (parsed === null && raw.trim()) return
                                      updateMark(student.student_id, 'score', parsed)
                                      // Normalise to the raw mark ("46/60" on a 60-mark exam → "46") so the field shows what is stored.
                                      setEditingScores(prev => ({ ...prev, [student.student_id]: parsed === null ? '' : fmtScore(parsed) }))
                                    }}
                                    onKeyDown={(e) => {
                                      if (e.key === 'Enter') {
                                        e.preventDefault()
                                        // Keyboard "next": jump to the next student's marks field.
                                        const inputs = Array.from(document.querySelectorAll<HTMLInputElement>('input[data-marks-field]'))
                                        const i = inputs.indexOf(e.currentTarget)
                                        if (i >= 0 && i + 1 < inputs.length) inputs[i + 1].focus()
                                        else e.currentTarget.blur()
                                      }
                                    }}
                                    data-marks-field=""
                                    className="w-24"
                                    placeholder="-"
                                  />
                                  {percentage !== null && (
                                    <span className={`text-sm font-medium ${
                                      isPassing ? 'text-green-600' : 'text-red-600'
                                    }`}>
                                      {percentage}%
                                    </span>
                                  )}
                                </div>
                                {(() => {
                                  const err = marksInputError(editingScores[student.student_id] ?? '', total)
                                  return err ? <p className="mt-1 text-xs text-red-600 dark:text-red-400">{err}</p> : null
                                })()}
                              </td>
                              <td className="py-3 px-4">
                                <Input
                                  value={student.remarks}
                                  onChange={(e) => updateMark(student.student_id, 'remarks', e.target.value)}
                                  placeholder="Optional remarks"
                                  className="w-full"
                                />
                              </td>
                              <td className="py-3 px-4">
                                <div className="space-y-3">
                                  {student.marksheet_photos.length > 0 ? (
                                    <div className="flex flex-wrap gap-2">
                                      {student.marksheet_photos.map((photo, idx) => (
                                        <div 
                                          key={photo.url} 
                                          className="group relative flex flex-col items-center justify-center rounded-lg border border-slate-200 bg-slate-50 p-2 dark:border-slate-800 dark:bg-slate-900"
                                        >
                                          <a
                                            href={photo.url}
                                            target="_blank"
                                            rel="noopener noreferrer"
                                            className="inline-flex items-center gap-1 text-xs text-indigo-600 hover:text-indigo-700 font-medium"
                                          >
                                            <FileImage className="h-3.5 w-3.5" />
                                            Photo {idx + 1}
                                          </a>
                                          <button
                                            type="button"
                                            onClick={() => removePhoto(student.student_id, photo.url)}
                                            className="absolute -right-2 -top-2 flex h-5 w-5 items-center justify-center rounded-full bg-red-500 text-white shadow-sm hover:bg-red-600 focus:outline-none"
                                            title="Remove Photo"
                                          >
                                            <span className="text-[10px] font-bold">×</span>
                                          </button>
                                        </div>
                                      ))}
                                    </div>
                                  ) : (
                                    <p className="text-xs text-gray-500 italic">No marksheet uploaded</p>
                                  )}

                                  <div className="flex items-center gap-2 pt-1">
                                    <label className="inline-flex items-center gap-2 rounded-md border border-slate-300 px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 cursor-pointer dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800 transition-colors">
                                      <Upload className="h-3.5 w-3.5" />
                                      {isUploading
                                        ? 'Uploading...'
                                        : student.marksheet_photos.length > 0
                                          ? 'Add Another Photo'
                                          : 'Upload Photo'}
                                      <input
                                        type="file"
                                        accept="image/*"
                                        className="hidden"
                                        disabled={isUploading || saving}
                                        onChange={(event) => {
                                          const file = event.target.files?.[0]
                                          if (file) {
                                            void uploadMarksheet(student, file)
                                          }
                                          event.target.value = ''
                                        }}
                                      />
                                    </label>
                                    <label className="inline-flex items-center gap-2 rounded-md border border-slate-300 px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50 cursor-pointer dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800 transition-colors">
                                      <Camera className="h-3.5 w-3.5" />
                                      Camera
                                      <input
                                        type="file"
                                        accept="image/*"
                                        capture="environment"
                                        className="hidden"
                                        disabled={isUploading || saving}
                                        onChange={(event) => {
                                          const file = event.target.files?.[0]
                                          if (file) {
                                            void uploadMarksheet(student, file)
                                          }
                                          event.target.value = ''
                                        }}
                                      />
                                    </label>
                                  </div>
                                </div>
                              </td>
                            </tr>
                          )
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </CardContent>
            </Card>
          )}
        </div>
      )}

      <CsvReviewDialog
        open={!!csvReview}
        title={csvReview?.title ?? ''}
        subtitle={csvReview?.subtitle ?? ''}
        rows={csvReview?.rows ?? []}
        onCancel={() => setCsvReview(null)}
        onApply={applyCsv}
      />
      <DialogBase open={pasteOpen} onOpenChange={(o) => { if (!o) setPasteOpen(false) }} title="Paste column" description="Paste a column of marks copied from your spreadsheet (one per line, in roster order)." size="sm">
        <div className="space-y-3">
          <Textarea value={pasteText} onChange={(e) => setPasteText(e.target.value)} placeholder={'45\n38\nAB\n46'} className="min-h-[160px] font-mono" autoFocus />
          <Button type="button" className="w-full" disabled={!pasteText.trim()} onClick={() => applyPastedColumn(pasteText)}>
            <ClipboardPaste className="h-4 w-4" />
            Preview
          </Button>
        </div>
      </DialogBase>
      <TotalMarksDialog open={totalOpen} examName={currentExam?.name ?? ''} initial={currentExam?.total_marks ?? 100} onCancel={() => setTotalOpen(false)} onSave={saveTotalMarks} />
      {confirmDialog}
    </div>
  )
}
