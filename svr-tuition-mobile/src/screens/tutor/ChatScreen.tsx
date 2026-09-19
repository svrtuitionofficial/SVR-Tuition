import React, { useCallback, useEffect, useLayoutEffect, useState } from 'react'
import * as Crypto from 'expo-crypto'
import { applyMessageUpdate, ConversationView, type ChatMessage } from '../../components/chat/ConversationView'
import { useToast } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { chatRestriction } from '../../auth/roles'
import { supabase } from '../../lib/supabase'
import { onQueueEvent, sendOrQueue } from '../../lib/offline-queue'
import { pickAttachment, uploadFile } from '../../lib/upload'
import { haptics } from '../../lib/haptics'
import { useChatPrivacy, usePresence } from '../../lib/chat-presence'
import type { TutorScreenProps } from '../../navigation/types'
import { palette } from '../../theme'

const TUTOR_QUICK_PROMPTS = [
  '👍 Well done, keep up the great effort!',
  "📚 Please review the assigned notes before tomorrow's class.",
  '📝 Checked your homework submission — good work!',
  '⏰ Please submit your pending homework as soon as possible.',
  "❓ Let's discuss this doubt in detail during our next session.",
]

const createTempMessageId = () => (typeof Crypto.randomUUID === 'function' ? Crypto.randomUUID() : `tmp-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`)

