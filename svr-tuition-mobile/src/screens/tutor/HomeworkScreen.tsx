import React, { useEffect, useMemo, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { AlertTriangle, BookOpen, Calendar, CheckCircle2, Clock, Edit, Eye, FileText, FileUp, Plus, Search, Trash2, UserPlus, Users } from 'lucide-react-native'
import { Badge, Button, Card, DateField, EmptyState, ErrorState, IconButton, Input, Screen, Segmented, Select, Sheet, SkeletonList, Text, useToast, ShowMore } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { api } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { openFile } from '../../lib/files'
import { pickDocument, uploadFile } from '../../lib/upload'
import type { PickedFile } from '../../lib/file-validation'
import { formatDateIST, getTodayIST } from '../../lib/date-utils'
import type { TutorTabProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Batch, Homework, Profile } from '../../types/database'
import { useWindowed } from '../../hooks/useWindowed'

type StudentOption = Pick<Profile, 'id' | 'full_name' | 'email'>
type HomeworkRow = Homework & { batch?: Batch; submission_count?: number }
type Data = { batches: Batch[]; homework: HomeworkRow[]; studentsByBatch: Record<string, StudentOption[]> }
type DueFilter = 'all' | 'upcoming' | 'overdue' | 'undated'
type Mode = 'batch' | 'individual'
type HomeworkType = 'study' | 'write'

export default function HomeworkScreen({ navigation }: TutorTabProps<'TutorHomework'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const today = getTodayIST()

  const [showModal, setShowModal] = useState(false)
  const [editingHomework, setEditingHomework] = useState<Homework | null>(null)
  const [selectedBatch, setSelectedBatch] = useState('all')
  const [assignmentMode, setAssignmentMode] = useState<Mode>('batch')
  const [uploading, setUploading] = useState(false)
  const [searchQuery, setSearchQuery] = useState('')
  const [dueFilter, setDueFilter] = useState<DueFilter>('all')
  const [form, setForm] = useState({ title: '', description: '', batch_id: '', student_id: '', due_date: '', homework_type: 'study' as HomeworkType, file: null as PickedFile | null })

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(async () => {
    const { data: batchTutors } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
    if (!batchTutors?.length) return { batches: [], homework: [], studentsByBatch: {} }
    const batchIds = batchTutors.map((bt) => bt.batch_id)
    const [batchesResult, homeworkResult, enrollmentsResult] = await Promise.all([
      supabase.from('batches').select('*').in('id', batchIds).eq('is_active', true),
      supabase.from('homework').select('*').in('batch_id', batchIds).order('due_date', { ascending: false }),
      supabase.from('enrollments').select('batch_id, student_id').in('batch_id', batchIds).eq('is_active', true),
    ])
    const batches = (batchesResult.data || []) as Batch[]
    const homeworkData = (homeworkResult.data || []) as Homework[]
    const enrollments = enrollmentsResult.data || []
    const studentsByBatch: Record<string, StudentOption[]> = {}
    if (enrollments.length > 0) {
      const { data: students } = await supabase.from('profiles').select('id, full_name, email').in('id', [...new Set(enrollments.map((r) => r.student_id))]).eq('role', 'student').eq('is_active', true)
      const byId = new Map(((students || []) as StudentOption[]).map((s) => [s.id, s]))
      for (const row of enrollments) {
        const s = byId.get(row.student_id)
        if (!s) continue
        const list = (studentsByBatch[row.batch_id] ||= [])
        if (!list.some((x) => x.id === s.id)) list.push(s)
      }
      for (const list of Object.values(studentsByBatch)) list.sort((a, b) => (a.full_name || a.email).toLowerCase().localeCompare((b.full_name || b.email).toLowerCase()))
    }
    if (homeworkData.length === 0) return { batches, homework: [], studentsByBatch }
    const batchMap = new Map(batches.map((b) => [b.id, b]))
    const { data: submissions } = await supabase.from('homework_submissions').select('homework_id').in('homework_id', homeworkData.map((h) => h.id))
    const counts = new Map<string, number>()
    submissions?.forEach((s) => counts.set(s.homework_id, (counts.get(s.homework_id) || 0) + 1))
    return { batches, studentsByBatch, homework: homeworkData.map((h) => ({ ...h, batch: batchMap.get(h.batch_id), submission_count: counts.get(h.id) || 0 })) }
  }, { cacheKey: `tutor-homework:${uid}`, deps: [uid] })

  const batches = data?.batches || []
  const homework = data?.homework || []
  const studentsByBatch = data?.studentsByBatch || {}
  const selectedBatchStudents = useMemo(() => (form.batch_id ? studentsByBatch[form.batch_id] || [] : []), [form.batch_id, studentsByBatch])
  const studentLabelById = useMemo(() => {
    const m = new Map<string, string>()
    Object.values(studentsByBatch).forEach((list) => list.forEach((s) => { if (!m.has(s.id)) m.set(s.id, s.full_name || s.email) }))
    return m
  }, [studentsByBatch])

  useEffect(() => {
    if (assignmentMode !== 'individual' || !form.batch_id) return
    if (selectedBatchStudents.length === 0) { if (form.student_id) setForm((p) => ({ ...p, student_id: '' })); return }
    if (!selectedBatchStudents.some((s) => s.id === form.student_id)) setForm((p) => ({ ...p, student_id: selectedBatchStudents[0].id }))
  }, [assignmentMode, form.batch_id, form.student_id, selectedBatchStudents])

  const handleBatchSelection = (nextBatchId: string) => setForm((prev) => {
    const next = studentsByBatch[nextBatchId] || []
    const keep = prev.student_id && next.some((s) => s.id === prev.student_id)
    return { ...prev, batch_id: nextBatchId, student_id: keep ? prev.student_id : next[0]?.id || '' }
  })

  const openAddModal = () => {
    const defaultBatchId = batches[0]?.id || ''
    setAssignmentMode('batch'); setEditingHomework(null)
    setForm({ title: '', description: '', batch_id: defaultBatchId, student_id: (defaultBatchId ? studentsByBatch[defaultBatchId] || [] : [])[0]?.id || '', due_date: '', homework_type: 'study', file: null })
    setShowModal(true)
  }
  const openEditModal = (hw: Homework) => {
    const individual = Boolean(hw.student_id)
    setAssignmentMode(individual ? 'individual' : 'batch'); setEditingHomework(hw)
    setForm({ title: hw.title, description: hw.description || '', batch_id: hw.batch_id, student_id: individual ? hw.student_id || (studentsByBatch[hw.batch_id] || [])[0]?.id || '' : '', due_date: hw.due_date ? formatDateIST(hw.due_date) : '', homework_type: hw.homework_type || 'study', file: null })
    setShowModal(true)
  }

  const handleSubmit = async () => {
    const normalizedTitle = form.title.trim()
    if (!normalizedTitle) { toast.error('Homework title is required'); return }
    if (!form.batch_id) { toast.error('Please select a batch'); return }
    const selectedStudentId = assignmentMode === 'individual' ? form.student_id : ''
    if (assignmentMode === 'individual' && !selectedStudentId) { toast.error('Please select a student'); return }
    setUploading(true)
    try {
      let fileUrl = editingHomework?.file_url || null
      if (form.file) {
        const batchName = (batches.find((b) => b.id === form.batch_id)?.name ?? 'general').replace(/[^a-zA-Z0-9 _-]/g, '')
        fileUrl = (await uploadFile(form.file, 'homework', batchName)).url
      }
      if (editingHomework) {
        const { error } = await supabase.from('homework').update({ title: normalizedTitle, description: form.description || null, batch_id: form.batch_id, student_id: assignmentMode === 'individual' ? selectedStudentId : null, due_date: form.due_date || null, homework_type: form.homework_type, file_url: fileUrl }).eq('id', editingHomework.id)
        if (error) throw error
        toast.success('Homework updated successfully')
      } else {
        await api('/api/tutor/homework', { method: 'POST', body: { title: normalizedTitle, description: form.description, batchId: form.batch_id, studentId: assignmentMode === 'individual' ? selectedStudentId : null, dueDate: form.due_date, homeworkType: form.homework_type, fileUrl } })
        toast.success('Homework created successfully')
      }
      setShowModal(false)
      refetch()
    } catch (e) {
      const message = e instanceof Error ? e.message : 'Failed to save homework'
      toast.error(message.toLowerCase().includes('google drive is required') ? 'Google Drive is not configured. Please contact admin.' : message)
    } finally {
      setUploading(false)
    }
  }

  const handleDelete = async (hw: Homework) => {
    if (!(await confirm('Are you sure you want to delete this homework?', { destructive: true, confirmLabel: 'Delete' }))) return
    try {
      const { error } = await supabase.from('homework').delete().eq('id', hw.id)
      if (error) throw error
      toast.success('Homework deleted')
      refetch()
    } catch (e) {
      console.error('Delete error:', e)
      toast.error('Failed to delete homework')
    }
  }

  const stats = useMemo(() => ({
    totalAssignments: homework.length,
    dueToday: homework.filter((h) => h.due_date === today).length,
    overdue: homework.filter((h) => h.due_date && h.due_date < today).length,
    totalSubmissions: homework.reduce((sum, h) => sum + (h.submission_count || 0), 0),
  }), [homework, today])

  const filteredHomework = useMemo(() => {
    const q = searchQuery.trim().toLowerCase()
    return homework.filter((h) => {
      const matchesBatch = selectedBatch === 'all' || h.batch_id === selectedBatch
      const matchesQuery = !q || h.title.toLowerCase().includes(q) || (h.description || '').toLowerCase().includes(q) || (h.batch?.name || '').toLowerCase().includes(q) || (h.batch?.subject || '').toLowerCase().includes(q)
      const isOverdue = Boolean(h.due_date && h.due_date < today)
      const isUndated = !h.due_date
      const matchesDue = dueFilter === 'all' || (dueFilter === 'overdue' && isOverdue) || (dueFilter === 'undated' && isUndated) || (dueFilter === 'upcoming' && !isOverdue && !isUndated)
      return matchesBatch && matchesQuery && matchesDue
    })
  }, [homework, selectedBatch, searchQuery, dueFilter, today])
  const hwRows = useWindowed(filteredHomework)

  const view = (path: string) => openFile(path).catch((e) => toast.error(e?.message || 'Unable to open file'))

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={styles.rowBetween}>
        <View style={{ flex: 1 }}>
          <Text variant="title">Homework Workspace</Text>
          <Text variant="caption" tone="muted">Create assignments, track due dates, and review submissions faster.</Text>
        </View>
      </View>
      <Button title="Add Homework" onPress={openAddModal} disabled={batches.length === 0} icon={<Plus size={18} color={palette.white} />} />

      {loading && !data ? <SkeletonList count={3} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : (
        <>
          <View style={styles.statGrid}>
            {[{ label: 'Assignments', value: stats.totalAssignments, color: colors.foreground }, { label: 'Due Today', value: stats.dueToday, color: palette.amber[600] }, { label: 'Overdue', value: stats.overdue, color: palette.red[600] }, { label: 'Submissions', value: stats.totalSubmissions, color: palette.emerald[600] }].map((s) => (
              <Card key={s.label} style={styles.stat}>
                <Text variant="small" tone="muted" style={{ textTransform: 'uppercase', letterSpacing: 0.6 }}>{s.label}</Text>
                <Text variant="title" style={{ color: s.color, marginTop: 4 }}>{s.value}</Text>
              </Card>
            ))}
          </View>

          {batches.length === 0 ? <EmptyState title="No batches assigned yet" icon={<BookOpen size={26} color={colors.mutedForeground} />} /> : (
            <>
              <Card style={{ gap: spacing.md }}>
                <Input placeholder="Search title, description, batch..." value={searchQuery} onChangeText={setSearchQuery} left={<Search size={18} color={colors.mutedForeground} />} />
                <Select value={selectedBatch} options={[{ value: 'all', label: 'All Batches' }, ...batches.map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}` }))]} onChange={setSelectedBatch} />
                <Select<DueFilter> value={dueFilter} options={[{ value: 'all', label: 'All Due States' }, { value: 'upcoming', label: 'Upcoming' }, { value: 'overdue', label: 'Overdue' }, { value: 'undated', label: 'No Due Date' }]} onChange={setDueFilter} />
              </Card>

              {filteredHomework.length === 0 ? (
                <EmptyState title="No assignments match your current filters." icon={<BookOpen size={26} color={colors.mutedForeground} />} action={openAddModal} actionLabel="Create First Assignment" />
              ) : hwRows.visible.map((hw) => {
                const isOverdue = Boolean(hw.due_date && hw.due_date < today)
                const isDueSoon = Boolean(hw.due_date && !isOverdue && new Date(hw.due_date as string).getTime() - Date.now() < 2 * 24 * 60 * 60 * 1000)
                const isDueToday = hw.due_date === today
                const studentTargetLabel = hw.student_id ? studentLabelById.get(hw.student_id) || 'Individual student' : null
                const dueColor = isOverdue ? palette.red[600] : isDueSoon ? palette.orange[600] : isDueToday ? palette.blue[600] : colors.mutedForeground
                return (
                  <Card key={hw.id} style={isOverdue ? { borderColor: isDark ? 'rgba(239,68,68,0.5)' : '#fca5a5' } : undefined}>
                    <View style={[styles.row, { alignItems: 'flex-start' }]}>
                      <View style={{ flex: 1 }}>
                        <Text variant="heading">{hw.title}</Text>
                        {hw.batch ? <Text variant="caption" style={{ color: palette.emerald[600], marginTop: 2 }}>{hw.batch.name} - {hw.batch.subject}</Text> : null}
                        {studentTargetLabel ? <View style={[styles.row, { gap: 4, marginTop: 2 }]}><UserPlus size={12} color={palette.cyan[700]} /><Text variant="small" style={{ color: palette.cyan[700] }}>Student: {studentTargetLabel}</Text></View> : null}
                        <View style={{ marginTop: 6 }}>{hw.homework_type === 'write' ? <Badge label="Write" tone="primary" icon={<FileText size={12} color={palette.blue[700]} />} /> : <Badge label="Study" tone="violet" icon={<BookOpen size={12} color={palette.violet[600]} />} />}</View>
                      </View>
                      <IconButton label="Edit homework" onPress={() => openEditModal(hw)} size={40}><Edit size={18} color={colors.mutedForeground} /></IconButton>
                      <IconButton label="Delete homework" onPress={() => handleDelete(hw)} size={40}><Trash2 size={18} color={colors.destructive} /></IconButton>
                    </View>
                    {hw.description ? <Text variant="caption" tone="muted" numberOfLines={2} style={{ marginTop: spacing.sm }}>{hw.description}</Text> : null}
                    <View style={[styles.row, { flexWrap: 'wrap', marginTop: spacing.sm, gap: spacing.md }]}>
                      {hw.due_date ? <View style={styles.meta}><Clock size={14} color={dueColor} /><Text variant="caption" style={{ color: dueColor }}>Due: {new Date(hw.due_date).toLocaleDateString()}{isOverdue ? ' (Overdue)' : ''}{isDueToday ? ' (Today)' : ''}</Text></View> : <Badge label="No due date" icon={<Calendar size={12} color={colors.mutedForeground} />} />}
                      <View style={styles.meta}><Users size={14} color={colors.mutedForeground} /><Text variant="caption" tone="muted">{hw.submission_count} submissions</Text></View>
                    </View>
                    {isOverdue ? <View style={[styles.banner, { backgroundColor: isDark ? 'rgba(239,68,68,0.12)' : palette.red[50] }]}><AlertTriangle size={16} color={palette.red[600]} /><Text variant="small" style={{ color: palette.red[600], flex: 1 }}>Overdue assignment. Follow up with students.</Text></View> : null}
                    {isDueToday && !isOverdue ? <View style={[styles.banner, { backgroundColor: isDark ? 'rgba(37,99,235,0.12)' : palette.blue[50] }]}><CheckCircle2 size={16} color={palette.blue[600]} /><Text variant="small" style={{ color: palette.blue[600], flex: 1 }}>Due today. Consider sending a reminder.</Text></View> : null}
                    <View style={[styles.row, { marginTop: spacing.md }]}>
                      {hw.file_url ? <Button title="View File" size="sm" variant="outline" onPress={() => view(`/api/tutor/homework/${hw.id}/material`)} icon={<FileText size={14} color={colors.foreground} />} style={{ flex: 1 }} /> : null}
                      <Button title="View Submissions" size="sm" onPress={() => navigation.navigate('TutorHomeworkSubmissions', { id: hw.id })} icon={<Eye size={14} color={palette.white} />} style={{ flex: 1 }} />
                    </View>
                  </Card>
                )
              })}
              <ShowMore remaining={hwRows.remaining} pageSize={hwRows.pageSize} onPress={hwRows.showMore} />
            </>
          )}
        </>
      )}

      <Sheet visible={showModal} onClose={() => setShowModal(false)} title={editingHomework ? 'Edit Homework' : 'Create Homework'} subtitle="Add assignment details and publish to a full batch or one student."
        footer={<>
          <Button title="Cancel" variant="outline" onPress={() => setShowModal(false)} disabled={uploading} style={{ flex: 1 }} />
          <Button title={uploading ? 'Saving...' : editingHomework ? 'Update Homework' : 'Create Homework'} onPress={handleSubmit} loading={uploading} style={{ flex: 1.4 }} />
        </>}>
        <View style={{ gap: spacing.md }}>
          <Input label="Title" placeholder="e.g., Chapter 5 Exercises" value={form.title} onChangeText={(v) => setForm((p) => ({ ...p, title: v }))} required />
          <Select<HomeworkType> label="Homework Type" value={form.homework_type} options={[{ value: 'study', label: 'Study (No submission needed)' }, { value: 'write', label: 'Write (Student must submit)' }]} onChange={(v) => setForm((p) => ({ ...p, homework_type: v }))} required />
          <Input label="Description" placeholder="Instructions or details..." value={form.description} onChangeText={(v) => setForm((p) => ({ ...p, description: v }))} multiline />
          <View style={{ gap: 6 }}>
            <Text variant="label">Assign To</Text>
            <Segmented<Mode> value={assignmentMode} options={[{ value: 'batch', label: 'Batch' }, { value: 'individual', label: 'Individual' }]} onChange={setAssignmentMode} />
          </View>
          <Select label="Batch" placeholder="Select batch" value={form.batch_id} options={batches.map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}` }))} onChange={handleBatchSelection} required />
          {assignmentMode === 'individual' ? (
            <Select label="Student" placeholder="Select student" value={form.student_id} options={selectedBatchStudents.map((s) => ({ value: s.id, label: s.full_name || s.email, description: s.full_name ? s.email : undefined }))} onChange={(v) => setForm((p) => ({ ...p, student_id: v }))} required searchable hint={selectedBatchStudents.length === 0 ? 'No active students found in this batch.' : undefined} />
          ) : null}
          <DateField label="Due Date" value={form.due_date} onChange={(v) => setForm((p) => ({ ...p, due_date: v }))} placeholder="No due date" />
          <View style={{ gap: 6 }}>
            <Text variant="label">Attachment (PDF)</Text>
            <Button title={form.file ? form.file.name : 'Choose PDF'} variant="outline" onPress={async () => { const f = await pickDocument(['pdf']); if (f) setForm((p) => ({ ...p, file: f })) }} icon={<FileUp size={16} color={colors.foreground} />} />
            {editingHomework?.file_url ? <Text variant="small" tone="muted">Current file will be kept unless you upload a replacement.</Text> : null}
          </View>
        </View>
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.md },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 4 },
  statGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  stat: { flexGrow: 1, flexBasis: '46%', padding: spacing.md },
  banner: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderRadius: radius.md, marginTop: spacing.sm },
})
