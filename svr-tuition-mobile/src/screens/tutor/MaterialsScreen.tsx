import React, { useMemo, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { FileText, FileUp, FolderUp, Trash2 } from 'lucide-react-native'
import { Button, Card, CardHeader, EmptyState, ErrorState, IconButton, Input, Screen, Select, Sheet, SkeletonList, Text, useToast, ShowMore } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { api } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { formatRelativeTime } from '../../lib/date-utils'
import { openFile } from '../../lib/files'
import { supabase } from '../../lib/supabase'
import { pickAttachment, uploadFile, UploadCancelledError } from '../../lib/upload'
import type { PickedFile } from '../../lib/file-validation'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { BatchMaterial } from '../../types/database'
import { useWindowed } from '../../hooks/useWindowed'

type BatchLite = { id: string; name: string; subject: string }
type Data = { batches: BatchLite[]; materials: BatchMaterial[] }

export default function MaterialsScreen({ route }: TutorScreenProps<'TutorMaterials'>) {
  const { colors } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const [batchFilter, setBatchFilter] = useState(route.params?.batchId || 'all')
  const [open, setOpen] = useState(false)
  const [form, setForm] = useState({ batchId: route.params?.batchId || '', title: '', description: '', file: null as PickedFile | null })
  const [saving, setSaving] = useState(false)

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(async () => {
    const { data: links, error: lErr } = await supabase.from('batch_tutors').select('batches:batch_id(id, name, subject, is_active)').eq('tutor_id', uid)
    if (lErr) throw lErr
    const batches = ((links || []) as unknown as { batches: (BatchLite & { is_active: boolean }) | null }[]).map((l) => l.batches).filter((b): b is BatchLite & { is_active: boolean } => !!b && b.is_active)
    if (!batches.length) return { batches: [], materials: [] }
    const { data: materials, error: mErr } = await supabase.from('batch_materials').select('*').in('batch_id', batches.map((b) => b.id)).order('created_at', { ascending: false }).limit(200)
    if (mErr) throw mErr
    return { batches, materials: (materials || []) as BatchMaterial[] }
  }, { cacheKey: `tutor-materials:${uid}`, deps: [uid] })

  const batchMap = useMemo(() => new Map((data?.batches || []).map((b) => [b.id, b])), [data])
  const list = useMemo(() => (data?.materials || []).filter((m) => batchFilter === 'all' || m.batch_id === batchFilter), [data, batchFilter])
  const rows = useWindowed(list)

  const openUpload = () => { setForm({ batchId: batchFilter !== 'all' ? batchFilter : data?.batches[0]?.id || '', title: '', description: '', file: null }); setOpen(true) }

  const pick = async () => {
    const f = await pickAttachment({ documentExtensions: ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'webp'] })
    if (!f) return
    setForm((x) => ({ ...x, file: f, title: x.title || f.name.replace(/\.[^.]+$/, '') }))
  }

  const submit = async () => {
    if (!form.batchId) { toast.error('Choose a batch'); return }
    if (!form.file) { toast.error('Attach a file'); return }
    if (!form.title.trim()) { toast.error('Enter a title'); return }
    setSaving(true)
    try {
      const up = await uploadFile(form.file, 'material', form.batchId, { batchId: form.batchId })
      const { error: insErr } = await supabase.from('batch_materials').insert({ batch_id: form.batchId, uploaded_by: uid, title: form.title.trim(), description: form.description.trim() || null, file_url: up.url, file_name: up.fileName || form.file.name })
      if (insErr) throw new Error(insErr.message)
      // Notify + push the batch; failure here must not undo the upload.
      api('/api/notifications/send', { method: 'POST', body: { title: 'New class material', message: `${form.title.trim()} (${batchMap.get(form.batchId)?.name || 'your batch'})`, recipients: `batch:${form.batchId}`, type: 'announcement' } }).catch(() => toast.info('Uploaded, but students were not notified.'))
      toast.success('Material shared with the batch')
      setOpen(false)
      await refetch()
    } catch (e) {
      if (e instanceof UploadCancelledError) return
      toast.error(e instanceof Error ? e.message : 'Upload failed')
    } finally { setSaving(false) }
  }

  const remove = async (m: BatchMaterial) => {
    if (!(await confirm(`Remove "${m.title}" for the whole batch?`, { destructive: true, confirmLabel: 'Remove' }))) return
    const { error: delErr } = await supabase.from('batch_materials').delete().eq('id', m.id)
    if (delErr) { toast.error(delErr.message); return }
    toast.success('Removed')
    await refetch()
  }

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={styles.headRow}>
        <View style={{ flex: 1 }}>
          <Text variant="title">Class Materials</Text>
          <Text variant="caption" tone="muted">Notes, worksheets and PDFs for your batches</Text>
        </View>
        <Button title="Upload" size="sm" onPress={openUpload} disabled={!data?.batches.length} icon={<FolderUp size={16} color={palette.white} />} />
      </View>

      {loading && !data ? <SkeletonList count={4} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : !data?.batches.length ? (
        <EmptyState title="No batches assigned" description="Ask an admin to link you to a batch first." />
      ) : (
        <>
          <Select value={batchFilter} onChange={setBatchFilter} options={[{ value: 'all', label: 'All batches' }, ...data.batches.map((b) => ({ value: b.id, label: `${b.name} · ${b.subject}` }))]} />
          {list.length === 0 ? <EmptyState title="Nothing shared yet" description="Upload notes or worksheets and every student in the batch gets notified." icon={<FileText size={26} color={colors.mutedForeground} />} /> : (
            <Card>
              <CardHeader title={`${list.length} file${list.length === 1 ? '' : 's'}`} />
              {rows.visible.map((m, i) => (
                <Pressable key={m.id} onPress={() => openFile(m.file_url).catch(() => toast.error('Could not open file'))} style={[styles.row, i < list.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
                  <View style={[styles.icon, { backgroundColor: colors.surface }]}><FileText size={18} color={colors.primary} /></View>
                  <View style={{ flex: 1 }}>
                    <Text variant="label" numberOfLines={1}>{m.title}</Text>
                    <Text variant="small" tone="muted" numberOfLines={1}>{batchMap.get(m.batch_id)?.name || 'Batch'} · {formatRelativeTime(m.created_at)}{m.description ? ` · ${m.description}` : ''}</Text>
                  </View>
                  {m.uploaded_by === uid ? <IconButton label="Remove material" onPress={() => remove(m)} size={36}><Trash2 size={16} color={colors.destructive} /></IconButton> : null}
                </Pressable>
              ))}
              <ShowMore remaining={rows.remaining} pageSize={rows.pageSize} onPress={rows.showMore} />
            </Card>
          )}
        </>
      )}

      <Sheet visible={open} onClose={() => !saving && setOpen(false)} title="Upload material" subtitle="Students in the batch get a notification"
        footer={<><Button title="Cancel" variant="outline" onPress={() => setOpen(false)} disabled={saving} style={{ flex: 1 }} /><Button title={saving ? 'Uploading...' : 'Share'} onPress={submit} loading={saving} style={{ flex: 1 }} /></>}>
        <Select label="Batch" required value={form.batchId || null} onChange={(v) => setForm((x) => ({ ...x, batchId: v }))} options={(data?.batches || []).map((b) => ({ value: b.id, label: `${b.name} · ${b.subject}` }))} placeholder="Choose batch" />
        <Pressable onPress={pick} accessibilityRole="button" style={[styles.dropzone, { borderColor: colors.border, backgroundColor: colors.surface }]}>
          {form.file ? <FileText size={26} color={colors.primary} /> : <FileUp size={26} color={colors.mutedForeground} />}
          <Text variant="label" style={{ textAlign: 'center' }} numberOfLines={2}>{form.file ? form.file.name : 'Tap to attach PDF, DOC or image'}</Text>
        </Pressable>
        <Input label="Title" required value={form.title} onChangeText={(v) => setForm((x) => ({ ...x, title: v }))} placeholder="e.g. Chapter 3 notes" />
        <Input label="Description" value={form.description} onChangeText={(v) => setForm((x) => ({ ...x, description: v }))} placeholder="Optional" multiline />
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  headRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingVertical: spacing.sm },
  icon: { width: 36, height: 36, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  dropzone: { borderWidth: 2, borderStyle: 'dashed', borderRadius: radius.lg, padding: spacing.lg, alignItems: 'center', gap: 6 },
})
