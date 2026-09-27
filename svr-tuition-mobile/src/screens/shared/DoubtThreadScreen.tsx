import React, { useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { CheckCircle2, Paperclip, RotateCcw, Send, X } from 'lucide-react-native'
import { Badge, Button, Card, ErrorState, IconButton, Input, LoadingState, Screen, Text, useToast } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { chatRestriction } from '../../auth/roles'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { api } from '../../lib/api'
import { openFile } from '../../lib/files'
import { formatDateTime } from '../../lib/date-utils'
import { pickAttachment, uploadFile, UploadCancelledError } from '../../lib/upload'
import type { PickedFile } from '../../lib/file-validation'
import type { SharedStackParams } from '../../navigation/types'
import type { NativeStackScreenProps } from '@react-navigation/native-stack'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Doubt, DoubtReply } from '../../types/database'
import { doubtStatus } from './DoubtsScreen'

type Data = { doubt: Doubt; replies: DoubtReply[]; names: Record<string, string> }
const errMsg = (e: unknown, fallback: string) => (e && typeof e === 'object' && 'message' in e ? String((e as { message: unknown }).message) : fallback)

export default function DoubtThreadScreen({ route }: NativeStackScreenProps<SharedStackParams, 'DoubtThread'>) {
  const { id } = route.params
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const isStaff = profile!.role === 'tutor' || profile!.role === 'admin'
  const [text, setText] = useState('')
  const [file, setFile] = useState<PickedFile | null>(null)
  const [sending, setSending] = useState(false)
  const [updating, setUpdating] = useState(false)

  const { data, loading, error, refetch, setData } = useAsyncData<Data>(async () => {
    const [{ data: doubt, error: dErr }, { data: replies, error: rErr }] = await Promise.all([
      supabase.from('doubts').select('*').eq('id', id).single(),
      supabase.from('doubt_replies').select('*').eq('doubt_id', id).order('created_at', { ascending: true }),
    ])
    if (dErr) throw dErr
    if (rErr) throw rErr
    const ids = [...new Set([(doubt as Doubt).student_id, ...(replies || []).map((r) => r.sender_id)])]
    // Students may not be allowed to read tutor profiles; unknown senders fall back to a role label.
    const { data: profs } = await supabase.from('profiles').select('id, full_name').in('id', ids)
    return { doubt: doubt as Doubt, replies: (replies || []) as DoubtReply[], names: Object.fromEntries((profs || []).map((p) => [p.id, p.full_name || ''])) }
  }, { cacheKey: `doubt:${id}`, deps: [id] })

  const doubt = data?.doubt
  const nameOf = (senderId: string) => (senderId === uid ? 'You' : data?.names[senderId] || (senderId === doubt?.student_id ? 'Student' : 'Tutor'))

  const send = async () => {
    if (!doubt || (!text.trim() && !file)) return
    const restricted = chatRestriction(profile)
    if (restricted) { toast.error(restricted); return }
    setSending(true)
    try {
      const upload = file ? await uploadFile(file, 'chat_attachment', `doubts/${doubt.student_id}`) : null
      const { data: reply, error: e } = await supabase.from('doubt_replies').insert({ doubt_id: doubt.id, text: text.trim() || null, attachment_url: upload?.url ?? null, attachment_name: upload?.fileName ?? null }).select('*').single()
      if (e) throw e
      setData((prev) => (prev ? { ...prev, replies: [...prev.replies, reply as DoubtReply], doubt: isStaff && !prev.doubt.first_response_at ? { ...prev.doubt, first_response_at: (reply as DoubtReply).created_at } : prev.doubt } : prev))
      if (isStaff) {
        api('/api/notifications/send', { body: { title: 'Your doubt got a reply', message: text.trim().slice(0, 200) || 'Your tutor sent an attachment', recipients: `student:${doubt.student_id}`, type: 'class', relatedId: doubt.id, link: `/student/doubts/${doubt.id}` } }).catch(() => {})
      }
      setText('')
      setFile(null)
    } catch (e) {
      if (!(e instanceof UploadCancelledError)) toast.error(errMsg(e, 'Could not send reply'))
    } finally { setSending(false) }
  }

  const setStatus = async (status: 'open' | 'resolved') => {
    if (!doubt) return
    setUpdating(true)
    const patch = status === 'resolved' ? { status, resolved_at: new Date().toISOString(), resolved_by: uid } : { status, resolved_at: null, resolved_by: null }
    const { error: e } = await supabase.from('doubts').update(patch).eq('id', doubt.id)
    setUpdating(false)
    if (e) { toast.error(e.message); return }
    setData((prev) => (prev ? { ...prev, doubt: { ...prev.doubt, ...patch } } : prev))
    toast.success(status === 'resolved' ? 'Marked resolved' : 'Doubt reopened')
  }

  if (loading && !data) return <Screen><LoadingState /></Screen>
  if (error && !data) return <Screen><ErrorState error={error} onRetry={refetch} /></Screen>
  if (!doubt) return null
  const st = doubtStatus(doubt)
  const accent = isDark ? palette.teal[500] : palette.teal[600]

  return (
    <Screen>
      <Card style={{ gap: spacing.sm }}>
        <View style={styles.rowBetween}>
          <Badge label={st.label} tone={st.tone} />
          <Text variant="small" tone="muted">{formatDateTime(doubt.created_at)}</Text>
        </View>
        {doubt.subject || doubt.chapter ? <Text variant="small" style={{ color: accent, fontWeight: '700' }}>{[doubt.subject, doubt.chapter].filter(Boolean).join(' · ')}</Text> : null}
        <Text variant="subheading">{doubt.question}</Text>
        <Text variant="small" tone="muted">Asked by {nameOf(doubt.student_id)}</Text>
        {doubt.attachment_url ? <Button title={doubt.attachment_name || 'Open attachment'} size="sm" variant="outline" onPress={() => openFile(doubt.attachment_url!).catch(() => toast.error('Could not open attachment'))} icon={<Paperclip size={14} color={colors.foreground} />} style={{ alignSelf: 'flex-start' }} /> : null}
        {doubt.status === 'open' ? (
          <Button title={updating ? 'Saving…' : 'Mark as resolved'} size="sm" onPress={() => setStatus('resolved')} loading={updating} icon={<CheckCircle2 size={14} color={palette.white} />} style={{ backgroundColor: palette.emerald[600], alignSelf: 'flex-start' }} />
        ) : (
          <Button title="Reopen" size="sm" variant="outline" onPress={() => setStatus('open')} loading={updating} icon={<RotateCcw size={14} color={colors.foreground} />} style={{ alignSelf: 'flex-start' }} />
        )}
      </Card>

      {data!.replies.length === 0 ? (
        <Text variant="caption" tone="muted" style={{ textAlign: 'center', paddingVertical: spacing.md }}>{isStaff ? 'No replies yet. Explain with text or attach a photo of the worked solution.' : 'Your tutor has been notified. Replies appear here.'}</Text>
      ) : data!.replies.map((r) => {
        const mine = r.sender_id === uid
        return (
          <View key={r.id} style={[styles.bubble, mine ? styles.mine : styles.theirs, { backgroundColor: mine ? (isDark ? 'rgba(20,184,166,0.2)' : palette.teal[50]) : colors.card, borderColor: mine ? palette.teal[100] : colors.cardBorder }]}>
            <Text variant="small" style={{ fontWeight: '700', color: mine ? accent : colors.foreground }}>{nameOf(r.sender_id)}</Text>
            {r.text ? <Text variant="body">{r.text}</Text> : null}
            {r.attachment_url ? <Button title={r.attachment_name || 'Attachment'} size="sm" variant="outline" onPress={() => openFile(r.attachment_url!).catch(() => toast.error('Could not open attachment'))} icon={<Paperclip size={14} color={colors.foreground} />} style={{ alignSelf: 'flex-start' }} /> : null}
            <Text variant="small" tone="muted">{formatDateTime(r.created_at)}</Text>
          </View>
        )
      })}

      <Card style={{ gap: spacing.sm }}>
        <Input placeholder={isStaff ? 'Write the explanation…' : 'Add a follow-up…'} value={text} onChangeText={setText} multiline style={{ minHeight: 70 }} />
        {file ? (
          <View style={[styles.rowBetween, styles.file, { borderColor: colors.inputBorder }]}>
            <Text variant="small" style={{ flex: 1 }} numberOfLines={1}>{file.name}</Text>
            <IconButton label="Remove attachment" onPress={() => setFile(null)} size={32}><X size={16} color={colors.foreground} /></IconButton>
          </View>
        ) : null}
        <View style={styles.rowBetween}>
          <Button title="Attach" size="sm" variant="outline" onPress={async () => { const f = await pickAttachment({ allowDocuments: true, documentExtensions: ['pdf'] }); if (f) setFile(f) }} icon={<Paperclip size={14} color={colors.foreground} />} disabled={sending} />
          <Button title={sending ? 'Sending…' : 'Send'} size="sm" onPress={send} loading={sending} disabled={sending || (!text.trim() && !file)} icon={<Send size={14} color={palette.white} />} style={{ backgroundColor: accent }} />
        </View>
      </Card>
    </Screen>
  )
}

const styles = StyleSheet.create({
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  bubble: { maxWidth: '88%', padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: 4 },
  mine: { alignSelf: 'flex-end' },
  theirs: { alignSelf: 'flex-start' },
  file: { padding: spacing.xs, borderWidth: 1, borderRadius: radius.md },
})
