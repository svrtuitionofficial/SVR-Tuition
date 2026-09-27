import React, { useMemo, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { BookOpen, Calendar, Pencil, Plus, School, Trash2 } from 'lucide-react-native'
import { Badge, Button, Card, DateField, EmptyState, ErrorState, IconButton, Input, LoadingState, Screen, Segmented, Select, Sheet, Text, useToast, ShowMore } from '../../components/ui'
import { useAsyncData } from '../../hooks/useAsyncData'
import { confirm } from '../../lib/confirm'
import { getTodayIST } from '../../lib/date-utils'
import { supabase } from '../../lib/supabase'
import type { AdminScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Batch, Exam, ExamCategory } from '../../types/database'
import { useWindowed } from '../../hooks/useWindowed'

type ExamWithBatch = Exam & { batch?: Batch }
type Filter = 'all' | ExamCategory
type Form = { name: string; batch_id: string; category: ExamCategory; exam_date: string; start_time: string; end_time: string; total_marks: string }
const emptyForm = (): Form => ({ name: '', batch_id: '', category: 'tuition', exam_date: getTodayIST(), start_time: '09:00', end_time: '12:00', total_marks: '100' })

export default function ExamsScreen(_props: AdminScreenProps<'AdminExams'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<{ batches: Batch[]; exams: ExamWithBatch[] }>(async () => {
    const [b, e] = await Promise.all([
      supabase.from('batches').select('*').eq('is_active', true).order('name'),
      supabase.from('exams').select('*').order('exam_date', { ascending: true }),
    ])
    if (b.error) throw b.error
    if (e.error) throw e.error
    const batches = (b.data || []) as Batch[]
    const map = new Map(batches.map((x) => [x.id, x]))
    return { batches, exams: ((e.data || []) as Exam[]).map((x) => ({ ...x, batch: map.get(x.batch_id) })) }
  }, { cacheKey: 'admin-exams' })

  const [filter, setFilter] = useState<Filter>('all')
  const [open, setOpen] = useState(false)
  const [editing, setEditing] = useState<Exam | null>(null)
  const [form, setForm] = useState<Form>(emptyForm)
  const [saving, setSaving] = useState(false)

  const groups = useMemo(() => {
    const list = (data?.exams || []).filter((e) => filter === 'all' || e.category === filter)
    const map = new Map<string, ExamWithBatch[]>()
    for (const e of list) map.set(e.exam_date, [...(map.get(e.exam_date) || []), e])
    return [...map.entries()].sort(([a], [b]) => a.localeCompare(b))
  }, [data, filter])
  const groupRows = useWindowed(groups, 15)

  const openAdd = () => { setEditing(null); setForm(emptyForm()); setOpen(true) }
  const openEdit = (e: Exam) => {
    setEditing(e)
    setForm({ name: e.name, batch_id: e.batch_id, category: (e.category as ExamCategory) || 'tuition', exam_date: e.exam_date, start_time: e.start_time || '09:00', end_time: e.end_time || '12:00', total_marks: String(e.total_marks) })
    setOpen(true)
  }
  const close = () => { setOpen(false); setEditing(null) }

  const submit = async () => {
    if (!form.name.trim() || !form.batch_id || !form.exam_date || !form.start_time || !form.end_time) { toast.error('Please fill in all required fields'); return }
    setSaving(true)
    const payload = { name: form.name.trim(), batch_id: form.batch_id, exam_date: form.exam_date, start_time: form.start_time, end_time: form.end_time, total_marks: parseInt(form.total_marks, 10) || 100, category: form.category }
    const { error } = editing ? await supabase.from('exams').update(payload).eq('id', editing.id) : await supabase.from('exams').insert(payload)
    setSaving(false)
    if (error) { toast.error('Failed to save exam'); return }
    toast.success(editing ? 'Exam updated successfully' : 'Exam created successfully')
    close()
    await refetch()
  }

  const remove = async (id: string) => {
    const ok = await confirm('Are you sure you want to delete this exam? This will also delete all associated marks.', { confirmLabel: 'Delete', destructive: true })
    if (!ok) return
    const { error } = await supabase.from('exams').delete().eq('id', id)
    if (error) { toast.error('Failed to delete exam'); return }
    toast.success('Exam deleted')
    await refetch()
  }

  const indigo = isDark ? palette.indigo[400] : palette.indigo[600]
  const green = isDark ? palette.emerald[400] : palette.green[600]

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={styles.headRow}>
        <View style={{ flex: 1 }}>
          <Text variant="title">Exam Timetable</Text>
          <Text variant="caption" tone="muted">Manage exam schedules for all batches</Text>
        </View>
        <Button title="Add Exam" size="sm" onPress={openAdd} icon={<Plus size={16} color={palette.white} />} />
      </View>
      <Segmented value={filter} onChange={setFilter} options={[{ value: 'all', label: 'All Exams' }, { value: 'tuition', label: 'Tuition Exams' }, { value: 'school', label: 'School Exams' }]} />

      {loading && !data ? <LoadingState label="Loading exams..." /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : groups.length === 0 ? (
        <EmptyState title="No exams scheduled" icon={<Calendar size={26} color={colors.mutedForeground} />} action={openAdd} actionLabel="Schedule First Exam" />
      ) : groupRows.visible.map(([date, exams]) => (
        <Card key={date}>
          <View style={[styles.groupHead, { borderColor: colors.border }]}>
            <Calendar size={16} color={indigo} />
            <Text variant="subheading">{new Date(`${date}T12:00:00`).toLocaleDateString('en-US', { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' })}</Text>
          </View>
          {exams.map((e, i) => {
            const school = e.category === 'school'
            return (
              <View key={e.id} style={[styles.exam, i < exams.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
                <View style={[styles.catIcon, { backgroundColor: school ? (isDark ? 'rgba(16,185,129,0.18)' : palette.green[100]) : (isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[100]) }]}>
                  {school ? <School size={18} color={green} /> : <BookOpen size={18} color={indigo} />}
                </View>
                <View style={{ flex: 1 }}>
                  <Text variant="subheading" numberOfLines={2}>{e.name}</Text>
                  <Text variant="small" tone="muted">{e.start_time} - {e.end_time} · {e.total_marks} marks · <Text variant="small" style={{ color: indigo }}>{e.batch?.name || 'Unknown batch'}</Text></Text>
                  <Badge label={school ? 'School' : 'Tuition'} tone={school ? 'success' : 'violet'} style={{ marginTop: 4 }} />
                </View>
                <IconButton label="Edit exam" onPress={() => openEdit(e)} size={40}><Pencil size={16} color={colors.foreground} /></IconButton>
                <IconButton label="Delete exam" onPress={() => remove(e.id)} size={40}><Trash2 size={16} color={palette.red[600]} /></IconButton>
              </View>
            )
          })}
        </Card>
      ))}
      <ShowMore remaining={groupRows.remaining} pageSize={groupRows.pageSize} onPress={groupRows.showMore} />

      <Sheet visible={open} onClose={close} title={editing ? 'Edit Exam' : 'Add New Exam'}
        footer={<><Button title="Cancel" variant="outline" onPress={close} style={{ flex: 1 }} disabled={saving} /><Button title={editing ? 'Update Exam' : 'Create Exam'} onPress={submit} loading={saving} style={{ flex: 1 }} /></>}>
        <Input label="Exam Name" required placeholder="e.g., Mid-Term Mathematics" value={form.name} onChangeText={(v) => setForm((f) => ({ ...f, name: v }))} />
        <Select label="Batch" required placeholder="Select batch" value={form.batch_id || null} onChange={(v) => setForm((f) => ({ ...f, batch_id: v }))} options={(data?.batches || []).map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}` }))} searchable />
        <Select<ExamCategory> label="Category" required value={form.category} onChange={(v) => setForm((f) => ({ ...f, category: v }))} options={[{ value: 'tuition', label: 'Tuition Exam' }, { value: 'school', label: 'School Exam' }]} />
        <DateField label="Exam Date" required value={form.exam_date} onChange={(v) => setForm((f) => ({ ...f, exam_date: v }))} />
        <View style={styles.rowGap}>
          <View style={{ flex: 1 }}><DateField label="Start Time" required mode="time" value={form.start_time} onChange={(v) => setForm((f) => ({ ...f, start_time: v }))} /></View>
          <View style={{ flex: 1 }}><DateField label="End Time" required mode="time" value={form.end_time} onChange={(v) => setForm((f) => ({ ...f, end_time: v }))} /></View>
        </View>
        <Input label="Total Marks" required keyboardType="number-pad" value={form.total_marks} onChangeText={(v) => setForm((f) => ({ ...f, total_marks: v }))} />
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  headRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  groupHead: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingBottom: spacing.sm, marginBottom: spacing.xs, borderBottomWidth: StyleSheet.hairlineWidth },
  exam: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingVertical: spacing.md },
  catIcon: { width: 40, height: 40, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  rowGap: { flexDirection: 'row', gap: spacing.md },
})
