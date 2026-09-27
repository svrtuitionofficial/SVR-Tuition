import React, { useMemo, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { Image } from 'expo-image'
import { Camera, ChevronRight, Clock, MessageCircleQuestionMark, Plus, X } from 'lucide-react-native'
import { Badge, Button, Card, EmptyState, ErrorState, IconButton, Input, Screen, Segmented, Select, Sheet, SkeletonList, Tap, Text, useToast, type BadgeTone, ShowMore } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { chatRestriction } from '../../auth/roles'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRelativeTime } from '../../lib/date-utils'
import { pickAttachment, uploadFile, UploadCancelledError } from '../../lib/upload'
import type { PickedFile } from '../../lib/file-validation'
import type { SharedStackParams } from '../../navigation/types'
import type { NativeStackScreenProps } from '@react-navigation/native-stack'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Doubt } from '../../types/database'
import { useWindowed } from '../../hooks/useWindowed'

type Filter = 'open' | 'resolved' | 'all'
type BatchLite = { id: string; name: string; subject: string }
type Data = { doubts: Doubt[]; names: Record<string, string>; batches: Record<string, string>; myBatches: BatchLite[] }
type Form = { batchId: string; subject: string; chapter: string; question: string; file: PickedFile | null }

const SLA_HOURS = 24
const hoursSince = (iso: string) => (Date.now() - new Date(iso).getTime()) / 3600000

export function doubtStatus(d: Doubt): { label: string; tone: BadgeTone } {
  if (d.status === 'resolved') return { label: 'Resolved', tone: 'success' }
  if (d.first_response_at) return { label: 'Answered', tone: 'info' }
  return hoursSince(d.created_at) > SLA_HOURS ? { label: `Waiting ${Math.floor(hoursSince(d.created_at))}h`, tone: 'destructive' } : { label: 'Awaiting reply', tone: 'warning' }
}

