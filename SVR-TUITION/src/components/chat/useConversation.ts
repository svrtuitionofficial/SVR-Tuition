'use client'

import { useCallback, useEffect, useRef, useState } from 'react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import { sendOrQueueRequest } from '@/lib/offline-queue'
import { uploadFile } from '@/lib/upload-file'
import { compressChatImage } from '@/lib/compress-image'
import { validateFile } from '@/lib/file-validation'
import { FILE_SIZE_LIMITS } from '@/types/database'
import type { OfflineQueueEntry } from '@/lib/offline-store'
import { useVibration } from '@/hooks/use-vibration'
import { applyMessageUpdate, chatQueueSnippet, chatRestriction, toChatMessage, type ChatMessage, type ChatRestrictionProfile } from '@/lib/chat-thread'
import { useChatThread, type ChatThread } from './useChatThread'

export const CHAT_MAX_ATTACHMENT_BYTES = FILE_SIZE_LIMITS.chat_attachment

function createTempMessageId(): string {
  const c = typeof globalThis !== 'undefined' ? globalThis.crypto : undefined
  if (c && typeof c.randomUUID === 'function') return c.randomUUID()
  return `tmp-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`
}

interface SendPayload {
  receiver_id: string
  text?: string | null
  attachment_url?: string | null
  attachment_name?: string | null
  reply_to_id?: string | null
}

export interface UseConversationOptions {
  me: string | null
  profile: ChatRestrictionProfile | null
  peerId: string | null
  peerName: string
  /** Realtime topic prefix (student: `chat`, tutor: `tutor_messages`). */
  topic: string
  /** Toast copy when the attachment is sent (tutor shows one, student does not). */
  attachmentSentToast?: string
}

export interface Conversation {
  thread: ChatThread
  sending: boolean
  uploading: boolean
  restriction: string | null
  sendText: (text: string, replyToId?: string | null) => Promise<void>
  pickAttachment: (file: File) => Promise<void>
  retry: (m: ChatMessage) => Promise<void>
  discard: (m: ChatMessage) => void
  deleteForEveryone: (m: ChatMessage) => Promise<void>
}

/**
 * Everything one 1:1 thread needs beyond loading: realtime (new messages, ticks, delete-for-everyone),
 * delivered/read stamping, optimistic send with the offline queue, attachments and soft delete.
 * Port of the Flutter student/tutor chat screens.
 */
