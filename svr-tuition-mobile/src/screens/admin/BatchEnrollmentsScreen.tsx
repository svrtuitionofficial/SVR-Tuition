import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { ArrowLeft, Search, UserPlus, Users } from 'lucide-react-native'
import { Button, Card, EmptyState, ErrorState, Input, LoadingState, Screen, Select, Sheet, StatGrid, StatTile, Text, useToast } from '../../components/ui'
import { CheckRow } from './components/CheckRow'
import { useAsyncData } from '../../hooks/useAsyncData'
import { useWindowed } from '../../hooks/useWindowed'
import { confirm } from '../../lib/confirm'
import { supabase } from '../../lib/supabase'
import type { AdminScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'

type BatchMeta = { id: string; name: string; subject: string; capacity: number; is_active: boolean }
type StudentLite = { id: string; full_name: string | null; email: string; is_active: boolean }
type Enrolled = StudentLite & { enrollment_id: string; enrolled_at: string }
type Data = { batch: BatchMeta; allBatches: { id: string; name: string; subject?: string }[]; enrolled: Enrolled[]; available: StudentLite[] }
type Undo = { run: () => Promise<void> }

const labelOf = (p: { full_name: string | null; email: string } | undefined) => (p ? p.full_name || p.email : 'Unknown student')
const plural = (n: number) => (n === 1 ? '' : 's')

function useDebounced(value: string, ms = 300) {
  const [v, setV] = useState(value)
  useEffect(() => { const t = setTimeout(() => setV(value), ms); return () => clearTimeout(t) }, [value, ms])
  return v
}

export default function BatchEnrollmentsScreen({ navigation, route }: AdminScreenProps<'AdminBatchEnrollments'>) {
  const { batchId } = route.params
  const { colors, isDark } = useTheme()
  const toast = useToast()

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(async () => {
    const [batchRes, batchesRes] = await Promise.all([
      supabase.from('batches').select('id, name, subject, capacity, is_active').eq('id', batchId).single(),
      supabase.from('batches').select('id, name').eq('is_active', true).order('name'),
    ])
    if (batchRes.error || !batchRes.data) throw new Error('Batch not found')
    const [enrRes, profRes] = await Promise.all([
      supabase.from('enrollments').select('id, enrolled_at, student_id, is_active').eq('batch_id', batchId).eq('is_active', true),
      supabase.from('profiles').select('id, full_name, email, is_active').eq('role', 'student'),
    ])
    if (enrRes.error) throw new Error('Failed to load enrollments')
    if (profRes.error) throw new Error('Failed to load available students')
    const profiles = (profRes.data || []) as StudentLite[]
    const map = new Map(profiles.map((p) => [p.id, p]))
    const enrolled = (enrRes.data || []).flatMap((row) => { const p = map.get(row.student_id); return p ? [{ ...p, enrollment_id: row.id, enrolled_at: row.enrolled_at }] : [] }).sort((a, b) => labelOf(a).localeCompare(labelOf(b)))
    const enrolledIds = new Set((enrRes.data || []).map((r) => r.student_id))
    const available = profiles.filter((p) => p.is_active && !enrolledIds.has(p.id)).sort((a, b) => labelOf(a).localeCompare(labelOf(b)))
    return { batch: batchRes.data as BatchMeta, allBatches: [...(batchesRes.data || [])].sort((a, b) => a.name.localeCompare(b.name)), enrolled, available }
  }, { deps: [batchId] })

  useEffect(() => {
    if (error instanceof Error && error.message === 'Batch not found') { toast.error('Batch not found'); navigation.navigate('AdminTabs', { screen: 'AdminBatches' }) }
  }, [error, navigation, toast])

  const [processing, setProcessing] = useState(false)
  const [selected, setSelected] = useState<string[]>([])
  const [targetBatchId, setTargetBatchId] = useState('')
  const [rosterSearch, setRosterSearch] = useState('')
  const rq = useDebounced(rosterSearch)
  const [addOpen, setAddOpen] = useState(false)
  const [addSearch, setAddSearch] = useState('')
  const aq = useDebounced(addSearch)
  const [selectedAvailable, setSelectedAvailable] = useState<string[]>([])
  const [undo, setUndo] = useState<Undo | null>(null)
  const undoTimer = useRef<ReturnType<typeof setTimeout> | null>(null)

  const batch = data?.batch
  const enrolled = data?.enrolled || []
  const available = data?.available || []
  const remainingSeats = batch ? Math.max(batch.capacity - enrolled.length, 0) : 0

  useEffect(() => {
    if (data && !targetBatchId) setTargetBatchId(data.allBatches.find((b) => b.id !== data.batch.id)?.id || '')
  }, [data, targetBatchId])

  const matches = (s: { full_name: string | null; email: string }, term: string) => { const t = term.trim().toLowerCase(); return !t || labelOf(s).toLowerCase().includes(t) || s.email.toLowerCase().includes(t) }
  const filteredEnrolled = useMemo(() => enrolled.filter((s) => matches(s, rq)), [enrolled, rq])
  const filteredAvailable = useMemo(() => available.filter((s) => matches(s, aq)), [available, aq])
  const availableRows = useWindowed(filteredAvailable)

  /** sonner's `action: Undo` replacement: an inline Undo bar for ~6s. */
  const offerUndo = useCallback((run: () => Promise<void>) => {
    if (undoTimer.current) clearTimeout(undoTimer.current)
    setUndo({ run })
    undoTimer.current = setTimeout(() => setUndo(null), 6000)
  }, [])
  useEffect(() => () => { if (undoTimer.current) clearTimeout(undoTimer.current) }, [])

  const runUndo = async () => {
    if (!undo) return
    setUndo(null)
    setProcessing(true)
    try { await undo.run() } finally { setProcessing(false) }
  }

  const reloadQuiet = async () => { await refetch(); setSelected([]); setSelectedAvailable([]) }

  const enrollStudents = async (studentIds: string[], closeModal?: boolean) => {
    if (!batch) return
    const unique = [...new Set(studentIds.filter(Boolean))]
    if (unique.length === 0) { toast.error('Select at least one student'); return }
    setProcessing(true)
    try {
      const { data: existing, error: exErr } = await supabase.from('enrollments').select('id, student_id, is_active').eq('batch_id', batchId).in('student_id', unique)
      if (exErr) throw exErr
      const byStudent = new Map((existing || []).map((r) => [r.student_id, r]))
      const reactivate: string[] = []; const insert: string[] = []; let alreadyActive = 0
      for (const id of unique) { const ex = byStudent.get(id); if (!ex) insert.push(id); else if (ex.is_active) alreadyActive++; else reactivate.push(ex.id) }
      const seatsNeeded = reactivate.length + insert.length
      if (enrolled.length + seatsNeeded > batch.capacity) { toast.error('Not enough seats in this batch for the selected add operation'); return }
      if (seatsNeeded === 0) { toast.info('All selected students are already enrolled'); return }
      if (reactivate.length > 0) { const { error } = await supabase.from('enrollments').update({ is_active: true, enrolled_at: new Date().toISOString() }).in('id', reactivate); if (error) throw error }
      let inserted: string[] = []
      if (insert.length > 0) {
        const { data: rows, error } = await supabase.from('enrollments').insert(insert.map((student_id) => ({ student_id, batch_id: batchId, is_active: true }))).select('id')
        if (error) throw error
        inserted = (rows || []).map((r) => r.id)
      }
      await reloadQuiet()
      if (closeModal) setAddOpen(false)
      toast.success(`Added ${seatsNeeded} student${plural(seatsNeeded)}${alreadyActive > 0 ? `, ${alreadyActive} already active` : ''}`)
      const undoIds = [...reactivate, ...inserted]
      if (undoIds.length > 0) offerUndo(async () => {
        const { error } = await supabase.from('enrollments').update({ is_active: false }).in('id', undoIds)
        if (error) { toast.error('Failed to undo add operation'); return }
        toast.success('Bulk add reverted'); await reloadQuiet()
      })
    } catch (e) {
      console.error(e); toast.error('Failed to add selected students')
    } finally { setProcessing(false) }
  }

  const removeEnrollments = async (ids: string[]) => {
    if (ids.length === 0) { toast.error('Select at least one enrollment'); return }
    const ok = await confirm(ids.length === 1 ? 'Remove this student from the batch?' : `Remove ${ids.length} selected students from the batch?`, { confirmLabel: 'Remove', destructive: true })
    if (!ok) return
    setProcessing(true)
    try {
      const { error } = await supabase.from('enrollments').update({ is_active: false }).in('id', ids)
      if (error) throw error
      await reloadQuiet()
      toast.success(`Removed ${ids.length} student${plural(ids.length)} from batch`)
      offerUndo(async () => {
        const { error } = await supabase.from('enrollments').update({ is_active: true, enrolled_at: new Date().toISOString() }).in('id', ids)
        if (error) { toast.error('Failed to undo change'); return }
        toast.success('Bulk removal reverted'); await reloadQuiet()
      })
    } catch (e) {
      console.error(e); toast.error('Failed to remove selected students')
    } finally { setProcessing(false) }
  }

  const reassignEnrollments = async (ids: string[]) => {
    if (!batch || !targetBatchId) { toast.error('Select a target batch before moving students'); return }
    if (targetBatchId === batchId) { toast.error('Target batch must be different from the current batch'); return }
    if (ids.length === 0) { toast.error('Select at least one student to move'); return }
    const target = data?.allBatches.find((b) => b.id === targetBatchId)
    if (!target) { toast.error('Target batch not available'); return }
    const ok = await confirm(`Move ${ids.length} selected student(s) to ${target.name}?`, { confirmLabel: 'Move' })
    if (!ok) return
    const rows = enrolled.filter((s) => ids.includes(s.enrollment_id))
    const studentIds = rows.map((s) => s.id)
    if (studentIds.length === 0) { toast.error('No valid selected students found for move'); return }
    setProcessing(true)
    try {
      const [countRes, existingRes, capRes] = await Promise.all([
        supabase.from('enrollments').select('id', { count: 'exact', head: true }).eq('batch_id', targetBatchId).eq('is_active', true),
        supabase.from('enrollments').select('id, student_id, is_active').eq('batch_id', targetBatchId).in('student_id', studentIds),
        supabase.from('batches').select('capacity').eq('id', targetBatchId).single(),
      ])
      if (countRes.error) throw countRes.error
      if (existingRes.error) throw existingRes.error
      const byStudent = new Map((existingRes.data || []).map((r) => [r.student_id, r]))
      const reactivate: string[] = []; const insert: string[] = []; let alreadyActive = 0
      for (const id of studentIds) { const ex = byStudent.get(id); if (!ex) insert.push(id); else if (ex.is_active) alreadyActive++; else reactivate.push(ex.id) }
      const seatsNeeded = reactivate.length + insert.length
      const targetCapacity = capRes.data?.capacity ?? Number.MAX_SAFE_INTEGER
      if ((countRes.count || 0) + seatsNeeded > targetCapacity) { toast.error('Target batch does not have enough capacity for this move'); return }
      const sourceIds = rows.map((s) => s.enrollment_id)
      const { error: deErr } = await supabase.from('enrollments').update({ is_active: false }).in('id', sourceIds)
      if (deErr) throw deErr
      if (reactivate.length > 0) { const { error } = await supabase.from('enrollments').update({ is_active: true, enrolled_at: new Date().toISOString() }).in('id', reactivate); if (error) throw error }
      let inserted: string[] = []
      if (insert.length > 0) {
        const { data: newRows, error } = await supabase.from('enrollments').insert(insert.map((student_id) => ({ student_id, batch_id: targetBatchId, is_active: true }))).select('id')
        if (error) throw error
        inserted = (newRows || []).map((r) => r.id)
      }
      await reloadQuiet()
      toast.success(`Moved ${sourceIds.length} student${plural(sourceIds.length)} to ${target.name}${alreadyActive > 0 ? `, ${alreadyActive} already active in target` : ''}`)
      offerUndo(async () => {
        try {
          const { error: rsErr } = await supabase.from('enrollments').update({ is_active: true, enrolled_at: new Date().toISOString() }).in('id', sourceIds)
          if (rsErr) throw rsErr
          const targetUndo = [...reactivate, ...inserted]
          if (targetUndo.length > 0) { const { error } = await supabase.from('enrollments').update({ is_active: false }).in('id', targetUndo); if (error) throw error }
          toast.success('Bulk move reverted'); await reloadQuiet()
        } catch (e) { console.error(e); toast.error('Failed to undo bulk move') }
      })
    } catch (e) {
      console.error(e); toast.error('Failed to move selected students')
    } finally { setProcessing(false) }
  }

  const toggleIn = (list: string[], id: string) => (list.includes(id) ? list.filter((x) => x !== id) : [...list, id])
  const allFilteredSelected = filteredEnrolled.length > 0 && filteredEnrolled.every((s) => selected.includes(s.enrollment_id))
  const allAvailSelected = filteredAvailable.length > 0 && filteredAvailable.every((s) => selectedAvailable.includes(s.id))

  if (loading && !data) return <Screen><LoadingState label="Loading..." /></Screen>
  if (error && !data) return <Screen><ErrorState error={error} onRetry={refetch} /></Screen>
  if (!batch) return <Screen><EmptyState title="Batch not found" /></Screen>

  return (
    <Screen refreshing={refreshing} onRefresh={refresh} bottomInset={undo ? 72 : 0}>
      <Button title="Back to Batches" variant="ghost" size="sm" onPress={() => navigation.navigate('AdminTabs', { screen: 'AdminBatches' })} icon={<ArrowLeft size={16} color={colors.primary} />} style={{ alignSelf: 'flex-start' }} />
      <View>
        <Text variant="title">Batch Roster Manager</Text>
        <Text variant="caption" tone="muted">{batch.name} - {batch.subject} - Capacity {enrolled.length}/{batch.capacity}</Text>
      </View>
      <StatGrid>
        <StatTile label="Enrolled" value={enrolled.length} color={palette.indigo[600]} />
        <StatTile label="Available" value={available.length} color={palette.emerald[600]} />
        <StatTile label="Remaining Seats" value={remainingSeats} color={palette.amber[600]} />
        <StatTile label="Selected" value={selected.length} color={palette.blue[600]} />
      </StatGrid>
      <Input placeholder="Search enrolled students..." value={rosterSearch} onChangeText={setRosterSearch} left={<Search size={18} color={colors.mutedForeground} />} />
      {rosterSearch !== rq ? <Text variant="small" tone="muted">Updating roster results...</Text> : null}
      <Button title="Add Students" onPress={() => { setAddSearch(''); setSelectedAvailable([]); setAddOpen(true) }} disabled={processing || remainingSeats === 0} icon={<UserPlus size={16} color={palette.white} />} fullWidth />

      {undo ? (
        <View style={[styles.undoBar, { backgroundColor: isDark ? palette.slate[800] : palette.slate[900] }]}>
          <Text variant="label" tone="inverse" style={{ flex: 1 }}>Change applied</Text>
          <Button title="Undo" size="sm" variant="secondary" onPress={runUndo} disabled={processing} />
        </View>
      ) : null}

      <Card>
        <Text variant="heading">Enrolled Students ({enrolled.length})</Text>
        <View style={[styles.bulk, { borderColor: colors.border }]}>
          <View style={styles.rowWrap}>
            <Button title={allFilteredSelected ? 'Unselect Filtered' : 'Select Filtered'} size="sm" variant="outline" onPress={() => setSelected(allFilteredSelected ? selected.filter((id) => !filteredEnrolled.some((s) => s.enrollment_id === id)) : [...new Set([...selected, ...filteredEnrolled.map((s) => s.enrollment_id)])])} disabled={processing || filteredEnrolled.length === 0} />
            <Button title="Remove Selected" size="sm" variant="destructive" onPress={() => removeEnrollments(selected)} disabled={processing || selected.length === 0} />
          </View>
          <Select placeholder="Select target batch for move" value={targetBatchId || null} onChange={setTargetBatchId} options={(data?.allBatches || []).filter((b) => b.id !== batchId).map((b) => ({ value: b.id, label: `${b.name}${b.subject ? ` - ${b.subject}` : ''}` }))} searchable />
          <Button title="Move Selected" size="sm" onPress={() => reassignEnrollments(selected)} disabled={processing || selected.length === 0 || !targetBatchId} icon={<Users size={14} color={palette.white} />} />
        </View>
        {filteredEnrolled.length === 0 ? <Text variant="caption" tone="muted" style={{ textAlign: 'center', paddingVertical: spacing.lg }}>No students found for this search</Text> : filteredEnrolled.map((s) => (
          <CheckRow key={s.enrollment_id} checked={selected.includes(s.enrollment_id)} onToggle={() => setSelected((l) => toggleIn(l, s.enrollment_id))} title={s.full_name || 'No name'} subtitle={`${s.email} · Enrolled: ${new Date(s.enrolled_at).toLocaleDateString()}`} disabled={processing}
            right={<Button title="Remove" size="sm" variant="ghost" onPress={() => removeEnrollments([s.enrollment_id])} disabled={processing} style={{ paddingHorizontal: spacing.sm }} />} />
        ))}
      </Card>

      <Sheet visible={addOpen} onClose={() => setAddOpen(false)} title="Add Students to Batch" subtitle={`Remaining seats: ${remainingSeats}`} maxHeight="85%"
        footer={<Button title="Close" variant="outline" onPress={() => setAddOpen(false)} fullWidth />}>
        <Input placeholder="Search available students..." value={addSearch} onChangeText={setAddSearch} left={<Search size={18} color={colors.mutedForeground} />} />
        {addSearch !== aq ? <Text variant="small" tone="muted">Updating available student matches...</Text> : null}
        <View style={styles.rowWrap}>
          <Button title={allAvailSelected ? 'Unselect Filtered' : 'Select Filtered'} size="sm" variant="outline" onPress={() => setSelectedAvailable(allAvailSelected ? selectedAvailable.filter((id) => !filteredAvailable.some((s) => s.id === id)) : [...new Set([...selectedAvailable, ...filteredAvailable.map((s) => s.id)])])} disabled={processing || filteredAvailable.length === 0} />
          <Button title={`Add Selected (${selectedAvailable.length})`} size="sm" onPress={() => enrollStudents(selectedAvailable, true)} disabled={processing || selectedAvailable.length === 0} loading={processing} />
        </View>
        {filteredAvailable.length === 0 ? <Text variant="caption" tone="muted" style={{ textAlign: 'center', paddingVertical: spacing.lg }}>No available students</Text> : availableRows.visible.map((s) => (
          <CheckRow key={s.id} checked={selectedAvailable.includes(s.id)} onToggle={() => setSelectedAvailable((l) => toggleIn(l, s.id))} title={labelOf(s)} subtitle={s.email} disabled={processing}
            right={<Button title="Add" size="sm" variant="ghost" onPress={() => enrollStudents([s.id])} disabled={processing} style={{ paddingHorizontal: spacing.sm }} />} />
        ))}
        {availableRows.remaining > 0 ? <Button title={`Show ${Math.min(availableRows.remaining, 40)} more (${availableRows.remaining} left)`} variant="outline" size="sm" onPress={availableRows.showMore} style={{ marginTop: spacing.md }} /> : null}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  bulk: { gap: spacing.sm, paddingVertical: spacing.md, marginVertical: spacing.sm, borderTopWidth: StyleSheet.hairlineWidth, borderBottomWidth: StyleSheet.hairlineWidth },
  rowWrap: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  undoBar: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg },
})
