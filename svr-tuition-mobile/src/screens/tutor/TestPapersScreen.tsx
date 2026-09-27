import React, { useCallback, useEffect, useMemo, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { Calendar, Edit3, FileText, FileUp, Search, Target, Trash2, Upload, Users } from 'lucide-react-native'
import { Badge, Button, Card, DateField, EmptyState, ErrorState, IconButton, Input, Screen, Segmented, Select, Sheet, SkeletonList, Text, useToast, ShowMore } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { api } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { openFile } from '../../lib/files'
import { pickDocument, uploadFile } from '../../lib/upload'
import { formatFileSize, type PickedFile } from '../../lib/file-validation'
import { getTodayIST } from '../../lib/date-utils'
import type { TutorTabProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Batch, Profile, TestPaper } from '../../types/database'
import { useWindowed } from '../../hooks/useWindowed'

type PaperRow = TestPaper & { profiles?: Pick<Profile, 'full_name' | 'email'> | null; submissionCount: number; gradedCount: number; pendingCount: number }
type TestType = 'hometest' | 'tuition'
type Mode = 'batch' | 'individual'

const TYPE_OPTIONS = [{ value: 'hometest' as TestType, label: 'Home Test' }, { value: 'tuition' as TestType, label: 'Tuition Test' }]

export default function TestPapersScreen({ navigation }: TutorTabProps<'TutorTestPapers'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const today = useMemo(() => getTodayIST(), [])

  const [selectedBatch, setSelectedBatch] = useState('')
  const [selectedStudent, setSelectedStudent] = useState('')
  const [assignmentMode, setAssignmentMode] = useState<Mode>('batch')
  const [viewMode, setViewMode] = useState<'all' | 'filtered'>('all')
  const [searchQuery, setSearchQuery] = useState('')
  const [isUploadOpen, setIsUploadOpen] = useState(false)
  const [editingPaper, setEditingPaper] = useState<PaperRow | null>(null)
  const [uploading, setUploading] = useState(false)
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const [testDate, setTestDate] = useState(today)
  const [testType, setTestType] = useState<TestType>('hometest')
  const [file, setFile] = useState<PickedFile | null>(null)
  const [papers, setPapers] = useState<PaperRow[]>([])
  const [papersLoading, setPapersLoading] = useState(false)

  const base = useAsyncData<{ students: Profile[]; batches: Batch[] }>(async () => {
    const { data: studentList } = await supabase.from('profiles').select('*').eq('role', 'student').order('full_name')
    const { data: batchTutors } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
    let batches: Batch[] = []
    if (batchTutors?.length) {
      const { data } = await supabase.from('batches').select('*').in('id', batchTutors.map((bt) => bt.batch_id)).eq('is_active', true)
      batches = (data || []) as Batch[]
    }
    return { students: (studentList || []) as Profile[], batches }
  }, { cacheKey: `tutor-test-papers-base:${uid}`, deps: [uid] })

  useEffect(() => {
    if (!base.data) return
    if (base.data.students.length && !selectedStudent) setSelectedStudent(base.data.students[0].id)
    if (base.data.batches.length && !selectedBatch) setSelectedBatch(base.data.batches[0].id)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [base.data])

  const fetchTestPapers = useCallback(async () => {
    setPapersLoading(true)
    try {
      let query = supabase.from('test_papers').select('*, profiles:student_id(full_name, email)').eq('uploaded_by', uid).order('created_at', { ascending: false })
      if (viewMode === 'filtered') {
        if (assignmentMode === 'batch' && selectedBatch) query = query.eq('batch_id', selectedBatch)
        else if (assignmentMode === 'individual' && selectedStudent) query = query.eq('student_id', selectedStudent)
      }
      const { data } = await query
      if (!data?.length) { setPapers([]); return }
      const list = data as unknown as PaperRow[]
      const { data: submissions } = await supabase.from('test_submissions').select('test_paper_id, grade').in('test_paper_id', list.map((p) => p.id))
      const stats = new Map<string, { total: number; graded: number }>()
      for (const sub of submissions || []) {
        const s = stats.get(sub.test_paper_id) || { total: 0, graded: 0 }
        s.total++
        if (sub.grade) s.graded++
        stats.set(sub.test_paper_id, s)
      }
      setPapers(list.map((p) => {
        const s = stats.get(p.id) || { total: 0, graded: 0 }
        return { ...p, submissionCount: s.total, gradedCount: s.graded, pendingCount: s.total - s.graded }
      }))
    } finally {
      setPapersLoading(false)
    }
  }, [uid, viewMode, assignmentMode, selectedBatch, selectedStudent])

  useEffect(() => { fetchTestPapers() }, [fetchTestPapers])

  const batches = base.data?.batches || []
  const students = base.data?.students || []
  const batchNameById = useMemo(() => new Map(batches.map((b) => [b.id, b.name])), [batches])

  const resetForm = () => { setTitle(''); setDescription(''); setFile(null); setTestDate(today); setTestType('hometest') }

  const handlePick = async () => {
    const picked = await pickDocument(['pdf'])
    if (!picked) return
    setFile(picked)
    if (!title) setTitle(picked.name.replace(/\.[^.]+$/, ''))
  }

  const handleUpload = async () => {
    const targetId = assignmentMode === 'batch' ? selectedBatch : selectedStudent
    if (!targetId || !title) { toast.error('Please fill all required fields'); return }
    if (file) {
      if (!file.name.toLowerCase().endsWith('.pdf')) { toast.error('Only PDF files are allowed for test papers'); return }
      if ((file.size ?? 0) > 20 * 1024 * 1024) { toast.error('File size must be 20MB or smaller'); return }
    }
    setUploading(true)
    try {
      let fileUrl: string | null = null
      if (file) {
        const targetFolder = assignmentMode === 'batch' ? (batchNameById.get(selectedBatch) ?? 'batch-tests') : 'individual-tests'
        const { url } = await uploadFile(file, 'test_paper', targetFolder.replace(/[^a-zA-Z0-9 _-]/g, ''))
        fileUrl = url
      }
      const { error } = await supabase.from('test_papers').insert({
        batch_id: assignmentMode === 'batch' ? selectedBatch : null,
        student_id: assignmentMode === 'individual' ? selectedStudent : null,
        title, description: description || null, file_url: fileUrl as unknown as string, test_type: testType, test_date: testDate, uploaded_by: uid,
      })
      if (error) throw error
      toast.success('Test paper uploaded successfully')
      resetForm()
      setIsUploadOpen(false)
      fetchTestPapers()
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Failed to upload test paper')
    } finally {
      setUploading(false)
    }
  }

  const handleUpdate = async () => {
    if (!editingPaper || !title) return
    setUploading(true)
    try {
      const { error } = await supabase.from('test_papers').update({
        title, description: description || null, test_type: testType, test_date: testDate,
        batch_id: assignmentMode === 'batch' ? selectedBatch : null,
        student_id: assignmentMode === 'individual' ? selectedStudent : null,
      }).eq('id', editingPaper.id)
      if (error) throw error
      toast.success('Test paper updated successfully')
      setEditingPaper(null)
      fetchTestPapers()
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Failed to update test paper')
    } finally {
      setUploading(false)
    }
  }

  const openEditModal = (paper: PaperRow) => {
    setTitle(paper.title); setDescription(paper.description || ''); setTestDate(paper.test_date); setTestType(paper.test_type as TestType)
    setAssignmentMode(paper.student_id ? 'individual' : 'batch')
    setSelectedBatch(paper.batch_id || ''); setSelectedStudent(paper.student_id || '')
    setEditingPaper(paper)
  }

  const handleDelete = async (paper: TestPaper) => {
    if (!(await confirm('Are you sure you want to delete this test paper? This will also remove any associated results entries.', { destructive: true, confirmLabel: 'Delete' }))) return
    try {
      const { data: linkedExams } = await supabase.from('exams').select('id').or(`name.ilike.%[TP:${paper.id}]%,description.ilike.%[TP:${paper.id}]%`)
      for (const exam of linkedExams || []) {
        await api(`/api/tutor/marks?examId=${exam.id}&deleteTestPaper=false`, { method: 'DELETE' }).catch((err) => console.error('Failed to clean up exam result:', err))
      }
      const { error } = await supabase.from('test_papers').delete().eq('id', paper.id)
      if (error) throw error
      toast.success('Test paper deleted')
      fetchTestPapers()
    } catch (error) {
      console.error('Delete error:', error)
      toast.error('Failed to delete test paper')
    }
  }

  const filteredBySearch = useMemo(() => {
    const q = searchQuery.trim().toLowerCase()
    if (!q) return papers
    return papers.filter((p) => {
      const batchName = batchNameById.get(p.batch_id || '') || ''
      const studentLabel = p.profiles?.full_name || p.profiles?.email || ''
      return p.title.toLowerCase().includes(q) || (p.description || '').toLowerCase().includes(q) || batchName.toLowerCase().includes(q) || studentLabel.toLowerCase().includes(q)
    })
  }, [papers, searchQuery, batchNameById])
  const paperRows = useWindowed(filteredBySearch)

  const stats = useMemo(() => ({
    total: papers.length,
    upcoming: papers.filter((p) => p.test_date >= today).length,
    pendingGrading: papers.reduce((acc, p) => acc + p.pendingCount, 0),
  }), [papers, today])

  const targetSelect = (
    assignmentMode === 'batch'
      ? <Select label="Target Batch" value={selectedBatch} options={batches.length ? batches.map((b) => ({ value: b.id, label: b.name })) : [{ value: '', label: 'No batches found' }]} onChange={setSelectedBatch} required />
      : <Select label="Target Student" value={selectedStudent} options={students.length ? students.map((s) => ({ value: s.id, label: s.full_name || s.email, description: s.full_name ? s.email : undefined })) : [{ value: '', label: 'No students found' }]} onChange={setSelectedStudent} searchable required />
  )

  const formFields = (withFile: boolean) => (
    <View style={{ gap: spacing.md }}>
      <Segmented<Mode> value={assignmentMode} options={[{ value: 'batch', label: 'Batch' }, { value: 'individual', label: 'Student' }]} onChange={setAssignmentMode} />
      {targetSelect}
      <Input label="Title" value={title} onChangeText={setTitle} placeholder="e.g. Chapter 3 Assessment" required />
      <Input label="Description" value={description} onChangeText={setDescription} placeholder="Optional details" multiline />
      <DateField label="Date" value={testDate} onChange={setTestDate} />
      <Select label="Type" value={testType} options={TYPE_OPTIONS} onChange={setTestType} />
      {withFile ? (
        <View style={{ gap: 6 }}>
          <Text variant="label">PDF File</Text>
          <Button title={file ? file.name : 'Choose PDF'} variant="outline" onPress={handlePick} icon={<FileUp size={16} color={colors.foreground} />} />
          {file?.size ? <Text variant="small" tone="muted">{formatFileSize(file.size)}</Text> : null}
        </View>
      ) : null}
    </View>
  )

  const uploadDisabled = uploading || !title.trim() || (assignmentMode === 'batch' ? !selectedBatch : !selectedStudent)

  return (
    <Screen refreshing={base.refreshing} onRefresh={() => Promise.all([base.refresh(), fetchTestPapers()])}>
      <View style={styles.rowBetween}>
        <View style={{ flex: 1 }}>
          <Text variant="title">Test Papers</Text>
          <Text variant="caption" tone="muted">Manage and monitor your student assessments</Text>
        </View>
        <Button title="Upload New" size="sm" onPress={() => { resetForm(); setIsUploadOpen(true) }} icon={<Upload size={16} color={palette.white} />} />
      </View>

      {base.loading && !base.data ? <SkeletonList count={3} /> : base.error && !base.data ? <ErrorState error={base.error} onRetry={base.refetch} /> : (
        <>
          <View style={[styles.dark, { backgroundColor: palette.slate[900] }]}>
            {[
              { label: 'Total Papers', value: stats.total, note: 'Files', color: palette.cyan[400] },
              { label: 'Pending Grading', value: stats.pendingGrading, note: 'To Review', color: stats.pendingGrading > 0 ? palette.amber[400] : palette.emerald[400] },
              { label: 'Upcoming Tests', value: stats.upcoming, note: 'Scheduled', color: palette.indigo[400] },
            ].map((s) => (
              <View key={s.label} style={styles.darkStat}>
                <Text variant="small" style={{ color: palette.slate[400], textTransform: 'uppercase', letterSpacing: 0.6 }}>{s.label}</Text>
                <Text variant="title" style={{ color: s.color }}>{s.value}</Text>
                <Text variant="small" style={{ color: palette.slate[500] }}>{s.note}</Text>
              </View>
            ))}
          </View>

          <Card style={{ gap: spacing.md }}>
            <Segmented value={viewMode} options={[{ value: 'all', label: 'All' }, { value: 'filtered', label: 'Filtered' }]} onChange={setViewMode} />
            {viewMode === 'filtered' ? (
              <>
                <Segmented<Mode> value={assignmentMode} options={[{ value: 'batch', label: 'Batch' }, { value: 'individual', label: 'Student' }]} onChange={setAssignmentMode} />
                {targetSelect}
              </>
            ) : null}
            <Input placeholder="Search..." value={searchQuery} onChangeText={setSearchQuery} left={<Search size={18} color={colors.mutedForeground} />} />
          </Card>

          {papersLoading && papers.length === 0 ? <SkeletonList count={3} /> : filteredBySearch.length === 0 ? (
            <EmptyState title="No test papers found." icon={<FileText size={26} color={colors.mutedForeground} />} />
          ) : paperRows.visible.map((paper) => {
            const isUpcoming = paper.test_date >= today
            const hasPending = paper.pendingCount > 0
            const targetLabel = paper.student_id ? `Student: ${paper.profiles?.full_name || paper.profiles?.email || 'Unknown'}` : `Batch: ${batchNameById.get(paper.batch_id || '') || 'Unknown'}`
            return (
              <Card key={paper.id}>
                <View style={[styles.row, { flexWrap: 'wrap' }]}>
                  <Text variant="subheading" style={{ flexShrink: 1 }}>{paper.title}</Text>
                  {hasPending ? <Badge label={`${paper.pendingCount} pending`} tone="primary" /> : null}
                  {isUpcoming ? <Badge label="Upcoming" tone="warning" /> : null}
                </View>
                {paper.description ? <Text variant="caption" tone="muted" numberOfLines={1} style={{ marginTop: 4 }}>{paper.description}</Text> : null}
                <View style={[styles.row, { flexWrap: 'wrap', marginTop: spacing.sm, gap: spacing.md }]}>
                  <View style={styles.meta}><Calendar size={13} color={colors.mutedForeground} /><Text variant="small" tone="muted">{new Date(paper.test_date).toLocaleDateString()}</Text></View>
                  <View style={styles.meta}><Target size={13} color={colors.mutedForeground} /><Text variant="small" tone="muted">{targetLabel}</Text></View>
                  <View style={styles.meta}><FileText size={13} color={colors.mutedForeground} /><Text variant="small" tone="muted">{paper.test_type === 'tuition' ? 'Tuition Test' : 'Home Test'}</Text></View>
                </View>
                <View style={[styles.row, { marginTop: spacing.md }]}>
                  <Button title={hasPending ? `Grade (${paper.pendingCount})` : 'Submissions'} size="sm" variant={hasPending ? 'primary' : 'outline'} onPress={() => navigation.navigate('TutorTestPaperSubmissions', { id: paper.id })} icon={<Users size={14} color={hasPending ? palette.white : colors.foreground} />} style={{ flex: 1 }} />
                  <Button title="View" size="sm" variant="outline" onPress={() => openFile(`/api/test-papers/${paper.id}/view`).catch((e) => toast.error(e?.message || 'Unable to open file'))} />
                  <IconButton label="Edit" onPress={() => openEditModal(paper)} size={40}><Edit3 size={18} color={colors.mutedForeground} /></IconButton>
                  <IconButton label="Delete" onPress={() => handleDelete(paper)} size={40}><Trash2 size={18} color={colors.destructive} /></IconButton>
                </View>
              </Card>
            )
          })}
          <ShowMore remaining={paperRows.remaining} pageSize={paperRows.pageSize} onPress={paperRows.showMore} />
        </>
      )}

      <Sheet visible={isUploadOpen} onClose={() => setIsUploadOpen(false)} title="Upload Test Paper" footer={<Button title={uploading ? 'Uploading' : 'Upload'} onPress={handleUpload} loading={uploading} disabled={uploadDisabled} fullWidth style={{ flex: 1 }} />}>
        {formFields(true)}
      </Sheet>
      <Sheet visible={!!editingPaper} onClose={() => setEditingPaper(null)} title="Edit Test Paper" footer={<Button title={uploading ? 'Saving' : 'Save Changes'} onPress={handleUpdate} loading={uploading} disabled={uploadDisabled} fullWidth style={{ flex: 1 }} />}>
        {formFields(false)}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.md },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 4 },
  dark: { borderRadius: radius.xl, padding: spacing.lg, flexDirection: 'row', flexWrap: 'wrap', gap: spacing.md },
  darkStat: { flexGrow: 1, flexBasis: '30%', minWidth: 96, gap: 2 },
})