/** One queue for every role: RLS decides the rows (student = own, tutor = their batches, admin = all). */
export default function DoubtsScreen({ navigation }: NativeStackScreenProps<SharedStackParams, 'Doubts'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const isStudent = profile!.role === 'student'
  const [filter, setFilter] = useState<Filter>(isStudent ? 'all' : 'open')
  const [asking, setAsking] = useState(false)
  const [form, setForm] = useState<Form>({ batchId: '', subject: '', chapter: '', question: '', file: null })
  const [saving, setSaving] = useState(false)

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(async () => {
    const { data: doubts, error: dErr } = await supabase.from('doubts').select('*').order('created_at', { ascending: false }).limit(200)
    if (dErr) throw dErr
    const rows = (doubts || []) as Doubt[]
    const studentIds = [...new Set(rows.map((d) => d.student_id))]
    let myBatches: BatchLite[] = []
    if (isStudent) {
      const { data: enr } = await supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true)
      const ids = (enr || []).map((e) => e.batch_id)
      if (ids.length) {
        const { data: b } = await supabase.from('batches').select('id, name, subject').in('id', ids)
        myBatches = (b || []) as BatchLite[]
      }
    }
    const batchIds = [...new Set([...rows.map((d) => d.batch_id), ...myBatches.map((b) => b.id)])]
    const [{ data: profs }, { data: batches }] = await Promise.all([
      !isStudent && studentIds.length ? supabase.from('profiles').select('id, full_name, email').in('id', studentIds) : Promise.resolve({ data: [] as { id: string; full_name: string | null; email: string }[] }),
      batchIds.length ? supabase.from('batches').select('id, name').in('id', batchIds) : Promise.resolve({ data: [] as { id: string; name: string }[] }),
    ])
    return {
      doubts: rows,
      names: Object.fromEntries((profs || []).map((p) => [p.id, p.full_name || p.email])),
      batches: Object.fromEntries((batches || []).map((b) => [b.id, b.name])),
      myBatches,
    }
  }, { cacheKey: `doubts:${uid}`, deps: [uid] })

  const doubts = data?.doubts || []
  const shown = useMemo(() => doubts.filter((d) => filter === 'all' || d.status === filter), [doubts, filter])
  const rows = useWindowed(shown)
  const stats = useMemo(() => {
    const open = doubts.filter((d) => d.status === 'open')
    const responded = doubts.filter((d) => d.first_response_at)
    const avgHours = responded.length ? responded.reduce((s, d) => s + (new Date(d.first_response_at!).getTime() - new Date(d.created_at).getTime()) / 3600000, 0) / responded.length : null
    return { open: open.length, breached: open.filter((d) => !d.first_response_at && hoursSince(d.created_at) > SLA_HOURS).length, resolved: doubts.length - open.length, avgHours }
  }, [doubts])

  const openAsk = () => {
    const first = data?.myBatches[0]
    if (!first) { toast.error('You are not enrolled in any batch yet'); return }
    setForm({ batchId: first.id, subject: first.subject || '', chapter: '', question: '', file: null })
    setAsking(true)
  }
  const set = <K extends keyof Form>(k: K) => (v: Form[K]) => setForm((f) => ({ ...f, [k]: v }))

  const submit = async () => {
    if (!form.batchId) { toast.error('Choose the batch this doubt is for'); return }
    if (form.question.trim().length < 5) { toast.error('Describe your doubt in a few words'); return }
    const restricted = chatRestriction(profile)
    if (restricted) { toast.error(restricted); return }
    setSaving(true)
    try {
      const upload = form.file ? await uploadFile(form.file, 'chat_attachment', `doubts/${uid}`) : null
      const { error: e } = await supabase.from('doubts').insert({
        batch_id: form.batchId, subject: form.subject.trim() || null, chapter: form.chapter.trim() || null, question: form.question.trim(),
        attachment_url: upload?.url ?? null, attachment_name: upload?.fileName ?? null,
      })
      if (e) throw e
      toast.success('Doubt sent to your tutor')
      setAsking(false)
      await refetch()
    } catch (e) {
      if (e instanceof UploadCancelledError) return
      toast.error(e && typeof e === 'object' && 'message' in e ? String((e as { message: unknown }).message) : 'Could not send doubt')
    } finally { setSaving(false) }
  }

  const accent = isDark ? palette.teal[500] : palette.teal[600]
  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={[styles.hero, { backgroundColor: isDark ? colors.card : palette.teal[50], borderColor: isDark ? colors.cardBorder : palette.teal[100] }]}>
        <View style={styles.rowBetween}>
          <View style={{ flex: 1 }}>
            <Text variant="title">Doubt Desk</Text>
            <Text variant="caption" tone="muted">{isStudent ? 'Ask a subject doubt with a photo of the problem. Your tutor replies here.' : `Unanswered doubts older than ${SLA_HOURS}h are highlighted. Resolve to archive.`}</Text>
          </View>
          {isStudent ? <Button title="Ask" size="sm" onPress={openAsk} icon={<Plus size={16} color={palette.white} />} style={{ backgroundColor: accent }} /> : null}
        </View>
        {!isStudent && data ? (
          <View style={styles.stats}>
            <View style={styles.stat}><Text variant="heading" style={{ color: accent }}>{stats.open}</Text><Text variant="small" tone="muted">Open</Text></View>
            <View style={styles.stat}><Text variant="heading" style={{ color: stats.breached ? palette.rose[600] : colors.foreground }}>{stats.breached}</Text><Text variant="small" tone="muted">Over {SLA_HOURS}h</Text></View>
            <View style={styles.stat}><Text variant="heading">{stats.resolved}</Text><Text variant="small" tone="muted">Resolved</Text></View>
            <View style={styles.stat}><Text variant="heading">{stats.avgHours === null ? '—' : `${stats.avgHours < 1 ? '<1' : Math.round(stats.avgHours)}h`}</Text><Text variant="small" tone="muted">Avg reply</Text></View>
          </View>
        ) : null}
      </View>

      <Segmented<Filter> value={filter} onChange={setFilter} options={[{ value: 'open', label: 'Open', count: stats.open }, { value: 'resolved', label: 'Resolved', count: stats.resolved }, { value: 'all', label: 'All' }]} />

      {loading && !data ? <SkeletonList count={4} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : shown.length === 0 ? (
        <EmptyState title={filter === 'open' ? 'No open doubts' : 'Nothing here yet'} description={isStudent ? 'Stuck on a problem? Tap Ask and attach a photo.' : 'Student doubts from your batches appear here.'} icon={<MessageCircleQuestionMark size={26} color={colors.mutedForeground} />} />
      ) : (
        <Card style={{ gap: spacing.sm }}>
          {rows.visible.map((d) => {
            const st = doubtStatus(d)
            return (
              <Tap key={d.id} onPress={() => navigation.navigate('DoubtThread', { id: d.id })} accessibilityRole="button" style={[styles.row, { borderColor: colors.border, backgroundColor: colors.surface }]}>
                <View style={{ flex: 1, gap: 3 }}>
                  <View style={styles.meta}>
                    <Badge label={st.label} tone={st.tone} />
                    {d.subject ? <Text variant="small" style={{ color: accent, fontWeight: '700' }} numberOfLines={1}>{d.subject}{d.chapter ? ` · ${d.chapter}` : ''}</Text> : null}
                  </View>
                  <Text variant="label" numberOfLines={2}>{d.question}</Text>
                  <View style={styles.meta}>
                    <Clock size={12} color={colors.mutedForeground} />
                    <Text variant="small" tone="muted" numberOfLines={1}>{formatRelativeTime(d.created_at)}{!isStudent ? ` · ${data?.names[d.student_id] || 'Student'}` : ''}{data?.batches[d.batch_id] ? ` · ${data.batches[d.batch_id]}` : ''}</Text>
                  </View>
                </View>
                <ChevronRight size={16} color={colors.mutedForeground} />
              </Tap>
            )
          })}
          <ShowMore remaining={rows.remaining} pageSize={rows.pageSize} onPress={rows.showMore} />
        </Card>
      )}

      <Sheet visible={asking} onClose={() => !saving && setAsking(false)} title="Ask a Doubt" subtitle="Your tutor gets notified instantly"
        footer={<><Button title="Cancel" variant="outline" onPress={() => setAsking(false)} disabled={saving} style={{ flex: 1 }} /><Button title={saving ? 'Sending…' : 'Send Doubt'} onPress={submit} loading={saving} style={{ flex: 1 }} /></>}>
        {(data?.myBatches.length || 0) > 1 ? (
          <Select label="Batch" required value={form.batchId} options={(data?.myBatches || []).map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}` }))}
            onChange={(v) => setForm((f) => ({ ...f, batchId: v, subject: data?.myBatches.find((b) => b.id === v)?.subject || f.subject }))} />
        ) : null}
        <Input label="Subject" value={form.subject} onChangeText={set('subject')} placeholder="e.g. Maths" />
        <Input label="Chapter / Topic" value={form.chapter} onChangeText={set('chapter')} placeholder="e.g. Quadratic Equations" />
        <Input label="Your doubt" required value={form.question} onChangeText={set('question')} placeholder="What exactly is confusing? Mention the question number." multiline style={{ minHeight: 100 }} />
        {form.file ? (
          <View style={[styles.file, { borderColor: colors.inputBorder }]}>
            {form.file.mimeType?.startsWith('image/') ? <Image source={{ uri: form.file.uri }} style={styles.thumb} contentFit="cover" /> : null}
            <Text variant="small" style={{ flex: 1 }} numberOfLines={2}>{form.file.name}</Text>
            <IconButton label="Remove attachment" onPress={() => set('file')(null)} size={36}><X size={16} color={colors.foreground} /></IconButton>
          </View>
        ) : (
          <Button title="Attach photo of the problem" variant="outline" onPress={async () => { const f = await pickAttachment({ allowDocuments: true, documentExtensions: ['pdf'] }); if (f) set('file')(f) }} icon={<Camera size={16} color={colors.foreground} />} />
        )}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, borderWidth: 1, padding: spacing.xl, gap: spacing.md },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  stats: { flexDirection: 'row', gap: spacing.sm },
  stat: { flex: 1, alignItems: 'center' },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 6, flexWrap: 'wrap' },
  file: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderWidth: 1, borderRadius: radius.md },
  thumb: { width: 56, height: 56, borderRadius: radius.sm },
})
