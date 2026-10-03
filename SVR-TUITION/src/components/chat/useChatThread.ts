'use client'

import { useCallback, useEffect, useRef, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import {
  CHAT_PAGE_SIZE,
  cacheableMessages,
  mergeNewestPage,
  mergeOlderPage,
  oldestSettled,
  toChatMessage,
  type ChatMessage,
} from '@/lib/chat-thread'

export interface ChatThread {
  messages: ChatMessage[]
  setMessages: React.Dispatch<React.SetStateAction<ChatMessage[]>>
  loading: boolean
  loadingOlder: boolean
  hasMore: boolean
  /** Re-read the newest page and merge it in (keeps older pages and unsent bubbles). */
  reload: () => Promise<void>
  loadOlder: () => Promise<void>
}

/**
 * Loading, paging and caching for one 1:1 conversation. Realtime and sending stay with the page;
 * `onPage` sees each freshly fetched newest page (delivery/read stamping).
 * Newest 50 messages on open; older history pages in at the same size as the user scrolls up.
 */
export function useChatThread(
  me: string | null,
  peerId: string | null,
  opts: { onPage?: (page: ChatMessage[]) => void; onError?: () => void } = {}
): ChatThread {
  const key = me && peerId ? `offline:chat:${me}:${peerId}` : null
  const [messages, setMessages] = useState<ChatMessage[]>([])
  const [loading, setLoading] = useState(true)
  const [loadingOlder, setLoadingOlder] = useState(false)
  const [hasMore, setHasMore] = useState(true)
  const messagesRef = useRef(messages)
  messagesRef.current = messages
  const onPageRef = useRef(opts.onPage)
  onPageRef.current = opts.onPage
  const onErrorRef = useRef(opts.onError)
  onErrorRef.current = opts.onError
  const aliveRef = useRef(true)
  const writeTimer = useRef<ReturnType<typeof setTimeout> | null>(null)

  const pairFilter = useCallback(
    () => `and(sender_id.eq.${me},receiver_id.eq.${peerId}),and(sender_id.eq.${peerId},receiver_id.eq.${me})`,
    [me, peerId]
  )

  const reload = useCallback(async () => {
    if (!me || !peerId) return
    const supabase = createClient()
    try {
      // '*' so deleted_at / delivered_at / reply_to_id are picked up when present without failing where absent.
      const { data, error } = await supabase
        .from('messages')
        .select('*')
        .or(pairFilter())
        .order('created_at', { ascending: false })
        .limit(CHAT_PAGE_SIZE)
      if (error) throw error
      if (!aliveRef.current) return
      const rows = (data || []) as Record<string, unknown>[]
      const fresh = rows.slice().reverse().map(toChatMessage)
      setMessages((prev) => mergeNewestPage(prev, fresh))
      if (rows.length < CHAT_PAGE_SIZE) setHasMore(false)
      onPageRef.current?.(fresh)
    } catch {
      // A cached/visible thread stays usable offline; only an empty screen needs to say it failed.
      if (aliveRef.current && messagesRef.current.length === 0) onErrorRef.current?.()
    } finally {
      if (aliveRef.current) setLoading(false)
    }
  }, [me, peerId, pairFilter])

  const loadOlder = useCallback(async () => {
    if (!me || !peerId || loadingOlder || !hasMore || loading) return
    const oldest = oldestSettled(messagesRef.current)
    if (!oldest) return
    setLoadingOlder(true)
    try {
      const { data, error } = await createClient()
        .from('messages')
        .select('*')
        .or(pairFilter())
        .lt('created_at', oldest.created_at)
        .order('created_at', { ascending: false })
        .limit(CHAT_PAGE_SIZE)
      if (error) throw error
      if (!aliveRef.current) return
      const rows = (data || []) as Record<string, unknown>[]
      if (rows.length < CHAT_PAGE_SIZE) setHasMore(false)
      const older = rows.slice().reverse().map(toChatMessage)
      setMessages((prev) => mergeOlderPage(prev, older))
    } catch {
      /* keep what we have */
    } finally {
      if (aliveRef.current) setLoadingOlder(false)
    }
  }, [me, peerId, loadingOlder, hasMore, loading, pairFilter])

  // Open: paint the cached copy while the network page is in flight.
  useEffect(() => {
    aliveRef.current = true
    setMessages([])
    setLoading(true)
    setHasMore(true)
    if (!key) {
      setLoading(false)
      return
    }
    let cancelled = false
    readOfflineCache<ChatMessage[]>(key)
      .then((cached) => {
        if (!cancelled && cached && cached.length > 0) {
          setMessages((prev) => (prev.length === 0 ? cached : prev))
          setLoading(false)
        }
      })
      .catch(() => undefined)
    void reload()
    return () => {
      cancelled = true
      aliveRef.current = false
    }
  }, [key, reload])

  // Realtime is closed while the tab is hidden: anything sent meanwhile only arrives through a reload.
  useEffect(() => {
    const onVisible = () => {
      if (document.visibilityState === 'visible') void reload()
    }
    document.addEventListener('visibilitychange', onVisible)
    window.addEventListener('online', onVisible)
    return () => {
      document.removeEventListener('visibilitychange', onVisible)
      window.removeEventListener('online', onVisible)
    }
  }, [reload])

  // Tick storms (delivered → read on a whole page) coalesce into one cache write.
  useEffect(() => {
    if (!key) return
    const keep = cacheableMessages(messages)
    if (keep.length === 0) return
    if (writeTimer.current) clearTimeout(writeTimer.current)
    writeTimer.current = setTimeout(() => {
      void writeOfflineCache(key, keep, 7 * 24 * 60 * 60 * 1000)
    }, 600)
    return () => {
      if (writeTimer.current) clearTimeout(writeTimer.current)
    }
  }, [key, messages])

  return { messages, setMessages, loading, loadingOlder, hasMore, reload, loadOlder }
}
