import React, { useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { Folder, Plus, RefreshCw, Trash2, User, Users } from 'lucide-react-native'
import { Button, Card, CardHeader, ErrorState, IconButton, KeyValue, LoadingState, Screen, Segmented, Select, Sheet, Text, useToast } from '../../components/ui'
import { useAsyncData } from '../../hooks/useAsyncData'
import { api } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { supabase } from '../../lib/supabase'
import type { AdminScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'

type Assignment = { id: string; folder_id: string; batch_id: string | null; student_id: string | null; assigned_at: string; folder: { drive_folder_id: string; name: string } | null; batch?: { name: string } | null; student?: { full_name: string | null } | null }
type DriveFolder = { id: string; name: string; description?: string }
type Target = 'batch' | 'student'
type Data = { assignments: Assignment[]; batches: { id: string; name: string }[]; students: { id: string; full_name: string | null; email: string }[] }

const msg = (e: unknown, fallback: string) => (e instanceof Error && e.message ? e.message : fallback)

export default function QuestionPapersScreen(_props: AdminScreenProps<'AdminQuestionPapers'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(async () => {
    const [assign, b, s] = await Promise.all([
      api<{ assignments?: Assignment[]; error?: string }>('/api/admin/question-papers/assignments'),
      supabase.from('batches').select('id, name').eq('is_active', true).order('name'),
      supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('full_name'),
    ])
    if (assign.error) throw new Error(assign.error)
    if (b.error) throw b.error
    if (s.error) throw s.error
    return { assignments: assign.assignments || [], batches: b.data || [], students: s.data || [] }
  }, { cacheKey: 'admin-question-papers' })

  const folders = useAsyncData<DriveFolder[]>(async () => {
    const res = await api<{ folders?: DriveFolder[]; error?: string }>('/api/admin/drive/folders')
    if (res.error) throw new Error(res.error)
    return res.folders || []
  }, { cacheKey: 'admin-drive-folders', refetchOnFocus: false })

  const [open, setOpen] = useState(false)
  const [folderId, setFolderId] = useState('')
  const [targetType, setTargetType] = useState<Target>('batch')
  const [targetId, setTargetId] = useState('')
  const [assigning, setAssigning] = useState(false)

  const syncDrive = async () => {
    try { await folders.refetch() } catch (e) { toast.error(msg(e, 'Failed to fetch Drive folders')) }
  }

  const assign = async () => {
    if (!folderId || !targetId) { toast.error('Please select both folder and target'); return }
    setAssigning(true)
    try {
      const folder = (folders.data || []).find((f) => f.id === folderId)
      await api('/api/admin/question-papers/assign', { method: 'POST', body: { driveFolderId: folderId, name: folder?.name || 'Untitled Folder', targetType, targetId } })
      toast.success('Assignment created successfully')
      setOpen(false); setFolderId(''); setTargetId('')
      await refetch()
    } catch (e) { toast.error(msg(e, 'Failed to create assignment')) } finally { setAssigning(false) }
  }

  const remove = async (id: string) => {
    const ok = await confirm('Are you sure you want to remove this assignment?', { confirmLabel: 'Remove', destructive: true })
    if (!ok) return
    try {
      await api(`/api/admin/question-papers/assign?id=${encodeURIComponent(id)}`, { method: 'DELETE' })
      toast.success('Assignment removed')
      await refetch()
    } catch (e) { toast.error(msg(e, 'Failed to remove assignment')) }
  }

  const folderList = folders.data || []
  const indigo = isDark ? palette.indigo[400] : palette.indigo[600]
  const amber = isDark ? palette.amber[400] : palette.amber[600]
  const emerald = isDark ? palette.emerald[400] : palette.emerald[600]

  return (
    <Screen refreshing={refreshing} onRefresh={() => Promise.all([refresh(), folders.refresh()])}>
      <View>
        <Text variant="title">Question Papers</Text>
        <Text variant="caption" tone="muted">Assign Google Drive folders containing question papers to students or batches.</Text>
      </View>
      <View style={styles.rowWrap}>
        <Button title="Sync Drive" variant="outline" size="sm" onPress={syncDrive} loading={folders.loading || folders.refreshing} icon={<RefreshCw size={14} color={colors.foreground} />} />
        <Button title="New Assignment" size="sm" onPress={() => setOpen(true)} icon={<Plus size={16} color={palette.white} />} />
      </View>

      <Card>
        <CardHeader title="Drive Status" />
        <KeyValue label="Available Folders" value={folders.error ? 'Unavailable' : String(folderList.length)} valueTone={folders.error ? 'destructive' : 'default'} />
        <KeyValue label="Active Assignments" value={String(data?.assignments.length ?? 0)} />
        {folders.error ? <Text variant="small" tone="destructive" style={{ marginTop: 4 }}>{msg(folders.error, 'Failed to fetch Drive folders')}</Text> : null}
        <Text variant="small" tone="muted" style={{ marginTop: spacing.sm }}>Note: Only folders directly inside your "SVR Tuition" (or configured root) folder are shown here.</Text>
      </Card>

      {loading && !data ? <LoadingState label="Loading assignments..." /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : (
        <Card>
          <CardHeader title="Current Assignments" />
          {!data?.assignments.length ? <Text variant="caption" tone="muted" style={{ textAlign: 'center', paddingVertical: spacing.lg }}>No assignments yet.</Text> : data.assignments.map((a, i) => (
            <View key={a.id} style={[styles.row, i < data.assignments.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
              <View style={[styles.icon, { backgroundColor: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50] }]}><Folder size={18} color={indigo} /></View>
              <View style={{ flex: 1 }}>
                <Text variant="subheading" numberOfLines={1}>{a.folder?.name || 'Untitled Folder'}</Text>
                <View style={styles.assigned}>
                  {a.batch ? <><Users size={14} color={amber} /><Text variant="small" style={{ color: amber }}>Batch: {a.batch.name}</Text></> : <><User size={14} color={emerald} /><Text variant="small" style={{ color: emerald }}>{a.student?.full_name || 'Student'}</Text></>}
                </View>
              </View>
              <IconButton label="Remove assignment" onPress={() => remove(a.id)} size={40}><Trash2 size={16} color={palette.red[600]} /></IconButton>
            </View>
          ))}
        </Card>
      )}

      <Sheet visible={open} onClose={() => setOpen(false)} title="New Folder Assignment"
        footer={<><Button title="Cancel" variant="outline" onPress={() => setOpen(false)} style={{ flex: 1 }} disabled={assigning} /><Button title={assigning ? 'Assigning...' : 'Assign Folder'} onPress={assign} loading={assigning} style={{ flex: 1 }} /></>}>
        <Select label="Select Drive Folder" required placeholder="Select a folder..." value={folderId || null} onChange={setFolderId} options={folderList.map((f) => ({ value: f.id, label: f.name, description: f.description }))} searchable
          hint={folderList.length === 0 ? 'No folders found in root. Please create some in Google Drive.' : undefined} />
        <View style={{ gap: 6 }}>
          <Text variant="label">Assignment Target</Text>
          <Segmented<Target> value={targetType} onChange={(v) => { setTargetType(v); setTargetId('') }} options={[{ value: 'batch', label: 'Batch' }, { value: 'student', label: 'Individual Student' }]} />
        </View>
        <Select label={`Select ${targetType === 'batch' ? 'Batch' : 'Student'}`} required placeholder="Select target..." value={targetId || null} onChange={setTargetId} searchable
          options={targetType === 'batch' ? (data?.batches || []).map((b) => ({ value: b.id, label: b.name })) : (data?.students || []).map((s) => ({ value: s.id, label: s.full_name || s.email }))} />
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  rowWrap: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, paddingVertical: spacing.md },
  icon: { width: 40, height: 40, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  assigned: { flexDirection: 'row', alignItems: 'center', gap: 4, marginTop: 2 },
})
