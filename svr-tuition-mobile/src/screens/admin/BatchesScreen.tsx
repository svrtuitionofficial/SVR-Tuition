import React, { useEffect, useMemo, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { ArrowRight, Pencil, Plus, RotateCcw, Search, Trash2, UserCog, Users } from 'lucide-react-native'
import { Badge, Button, Card, EmptyState, ErrorState, IconButton, Input, LoadingState, Screen, Sheet, ShowMore, Text, useToast } from '../../components/ui'
import { useWindowed } from '../../hooks/useWindowed'
import { CheckRow } from './components/CheckRow'
import { useAsyncData } from '../../hooks/useAsyncData'
import { api } from '../../lib/api'
import { supabase } from '../../lib/supabase'
import type { AdminTabProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Batch } from '../../types/database'

type Person = { id: string; full_name: string | null; email: string }
type BatchWithCounts = Batch & { student_count: number; tutor_count: number; tutors: Person[] }
type Data = { batches: BatchWithCounts[]; tutors: Person[]; students: Person[] }
type Form = { name: string; standard: string; description: string; capacity: number; tutorIds: string[]; studentIds: string[] }
type SaveResult = { success?: boolean; batchId?: string; message?: string; summary?: { tutorCount: number; studentCount: number }; skippedStudentIds?: string[]; error?: string }

const EMPTY: Form = { name: '', standard: '', description: '', capacity: 30, tutorIds: [], studentIds: [] }
const STEPS = ['Details', 'Mentor', 'Students', 'Review']
const label = (p: Person) => p.full_name || p.email

function useDebounced(value: string, ms = 300) {
  const [v, setV] = useState(value)
  useEffect(() => { const t = setTimeout(() => setV(value), ms); return () => clearTimeout(t) }, [value, ms])
  return v
}

async function loadData(): Promise<Data> {
  const { data: batchRows, error: bErr } = await supabase.from('batches').select('id, name, subject, description, capacity, schedule, is_active, created_at').order('created_at', { ascending: false })
  if (bErr) throw new Error('Failed to fetch batches')
  const ids = (batchRows || []).map((b) => b.id)
  const studentCount = new Map<string, number>()
  const tutorLinks: { batch_id: string; tutor_id: string }[] = []
  const tutorProfiles = new Map<string, Person>()
  if (ids.length > 0) {
    const [enr, bt] = await Promise.all([
      supabase.from('enrollments').select('batch_id').in('batch_id', ids).eq('is_active', true),
      supabase.from('batch_tutors').select('batch_id, tutor_id').in('batch_id', ids),
    ])
    if (enr.error || bt.error) throw new Error('Failed to fetch batches')
    for (const e of enr.data || []) studentCount.set(e.batch_id, (studentCount.get(e.batch_id) || 0) + 1)
    tutorLinks.push(...(bt.data || []))
    const tutorIds = [...new Set(tutorLinks.map((l) => l.tutor_id))]
    if (tutorIds.length > 0) {
      const { data: profiles } = await supabase.from('profiles').select('id, full_name, email').in('id', tutorIds)
      for (const p of profiles || []) tutorProfiles.set(p.id, p)
    }
  }
  const [tutorsRes, studentsRes] = await Promise.all([
    supabase.from('profiles').select('id, full_name, email').eq('role', 'tutor').eq('is_active', true),
    supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true),
  ])
  if (tutorsRes.error) throw new Error('Failed to fetch tutors')
  if (studentsRes.error) throw new Error('Failed to fetch students')
  const batches = ((batchRows || []) as unknown as Batch[]).map((b) => {
    const tutors = tutorLinks.filter((l) => l.batch_id === b.id).map((l) => tutorProfiles.get(l.tutor_id)).filter((p): p is Person => !!p)
    return { ...b, student_count: studentCount.get(b.id) || 0, tutor_count: tutors.length, tutors }
  })
  return { batches, tutors: tutorsRes.data || [], students: studentsRes.data || [] }
}