export function useConversation({ me, profile, peerId, peerName, topic, attachmentSentToast }: UseConversationOptions): Conversation {
  const supabase = createClient()
  const { lightClick, successPattern, errorPattern } = useVibration()
  const [sending, setSending] = useState(false)
  const [uploading, setUploading] = useState(false)
  const restriction = chatRestriction(profile)

  // Delivered (double grey tick) / read are stamped by the receiver; blind UPDATEs only go out when the
  // page actually holds something from the peer to stamp.
  const markDelivered = useCallback(() => {
    if (!me || !peerId) return
    void supabase
      .from('messages')
      .update({ delivered_at: new Date().toISOString() })
      .eq('sender_id', peerId)
      .eq('receiver_id', me)
      .is('delivered_at', null)
      .then(() => undefined, () => undefined)
  }, [supabase, me, peerId])

  const markRead = useCallback(() => {
    if (!me || !peerId) return
    void supabase
      .from('messages')
      .update({ is_read: true })
      .eq('sender_id', peerId)
      .eq('receiver_id', me)
      .eq('is_read', false)
      .then(() => undefined, () => undefined)
  }, [supabase, me, peerId])

  const thread = useChatThread(me, peerId, {
    onPage: (page) => {
      const fromPeer = page.filter((m) => m.sender_id === peerId)
      if (fromPeer.some((m) => !m.delivered_at)) markDelivered()
      if (fromPeer.some((m) => !m.is_read)) markRead()
    },
    onError: () => toast.error('Failed to load messages'),
  })
  const setMessages = thread.setMessages

  // Realtime: new messages from the peer, ticks on my messages, delete-for-everyone from the peer.
  useEffect(() => {
    if (!me || !peerId) return
    const channel = supabase
      .channel(`${topic}:${me}:${peerId}`)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'messages', filter: `receiver_id=eq.${me}` }, (payload: { new: Record<string, unknown> }) => {
        const m = toChatMessage(payload.new)
        if (m.sender_id !== peerId) return
        setMessages((prev) => (prev.some((x) => x.id === m.id) ? prev : [...prev, m]))
        markDelivered()
        markRead()
      })
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'messages', filter: `sender_id=eq.${me}` }, (payload: { new: Record<string, unknown> }) => {
        const id = String(payload.new.id ?? '')
        setMessages((prev) => prev.map((x) => (x.id === id ? applyMessageUpdate(x, payload.new) : x)))
      })
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'messages', filter: `receiver_id=eq.${me}` }, (payload: { new: Record<string, unknown> }) => {
        if (!payload.new.deleted_at && !payload.new.edited_at) return
        const id = String(payload.new.id ?? '')
        setMessages((prev) => prev.map((x) => (x.id === id ? applyMessageUpdate(x, payload.new) : x)))
      })
      .subscribe()
    return () => {
      void supabase.removeChannel(channel)
    }
  }, [supabase, me, peerId, topic, markDelivered, markRead, setMessages])

  // Offline queue: resolve/fail optimistic bubbles once a queued POST replays.
  useEffect(() => {
    const settle = (failed: boolean) => (e: Event) => {
      const entry = (e as CustomEvent<OfflineQueueEntry>).detail
      if (entry?.meta?.kind !== 'chat-message' || !entry.meta.clientId) return
      const id = entry.meta.clientId
      setMessages((prev) => prev.map((m) => (m.id === id ? { ...m, is_pending: false, is_failed: failed } : m)))
    }
    const ok = settle(false)
    const bad = settle(true)
    window.addEventListener('offline-queue:flushed', ok)
    window.addEventListener('offline-queue:failed', bad)
    window.addEventListener('offline-queue:dead-letter', bad)
    return () => {
      window.removeEventListener('offline-queue:flushed', ok)
      window.removeEventListener('offline-queue:failed', bad)
      window.removeEventListener('offline-queue:dead-letter', bad)
    }
  }, [setMessages])

  const blocked = useCallback(() => {
    if (restriction) toast.error(restriction)
    return Boolean(restriction)
  }, [restriction])

  /** POST /api/chat (queued offline). Falls back to a direct insert only when the route is unreachable. */
  const post = useCallback(
    async (payload: SendPayload, tempId: string): Promise<ChatMessage | null> => {
      const label = `Chat Message: To ${peerName} · ${chatQueueSnippet(payload.text, payload.attachment_name)}`
      const { queued, response } = await sendOrQueueRequest(
        '/api/chat',
        { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) },
        { meta: { kind: 'chat-message', clientId: tempId } }
      )
      if (queued) {
        setMessages((prev) => prev.map((m) => (m.id === tempId ? { ...m, is_pending: true, is_failed: false } : m)))
        toast.message('You are offline. Message queued for sync.', { description: label })
        return null
      }
      if (!response) throw new Error('Failed to send message')
      if (response.ok) {
        const json = await response.json().catch(() => ({}))
        const row = json?.data && typeof json.data === 'object' ? toChatMessage(json.data) : null
        setMessages((prev) => prev.map((m) => (m.id === tempId ? (row ?? { ...m, is_pending: false, is_failed: false }) : m)))
        return row
      }
      // A 4xx is the server enforcing chat discipline or validation; bypassing it with a direct insert would
      // defeat the rule. Only an unreachable/missing route falls back.
      const err = await response.json().catch(() => ({}))
      if (response.status >= 400 && response.status < 500 && response.status !== 404) {
        throw new Error(err?.error || 'Failed to send message')
      }
      const { data, error } = await supabase
        .from('messages')
        .insert({
          sender_id: me,
          receiver_id: payload.receiver_id,
          text: payload.text ?? null,
          attachment_url: payload.attachment_url ?? null,
          attachment_name: payload.attachment_name ?? null,
        })
        .select()
        .single()
      if (error || !data) throw new Error(err?.error || error?.message || 'Failed to send message')
      const row = toChatMessage(data as Record<string, unknown>)
      setMessages((prev) => prev.map((m) => (m.id === tempId ? row : m)))
      return row
    },
    [supabase, me, peerName, setMessages]
  )

  const sendText = useCallback(
    async (raw: string, replyToId?: string | null) => {
      const text = raw.trim()
      if (!text || !me || !peerId || blocked()) return
      lightClick()
      const tempId = createTempMessageId()
      setMessages((prev) => [
        ...prev,
        {
          id: tempId,
          sender_id: me,
          receiver_id: peerId,
          text,
          attachment_url: null,
          attachment_name: null,
          is_read: false,
          reply_to_id: replyToId ?? null,
          created_at: new Date().toISOString(),
          is_pending: true,
        },
      ])
      setSending(true)
      try {
        if (await post({ receiver_id: peerId, text, ...(replyToId ? { reply_to_id: replyToId } : {}) }, tempId)) successPattern()
      } catch (e) {
        errorPattern()
        setMessages((prev) => prev.map((m) => (m.id === tempId ? { ...m, is_pending: false, is_failed: true } : m)))
        toast.error(e instanceof Error ? e.message : 'Failed to send message')
      } finally {
        setSending(false)
      }
    },
    [me, peerId, blocked, lightClick, post, successPattern, errorPattern, setMessages]
  )

  const retry = useCallback(
    async (m: ChatMessage) => {
      if (!me || m.sender_id !== me || (!m.text && !m.attachment_url) || blocked()) return
      lightClick()
      setMessages((prev) => prev.map((x) => (x.id === m.id ? { ...x, is_pending: true, is_failed: false } : x)))
      try {
        const payload: SendPayload = m.text
          ? { receiver_id: m.receiver_id, text: m.text, ...(m.reply_to_id ? { reply_to_id: m.reply_to_id } : {}) }
          : { receiver_id: m.receiver_id, attachment_url: m.attachment_url, attachment_name: m.attachment_name }
        if (await post(payload, m.id)) successPattern()
      } catch (e) {
        errorPattern()
        setMessages((prev) => prev.map((x) => (x.id === m.id ? { ...x, is_pending: false, is_failed: true } : x)))
        toast.error(e instanceof Error ? e.message : 'Failed to send message')
      }
    },
    [me, blocked, lightClick, post, successPattern, errorPattern, setMessages]
  )

  const discard = useCallback(
    (m: ChatMessage) => {
      lightClick()
      setMessages((prev) => prev.filter((x) => x.id !== m.id))
    },
    [lightClick, setMessages]
  )

  const pickAttachment = useCallback(
    async (file: File) => {
      if (!me || !peerId || blocked()) return
      setUploading(true)
      setSending(true)
      lightClick()
      const tempId = createTempMessageId()
      const toastId = toast.loading(`Preparing ${file.name}...`)
      try {
        const prepared = await compressChatImage(file)
        const validation = validateFile(prepared, 'chat_attachment')
        if (!validation.valid) {
          toast.dismiss(toastId)
          errorPattern()
          toast.error(validation.error || 'Invalid attachment')
          return
        }
        toast.loading(`Uploading ${prepared.name}...`, { id: toastId })
        const up = await uploadFile(prepared, 'chat_attachment', me)
        toast.dismiss(toastId)
        const name = up.fileName || prepared.name
        setMessages((prev) => [
          ...prev,
          { id: tempId, sender_id: me, receiver_id: peerId, text: null, attachment_url: up.url, attachment_name: name, is_read: false, created_at: new Date().toISOString(), is_pending: true },
        ])
        if (await post({ receiver_id: peerId, attachment_url: up.url, attachment_name: name }, tempId)) {
          successPattern()
          if (attachmentSentToast) toast.success(attachmentSentToast)
        }
      } catch (e) {
        toast.dismiss(toastId)
        errorPattern()
        setMessages((prev) => prev.filter((m) => m.id !== tempId))
        toast.error(e instanceof Error && e.message ? e.message : 'Failed to upload file')
      } finally {
        setUploading(false)
        setSending(false)
      }
    },
    [me, peerId, blocked, lightClick, post, successPattern, errorPattern, attachmentSentToast, setMessages]
  )

  // Delete for everyone: soft delete (content cleared, deleted_at stamped) so the other side sees
  // "This message was deleted". RLS "Users can update own messages" lets a participant update either side.
  const deleteForEveryone = useCallback(
    async (m: ChatMessage) => {
      const patch = { deleted_at: new Date().toISOString(), text: null, attachment_url: null, attachment_name: null }
      setMessages((prev) => prev.map((x) => (x.id === m.id ? applyMessageUpdate(x, patch) : x)))
      const { error } = await supabase.from('messages').update(patch).eq('id', m.id)
      if (error) {
        setMessages((prev) => prev.map((x) => (x.id === m.id ? m : x)))
        errorPattern()
        toast.error('Could not delete message', {
          description: /deleted_at/.test(error.message) ? 'Apply the chat edit/delete database migration (20260909_chat_edit_delete_forward.sql).' : error.message,
        })
        return
      }
      successPattern()
    },
    [supabase, setMessages, errorPattern, successPattern]
  )

  // Warn before leaving mid-upload (the file would be orphaned on the server).
  const uploadingRef = useRef(uploading)
  uploadingRef.current = uploading
  useEffect(() => {
    const onUnload = (e: BeforeUnloadEvent) => {
      if (uploadingRef.current) {
        e.preventDefault()
      }
    }
    window.addEventListener('beforeunload', onUnload)
    return () => window.removeEventListener('beforeunload', onUnload)
  }, [])

  return { thread, sending, uploading, restriction, sendText, pickAttachment, retry, discard, deleteForEveryone }
}
