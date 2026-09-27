import React, { useCallback, useEffect, useLayoutEffect, useState } from 'react'
import { useToast } from '../../components/ui'
import { applyMessageUpdate, ConversationView, type ChatMessage } from '../../components/chat/ConversationView'
import { useAuth } from '../../auth/AuthProvider'
import { chatRestriction } from '../../auth/roles'
import { supabase } from '../../lib/supabase'
import { ApiError } from '../../lib/api'
import { onQueueEvent, sendOrQueue } from '../../lib/offline-queue'
import { pickAttachment, uploadFile } from '../../lib/upload'
import { ROLE_THEME } from '../../navigation/roleNav'
import { useChatPrivacy, usePresence } from '../../lib/chat-presence'
import type { StudentScreenProps } from '../../navigation/types'

export const STUDENT_QUICK_PROMPTS = [
  "⏰ What is today's tuition timing?",
  "📅 Is there tuition class today?",
  "📚 I have a doubt in today's homework",
  "❓ Could you clarify question #4?",
  "⏰ When is our next test session?",
  "🙏 Thank you so much for your help!",
]

export default function ChatScreen({ navigation, route }: StudentScreenProps<'StudentChat'>) {
  const { tutorId, tutorName, tutorEmail } = route.params
  const { profile } = useAuth()
  const me = profile!.id
  const toast = useToast()
  const [messages, setMessages] = useState<ChatMessage[]>([])
  const [loading, setLoading] = useState(true)
  const [sending, setSending] = useState(false)

  useLayoutEffect(() => { navigation.setOptions({ title: tutorName || 'Academic Tutor' }) }, [navigation, tutorName])

  // Privacy (WhatsApp rules): blue ticks / online only when both sides allow it.
  const peerPrivacy = useChatPrivacy(tutorId)
  const myReceipts = profile?.show_read_receipts ?? true
  const myOnline = profile?.show_online_status ?? true
  const online = usePresence(me, myOnline)
  const peerOnline = myOnline && peerPrivacy.onlineStatus ? online.has(tutorId) : null

  // Delivered (double grey tick) is stamped safely if column exists
  const markDelivered = useCallback(() => {
    supabase
      .from('messages')
      .update({ delivered_at: new Date().toISOString() })
      .eq('sender_id', tutorId)
      .eq('receiver_id', me)
      .is('delivered_at', null)
      .then(() => {}, () => {})
  }, [tutorId, me])

  const markRead = useCallback(() => {
    supabase
      .from('messages')
      .update({ is_read: true })
      .eq('sender_id', tutorId)
      .eq('receiver_id', me)
      .eq('is_read', false)
      .then(() => {}, () => {})
  }, [tutorId, me])

  const load = useCallback(async () => {
    const { data, error } = await supabase
      .from('messages')
      // '*' so deleted_at (tutor "delete for everyone") is picked up when present without failing where it is absent.
      .select('*')
      .or(`and(sender_id.eq.${me},receiver_id.eq.${tutorId}),and(sender_id.eq.${tutorId},receiver_id.eq.${me})`)
      // ponytail: newest 200 only; add "load older" paging if students need deeper history.
      .order('created_at', { ascending: false })
      .limit(200)

    if (error) {
      console.error('Error loading messages from Supabase:', error)
      toast.error('Failed to load messages')
      setLoading(false)
      return
    }

    setMessages((prev) => [
      ...(data ?? []).reverse().map((m) => ({ ...(m as ChatMessage), delivered_at: (m as any).delivered_at ?? null })),
      ...prev.filter((m) => m.is_pending || m.is_failed),
    ])
    setLoading(false)
    markDelivered()
    markRead()
  }, [me, tutorId, markDelivered, markRead, toast])

  useEffect(() => { load() }, [load])

  useEffect(() => {
    const channel = supabase.channel(`chat_${me}_${tutorId}`)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'messages', filter: `receiver_id=eq.${me}` }, (payload) => {
        const m = payload.new as ChatMessage
        if (m.sender_id !== tutorId) return
        setMessages((prev) => (prev.some((x) => x.id === m.id) ? prev : [...prev, m]))
        markDelivered()
        markRead()
      })
      // Peer stamped delivered/read on my messages → ticks update live.
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'messages', filter: `sender_id=eq.${me}` }, (payload) => {
        const m = payload.new as ChatMessage
        setMessages((prev) => prev.map((x) => (x.id === m.id ? applyMessageUpdate(x, m) : x)))
      })
      // Tutor deleted one of their own messages for everyone.
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'messages', filter: `receiver_id=eq.${me}` }, (payload) => {
        const m = payload.new as ChatMessage
        if (m.deleted_at) setMessages((prev) => prev.map((x) => (x.id === m.id ? applyMessageUpdate(x, m) : x)))
      })
      .subscribe()
    return () => { supabase.removeChannel(channel) }
  }, [me, tutorId, markDelivered, markRead])

  // Offline queue: resolve/fail optimistic bubbles
  useEffect(() => onQueueEvent((event, entry, result) => {
    if (entry.meta.kind !== 'chat-message') return
    const id = entry.meta.clientId
    if (event === 'flushed') {
      const row = (result as { data?: ChatMessage } | undefined)?.data
      setMessages((prev) => prev.map((m) => (m.id === id ? (row ? { ...row } : { ...m, is_pending: false }) : m)))
    } else {
      setMessages((prev) => prev.map((m) => (m.id === id ? { ...m, is_pending: false, is_failed: true } : m)))
    }
  }), [])

  const send = useCallback(async (body: { text?: string; attachment_url?: string; attachment_name?: string }, existingId?: string) => {
    if (!body.text?.trim() && !body.attachment_url) return
    // Suspended / payment-locked: the DB trigger rejects the insert anyway; fail fast instead of queueing.
    const restricted = chatRestriction(profile)
    if (restricted) { toast.error(restricted); return }
    const tempId = existingId ?? `temp-${Date.now()}`
    const optimistic: ChatMessage = { id: tempId, sender_id: me, receiver_id: tutorId, text: body.text ?? null, attachment_url: body.attachment_url ?? null, attachment_name: body.attachment_name ?? null, is_read: false, created_at: new Date().toISOString(), is_pending: true }
    setMessages((prev) => (existingId ? prev.map((m) => (m.id === existingId ? optimistic : m)) : [...prev, optimistic]))
    setSending(true)
    try {
      const snippet = body.text ? `“${body.text.slice(0, 40)}${body.text.length > 40 ? '…' : ''}”` : body.attachment_name ? `attachment ${body.attachment_name}` : 'message'
      try {
        const res = await sendOrQueue<{ data: ChatMessage }>('/api/chat', { receiver_id: tutorId, ...body }, { kind: 'chat-message', clientId: tempId, label: `Chat Message: To ${tutorName || 'Tutor'} · ${snippet}` })
        if (!res.queued && res.result?.data) setMessages((prev) => prev.map((m) => (m.id === tempId ? res.result!.data : m)))
      } catch (apiErr) {
        // Fallback exists for an unreachable/missing route only. A 4xx is the server enforcing chat discipline or
        // validation; bypassing it with a direct insert would defeat the rule.
        if (apiErr instanceof ApiError && apiErr.status >= 400 && apiErr.status < 500 && apiErr.status !== 404) throw apiErr
        const { data: directMsg, error: dErr } = await supabase
          .from('messages')
          .insert({
            sender_id: me,
            receiver_id: tutorId,
            text: body.text ?? null,
            attachment_url: body.attachment_url ?? null,
            attachment_name: body.attachment_name ?? null,
          })
          .select()
          .single()
        if (dErr) throw apiErr
        if (directMsg) {
          setMessages((prev) => prev.map((m) => (m.id === tempId ? (directMsg as ChatMessage) : m)))
        }
      }
    } catch (e) {
      setMessages((prev) => prev.map((m) => (m.id === tempId ? { ...m, is_pending: false, is_failed: true } : m)))
      toast.error(e instanceof ApiError ? e.message : 'Failed to send message')
    } finally { setSending(false) }
  }, [me, tutorId, toast, profile])

  const pickFile = useCallback(async () => {
    const restricted = chatRestriction(profile)
    if (restricted) { toast.error(restricted); return }
    const file = await pickAttachment({ documentExtensions: ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'webp'] })
    if (!file) return
    if ((file.size ?? 0) > 15 * 1024 * 1024) { toast.error('File size exceeds 15MB'); return }
    setSending(true)
    try {
      const up = await uploadFile(file, 'chat_attachment', me)
      await send({ attachment_url: up.url, attachment_name: up.fileName || file.name })
    } catch (e) {
      toast.error(e instanceof ApiError ? e.message : 'Failed to upload file')
    } finally { setSending(false) }
  }, [me, send, toast, profile])

  return (
    <ConversationView
      myId={me}
      peer={{ id: tutorId, name: tutorName || 'Academic Tutor', email: tutorEmail, roleLabel: 'Faculty', profileChip: 'Senior Faculty Tutor' }}
      messages={messages}
      loading={loading}
      sending={sending}
      quickPrompts={STUDENT_QUICK_PROMPTS}
      accent={ROLE_THEME.student.primary}
      emptyCopy={{ title: 'Start a conversation', subtitle: 'Ask questions about homework, test prep, or class schedules.' }}
      onSendText={(text) => send({ text })}
      onPickAttachment={pickFile}
      onRetry={(m) => send({ text: m.text ?? undefined, attachment_url: m.attachment_url ?? undefined, attachment_name: m.attachment_name ?? undefined }, m.id)}
      onDiscard={(m) => setMessages((prev) => prev.filter((x) => x.id !== m.id))}
      onRefresh={() => { load() }}
      onBack={() => navigation.goBack()}
      peerOnline={peerOnline}
      readReceipts={myReceipts && peerPrivacy.readReceipts}
    />
  )
}
