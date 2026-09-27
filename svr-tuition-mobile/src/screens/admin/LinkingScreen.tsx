import { confirm } from '../../lib/confirm'
import React, { useEffect, useMemo, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { AlertTriangle, Lock, Search, Trash2, Wrench } from 'lucide-react-native'
import { Button, Card, CardHeader, ErrorState, IconButton, Input, LoadingState, Screen, Select, Text, useToast, ShowMore } from '../../components/ui'
import { CheckRow } from './components/CheckRow'
import { useAsyncData } from '../../hooks/useAsyncData'
import { useWindowed } from '../../hooks/useWindowed'
import { supabase } from '../../lib/supabase'
import type { AdminScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'

type BasicProfile = { id: string; full_name: string | null; email: string }
type BatchItem = { id: string; name: string; subject: string; is_active: boolean }
type EnrollmentItem = { id: string; student_id: string; batch_id: string; is_active: boolean; enrolled_at: string }
type BatchTutorItem = { id: string; batch_id: string; tutor_id: string; is_primary: boolean; assigned_at: string }
type ParentStudentItem = { id: string; parent_id: string; student_id: string; relationship: string; is_primary: boolean; created_at: string }
type Data = { students: BasicProfile[]; tutors: BasicProfile[]; parents: BasicProfile[]; batches: BatchItem[]; enrollments: EnrollmentItem[]; batchTutors: BatchTutorItem[]; parentLinks: ParentStudentItem[]; warnings: string[]; parentLinkingAvailable: boolean }

const profileLabel = (p: BasicProfile | undefined) => (p ? p.full_name || p.email : 'Unknown')

async function loadLinking(): Promise<Data> {
  const [studentRes, tutorRes, parentRes, batchRes, enrollmentRes, batchTutorRes, parentLinkRes] = await Promise.all([
    supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('full_name'),
    supabase.from('profiles').select('id, full_name, email').eq('role', 'tutor').eq('is_active', true).order('full_name'),
    supabase.from('profiles').select('id, full_name, email').eq('role', 'parent').eq('is_active', true).order('full_name'),
    supabase.from('batches').select('id, name, subject, is_active').eq('is_active', true).order('name'),
    supabase.from('enrollments').select('id, student_id, batch_id, is_active, enrolled_at').eq('is_active', true).order('enrolled_at', { ascending: false }),
    supabase.from('batch_tutors').select('id, batch_id, tutor_id, is_primary, assigned_at').order('assigned_at', { ascending: false }),
    supabase.from('parent_student').select('id, parent_id, student_id, relationship, is_primary, created_at').order('created_at', { ascending: false }),
  ])
  const required: [string, { message?: string } | null][] = [['Students', studentRes.error], ['Tutors', tutorRes.error], ['Batches', batchRes.error], ['Enrollments', enrollmentRes.error], ['Batch tutors', batchTutorRes.error]]
  const failed = required.filter((e) => e[1])
  if (failed.length > 0) throw new Error(`Failed to load linking data: ${failed.map(([n, e]) => `${n}: ${e?.message || 'unknown error'}`).join(' | ')}`)
  const warnings: string[] = []
  let parentLinkingAvailable = true
  if (parentRes.error) { warnings.push(`Parent profiles unavailable: ${parentRes.error.message}`); parentLinkingAvailable = false }
  if (parentLinkRes.error) { warnings.push(`Parent links unavailable: ${parentLinkRes.error.message}`); parentLinkingAvailable = false }
  return {
    students: studentRes.data || [], tutors: tutorRes.data || [], parents: parentRes.error ? [] : parentRes.data || [],
    batches: batchRes.data || [], enrollments: enrollmentRes.data || [], batchTutors: batchTutorRes.data || [],
    parentLinks: parentLinkRes.error ? [] : parentLinkRes.data || [], warnings, parentLinkingAvailable,
  }
}

export default function LinkingScreen({ navigation }: AdminScreenProps<'AdminLinking'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(loadLinking, { cacheKey: 'admin-linking' })

  const [repairMode, setRepairMode] = useState(false)
  const [submitting, setSubmitting] = useState(false)
  const [search, setSearch] = useState('')
  const [enrollStudent, setEnrollStudent] = useState('')
  const [enrollBatch, setEnrollBatch] = useState('')
  const [tutor, setTutor] = useState('')
  const [tutorBatch, setTutorBatch] = useState('')
  const [isPrimaryTutor, setIsPrimaryTutor] = useState(true)
  const [parent, setParent] = useState('')
  const [parentStudent, setParentStudent] = useState('')
  const [relationship, setRelationship] = useState('parent')
  const [isPrimaryParent, setIsPrimaryParent] = useState(true)

  // Seed selects from the first row of each list (web behaviour).
  useEffect(() => {
    if (!data) return
    if (!enrollStudent && data.students[0]) setEnrollStudent(data.students[0].id)
    if (!parentStudent && data.students[0]) setParentStudent(data.students[0].id)
    if (!tutor && data.tutors[0]) setTutor(data.tutors[0].id)
    if (!parent && data.parents[0]) setParent(data.parents[0].id)
    if (!enrollBatch && data.batches[0]) setEnrollBatch(data.batches[0].id)
    if (!tutorBatch && data.batches[0]) setTutorBatch(data.batches[0].id)
  }, [data, enrollStudent, parentStudent, tutor, parent, enrollBatch, tutorBatch])

  const maps = useMemo(() => ({
    student: new Map((data?.students || []).map((s) => [s.id, s])),
    tutor: new Map((data?.tutors || []).map((t) => [t.id, t])),
    parent: new Map((data?.parents || []).map((p) => [p.id, p])),
    batch: new Map((data?.batches || []).map((b) => [b.id, b])),
  }), [data])

  const q = search.trim().toLowerCase()
  const batchText = (id: string) => `${maps.batch.get(id)?.name || ''} ${maps.batch.get(id)?.subject || ''}`.toLowerCase()
  // Memoized so useWindowed only resets when the data or search actually changes.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  const filteredEnrollments = useMemo(() => (data?.enrollments || []).filter((i) => !q || profileLabel(maps.student.get(i.student_id)).toLowerCase().includes(q) || batchText(i.batch_id).includes(q)), [data, maps, q])
  const filteredTutorLinks = useMemo(() => (data?.batchTutors || []).filter((i) => !q || profileLabel(maps.tutor.get(i.tutor_id)).toLowerCase().includes(q) || batchText(i.batch_id).includes(q)), [data, maps, q])
  const filteredParentLinks = useMemo(() => (data?.parentLinks || []).filter((i) => !q || profileLabel(maps.parent.get(i.parent_id)).toLowerCase().includes(q) || profileLabel(maps.student.get(i.student_id)).toLowerCase().includes(q) || (i.relationship || '').toLowerCase().includes(q)), [data, maps, q])
  const enrollmentRows = useWindowed(filteredEnrollments)
  const parentRows = useWindowed(filteredParentLinks)
  const tutorRows = useWindowed(filteredTutorLinks)

  const audit = useMemo(() => {
    const enrollments = data?.enrollments || []; const batchTutors = data?.batchTutors || []; const parentLinks = data?.parentLinks || []; const batches = data?.batches || []
    const enrollmentReferenceIssues = enrollments.filter((i) => !maps.student.has(i.student_id) || !maps.batch.has(i.batch_id)).length
    const tutorReferenceIssues = batchTutors.filter((i) => !maps.tutor.has(i.tutor_id) || !maps.batch.has(i.batch_id)).length
    const parentReferenceIssues = parentLinks.filter((i) => !maps.parent.has(i.parent_id) || !maps.student.has(i.student_id)).length
    const linkCount = new Map<string, number>(); const primaryCount = new Map<string, number>()
    for (const bt of batchTutors) { linkCount.set(bt.batch_id, (linkCount.get(bt.batch_id) || 0) + 1); if (bt.is_primary) primaryCount.set(bt.batch_id, (primaryCount.get(bt.batch_id) || 0) + 1) }
    const batchesWithoutTutorLinks = batches.filter((b) => (linkCount.get(b.id) || 0) === 0).length
    const batchesWithMultiplePrimaryTutors = batches.filter((b) => (primaryCount.get(b.id) || 0) > 1).length
    return { enrollmentReferenceIssues, tutorReferenceIssues, parentReferenceIssues, batchesWithoutTutorLinks, batchesWithMultiplePrimaryTutors, total: enrollmentReferenceIssues + tutorReferenceIssues + parentReferenceIssues + batchesWithoutTutorLinks + batchesWithMultiplePrimaryTutors }
  }, [data, maps])

  const guard = () => { if (!repairMode) { toast.error('Enable Repair Mode before making manual link changes'); return false } return true }
  const run = async (fn: () => Promise<void>, failMsg: string) => {
    setSubmitting(true)
    try { await fn(); await refetch() } catch (e) { console.error(e); toast.error(failMsg) } finally { setSubmitting(false) }
  }

  const addEnrollment = () => {
    if (!guard()) return
    if (!enrollStudent || !enrollBatch) { toast.error('Select student and batch'); return }
    run(async () => {
      const { data: existing, error } = await supabase.from('enrollments').select('id, is_active').eq('student_id', enrollStudent).eq('batch_id', enrollBatch).maybeSingle()
      if (error) throw error
      if (existing?.is_active) { toast.info('Student is already enrolled in this batch'); return }
      if (existing) {
        const { error: uErr } = await supabase.from('enrollments').update({ is_active: true, enrolled_at: new Date().toISOString() }).eq('id', existing.id)
        if (uErr) throw uErr
        toast.success('Enrollment reactivated')
      } else {
        const { error: iErr } = await supabase.from('enrollments').insert({ student_id: enrollStudent, batch_id: enrollBatch, is_active: true })
        if (iErr) throw iErr
        toast.success('Student enrolled successfully')
      }
    }, 'Failed to save enrollment link')
  }
  const removeEnrollment = async (id: string) => { if (!guard() || !(await confirm('Remove this enrollment? The student loses access to the batch.', { confirmLabel: 'Remove', destructive: true }))) return; run(async () => { const { error } = await supabase.from('enrollments').update({ is_active: false }).eq('id', id); if (error) throw error; toast.success('Enrollment removed') }, 'Failed to remove enrollment') }

  const addTutorLink = () => {
    if (!guard()) return
    if (!tutor || !tutorBatch) { toast.error('Select tutor and batch'); return }
    run(async () => {
      if (isPrimaryTutor) await supabase.from('batch_tutors').update({ is_primary: false }).eq('batch_id', tutorBatch)
      const { data: existing } = await supabase.from('batch_tutors').select('id').eq('tutor_id', tutor).eq('batch_id', tutorBatch).maybeSingle()
      if (existing?.id) {
        const { error } = await supabase.from('batch_tutors').update({ is_primary: isPrimaryTutor }).eq('id', existing.id); if (error) throw error
        toast.success('Tutor link updated')
      } else {
        const { error } = await supabase.from('batch_tutors').insert({ tutor_id: tutor, batch_id: tutorBatch, is_primary: isPrimaryTutor }); if (error) throw error
        toast.success('Tutor linked to batch')
      }
    }, 'Failed to save tutor-batch link')
  }
  const removeTutorLink = async (id: string) => { if (!guard() || !(await confirm('Remove this tutor from the batch? This cannot be undone.', { confirmLabel: 'Remove', destructive: true }))) return; run(async () => { const { error } = await supabase.from('batch_tutors').delete().eq('id', id); if (error) throw error; toast.success('Tutor link removed') }, 'Failed to remove tutor-batch link') }

  const addParentLink = () => {
    if (!guard()) return
    if (!data?.parentLinkingAvailable) { toast.error('Parent linking is unavailable in this database setup'); return }
    if (!parent || !parentStudent) { toast.error('Select parent and student'); return }
    run(async () => {
      if (isPrimaryParent) await supabase.from('parent_student').update({ is_primary: false }).eq('student_id', parentStudent)
      const { data: existing } = await supabase.from('parent_student').select('id').eq('parent_id', parent).eq('student_id', parentStudent).maybeSingle()
      const rel = relationship.trim() || 'parent'
      if (existing?.id) {
        const { error } = await supabase.from('parent_student').update({ relationship: rel, is_primary: isPrimaryParent }).eq('id', existing.id); if (error) throw error
        toast.success('Parent-student link updated')
      } else {
        const { error } = await supabase.from('parent_student').insert({ parent_id: parent, student_id: parentStudent, relationship: rel, is_primary: isPrimaryParent }); if (error) throw error
        toast.success('Parent linked to student')
      }
    }, 'Failed to save parent-student link')
  }
  const removeParentLink = async (id: string) => { if (!guard() || !(await confirm('Unlink this parent from the student? The parent loses access to the child records.', { confirmLabel: 'Unlink', destructive: true }))) return; run(async () => { const { error } = await supabase.from('parent_student').delete().eq('id', id); if (error) throw error; toast.success('Parent-student link removed') }, 'Failed to remove parent-student link') }

  const studentOpts = (data?.students || []).map((s) => ({ value: s.id, label: profileLabel(s) }))
  const tutorOpts = (data?.tutors || []).map((t) => ({ value: t.id, label: profileLabel(t) }))
  const parentOpts = (data?.parents || []).map((p) => ({ value: p.id, label: profileLabel(p) }))
  const batchOpts = (data?.batches || []).map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}` }))
  const amber = isDark ? palette.amber[400] : palette.amber[700]
  const emerald = isDark ? palette.emerald[400] : palette.emerald[700]

  const tile = (label: string, value: number) => (
    <View key={label} style={[styles.tile, { backgroundColor: colors.surface }]}>
      <Text variant="small" tone="muted" numberOfLines={2}>{label}</Text>
      <Text variant="heading" style={{ color: value > 0 ? amber : emerald }}>{value}</Text>
    </View>
  )
  const auditRow = (key: string, title: string, subtitle: string, extra: string | null, onRemove: () => void) => (
    <View key={key} style={[styles.auditRow, { borderColor: colors.border }]}>
      <View style={{ flex: 1 }}>
        <Text variant="label">{title}</Text>
        <Text variant="small" tone="muted">{subtitle}</Text>
        {extra ? <Text variant="small" style={{ color: emerald }}>{extra}</Text> : null}
      </View>
      <IconButton label="Remove link" onPress={onRemove} disabled={!repairMode || submitting} size={40} style={{ opacity: repairMode ? 1 : 0.4 }}><Trash2 size={16} color={palette.red[600]} /></IconButton>
    </View>
  )

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View>
        <Text variant="title">Link Audit & Repair Center</Text>
        <Text variant="caption" tone="muted">This page is for exceptional repair cases only. Use the Batch Wizard for standard onboarding and assignment flows.</Text>
      </View>
      <View style={styles.rowWrap}>
        <Button title="Open Batch Wizard" variant="outline" size="sm" onPress={() => navigation.navigate('AdminTabs', { screen: 'AdminBatches' })} />
        <Button title={repairMode ? 'Disable Repair Mode' : 'Enable Repair Mode'} variant={repairMode ? 'destructive' : 'secondary'} size="sm" onPress={() => setRepairMode((v) => !v)} icon={<Wrench size={14} color={repairMode ? palette.white : colors.secondaryForeground} />} />
      </View>

      {loading && !data ? <LoadingState /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : data ? (
        <>
          {data.warnings.length > 0 ? (
            <Card style={{ borderColor: palette.amber[200], backgroundColor: isDark ? 'rgba(245,158,11,0.08)' : palette.amber[50] }}>
              <View style={styles.rowGap}><AlertTriangle size={18} color={amber} /><Text variant="subheading" style={{ color: amber, flex: 1 }}>Some optional linking data could not be loaded</Text></View>
              {data.warnings.map((w) => <Text key={w} variant="small" style={{ color: amber }}>• {w}</Text>)}
            </Card>
          ) : null}

          <Card>
            <CardHeader title="Audit Snapshot" subtitle="Review these signals first. Manual repairs should only be used when records are inconsistent." />
            <View style={[styles.pill, { backgroundColor: audit.total > 0 ? (isDark ? 'rgba(245,158,11,0.18)' : palette.amber[100]) : (isDark ? 'rgba(16,185,129,0.18)' : palette.emerald[100]) }]}>
              <Text variant="small" style={{ color: audit.total > 0 ? amber : emerald }}>{audit.total > 0 ? `${audit.total} issue signals detected` : 'No immediate issue signals'}</Text>
            </View>
            <View style={styles.tiles}>
              {tile('Enrollment refs', audit.enrollmentReferenceIssues)}
              {tile('Tutor refs', audit.tutorReferenceIssues)}
              {tile('Parent refs', audit.parentReferenceIssues)}
              {tile('Batches without tutors', audit.batchesWithoutTutorLinks)}
              {tile('Multi-primary tutors', audit.batchesWithMultiplePrimaryTutors)}
            </View>
          </Card>

          <Input placeholder="Search audit records by name, batch, subject..." value={search} onChangeText={setSearch} left={<Search size={18} color={colors.mutedForeground} />} />

          {repairMode ? (
            <>
              <Card>
                <CardHeader title="Repair Student-Batch Link" />
                <View style={{ gap: spacing.md }}>
                  <Select label="Student" value={enrollStudent || null} onChange={setEnrollStudent} options={studentOpts} searchable />
                  <Select label="Batch" value={enrollBatch || null} onChange={setEnrollBatch} options={batchOpts} searchable />
                  <Button title="Apply Enrollment Repair" onPress={addEnrollment} loading={submitting} />
                </View>
              </Card>
              <Card>
                <CardHeader title="Repair Tutor-Batch Link" />
                <View style={{ gap: spacing.md }}>
                  <Select label="Tutor" value={tutor || null} onChange={setTutor} options={tutorOpts} searchable />
                  <Select label="Batch" value={tutorBatch || null} onChange={setTutorBatch} options={batchOpts} searchable />
                  <CheckRow compact checked={isPrimaryTutor} onToggle={() => setIsPrimaryTutor((v) => !v)} title="Set as primary tutor for this batch" />
                  <Button title="Apply Tutor Link Repair" onPress={addTutorLink} loading={submitting} />
                </View>
              </Card>
              <Card>
                <CardHeader title="Repair Parent-Student Link" />
                <View style={{ gap: spacing.md }}>
                  <Select label="Parent" placeholder={parentOpts.length === 0 ? 'No parent profiles found' : 'Select parent'} value={parent || null} onChange={setParent} options={parentOpts} searchable disabled={!data.parentLinkingAvailable} />
                  <Select label="Student" value={parentStudent || null} onChange={setParentStudent} options={studentOpts} searchable />
                  <Input placeholder="Relationship (parent, guardian...)" value={relationship} onChangeText={setRelationship} />
                  <CheckRow compact checked={isPrimaryParent} onToggle={() => setIsPrimaryParent((v) => !v)} title="Set as primary guardian" />
                  <Button title="Apply Parent Link Repair" onPress={addParentLink} loading={submitting} disabled={!data.parentLinkingAvailable} />
                </View>
              </Card>
            </>
          ) : (
            <Card style={{ borderColor: isDark ? 'rgba(59,130,246,0.4)' : palette.blue[200], backgroundColor: isDark ? 'rgba(59,130,246,0.08)' : palette.blue[50] }}>
              <View style={styles.rowGap}><Lock size={18} color={palette.blue[600]} /><Text variant="subheading" style={{ flex: 1 }}>Repair mode is currently locked</Text></View>
              <Text variant="caption" tone="muted" style={{ marginTop: 4 }}>Keep manual mutation controls disabled during normal operations. Enable Repair Mode only when resolving data inconsistencies.</Text>
            </Card>
          )}

          <Card>
            <CardHeader title={`Enrollment Audit Records (${filteredEnrollments.length})`} />
            {filteredEnrollments.length === 0 ? <Text variant="caption" tone="muted">No enrollment links</Text> : enrollmentRows.visible.map((l) => auditRow(l.id, profileLabel(maps.student.get(l.student_id)), `${maps.batch.get(l.batch_id)?.name || 'Unknown batch'} - ${maps.batch.get(l.batch_id)?.subject || ''}`, null, () => removeEnrollment(l.id)))}
            {enrollmentRows.remaining > 0 ? <Button title={`Show ${Math.min(enrollmentRows.remaining, 40)} more (${enrollmentRows.remaining} left)`} variant="outline" size="sm" onPress={enrollmentRows.showMore} style={{ marginTop: spacing.md }} /> : null}
          </Card>
          <Card>
            <CardHeader title={`Tutor Audit Records (${filteredTutorLinks.length})`} />
            {filteredTutorLinks.length === 0 ? <Text variant="caption" tone="muted">No tutor links</Text> : tutorRows.visible.map((l) => auditRow(l.id, profileLabel(maps.tutor.get(l.tutor_id)), `${maps.batch.get(l.batch_id)?.name || 'Unknown batch'} - ${maps.batch.get(l.batch_id)?.subject || ''}`, l.is_primary ? 'Primary tutor' : null, () => removeTutorLink(l.id)))}
            <ShowMore remaining={tutorRows.remaining} pageSize={tutorRows.pageSize} onPress={tutorRows.showMore} />
          </Card>
          <Card>
            <CardHeader title={`Parent Audit Records (${filteredParentLinks.length})`} />
            {filteredParentLinks.length === 0 ? <Text variant="caption" tone="muted">No parent links</Text> : parentRows.visible.map((l) => auditRow(l.id, profileLabel(maps.parent.get(l.parent_id)), `${profileLabel(maps.student.get(l.student_id))} · ${l.relationship}${l.is_primary ? ' - Primary' : ''}`, null, () => removeParentLink(l.id)))}
            {parentRows.remaining > 0 ? <Button title={`Show ${Math.min(parentRows.remaining, 40)} more (${parentRows.remaining} left)`} variant="outline" size="sm" onPress={parentRows.showMore} style={{ marginTop: spacing.md }} /> : null}
          </Card>
        </>
      ) : null}
    </Screen>
  )
}

const styles = StyleSheet.create({
  rowWrap: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  rowGap: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  pill: { alignSelf: 'flex-start', paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full, marginBottom: spacing.md },
  tiles: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  tile: { flexGrow: 1, flexBasis: '30%', padding: spacing.md, borderRadius: radius.md, gap: 2 },
  auditRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingVertical: spacing.sm, borderBottomWidth: StyleSheet.hairlineWidth },
})