export default function ChatScreen({ route, navigation }: TutorScreenProps<'TutorChat'>) {
  const { studentId, studentName, studentEmail } = route.params
  const { profile } = useAuth()
  const me = profile!.id
  const toast = useToast()
  const [messages, setMessages] = useState<ChatMessage[]>([])
  const [loading, setLoading] = useState(true)
  const [uploading, setUploading] = useState(false)
  const name = studentName || 'Student'
  const firstName = studentName?.split(' ')[0] || 'the student'

  useLayoutEffect(() => { navigation.setOptions({ title: name }) }, [navigation, name])

  // Privacy (WhatsApp rules): blue ticks / online only when both sides allow it.
  const peerPrivacy = useChatPrivacy(studentId)
  const myReceipts = profile?.show_read_receipts ?? true
  const myOnline = profile?.show_online_status ?? true
  const online = usePresence(me, myOnline)
  const peerOnline = myOnline && peerPrivacy.onlineStatus ? online.has(studentId) : null

  const markDelivered = useCallback(async () => {
    supabase
      .from('messages')
      .update({ delivered_at: new Date().toISOString() })
      .eq('sender_id', studentId)
      .eq('receiver_id', me)
      .is('delivered_at', null)
      .then(() => {}, () => {})
  }, [me, studentId])

  const loadMessages = useCallback(async () => {
    const { data, error } = await supabase
      .from('messages')
      // '*' (not a column list) so deleted_at is picked up when present without failing on databases that lack it.
      .select('*')
      .or(`and(sender_id.eq.${me},receiver_id.eq.${studentId}),and(sender_id.eq.${studentId},receiver_id.eq.${me})`)
      .order('created_at', { ascending: false })
      .limit(60)
    if (error) {
      console.error('Error loading messages:', error)
      toast.error('Failed to load messages')
      setLoading(false)
      return
    }
    setMessages(((data as ChatMessage[]) || []).reverse())
    setLoading(false)
  }, [me, studentId, toast])

  const markMessagesAsRead = useCallback(async () => {
    supabase
      .from('messages')
      .update({ is_read: true })
      .eq('sender_id', studentId)
      .eq('receiver_id', me)
      .eq('is_read', false)
      .then(() => {}, () => {})
  }, [me, studentId])

  useEffect(() => {
    loadMessages()
    markDelivered()
    markMessagesAsRead()
    const channel = supabase
      .channel(`tutor_messages:${me}:${studentId}`)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'messages', filter: `receiver_id=eq.${me}` }, (payload) => {
        const newMsg = payload.new as ChatMessage
        if (newMsg.sender_id !== studentId) return
        setMessages((prev) => (prev.some((m) => m.id === newMsg.id) ? prev : [...prev, newMsg]))
        markDelivered()
        markMessagesAsRead()
      })
      // Student stamped delivered/read on my messages → ticks update live.
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'messages', filter: `sender_id=eq.${me}` }, (payload) => {
        const m = payload.new as ChatMessage
        setMessages((prev) => prev.map((x) => (x.id === m.id ? applyMessageUpdate(x, m) : x)))
      })
      .subscribe()
    return () => { supabase.removeChannel(channel) }
  }, [me, studentId, loadMessages, markDelivered, markMessagesAsRead])

  // Offline queue: resolve/fail optimistic bubbles once the queued POST replays.
  useEffect(() => onQueueEvent((event, entry, result) => {
    if (entry.meta.kind !== 'chat-message') return
    const id = entry.meta.clientId
    const row = event === 'flushed' ? (result as { data?: ChatMessage } | undefined)?.data : undefined
    setMessages((prev) => prev.map((m) => (m.id === id ? (row ? { ...row } : { ...m, is_pending: false, is_failed: event !== 'flushed' }) : m)))
  }), [])

  const post = async (payload: Record<string, unknown>, tempId: string) => {
    const text = typeof payload.text === 'string' ? payload.text : ''
    const snippet = text ? `“${text.slice(0, 40)}${text.length > 40 ? '…' : ''}”` : typeof payload.attachment_name === 'string' ? `attachment ${payload.attachment_name}` : 'message'
    const { queued, result } = await sendOrQueue<{ data?: ChatMessage }>('/api/chat', payload, { kind: 'chat-message', clientId: tempId, label: `Chat Message: To ${name} · ${snippet}` })
    if (queued) {
      setMessages((prev) => prev.map((m) => (m.id === tempId ? { ...m, is_pending: true, is_failed: false } : m)))
      toast.info('You are offline. Message queued for sync.')
      return false
    }
    const row = result?.data
    setMessages((prev) => prev.map((m) => (m.id === tempId ? (row ? { ...row } : { ...m, is_pending: false, is_failed: false }) : m)))
    return true
  }

  // Suspended / payment-locked accounts: the DB trigger rejects the insert anyway; fail fast instead of queueing.
  const blocked = () => {
    const reason = chatRestriction(profile)
    if (reason) toast.error(reason)
    return !!reason
  }

  const sendMessage = async (raw: string) => {
    const text = raw.trim()
    if (!text || blocked()) return
    haptics.lightClick()
    const tempId = createTempMessageId()
    setMessages((prev) => [...prev, { id: tempId, sender_id: me, receiver_id: studentId, text, attachment_url: null, attachment_name: null, is_read: false, created_at: new Date().toISOString(), is_pending: true }])
    try {
      if (await post({ receiver_id: studentId, text }, tempId)) haptics.successPattern()
    } catch (error) {
      haptics.errorPattern()
      setMessages((prev) => prev.map((m) => (m.id === tempId ? { ...m, is_failed: true, is_pending: false } : m)))
      toast.error(error instanceof Error ? error.message : 'Failed to send message')
    }
  }

  const retryMessage = async (message: ChatMessage) => {
    if (message.sender_id !== me || (!message.text && !message.attachment_url) || blocked()) return
    haptics.lightClick()
    try {
      const payload = message.text ? { receiver_id: message.receiver_id, text: message.text } : { receiver_id: message.receiver_id, attachment_url: message.attachment_url, attachment_name: message.attachment_name }
      if (await post(payload, message.id)) {
        setMessages((prev) => prev.map((m) => (m.id === message.id ? { ...m, is_pending: false, is_failed: false } : m)))
        haptics.successPattern()
      }
    } catch (error) {
      haptics.errorPattern()
      toast.error(error instanceof Error ? error.message : 'Failed to send message')
    }
  }

  // Delete for everyone: soft delete (content cleared, deleted_at stamped) so the student sees "This message was deleted".
  // RLS "Users can update own messages" already lets a participant update either side of the conversation.
  const deleteForEveryone = async (message: ChatMessage) => {
    const patch = { deleted_at: new Date().toISOString(), text: null, attachment_url: null, attachment_name: null }
    setMessages((prev) => prev.map((m) => (m.id === message.id ? { ...m, ...patch } : m)))
    const { error } = await supabase.from('messages').update(patch).eq('id', message.id)
    if (error) {
      setMessages((prev) => prev.map((m) => (m.id === message.id ? message : m)))
      haptics.errorPattern()
      toast.error('Could not delete message', /deleted_at/.test(error.message) ? 'Apply the chat edit/delete database migration (20260909_chat_edit_delete_forward.sql).' : error.message)
      return
    }
    haptics.successPattern()
  }

  const discardFailedMessage = (message: ChatMessage) => {
    haptics.lightClick()
    setMessages((prev) => prev.filter((m) => m.id !== message.id))
  }

  const handleAttachment = async () => {
    if (blocked()) return
    const file = await pickAttachment({ documentExtensions: ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'webp'] })
    if (!file) return
    setUploading(true)
    haptics.lightClick()
    const tempId = createTempMessageId()
    try {
      const { url } = await uploadFile(file, 'chat_attachment', me)
      setMessages((prev) => [...prev, { id: tempId, sender_id: me, receiver_id: studentId, text: null, attachment_url: url, attachment_name: file.name, is_read: false, created_at: new Date().toISOString(), is_pending: true }])
      if (await post({ receiver_id: studentId, attachment_url: url, attachment_name: file.name }, tempId)) {
        haptics.successPattern()
        toast.success('File sent successfully!')
      }
    } catch {
      haptics.errorPattern()
      setMessages((prev) => prev.filter((m) => m.id !== tempId))
      toast.error('Failed to upload file')
    } finally {
      setUploading(false)
    }
  }

  return (
    <ConversationView
      myId={me}
      peer={{ id: studentId, name, email: studentEmail, roleLabel: 'Student' }}
      peerOnline={peerOnline}
      readReceipts={myReceipts && peerPrivacy.readReceipts}
      messages={messages}
      loading={loading}
      quickPrompts={TUTOR_QUICK_PROMPTS}
      accent={palette.amber[600]}
      emptyCopy={{ title: 'Start a conversation', subtitle: `Send a message or study resource to ${firstName}.` }}
      onSendText={sendMessage}
      onPickAttachment={handleAttachment}
      onRetry={retryMessage}
      onDiscard={discardFailedMessage}
      onDeleteForEveryone={deleteForEveryone}
      onRefresh={loadMessages}
      sending={uploading}
      onBack={() => navigation.goBack()}
    />
  )
}
