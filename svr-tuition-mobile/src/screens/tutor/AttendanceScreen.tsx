import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { AlertCircle, BellRing, Calendar, Check, Clock, MessageCircle, RefreshCcw, Save, Search, Users, X } from 'lucide-react-native'
import { Button, Card, DateField, Input, LoadingState, Screen, Segmented, Select, Sheet, Text, useToast, ShowMore } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { isOnlineNow } from '../../hooks/useOnline'
import { api } from '../../lib/api'
import { supabase } from '../../lib/supabase'
import { openWhatsApp, toWhatsAppNumber } from '../../lib/whatsapp'
import { onQueueEvent, sendOrQueue } from '../../lib/offline-queue'
import { storage, KEYS } from '../../lib/storage'
import { getTodayIST } from '../../lib/date-utils'
import { haptics } from '../../lib/haptics'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import type { AttendanceStatus, Batch, Profile } from '../../types/database'
import { useWindowed } from '../../hooks/useWindowed'

type StudentAttendance = { id: string; full_name: string | null; email: string; status: AttendanceStatus; phone?: string | null }
type AttendanceFilter = 'all' | AttendanceStatus
type Cached = { students: StudentAttendance[]; initialStatusByStudent: Record<string, AttendanceStatus>; savedAt: string | null }

const CACHE_TTL = 20 * 60 * 1000

function buildStatusMap(students: StudentAttendance[]): Record<string, AttendanceStatus> {
  return Object.fromEntries(students.map((s) => [s.id, s.status]))
}

function formatSavedAt(savedAt: string | null, isPending: boolean, isFailed: boolean) {
  if (!savedAt) return 'Not saved yet'
  const parsed = new Date(savedAt)
  if (Number.isNaN(parsed.getTime())) return 'Saved just now'
  const t = parsed.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
  if (isPending) return `Queued for sync at ${t}`
  if (isFailed) return `Sync failed at ${t}`
  return `Last saved at ${t}`
}

const STATUS_TONE: Record<AttendanceStatus, { bg: string; fg: string; solid: string }> = {
  present: { bg: palette.green[100], fg: palette.green[700], solid: palette.green[500] },
  late: { bg: palette.amber[100], fg: palette.amber[700], solid: palette.amber[500] },
  absent: { bg: palette.red[100], fg: palette.red[700], solid: palette.red[500] },
}

