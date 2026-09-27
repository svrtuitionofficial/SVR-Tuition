import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { Award, Calendar, ClipboardCheck, FileDown, FileImage, FileSpreadsheet, Save, Trash2, Upload, Users, X } from 'lucide-react-native'
import { Button, Card, EmptyState, IconButton, Input, LoadingState, Screen, Select, Sheet, Text, useToast, ShowMore } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { isOnlineNow } from '../../hooks/useOnline'
import { supabase } from '../../lib/supabase'
import { api } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { openExternal } from '../../lib/files'
import { pickDocument, pickImage, uploadFile } from '../../lib/upload'
import { parseMarksCsv, readTextFile, type CsvMarkRow } from '../../lib/marks-csv'
import { onQueueEvent, sendOrQueue } from '../../lib/offline-queue'
import { storage, KEYS } from '../../lib/storage'
import { parseScoreExpression } from '../../lib/marks'
import { getDaysAgoIST, getTodayIST } from '../../lib/date-utils'
import { shareReportCards, type ReportCardMeta, type ReportCardStudent } from '../../lib/report-card'
import type { TutorTabProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Batch, Exam, Profile } from '../../types/database'
import { useWindowed } from '../../hooks/useWindowed'

type Photo = { url: string; name: string }
type StudentMark = { student_id: string; full_name: string | null; email: string; score: number | null; remarks: string; marksheet_url: string | null; marksheet_file_name: string | null; marksheet_photos: Photo[] }
type TestPaperSyncRow = { id: string; title: string; description: string | null; batch_id: string | null; student_id: string | null; test_date: string; test_type: string }

const LINKED_TEST_PAPER_PREFIX = '[TP:'
const TTL = 20 * 60 * 1000

function getLinkedTestPaperId(text: string | null | undefined): string | null {
  if (!text) return null
  const markerStart = text.includes('[TP:') ? text.indexOf('[TP:') + 4 : text.includes('[linked_test_paper:') ? text.indexOf('[linked_test_paper:') + 19 : -1
  if (markerStart === -1) return null
  const end = text.indexOf(']', markerStart)
  if (end === -1) return null
  return text.slice(markerStart, end).trim() || null
}

function toSafeSegment(value: string): string {
  return value.replace(/[^a-zA-Z0-9 _-]/g, ' ').replace(/\s+/g, ' ').trim() || 'general'
}

async function readCache<T>(key: string): Promise<T | null> {
  const c = await storage.getJSON<{ at: number; value: T } | null>(KEYS.cachePrefix + key, null)
  return c && Date.now() - c.at < TTL ? c.value : null
}
const writeCache = (key: string, value: unknown) => storage.setJSON(KEYS.cachePrefix + key, { at: Date.now(), value })