export default function BatchesScreen({ navigation }: AdminTabProps<'AdminBatches'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(loadData, { cacheKey: 'admin-batches-list' })

  const [search, setSearch] = useState('')
  const q = useDebounced(search)
  const [wizardOpen, setWizardOpen] = useState(false)
  const [editing, setEditing] = useState<BatchWithCounts | null>(null)
  const [step, setStep] = useState(1)
  const [form, setForm] = useState<Form>(EMPTY)
  const [studentSearch, setStudentSearch] = useState('')
  const sq = useDebounced(studentSearch)
  const [saving, setSaving] = useState(false)
  const [togglingId, setTogglingId] = useState<string | null>(null)

  const batches = data?.batches || []
  const tutors = data?.tutors || []
  const students = data?.students || []

  const filtered = useMemo(() => {
    const term = q.trim().toLowerCase()
    return batches.filter((b) => !term || b.name.toLowerCase().includes(term) || (b.subject || '').toLowerCase().includes(term))
  }, [batches, q])
  const rows = useWindowed(filtered)

  const filteredStudents = useMemo(() => {
    const term = sq.trim().toLowerCase()
    return students.filter((s) => !term || (s.full_name || '').toLowerCase().includes(term) || s.email.toLowerCase().includes(term))
  }, [students, sq])

  const openCreate = () => { setEditing(null); setForm(EMPTY); setStep(1); setStudentSearch(''); setWizardOpen(true) }

  const openEdit = async (batch: BatchWithCounts) => {
    const { data: enrolled, error: eErr } = await supabase.from('enrollments').select('student_id').eq('batch_id', batch.id).eq('is_active', true)
    if (eErr) { toast.error('Failed to load enrolled students for this batch'); return }
    const activeStudentIds = new Set(students.map((s) => s.id))
    const activeTutorIds = new Set(tutors.map((t) => t.id))
    const rawStudentIds = (enrolled || []).map((e) => e.student_id)
    const studentIds = rawStudentIds.filter((id) => activeStudentIds.has(id))
    const rawTutorIds = batch.tutors.map((t) => t.id)
    const tutorIds = rawTutorIds.filter((id) => activeTutorIds.has(id))
    if (rawStudentIds.length - studentIds.length > 0) toast.info(`${rawStudentIds.length - studentIds.length} inactive/missing student(s) were hidden from this edit view`)
    if (rawTutorIds.length - tutorIds.length > 0) toast.info(`${rawTutorIds.length - tutorIds.length} inactive/missing mentor(s) were hidden from this edit view`)
    setEditing(batch)
    setForm({ name: batch.name, standard: batch.subject || '', description: batch.description || '', capacity: batch.capacity, tutorIds, studentIds })
    setStep(1); setStudentSearch(''); setWizardOpen(true)
  }

  const closeWizard = () => { setWizardOpen(false); setEditing(null); setForm(EMPTY); setStep(1) }

  const next = () => {
    if (step === 1 && (!form.name.trim() || !form.standard.trim())) { toast.error('Batch name and standard are required'); return }
    if (step === 2 && form.tutorIds.length === 0) { toast.error('Assign at least one mentor before continuing'); return }
    setStep((s) => Math.min(4, s + 1))
  }

  const toggleId = (key: 'tutorIds' | 'studentIds', id: string) => setForm((f) => ({ ...f, [key]: f[key].includes(id) ? f[key].filter((x) => x !== id) : [...f[key], id] }))
  const allFilteredSelected = filteredStudents.length > 0 && filteredStudents.every((s) => form.studentIds.includes(s.id))
  const toggleFiltered = () => setForm((f) => {
    const ids = filteredStudents.map((s) => s.id)
    return { ...f, studentIds: allFilteredSelected ? f.studentIds.filter((id) => !ids.includes(id)) : [...new Set([...f.studentIds, ...ids])] }
  })

  const submit = async () => {
    if (!form.name.trim() || !form.standard.trim()) { toast.error('Batch name and standard are required'); return }
    const activeTutorIds = new Set(tutors.map((t) => t.id))
    const activeStudentIds = new Set(students.map((s) => s.id))
    const validTutorIds = form.tutorIds.filter((id) => activeTutorIds.has(id))
    const validStudentIds = form.studentIds.filter((id) => activeStudentIds.has(id))
    if (validTutorIds.length === 0) { toast.error('Assign at least one active mentor before saving'); return }
    if (form.tutorIds.length - validTutorIds.length > 0) toast.info(`${form.tutorIds.length - validTutorIds.length} missing/inactive mentor(s) were removed before saving`)
    if (form.studentIds.length - validStudentIds.length > 0) toast.info(`${form.studentIds.length - validStudentIds.length} missing/inactive student(s) were removed before saving`)
    setSaving(true)
    try {
      const result = await api<SaveResult>('/api/admin/batches/with-links', {
        method: editing ? 'PATCH' : 'POST',
        body: { id: editing?.id, name: form.name.trim(), standard: form.standard.trim(), description: form.description.trim(), capacity: Math.max(form.capacity, validStudentIds.length, 1), tutorIds: validTutorIds, studentIds: validStudentIds },
      })
      if (result.skippedStudentIds?.length) toast.info(`${result.skippedStudentIds.length} inactive/missing student(s) were skipped during save`)
      toast.success(result.message || (editing ? 'Batch updated successfully' : 'Batch created successfully'))
      closeWizard()
      await refetch()
    } catch (e) {
      toast.error(e instanceof Error && e.message ? e.message : 'Failed to save batch')
    } finally {
      setSaving(false)
    }
  }

  const toggleActive = async (batch: BatchWithCounts) => {
    setTogglingId(batch.id)
    const { error } = await supabase.from('batches').update({ is_active: !batch.is_active }).eq('id', batch.id)
    setTogglingId(null)
    if (error) { toast.error('Failed to update status'); return }
    toast.success(`Batch ${!batch.is_active ? 'activated' : 'deactivated'}`)
    await refetch()
  }

  const indigo = isDark ? palette.indigo[400] : palette.indigo[600]
  const selectedTutors = form.tutorIds.map((id) => tutors.find((t) => t.id === id)).filter((t): t is Person => !!t)
  const selectedStudents = form.studentIds.map((id) => students.find((s) => s.id === id)).filter((s): s is Person => !!s)

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={styles.headRow}>
        <View style={{ flex: 1 }}>
          <Text variant="title">Batches</Text>
          <Text variant="caption" tone="muted">Manage standard-based batches, mentors, and student groups</Text>
        </View>
        <Button title="Create Batch" size="sm" onPress={openCreate} icon={<Plus size={16} color={palette.white} />} />
      </View>
      <Input placeholder="Search by batch name or standard..." value={search} onChangeText={setSearch} left={<Search size={18} color={colors.mutedForeground} />} />
      {search !== q || refreshing ? <Text variant="small" tone="muted">Updating batch results...</Text> : null}

      {loading && !data ? <LoadingState label="Loading..." /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : filtered.length === 0 ? (
        <EmptyState title="No batches found" />
      ) : rows.visible.map((b) => (
        <Card key={b.id} style={{ opacity: b.is_active ? 1 : 0.6 }}>
          <View style={styles.rowBetween}>
            <Text variant="heading" style={{ flex: 1 }} numberOfLines={1}>{b.name}</Text>
            <Badge label={b.is_active ? 'Active' : 'Inactive'} tone={b.is_active ? 'success' : 'destructive'} />
          </View>
          <Text variant="caption" style={{ color: indigo }}>Standard: {b.subject}</Text>
          {b.description ? <Text variant="caption" tone="muted" numberOfLines={2} style={{ marginTop: 4 }}>{b.description}</Text> : null}
          <View style={[styles.rowBetween, { marginTop: spacing.md }]}>
            <View style={styles.meta}><Users size={14} color={colors.mutedForeground} /><Text variant="small" tone="muted">{b.student_count} student(s)</Text></View>
            <View style={styles.meta}><UserCog size={14} color={colors.mutedForeground} /><Text variant="small" tone="muted">{b.tutor_count} mentor(s)</Text></View>
          </View>
          <View style={[styles.rowBetween, { marginTop: spacing.md }]}>
            <Button title="Students" size="sm" variant="outline" onPress={() => navigation.navigate('AdminBatchEnrollments', { batchId: b.id })} icon={<Users size={14} color={colors.foreground} />} style={{ flex: 1 }} />
            <IconButton label="Edit batch" onPress={() => openEdit(b)} size={44}><Pencil size={18} color={colors.foreground} /></IconButton>
            <IconButton label={b.is_active ? 'Deactivate batch' : 'Restore batch'} onPress={() => toggleActive(b)} disabled={togglingId === b.id} size={44}>
              {b.is_active ? <Trash2 size={18} color={palette.red[600]} /> : <RotateCcw size={18} color={palette.emerald[600]} />}
            </IconButton>
          </View>
        </Card>
      ))}
      <ShowMore remaining={rows.remaining} pageSize={rows.pageSize} onPress={rows.showMore} />

      <Sheet visible={wizardOpen} onClose={closeWizard} title={editing ? 'Edit Batch' : 'Create New Batch'} subtitle={`Step ${step} of 4 · ${STEPS[step - 1]}`}
        footer={
          <>
            <Button title="Cancel" variant="ghost" size="sm" onPress={closeWizard} disabled={saving} />
            {step > 1 ? <Button title="Back" variant="outline" size="sm" onPress={() => setStep((s) => s - 1)} disabled={saving} /> : null}
            <View style={{ flex: 1 }} />
            {step < 4 ? <Button title="Next" onPress={next} iconRight={<ArrowRight size={16} color={palette.white} />} /> : <Button title={saving ? 'Saving...' : editing ? 'Update Batch' : 'Create Batch'} onPress={submit} loading={saving} />}
          </>
        }>
        <View style={styles.steps}>
          {STEPS.map((s, i) => {
            const n = i + 1
            const bg = n < step ? palette.emerald[600] : n === step ? palette.indigo[600] : colors.muted
            return (
              <View key={s} style={[styles.stepChip, { backgroundColor: bg }]}>
                <Text variant="small" style={{ color: n <= step ? palette.white : colors.mutedForeground }}>{s}</Text>
              </View>
            )
          })}
        </View>

        {step === 1 ? (
          <>
            <Input label="Batch Name" required placeholder="e.g., Class 10 - A" value={form.name} onChangeText={(v) => setForm((f) => ({ ...f, name: v }))} />
            <Input label="Standard" required placeholder="e.g., 10th Standard" value={form.standard} onChangeText={(v) => setForm((f) => ({ ...f, standard: v }))} />
            <Input label="Description" placeholder="Brief description..." value={form.description} onChangeText={(v) => setForm((f) => ({ ...f, description: v }))} multiline />
            <Input label="Capacity" keyboardType="number-pad" value={String(form.capacity)} onChangeText={(v) => setForm((f) => ({ ...f, capacity: parseInt(v, 10) || 0 }))} />
          </>
        ) : step === 2 ? (
          <>
            <Text variant="caption" tone="muted">{form.tutorIds.length} selected</Text>
            {tutors.length === 0 ? <Text variant="caption" tone="muted">No mentors available</Text> : tutors.map((t) => (
              <CheckRow key={t.id} checked={form.tutorIds.includes(t.id)} onToggle={() => toggleId('tutorIds', t.id)} title={label(t)} subtitle={t.email} />
            ))}
            <Text variant="small" tone="muted">The first selected mentor is saved as primary mentor for this batch.</Text>
          </>
        ) : step === 3 ? (
          <>
            <Input placeholder="Search students by name or email" value={studentSearch} onChangeText={setStudentSearch} left={<Search size={18} color={colors.mutedForeground} />} />
            {studentSearch !== sq ? <Text variant="small" tone="muted">Updating student matches...</Text> : null}
            <View style={styles.rowBetween}>
              <Text variant="caption" tone="muted">{filteredStudents.length} matching students · {form.studentIds.length} selected</Text>
              {filteredStudents.length > 0 ? <Pressable onPress={toggleFiltered} hitSlop={8}><Text variant="label" tone="primary">{allFilteredSelected ? 'Unselect filtered' : 'Select filtered'}</Text></Pressable> : null}
            </View>
            {filteredStudents.length === 0 ? <Text variant="caption" tone="muted">No students match this search</Text> : filteredStudents.map((s) => (
              <CheckRow key={s.id} checked={form.studentIds.includes(s.id)} onToggle={() => toggleId('studentIds', s.id)} title={label(s)} subtitle={s.email} />
            ))}
          </>
        ) : (
          <>
            <View style={[styles.reviewBox, { backgroundColor: colors.surface }]}>
              <Text variant="label">Batch Details</Text>
              <Text variant="subheading">{form.name}</Text>
              <Text variant="caption" style={{ color: indigo }}>Standard: {form.standard}</Text>
              {form.description ? <Text variant="caption" tone="muted">{form.description}</Text> : null}
            </View>
            <View style={[styles.reviewBox, { backgroundColor: colors.surface }]}>
              <Text variant="label">Mentors ({selectedTutors.length})</Text>
              {selectedTutors.length === 0 ? <Text variant="caption" tone="destructive">No mentors selected</Text> : selectedTutors.map((t, i) => <Text key={t.id} variant="caption">{label(t)}{i === 0 ? ' (Primary)' : ''}</Text>)}
            </View>
            <View style={[styles.reviewBox, { backgroundColor: colors.surface }]}>
              <Text variant="label">Students ({selectedStudents.length})</Text>
              {selectedStudents.length === 0 ? <Text variant="caption" tone="muted">No students selected</Text> : selectedStudents.map((s) => <Text key={s.id} variant="caption">{label(s)}</Text>)}
            </View>
            {selectedTutors.length > 0 ? <Text variant="caption" style={{ color: isDark ? palette.emerald[400] : palette.emerald[700] }}>Ready to save this batch configuration.</Text> : null}
          </>
        )}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  headRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 4 },
  steps: { flexDirection: 'row', gap: spacing.xs },
  stepChip: { flex: 1, alignItems: 'center', paddingVertical: 6, borderRadius: radius.full },
  reviewBox: { padding: spacing.md, borderRadius: radius.md, gap: 2 },
})