export default function AttendanceScreen({ route }: TutorScreenProps<'TutorAttendance'>) {
  const { colors, isDark } = useTheme()
  const insets = useSafeAreaInsets()
  const toast = useToast()
  const { profile } = useAuth()
  const userId = profile!.id
  const today = useMemo(() => getTodayIST(), [])

  const [batches, setBatches] = useState<Batch[]>([])
  const [selectedBatch, setSelectedBatch] = useState<string>(route.params?.batchId || '')
  const [selectedDate, setSelectedDate] = useState(today)
  const [students, setStudents] = useState<StudentAttendance[]>([])
  const [initialStatusByStudent, setInitialStatusByStudent] = useState<Record<string, AttendanceStatus>>({})
  const [selectedStudentIds, setSelectedStudentIds] = useState<string[]>([])
  const [searchQuery, setSearchQuery] = useState('')
  const [statusFilter, setStatusFilter] = useState<AttendanceFilter>('all')
  const [lastSavedAt, setLastSavedAt] = useState<string | null>(null)
  const [pendingSync, setPendingSync] = useState(false)
  const [syncFailure, setSyncFailure] = useState(false)
  // Rows already on the server for this batch+date. Zero rows + untouched roster = an all-absent day that was never saved.
  const [serverRows, setServerRows] = useState(0)
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [refreshing, setRefreshing] = useState(false)
  // Dashboard "Quick mark": pre-set everyone present once, tutor only unticks absentees.
  const presetApplied = useRef(false)
  const [absentAlert, setAbsentAlert] = useState<StudentAttendance[] | null>(null)
  const [alerting, setAlerting] = useState(false)

  const cacheKey = `${KEYS.cachePrefix}attendance:${userId}:${selectedBatch}:${selectedDate}`

  const fetchTutorBatches = useCallback(async () => {
    setLoading(true)
    const { data: batchTutors, error: btErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', userId)
    if (btErr) { toast.error('Unable to load your batch links'); setLoading(false); return }
    if (!batchTutors?.length) { setBatches([]); setSelectedBatch(''); setStudents([]); setLoading(false); return }
    const { data: assigned, error: bErr } = await supabase.from('batches').select('*').in('id', batchTutors.map((bt) => bt.batch_id)).eq('is_active', true)
    if (bErr) { toast.error('Unable to load active batches'); setLoading(false); return }
    const next = [...((assigned || []) as Batch[])].sort((a, b) => a.name.localeCompare(b.name))
    setBatches(next)
    setSelectedBatch((cur) => (cur && next.some((b) => b.id === cur) ? cur : next[0]?.id || ''))
    setLoading(false)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [userId])

  const resetRoster = (list: StudentAttendance[], map: Record<string, AttendanceStatus>, savedAt: string | null) => {
    setStudents(list)
    setInitialStatusByStudent(map)
    setSelectedStudentIds([])
    setSearchQuery('')
    setStatusFilter('all')
    setLastSavedAt(savedAt)
  }

  const fetchStudentsAndAttendance = useCallback(async () => {
    setLoading(true)
    const cached = await storage.getJSON<{ at: number; value: Cached } | null>(cacheKey, null)
    if (cached?.value?.students?.length && Date.now() - cached.at < CACHE_TTL) {
      resetRoster(cached.value.students, cached.value.initialStatusByStudent, cached.value.savedAt || null)
      setLoading(false)
      if (!(await isOnlineNow())) return
    }
    const { data: enrollments } = await supabase.from('enrollments').select('student_id').eq('batch_id', selectedBatch).eq('is_active', true)
    if (!enrollments?.length) { resetRoster([], {}, null); setLoading(false); return }
    const { data: profiles } = await supabase.from('profiles').select('*').in('id', enrollments.map((e) => e.student_id))
    if (!profiles) { resetRoster([], {}, null); setLoading(false); return }
    const { data: existing } = await supabase.from('attendance').select('student_id, status').eq('batch_id', selectedBatch).eq('date', selectedDate)
    const attendanceMap = new Map((existing || []).map((a) => [a.student_id, a.status as AttendanceStatus]))
    setServerRows(attendanceMap.size)
    const list: StudentAttendance[] = (profiles as Profile[])
      .map((p) => ({ id: p.id, full_name: p.full_name, email: p.email, status: attendanceMap.get(p.id) || 'absent', phone: p.father_phone || p.mother_phone || p.phone }))
      .sort((a, b) => (a.full_name || a.email).toLowerCase().localeCompare((b.full_name || b.email).toLowerCase()))
    const map = buildStatusMap(list)
    resetRoster(list, map, null)
    await storage.setJSON(cacheKey, { at: Date.now(), value: { students: list, initialStatusByStudent: map, savedAt: null } })
    setLoading(false)
  }, [cacheKey, selectedBatch, selectedDate])

  useEffect(() => { void fetchTutorBatches() }, [fetchTutorBatches])
  // navigate() to an already-mounted TutorAttendance only updates params; keep the picker in sync.
  useEffect(() => { if (route.params?.batchId) setSelectedBatch(route.params.batchId) }, [route.params?.batchId])
  useEffect(() => { if (selectedBatch && selectedDate) void fetchStudentsAndAttendance() }, [selectedBatch, selectedDate, fetchStudentsAndAttendance])
  useEffect(() => {
    if (route.params?.preset !== 'present' || presetApplied.current || students.length === 0 || selectedBatch !== route.params?.batchId) return
    presetApplied.current = true
    setStudents((prev) => prev.map((s) => ({ ...s, status: 'present' })))
    toast.info('Everyone marked present. Tap absentees, then save.')
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [students.length, route.params?.preset, route.params?.batchId, selectedBatch])

  const filteredStudents = useMemo(() => {
    const q = searchQuery.trim().toLowerCase()
    return students.filter((s) => {
      const name = (s.full_name || s.email).toLowerCase()
      return (!q || name.includes(q) || s.email.toLowerCase().includes(q)) && (statusFilter === 'all' || s.status === statusFilter)
    })
  }, [searchQuery, statusFilter, students])
  const rosterRows = useWindowed(filteredStudents)
  const filteredStudentIds = useMemo(() => filteredStudents.map((s) => s.id), [filteredStudents])
  const selectedStudentSet = useMemo(() => new Set(selectedStudentIds), [selectedStudentIds])
  const unsavedStudentIds = useMemo(() => students.filter((s) => initialStatusByStudent[s.id] !== s.status).map((s) => s.id), [initialStatusByStudent, students])
  const unsavedStudentSet = useMemo(() => new Set(unsavedStudentIds), [unsavedStudentIds])
  const allVisibleStudentsSelected = filteredStudentIds.length > 0 && filteredStudentIds.every((id) => selectedStudentSet.has(id))
  const selectedVisibleCount = filteredStudentIds.filter((id) => selectedStudentSet.has(id)).length
  const hasUnsavedChanges = unsavedStudentIds.length > 0
  const canSave = hasUnsavedChanges || syncFailure || (students.length > 0 && serverRows === 0 && !pendingSync)
  const presentCount = students.filter((s) => s.status === 'present').length
  const lateCount = students.filter((s) => s.status === 'late').length
  const absentCount = students.filter((s) => s.status === 'absent').length

  const updateAttendance = (id: string, status: AttendanceStatus) => {
    haptics.selection()
    setStudents((prev) => prev.map((s) => (s.id === id ? { ...s, status } : s)))
  }
  const toggleStudentSelection = (id: string) => setSelectedStudentIds((prev) => (prev.includes(id) ? prev.filter((x) => x !== id) : [...prev, id]))
  const toggleSelectAllVisible = () => {
    if (filteredStudentIds.length === 0) return
    setSelectedStudentIds((prev) => {
      const set = new Set(prev)
      if (filteredStudentIds.every((id) => set.has(id))) return prev.filter((id) => !filteredStudentIds.includes(id))
      filteredStudentIds.forEach((id) => set.add(id))
      return Array.from(set)
    })
  }
  const applyBulkStatus = (status: AttendanceStatus, target: 'selected' | 'visible' | 'all') => {
    const ids = target === 'selected' ? selectedStudentIds : target === 'visible' ? filteredStudentIds : students.map((s) => s.id)
    if (ids.length === 0) { toast.error(target === 'selected' ? 'Select at least one student first' : 'No students available for this action'); return }
    const set = new Set(ids)
    setStudents((prev) => prev.map((s) => (set.has(s.id) ? { ...s, status } : s)))
    toast.success(`Marked ${ids.length} ${target} student${ids.length === 1 ? '' : 's'} as ${status}`)
  }
  const discardChanges = () => {
    if (unsavedStudentIds.length === 0) return
    setStudents((prev) => prev.map((s) => ({ ...s, status: initialStatusByStudent[s.id] || s.status })))
    toast.success('Unsaved changes discarded')
  }

  // Absentee alert: after saving today's sheet, offer 1-tap WhatsApp / push to each absent student's family (once per student per day).
  const alertKey = `absent-alerts:${selectedBatch}:${selectedDate}`
  const absenceText = (s: StudentAttendance) => {
    const day = new Date(`${selectedDate}T12:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' })
    const batchName = batches.find((b) => b.id === selectedBatch)?.name ?? 'class'
    return `Dear Parent, ${s.full_name || 'your ward'} was marked absent today (${day}) for ${batchName} at SVR Tuition. Please reach out if this is unexpected.`
  }
  const markAlerted = async (ids: string[]) => {
    const done = await storage.getJSON<string[]>(alertKey, [])
    await storage.setJSON(alertKey, [...new Set([...done, ...ids])])
    setAbsentAlert((prev) => { const next = (prev || []).filter((s) => !ids.includes(s.id)); return next.length ? next : null })
  }
  const promptAbsentees = async (list: StudentAttendance[]) => {
    if (selectedDate !== today) return
    const done = new Set(await storage.getJSON<string[]>(alertKey, []))
    const absentees = list.filter((s) => s.status === 'absent' && !done.has(s.id))
    if (absentees.length) setAbsentAlert(absentees)
  }
  const whatsappFamily = async (s: StudentAttendance) => {
    if (await openWhatsApp(s.phone, absenceText(s))) await markAlerted([s.id])
    else toast.error('No parent phone number on this profile')
  }
  const pushAllFamilies = async () => {
    const list = absentAlert || []
    setAlerting(true)
    const sent: string[] = []
    let lastError = ''
    for (const s of list) {
      try {
        await api('/api/notifications/send', { body: { title: 'Absence alert', message: absenceText(s), recipients: `family:${s.id}`, type: 'class', priority: 'high' } })
        sent.push(s.id)
      } catch (e) {
        lastError = e instanceof Error ? e.message : 'Request failed'
      }
    }
    setAlerting(false)
    if (sent.length) { await markAlerted(sent); toast.success(`Alert sent to ${sent.length} famil${sent.length === 1 ? 'y' : 'ies'}`) }
    if (sent.length < list.length) toast.error(`Could not alert ${list.length - sent.length} famil${list.length - sent.length === 1 ? 'y' : 'ies'}`, lastError)
  }

  const saveAttendance = async () => {
    if (!selectedBatch || students.length === 0) { toast.error('Select a batch with enrolled students'); return }
    setSaving(true)
    try {
      const payload = { batchId: selectedBatch, date: selectedDate, entries: students.map((s) => ({ studentId: s.id, status: s.status })) }
      const batchLabel = batches.find((b) => b.id === selectedBatch)?.name ?? 'batch'
      const { queued, result } = await sendOrQueue<{ summary?: { changedRows?: number; unchangedRows?: number; savedAt?: string } }>('/api/tutor/attendance/save-sheet', payload, { kind: 'attendance-save', clientId: `${selectedBatch}:${selectedDate}`, label: `Attendance: ${batchLabel} · ${students.length} students · ${selectedDate}` })
      const nextMap = buildStatusMap(students)
      if (queued) {
        const now = new Date().toISOString()
        setInitialStatusByStudent(nextMap); setLastSavedAt(now); setPendingSync(true); setSyncFailure(false)
        toast.info('You are offline. Attendance queued for sync.')
        await storage.setJSON(cacheKey, { at: Date.now(), value: { students, initialStatusByStudent: nextMap, savedAt: now } })
        return
      }
      const savedAt = result?.summary?.savedAt || new Date().toISOString()
      setInitialStatusByStudent(nextMap); setLastSavedAt(savedAt); setPendingSync(false); setSyncFailure(false)
      await storage.setJSON(cacheKey, { at: Date.now(), value: { students, initialStatusByStudent: nextMap, savedAt } })
      haptics.successPattern()
      toast.success(`Attendance saved (${result?.summary?.changedRows ?? 0} updated, ${result?.summary?.unchangedRows ?? 0} unchanged)`)
      void promptAbsentees(students)
    } catch (error) {
      haptics.errorPattern()
      toast.error(error instanceof Error ? error.message : 'Failed to save attendance')
      setSyncFailure(true)
    } finally {
      setSaving(false)
    }
  }

  useEffect(() => onQueueEvent((event, entry) => {
    if (entry.meta.kind !== 'attendance-save' || entry.meta.clientId !== `${selectedBatch}:${selectedDate}`) return
    if (event === 'flushed') { setPendingSync(false); setSyncFailure(false) }
    else { setPendingSync(false); setSyncFailure(true); toast.error('Attendance sync failed. Please review and save again.') }
  }), [selectedBatch, selectedDate, toast])

  const onRefresh = async () => { setRefreshing(true); await fetchTutorBatches(); if (selectedBatch) await fetchStudentsAndAttendance(); setRefreshing(false) }

  const showRoster = Boolean(selectedBatch) && students.length > 0
  const saveBarHeight = 96

  const statusBtn = (s: StudentAttendance, status: AttendanceStatus, Icon: typeof Check) => {
    const active = s.status === status
    return (
      <Pressable onPress={() => updateAttendance(s.id, status)} accessibilityRole="button" accessibilityLabel={`Mark ${s.full_name || s.email} ${status}`} accessibilityState={{ selected: active }} style={[styles.statusBtn, { backgroundColor: active ? STATUS_TONE[status].solid : colors.muted }]}>
        <Icon size={18} color={active ? palette.white : colors.foreground} />
      </Pressable>
    )
  }

  return (
    <View style={{ flex: 1 }}>
      <Screen refreshing={refreshing} onRefresh={onRefresh} bottomInset={showRoster ? saveBarHeight : 0}>
        <View style={[styles.hero, { backgroundColor: isDark ? colors.card : palette.emerald[50], borderColor: isDark ? colors.cardBorder : palette.emerald[100] }]}>
          <View style={[styles.pill, { backgroundColor: isDark ? colors.surface : palette.white, borderColor: palette.emerald[200] }]}><Users size={12} color={palette.emerald[600]} /><Text variant="small" style={{ color: palette.emerald[700] }}>Attendance Workspace V2</Text></View>
          <Text variant="title">Mark Attendance</Text>
          <Text variant="caption" tone="muted">Update full class rosters quickly with row-level controls, selected bulk actions, and a sticky save state.</Text>
        </View>

        <Card style={{ gap: spacing.md }}>
          <Select label="Select Batch" placeholder="Select a batch" value={selectedBatch} options={batches.map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}` }))} onChange={setSelectedBatch} />
          <DateField label="Select Date" value={selectedDate} onChange={setSelectedDate} maximumDate={new Date()} />
          <Input label="Find Student" placeholder="Search by name or email" value={searchQuery} onChangeText={setSearchQuery} left={<Search size={18} color={colors.mutedForeground} />} />
          <Segmented<AttendanceFilter> value={statusFilter} options={[{ value: 'all', label: 'All statuses' }, { value: 'present', label: 'Present' }, { value: 'late', label: 'Late' }, { value: 'absent', label: 'Absent' }]} onChange={setStatusFilter} scrollable />
          <View style={styles.rowBetween}>
            <Text variant="small" tone="muted">Showing {filteredStudents.length} of {students.length}</Text>
            <Button title="Clear Selection" variant="outline" size="sm" onPress={() => setSelectedStudentIds([])} disabled={selectedStudentIds.length === 0} icon={<RefreshCcw size={14} color={colors.foreground} />} />
          </View>
        </Card>

        {showRoster ? (
          <View style={styles.summaryGrid}>
            {[{ label: 'Present', value: presentCount, color: palette.green[600] }, { label: 'Late', value: lateCount, color: palette.amber[600] }, { label: 'Absent', value: absentCount, color: palette.red[600] }, { label: 'Unsaved', value: unsavedStudentIds.length, color: palette.indigo[600] }].map((s) => (
              <Card key={s.label} style={styles.summary}>
                <Text variant="title" style={{ color: s.color }}>{s.value}</Text>
                <Text variant="small" tone="muted">{s.label}</Text>
              </Card>
            ))}
          </View>
        ) : null}

        {selectedBatch ? (
          <Card>
            <View style={styles.row}><Calendar size={18} color={colors.foreground} /><Text variant="heading">Students ({filteredStudents.length})</Text></View>
            <View style={styles.chips}>
              <Button title={allVisibleStudentsSelected ? 'Unselect Visible' : 'Select Visible'} variant="outline" size="sm" onPress={toggleSelectAllVisible} disabled={filteredStudentIds.length === 0} />
              <Button title="All Present" variant="outline" size="sm" onPress={() => applyBulkStatus('present', 'all')} />
              <Button title="All Absent" variant="outline" size="sm" onPress={() => applyBulkStatus('absent', 'all')} />
              <Button title="Selected Present" variant="outline" size="sm" onPress={() => applyBulkStatus('present', 'selected')} />
              <Button title="Selected Late" variant="outline" size="sm" onPress={() => applyBulkStatus('late', 'selected')} />
              <Button title="Selected Absent" variant="outline" size="sm" onPress={() => applyBulkStatus('absent', 'selected')} />
            </View>
            {selectedStudentIds.length > 0 || selectedVisibleCount > 0 ? (
              <View style={[styles.banner, { backgroundColor: isDark ? 'rgba(99,102,241,0.15)' : palette.indigo[50], borderColor: isDark ? 'rgba(99,102,241,0.4)' : palette.indigo[200] }]}>
                <Text variant="small" style={{ color: isDark ? palette.indigo[400] : palette.indigo[700] }}>{selectedStudentIds.length} selected overall, {selectedVisibleCount} in current view</Text>
              </View>
            ) : null}
            {loading ? <LoadingState label="Loading..." /> : students.length === 0 ? (
              <Text variant="caption" tone="muted" style={{ textAlign: 'center', paddingVertical: spacing.xl }}>No students enrolled in this batch</Text>
            ) : filteredStudents.length === 0 ? (
              <View style={[styles.dashed, { borderColor: colors.border }]}><Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>No students match the current search and status filters.</Text></View>
            ) : (
              <View style={{ gap: spacing.sm, marginTop: spacing.sm }}>
                {rosterRows.visible.map((s) => {
                  const isSelected = selectedStudentSet.has(s.id)
                  const isUnsaved = unsavedStudentSet.has(s.id)
                  const tone = STATUS_TONE[s.status]
                  return (
                    <View key={s.id} style={[styles.studentRow, { borderColor: isSelected ? palette.indigo[400] : colors.border, backgroundColor: isSelected ? (isDark ? 'rgba(99,102,241,0.12)' : palette.indigo[50]) : 'transparent' }]}>
                      <Pressable onPress={() => toggleStudentSelection(s.id)} accessibilityRole="checkbox" accessibilityState={{ checked: isSelected }} accessibilityLabel={`Select ${s.full_name || s.email}`} hitSlop={8} style={[styles.checkbox, { borderColor: isSelected ? palette.indigo[600] : colors.inputBorder, backgroundColor: isSelected ? palette.indigo[600] : 'transparent' }]}>
                        {isSelected ? <Check size={14} color={palette.white} /> : null}
                      </Pressable>
                      <View style={{ flex: 1, minWidth: 0 }}>
                        <Text variant="label" numberOfLines={1}>{s.full_name || 'No name'}</Text>
                        <Text variant="small" tone="muted" numberOfLines={1}>{s.email}</Text>
                        <View style={[styles.row, { marginTop: 4 }]}>
                          <View style={[styles.statusPill, { backgroundColor: isDark ? `${tone.solid}33` : tone.bg }]}><Text style={{ fontSize: 10, fontWeight: '700', textTransform: 'uppercase', letterSpacing: 0.5, color: isDark ? tone.solid : tone.fg }}>{s.status}</Text></View>
                          {isUnsaved ? <Text variant="small" style={{ color: palette.indigo[500] }}>Unsaved</Text> : null}
                        </View>
                      </View>
                      <View style={[styles.row, { gap: 6 }]}>
                        {statusBtn(s, 'present', Check)}
                        {statusBtn(s, 'late', Clock)}
                        {statusBtn(s, 'absent', X)}
                      </View>
                    </View>
                  )
                })}
                <ShowMore remaining={rosterRows.remaining} pageSize={rosterRows.pageSize} onPress={rosterRows.showMore} />
              </View>
            )}
          </Card>
        ) : null}
      </Screen>

      {showRoster ? (
        <View style={[styles.saveBar, { backgroundColor: colors.card, borderTopColor: colors.border, paddingBottom: insets.bottom + spacing.sm }]}>
          <View style={[styles.row, { flex: 1, alignItems: 'flex-start' }]}>
            <AlertCircle size={16} color={hasUnsavedChanges ? palette.amber[500] : palette.emerald[500]} style={{ marginTop: 2 }} />
            <View style={{ flex: 1 }}>
              <Text variant="label">{syncFailure ? 'Sync failed - please review and retry' : hasUnsavedChanges ? `${unsavedStudentIds.length} unsaved change${unsavedStudentIds.length === 1 ? '' : 's'}` : 'All changes are saved'}</Text>
              <Text variant="small" tone="muted">{formatSavedAt(lastSavedAt, pendingSync, syncFailure)}</Text>
            </View>
          </View>
          <View style={[styles.row, { gap: spacing.sm }]}>
            <Button title="Discard" variant="outline" size="sm" onPress={discardChanges} disabled={!hasUnsavedChanges || saving} />
            <Button title={saving ? 'Saving...' : hasUnsavedChanges ? `Save ${unsavedStudentIds.length}` : syncFailure ? 'Retry Save' : pendingSync ? 'Queued' : 'Saved'} size="sm" onPress={saveAttendance} disabled={!canSave || saving} loading={saving} icon={<Save size={16} color={palette.white} />} />
          </View>
        </View>
      ) : null}

      <Sheet visible={!!absentAlert} onClose={() => !alerting && setAbsentAlert(null)} title={`Notify ${absentAlert?.length ?? 0} absentee famil${absentAlert?.length === 1 ? 'y' : 'ies'}?`} subtitle="Parents get an instant alert. Skip if the absence was already informed."
        footer={<><Button title="Skip" variant="outline" onPress={() => setAbsentAlert(null)} disabled={alerting} style={{ flex: 1 }} /><Button title={alerting ? 'Sending...' : 'Push alert to all'} onPress={pushAllFamilies} loading={alerting} disabled={alerting} icon={<BellRing size={16} color={palette.white} />} style={{ flex: 1 }} /></>}>
        {(absentAlert || []).map((s) => (
          <View key={s.id} style={[styles.studentRow, { borderColor: colors.border }]}>
            <View style={{ flex: 1, minWidth: 0 }}>
              <Text variant="label" numberOfLines={1}>{s.full_name || s.email}</Text>
              <Text variant="small" tone="muted" numberOfLines={1}>{s.phone || 'No parent phone on file'}</Text>
            </View>
            {toWhatsAppNumber(s.phone) ? <Button title="WhatsApp" size="sm" variant="outline" onPress={() => whatsappFamily(s)} disabled={alerting} icon={<MessageCircle size={14} color={palette.green[600]} />} /> : null}
          </View>
        ))}
      </Sheet>
    </View>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, borderWidth: 1, padding: spacing.xl, gap: spacing.sm },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 6, alignSelf: 'flex-start', paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full, borderWidth: 1 },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  summaryGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  summary: { flexGrow: 1, flexBasis: '46%', alignItems: 'center', padding: spacing.md },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm, marginTop: spacing.md },
  banner: { borderWidth: 1, borderRadius: radius.md, padding: spacing.sm, marginTop: spacing.md },
  dashed: { borderWidth: 1, borderStyle: 'dashed', borderRadius: radius.lg, padding: spacing.xl, marginTop: spacing.md },
  studentRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, borderWidth: 1, borderRadius: radius.lg, padding: spacing.sm },
  checkbox: { width: 22, height: 22, borderRadius: 6, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
  statusPill: { paddingHorizontal: 8, paddingVertical: 2, borderRadius: radius.full },
  statusBtn: { width: 40, height: TOUCH_TARGET - 4, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  saveBar: { position: 'absolute', left: 0, right: 0, bottom: 0, borderTopWidth: 1, padding: spacing.md, flexDirection: 'row', alignItems: 'center', gap: spacing.md },
})