export default function MarksScreen(_props: TutorTabProps<'TutorMarks'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const userId = profile!.id

  const [batches, setBatches] = useState<Batch[]>([])
  const [exams, setExams] = useState<Exam[]>([])
  const [students, setStudents] = useState<StudentMark[]>([])
  const studentRows = useWindowed(students)
  const [initialMarkIds, setInitialMarkIds] = useState<Set<string>>(new Set())
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [saving, setSaving] = useState(false)
  const [deleting, setDeleting] = useState(false)
  const [uploadingStudentId, setUploadingStudentId] = useState<string | null>(null)
  const [selectedBatch, setSelectedBatch] = useState('all')
  const [selectedExam, setSelectedExam] = useState('')
  const [currentExam, setCurrentExam] = useState<Exam | null>(null)
  const [editingScores, setEditingScores] = useState<Record<string, string>>({})
  const [pendingSync, setPendingSync] = useState(false)
  const [csvRows, setCsvRows] = useState<CsvMarkRow[] | null>(null)
  const [syncFailure, setSyncFailure] = useState(false)
  const [lastSavedAt, setLastSavedAt] = useState<string | null>(null)
  const [reportCards, setReportCards] = useState<{ meta: ReportCardMeta; students: (ReportCardStudent & { id: string })[] } | null>(null)
  const [buildingReports, setBuildingReports] = useState(false)
  const [sharingId, setSharingId] = useState<string | null>(null)
  const selectedExamRef = useRef(selectedExam)
  selectedExamRef.current = selectedExam

  const batchMap = useMemo(() => new Map(batches.map((b) => [b.id, b])), [batches])

  const fetchBatches = useCallback(async () => {
    const cachedBase = await readCache<{ batches: Batch[]; selectedBatch?: string; exams?: Exam[]; selectedExam?: string }>(`tutor-marks:base:${userId}`)
    if (cachedBase?.batches?.length) {
      setBatches(cachedBase.batches)
      if (cachedBase.selectedBatch) setSelectedBatch((cur) => (cur === 'all' ? cachedBase.selectedBatch! : cur))
      if (cachedBase.exams) setExams(cachedBase.exams)
      if (cachedBase.selectedExam) setSelectedExam((cur) => cur || cachedBase.selectedExam!)
      setLoading(false)
      if (!(await isOnlineNow())) return
    }
    const { data: batchTutors, error: btErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', userId)
    if (btErr) { toast.error(btErr.message); setLoading(false); return }
    if (batchTutors?.length) {
      const { data, error } = await supabase.from('batches').select('*').in('id', batchTutors.map((bt) => bt.batch_id)).eq('is_active', true)
      if (error) { toast.error(error.message); setLoading(false); return }
      setBatches((data || []) as Batch[])
    }
    setLoading(false)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [userId])

  const queryExams = useCallback((batchIds: string[], today: string) => {
    let q = supabase.from('exams').select('*').in('batch_id', batchIds).lte('exam_date', today).order('exam_date', { ascending: false })
    if (selectedBatch !== 'all') q = q.eq('batch_id', selectedBatch)
    return q
  }, [selectedBatch])

  const fetchExams = useCallback(async () => {
    if (batches.length === 0) { setExams([]); setSelectedExam(''); setStudents([]); setCurrentExam(null); return }
    const cacheKey = `tutor-marks:exams:${userId}:${selectedBatch}`
    const baseCacheKey = `tutor-marks:base:${userId}`
    const cached = await readCache<{ exams: Exam[]; selectedExam?: string }>(cacheKey)
    if (cached?.exams?.length) {
      setExams(cached.exams)
      if (cached.selectedExam) setSelectedExam((cur) => cur || cached.selectedExam!)
      if (!(await isOnlineNow())) return
    }
    const batchIds = batches.map((b) => b.id)
    const today = getTodayIST()
    const { data: examData, error } = await queryExams(batchIds, today)
    if (error) { toast.error(error.message); setExams([]); setSelectedExam(''); setStudents([]); setCurrentExam(null); return }
    let nextExams = (examData || []) as Exam[]

    let tpQuery = supabase.from('test_papers').select('id, title, description, batch_id, student_id, test_date, test_type').in('batch_id', batchIds).is('student_id', null).lte('test_date', today).order('test_date', { ascending: false })
    if (selectedBatch !== 'all') tpQuery = tpQuery.eq('batch_id', selectedBatch)
    const { data: testPaperData, error: tpErr } = await tpQuery
    if (!tpErr && testPaperData?.length) {
      const linkedPaperIds = new Set(nextExams.map((e) => getLinkedTestPaperId(e.description)).filter((id): id is string => Boolean(id)))
      const examKeySet = new Set(nextExams.map((e) => `${e.batch_id}::${e.exam_date}::${e.name.toLowerCase().trim()}`))
      const missing = (testPaperData as TestPaperSyncRow[]).filter((p) => p.batch_id && !linkedPaperIds.has(p.id) && !examKeySet.has(`${p.batch_id}::${p.test_date}::${p.title.toLowerCase().trim()}`))
      if (missing.length > 0) {
        const { error: createErr } = await supabase.from('exams').insert(missing.map((p) => ({
          name: p.title,
          description: `${LINKED_TEST_PAPER_PREFIX}${p.id}] ${p.description || ''}`.trim(),
          batch_id: p.batch_id as string,
          category: p.test_type === 'tuition' ? 'tuition' : 'school',
          exam_date: p.test_date,
          total_marks: 100,
          created_by: userId,
        })))
        if (createErr) {
          console.error('Failed to sync test papers into exams:', createErr)
          toast.error('Some tests could not be prepared for marks entry')
        } else {
          const { data: refreshed, error: rErr } = await queryExams(batchIds, today)
          if (!rErr) nextExams = (refreshed || []) as Exam[]
        }
      }
    }
    setExams(nextExams)
    const current = selectedExamRef.current
    if (nextExams.some((e) => e.id === current)) {
      await writeCache(cacheKey, { exams: nextExams, selectedExam: current })
      await writeCache(baseCacheKey, { batches, selectedBatch, exams: nextExams, selectedExam: current })
      return
    }
    const nextExamId = nextExams[0]?.id || ''
    setSelectedExam(nextExamId)
    if (!nextExamId) setCurrentExam(null)
    setEditingScores({})
    setStudents([])
    await writeCache(cacheKey, { exams: nextExams, selectedExam: nextExamId })
    await writeCache(baseCacheKey, { batches, selectedBatch, exams: nextExams, selectedExam: nextExamId })
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [batches, selectedBatch, userId, queryExams])

  const fetchStudentsAndMarks = useCallback(async () => {
    setLoading(true)
    const exam = exams.find((e) => e.id === selectedExam) || null
    setCurrentExam(exam)
    const cacheKey = `tutor-marks:students:${userId}:${selectedExam}`
    const cached = await readCache<{ students: StudentMark[]; exam: Exam | null; initialMarkIds: string[] }>(cacheKey)
    if (cached?.students?.length) {
      setStudents(cached.students)
      setInitialMarkIds(new Set(cached.initialMarkIds || []))
      if (cached.exam) setCurrentExam(cached.exam)
      setLoading(false)
      if (!(await isOnlineNow())) return
    }
    if (!exam?.batch_id) { setStudents([]); setLoading(false); return }
    const { data: enrollments, error: eErr } = await supabase.from('enrollments').select('student_id').eq('batch_id', exam.batch_id).eq('is_active', true)
    if (eErr) { toast.error(eErr.message); setStudents([]); setLoading(false); return }
    if (!enrollments?.length) { setStudents([]); setLoading(false); return }
    const { data: profiles, error: pErr } = await supabase.from('profiles').select('*').in('id', enrollments.map((e) => e.student_id))
    if (pErr) { toast.error(pErr.message); setStudents([]); setLoading(false); return }
    const { data: existingMarks, error: mErr } = await supabase.from('marks').select('student_id, score, remarks, marksheet_url, marksheet_file_name, marksheet_photos').eq('exam_id', selectedExam)
    if (mErr) { toast.error(mErr.message); setStudents([]); setLoading(false); return }
    const marksMap = new Map((existingMarks || []).map((m) => [m.student_id, { score: m.score, remarks: m.remarks || '', marksheet_url: m.marksheet_url || null, marksheet_file_name: m.marksheet_file_name || null, marksheet_photos: (Array.isArray(m.marksheet_photos) ? m.marksheet_photos : []) as Photo[] }]))
    const list: StudentMark[] = ((profiles || []) as Profile[]).map((p) => ({
      student_id: p.id, full_name: p.full_name, email: p.email,
      score: marksMap.get(p.id)?.score ?? null, remarks: marksMap.get(p.id)?.remarks || '',
      marksheet_url: marksMap.get(p.id)?.marksheet_url || null, marksheet_file_name: marksMap.get(p.id)?.marksheet_file_name || null,
      marksheet_photos: marksMap.get(p.id)?.marksheet_photos || [],
    }))
    const ids = (existingMarks || []).map((m) => m.student_id)
    setStudents(list)
    setInitialMarkIds(new Set(ids))
    setEditingScores({})
    await writeCache(cacheKey, { students: list, exam, initialMarkIds: ids })
    setLoading(false)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [exams, selectedExam, userId])

  useEffect(() => { fetchBatches() }, [fetchBatches])
  useEffect(() => { if (batches.length > 0) fetchExams() }, [selectedBatch, batches, fetchExams])
  useEffect(() => { if (selectedExam) fetchStudentsAndMarks() }, [selectedExam, fetchStudentsAndMarks])

  const updateMark = <K extends keyof StudentMark>(studentId: string, field: K, value: StudentMark[K]) =>
    setStudents((prev) => prev.map((s) => (s.student_id === studentId ? { ...s, [field]: value } : s)))

  const uploadMarksheet = async (student: StudentMark, source: 'camera' | 'library') => {
    if (!currentExam) { toast.error('Select an exam first'); return }
    const file = await pickImage(source)
    if (!file) return
    if (!(file.mimeType || '').startsWith('image/')) { toast.error('Please upload an image for marksheet'); return }
    if ((file.size ?? 0) > 10 * 1024 * 1024) { toast.error('Marksheet image must be 10MB or smaller'); return }
    const batchName = currentExam.batch_id ? batchMap.get(currentExam.batch_id)?.name || 'batch' : 'batch'
    const studentName = student.full_name || student.email || student.student_id.slice(0, 8)
    setUploadingStudentId(student.student_id)
    try {
      const { url, fileName } = await uploadFile(file, 'marksheet', `${toSafeSegment(batchName)}/${toSafeSegment(currentExam.name)}/${toSafeSegment(studentName)}`)
      setStudents((prev) => prev.map((e) => (e.student_id === student.student_id ? { ...e, marksheet_photos: [...e.marksheet_photos, { url, name: fileName || file.name }] } : e)))
      toast.success('Marksheet photo added')
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Failed to upload photo')
    } finally {
      setUploadingStudentId(null)
    }
  }

  const importCsv = async () => {
    if (!currentExam) { toast.error('Select an exam first'); return }
    const file = await pickDocument()
    if (!file) return
    try {
      const text = await readTextFile(file.uri)
      const rows = parseMarksCsv(text, students.map((s) => ({ id: s.student_id, full_name: s.full_name, email: s.email })), currentExam.total_marks || 100)
      if (rows.length === 0) { toast.error('No rows found. Expected columns: name or email, marks'); return }
      setCsvRows(rows)
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Could not read CSV file')
    }
  }

  const applyCsv = () => {
    const rows = (csvRows || []).filter((r) => r.studentId && r.include && r.score !== null)
    setStudents((prev) => prev.map((s) => { const r = rows.find((x) => x.studentId === s.student_id); return r ? { ...s, score: r.score } : s }))
    setEditingScores({})
    setCsvRows(null)
    toast.success(`${rows.length} mark${rows.length === 1 ? '' : 's'} filled in. Review and tap Save Marks.`)
  }

  const removePhoto = (studentId: string, url: string) => setStudents((prev) => prev.map((e) => (e.student_id === studentId ? { ...e, marksheet_photos: e.marksheet_photos.filter((p) => p.url !== url) } : e)))

  const saveMarks = async () => {
    if (!selectedExam) { toast.error('Please select an exam'); return }
    setSaving(true)
    setSyncFailure(false)
    try {
      const marksToSave = students.filter((s) => s.score !== null && s.score !== undefined).map((s) => ({ studentId: s.student_id, score: s.score, remarks: s.remarks || null, marksheetUrl: s.marksheet_url, marksheetFileName: s.marksheet_file_name, marksheetPhotos: s.marksheet_photos }))
      const deletedStudentIds = students.filter((s) => initialMarkIds.has(s.student_id) && (s.score === null || s.score === undefined)).map((s) => s.student_id)
      if (marksToSave.length === 0 && deletedStudentIds.length === 0) { toast.error('Please enter at least one mark or keep existing ones'); return }
      const { queued } = await sendOrQueue('/api/tutor/marks', { examId: selectedExam, marks: marksToSave, deletedStudentIds }, { kind: 'marks-save', clientId: selectedExam, label: `Exam Marks: ${currentExam?.name ?? 'exam'} · ${marksToSave.length} student score${marksToSave.length === 1 ? '' : 's'}` })
      if (queued) {
        setPendingSync(true); setSyncFailure(false); setLastSavedAt(null)
        toast.info('Marks queued for sync. They will upload when you are back online.')
        return
      }
      toast.success('Marks saved successfully')
      setPendingSync(false); setSyncFailure(false); setLastSavedAt(new Date().toISOString())
      await fetchStudentsAndMarks()
    } catch (error) {
      console.error('Save error:', error)
      toast.error(error instanceof Error ? error.message : 'Failed to save marks')
      setSyncFailure(true)
    } finally {
      setSaving(false)
    }
  }

  // Report cards: selected exam (live, incl. unsaved edits + remarks) + last 6 batch exams, rank, 90-day attendance.
  const buildReportCards = async () => {
    if (!currentExam?.batch_id || students.length === 0) return
    setBuildingReports(true)
    try {
      const ids = students.map((s) => s.student_id)
      const [{ data: batchExams, error: exErr }, { data: att, error: attErr }] = await Promise.all([
        supabase.from('exams').select('id, name, exam_date, total_marks').eq('batch_id', currentExam.batch_id).lte('exam_date', getTodayIST()).order('exam_date', { ascending: false }).limit(8),
        supabase.from('attendance').select('student_id, status').eq('batch_id', currentExam.batch_id).gte('date', getDaysAgoIST(90)).in('student_id', ids),
      ])
      if (exErr || attErr) throw exErr || attErr
      const others = (batchExams || []).filter((e) => e.id !== currentExam.id).slice(0, 6)
      const { data: otherMarks, error: mErr } = others.length
        ? await supabase.from('marks').select('exam_id, student_id, score').in('exam_id', others.map((e) => e.id)).in('student_id', ids)
        : { data: [] as { exam_id: string; student_id: string; score: number }[], error: null }
      if (mErr) throw mErr
      const markOf = new Map((otherMarks || []).map((m) => [`${m.exam_id}:${m.student_id}`, m.score]))
      const scored = students.filter((s) => s.score !== null).map((s) => s.score as number)
      const fmt = (d: string) => new Date(`${d.slice(0, 10)}T12:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })
      const batch = batchMap.get(currentExam.batch_id)
      setReportCards({
        meta: { batchName: batch?.name || 'Batch', subject: batch?.subject || '', examName: currentExam.name, tutorName: profile?.full_name || 'Class Teacher', generatedOn: new Date().toLocaleDateString('en-IN', { day: 'numeric', month: 'long', year: 'numeric' }) },
        students: students.map((s) => {
          const rows = (att || []).filter((a) => a.student_id === s.student_id)
          return {
            id: s.student_id, name: s.full_name || s.email, email: s.email,
            rank: s.score === null ? null : 1 + scored.filter((x) => x > (s.score as number)).length,
            classSize: students.length,
            attendance: { present: rows.filter((a) => a.status !== 'absent').length, total: rows.length },
            remark: s.remarks,
            rows: [
              { exam: currentExam.name, date: fmt(currentExam.exam_date), score: s.score, total: currentExam.total_marks || 100 },
              ...others.map((e) => ({ exam: e.name, date: fmt(e.exam_date), score: markOf.get(`${e.id}:${s.student_id}`) ?? null, total: e.total_marks || 100 })),
            ],
          }
        }),
      })
    } catch (error) {
      toast.error(error && typeof error === 'object' && 'message' in error ? String((error as { message: unknown }).message) : 'Could not prepare report cards')
    } finally {
      setBuildingReports(false)
    }
  }

  const shareCards = async (cards: ReportCardStudent[], label: string, key: string) => {
    if (!reportCards) return
    setSharingId(key)
    try { await shareReportCards(reportCards.meta, cards, label) } catch (error) { toast.error(error instanceof Error ? error.message : 'Could not create PDF') } finally { setSharingId(null) }
  }

  const deleteExam = async () => {
    if (!selectedExam || !currentExam) return
    const isLinkedTest = getLinkedTestPaperId(currentExam.description) || getLinkedTestPaperId(currentExam.name)
    let message = 'Are you sure you want to delete this result? All student marks for this test will be permanently removed.'
    if (isLinkedTest) message += '\n\nNote: This result is linked to a test paper. If you keep the test paper, this result entry will be automatically recreated next time you view this batch.'
    if (!(await confirm(message, { destructive: true, confirmLabel: 'Delete' }))) return
    setDeleting(true)
    try {
      const deleteTestPaper = isLinkedTest ? await confirm('Delete the source test paper as well to prevent auto-recreation?', { destructive: true, confirmLabel: 'Delete paper too', cancelLabel: 'Keep paper' }) : false
      await api(`/api/tutor/marks?examId=${selectedExam}&deleteTestPaper=${deleteTestPaper}`, { method: 'DELETE' })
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

  useEffect(() => onQueueEvent((event, entry) => {
    if (entry.meta.kind !== 'marks-save' || entry.meta.clientId !== selectedExam) return
    if (event === 'flushed') { setPendingSync(false); setSyncFailure(false); setLastSavedAt(new Date().toISOString()) }
    else { setPendingSync(false); setSyncFailure(true); toast.error('Marks sync failed. Please review and save again.') }
  }), [selectedExam, toast])

  const onRefresh = async () => { setRefreshing(true); await fetchBatches(); if (batches.length) await fetchExams(); if (selectedExam) await fetchStudentsAndMarks(); setRefreshing(false) }

  const examOptions = exams.map((e) => ({ value: e.id, label: `${e.name} (${new Date(e.exam_date).toLocaleDateString()})${e.batch_id ? ` - ${batchMap.get(e.batch_id)?.name || 'Batch'}` : ''}` }))

  return (
    <Screen refreshing={refreshing} onRefresh={onRefresh}>
      <View style={[styles.hero, { backgroundColor: isDark ? colors.card : palette.violet[50], borderColor: isDark ? colors.cardBorder : palette.violet[100] }]}>
        <View style={[styles.pill, { backgroundColor: isDark ? colors.surface : palette.white, borderColor: colors.border }]}><ClipboardCheck size={12} color={colors.mutedForeground} /><Text variant="small" tone="muted">Results Desk</Text></View>
        <Text variant="title">Previous Tests & Results</Text>
        <Text variant="caption" tone="muted">Open any completed test, enter marks and remarks, and optionally upload marksheet photos per student.</Text>
      </View>

      {loading && batches.length === 0 ? <LoadingState /> : batches.length === 0 ? (
        <EmptyState title="No batches assigned yet" icon={<Award size={26} color={colors.mutedForeground} />} />
      ) : (
        <>
          <Card style={{ gap: spacing.md }}>
            <Select label="Filter Batch" value={selectedBatch} options={[{ value: 'all', label: 'All Assigned Batches' }, ...batches.map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}` }))]} onChange={setSelectedBatch} />
            <View style={[styles.row, { alignItems: 'flex-end' }]}>
              <View style={{ flex: 1 }}><Select label="Select Previous Test" placeholder="Select an exam" value={selectedExam} options={examOptions} onChange={setSelectedExam} searchable /></View>
              {selectedExam ? <IconButton label="Delete this result" onPress={deleteExam} disabled={deleting}><Trash2 size={20} color={colors.destructive} /></IconButton> : null}
            </View>
            {exams.length === 0 ? <Text variant="caption" tone="muted">No completed tests found for the selected filter.</Text> : null}
          </Card>

          {currentExam ? (
            <Card>
              <Text variant="heading">{currentExam.name}</Text>
              <View style={[styles.row, { flexWrap: 'wrap', marginTop: 4 }]}>
                <View style={styles.meta}><Calendar size={13} color={colors.mutedForeground} /><Text variant="small" tone="muted">{new Date(currentExam.exam_date).toLocaleDateString()}</Text></View>
                <View style={styles.meta}><Award size={13} color={colors.mutedForeground} /><Text variant="small" tone="muted">Total Marks: {currentExam.total_marks}</Text></View>
                <View style={styles.meta}><Users size={13} color={colors.mutedForeground} /><Text variant="small" tone="muted">{students.length} students</Text></View>
              </View>
              <View style={{ marginTop: spacing.md, gap: 4 }}>
                <View style={styles.row}>
                  <Button title={saving ? 'Saving...' : syncFailure ? 'Retry Save' : pendingSync ? 'Queued' : 'Save Marks'} onPress={saveMarks} loading={saving} disabled={saving || students.length === 0} icon={<Save size={16} color={palette.white} />} style={{ flex: 1 }} />
                  <Button title="Import CSV" variant="outline" onPress={importCsv} disabled={saving || students.length === 0} icon={<FileSpreadsheet size={16} color={colors.foreground} />} />
                </View>
                <Button title={buildingReports ? 'Preparing...' : 'Report Cards (PDF)'} variant="outline" onPress={buildReportCards} loading={buildingReports} disabled={buildingReports || students.length === 0} icon={<FileDown size={16} color={colors.foreground} />} />
                {pendingSync ? <Text variant="small" style={{ color: palette.amber[600], textAlign: 'center' }}>Queued for sync</Text> : syncFailure ? <Text variant="small" tone="destructive" style={{ textAlign: 'center' }}>Sync failed. Review and save again.</Text> : lastSavedAt ? <Text variant="small" tone="muted" style={{ textAlign: 'center' }}>Saved {new Date(lastSavedAt).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}</Text> : null}
              </View>

              {loading ? <LoadingState /> : students.length === 0 ? (
                <Text variant="caption" tone="muted" style={{ textAlign: 'center', paddingVertical: spacing.xl }}>No students enrolled in this batch</Text>
              ) : (
                <View style={{ gap: spacing.md, marginTop: spacing.md }}>
                  {studentRows.visible.map((s) => {
                    const percentage = s.score !== null ? Math.round((s.score / (currentExam.total_marks || 100)) * 100) : null
                    const draft = editingScores[s.student_id] ?? (s.score === null ? '' : String(s.score))
                    return (
                      <View key={s.student_id} style={[styles.studentCard, { borderColor: colors.border, backgroundColor: colors.surface }]}>
                        <Text variant="subheading" numberOfLines={1}>{s.full_name || 'No name'}</Text>
                        <Text variant="small" tone="muted">{s.email}</Text>
                        <View style={[styles.row, { alignItems: 'flex-end', marginTop: spacing.sm }]}>
                          <View style={{ flex: 1 }}>
                            <Input label={`Marks (/${currentExam.total_marks})`} placeholder="-" keyboardType="numbers-and-punctuation" value={draft}
                              onChangeText={(v) => setEditingScores((p) => ({ ...p, [s.student_id]: v }))}
                              onBlur={() => { const parsed = parseScoreExpression(draft); updateMark(s.student_id, 'score', parsed); setEditingScores((p) => { const n = { ...p }; delete n[s.student_id]; return n }) }} />
                          </View>
                          {percentage !== null ? <Text variant="heading" style={{ color: percentage >= 40 ? palette.green[600] : palette.red[600], paddingBottom: 12 }}>{percentage}%</Text> : null}
                        </View>
                        <Input label="Remarks" placeholder="Optional remarks" value={s.remarks} onChangeText={(v) => updateMark(s.student_id, 'remarks', v)} containerStyle={{ marginTop: spacing.sm }} />
                        <View style={{ marginTop: spacing.sm, gap: 6 }}>
                          <Text variant="label">Marksheet (Optional)</Text>
                          {s.marksheet_photos.length === 0 ? <Text variant="small" tone="muted" style={{ fontStyle: 'italic' }}>No marksheet uploaded</Text> : (
                            <View style={styles.chips}>
                              {s.marksheet_photos.map((p, i) => (
                                <View key={p.url} style={[styles.chip, { backgroundColor: colors.muted }]}>
                                  <Pressable onPress={() => openExternal(p.url)} accessibilityRole="link" style={styles.meta}><FileImage size={14} color={colors.primary} /><Text variant="small" tone="primary">Photo {i + 1}</Text></Pressable>
                                  <Pressable onPress={() => removePhoto(s.student_id, p.url)} hitSlop={8} accessibilityLabel="Remove Photo"><X size={14} color={colors.destructive} /></Pressable>
                                </View>
                              ))}
                            </View>
                          )}
                          <View style={styles.row}>
                            <Button title={uploadingStudentId === s.student_id ? 'Uploading...' : s.marksheet_photos.length > 0 ? 'Add Another Photo' : 'Upload Photo'} size="sm" variant="outline" onPress={() => uploadMarksheet(s, 'library')} loading={uploadingStudentId === s.student_id} disabled={!!uploadingStudentId} icon={<Upload size={14} color={colors.foreground} />} style={{ flex: 1 }} />
                            <Button title="Camera" size="sm" variant="outline" onPress={() => uploadMarksheet(s, 'camera')} disabled={!!uploadingStudentId} />
                          </View>
                        </View>
                      </View>
                    )
                  })}
                  <ShowMore remaining={studentRows.remaining} pageSize={studentRows.pageSize} onPress={studentRows.showMore} />
                </View>
              )}
            </Card>
          ) : null}
        </>
      )}

      <Sheet visible={!!csvRows} onClose={() => setCsvRows(null)} title="Review imported marks" subtitle="Tap a row to exclude it. Unmatched names are skipped."
        footer={<><Button title="Cancel" variant="outline" onPress={() => setCsvRows(null)} style={{ flex: 1 }} /><Button title={`Apply ${(csvRows || []).filter((r) => r.studentId && r.include && r.score !== null).length}`} onPress={applyCsv} style={{ flex: 1 }} /></>}>
        {(csvRows || []).map((r, i) => {
          const ok = !!r.studentId && r.score !== null
          return (
            <Pressable key={`${r.raw}-${i}`} disabled={!ok} onPress={() => setCsvRows((prev) => (prev || []).map((x, j) => (j === i ? { ...x, include: !x.include } : x)))} style={[styles.csvRow, { borderColor: colors.border, opacity: ok && r.include ? 1 : 0.5 }]}>
              <View style={{ flex: 1 }}>
                <Text variant="label" numberOfLines={1}>{r.studentName || r.raw}</Text>
                <Text variant="small" tone={ok ? 'muted' : 'destructive'}>{!r.studentId ? 'No matching student' : r.score === null ? 'Invalid marks' : r.include ? 'Will apply' : 'Excluded'}</Text>
              </View>
              <Text variant="heading" style={{ color: ok ? palette.green[600] : colors.mutedForeground }}>{r.score ?? '—'}</Text>
            </Pressable>
          )
        })}
      </Sheet>

      <Sheet visible={!!reportCards} onClose={() => !sharingId && setReportCards(null)} title="Report Cards" subtitle={reportCards ? `${reportCards.meta.examName} · includes each student's remark` : undefined}
        footer={<Button title={sharingId === 'all' ? 'Preparing PDF...' : `Share all ${reportCards?.students.length ?? 0} (one PDF)`} onPress={() => reportCards && shareCards(reportCards.students, `${reportCards.meta.batchName} ${reportCards.meta.examName} report cards`, 'all')} loading={sharingId === 'all'} disabled={!!sharingId} icon={<FileDown size={16} color={palette.white} />} style={{ flex: 1 }} />}>
        {(reportCards?.students || []).map((c) => (
          <View key={c.id} style={[styles.csvRow, { borderColor: colors.border }]}>
            <View style={{ flex: 1 }}>
              <Text variant="label" numberOfLines={1}>{c.name}</Text>
              <Text variant="small" tone="muted">{c.rows[0].score ?? '—'}/{c.rows[0].total}{c.rank ? ` · Rank ${c.rank}` : ''} · Attendance {c.attendance.total ? `${Math.round((c.attendance.present / c.attendance.total) * 100)}%` : '—'}</Text>
            </View>
            <Button title="Share" size="sm" variant="outline" onPress={() => shareCards([c], `${c.name} ${reportCards!.meta.examName} report card`, c.id)} loading={sharingId === c.id} disabled={!!sharingId} />
          </View>
        ))}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, borderWidth: 1, padding: spacing.xl, gap: spacing.sm },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 6, alignSelf: 'flex-start', paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full, borderWidth: 1 },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 4 },
  studentCard: { borderWidth: 1, borderRadius: radius.lg, padding: spacing.md },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { flexDirection: 'row', alignItems: 'center', gap: 8, paddingHorizontal: 10, paddingVertical: 6, borderRadius: radius.full },
  csvRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingVertical: spacing.sm, borderBottomWidth: 1 },
})
