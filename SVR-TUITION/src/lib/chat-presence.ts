'use client'

/**
 * Online status via Supabase Realtime Presence (one shared channel, refcounted) and peer privacy flags
 * (read receipts / online status) from `profiles`. Port of the Flutter `lib/chat_presence.dart`.
 * A user who turns off "online status" never tracks presence, so nobody can see them online.
 */

import { useEffect, useRef, useState } from 'react'
import type { RealtimeChannel } from '@supabase/supabase-js'
import { createClient } from '@/lib/supabase/client'

let channel: RealtimeChannel | null = null
let refs = 0
let broadcasting = false
let subscribed = false
let onlineIds = new Set<string>()
const listeners = new Set<(ids: Set<string>) => void>()
let visibilityBound = false

function setsEqual(a: Set<string>, b: Set<string>): boolean {
  if (a.size !== b.size) return false
  for (const x of a) if (!b.has(x)) return false
  return true
}

function syncTrack() {
  const ch = channel
  if (!ch || !subscribed) return
  const visible = typeof document === 'undefined' || document.visibilityState === 'visible'
  const active = broadcasting && visible
  const p = active ? ch.track({ at: Date.now() }) : ch.untrack()
  void p.catch(() => undefined)
}

function onVisibility() {
  syncTrack()
}

function acquire(meId: string) {
  refs++
  if (typeof document !== 'undefined' && !visibilityBound) {
    document.addEventListener('visibilitychange', onVisibility)
    visibilityBound = true
  }
  if (channel) return
  const supabase = createClient()
  const ch = supabase.channel('presence:chat', { config: { presence: { key: meId } } })
  channel = ch
  ch.on('presence', { event: 'sync' }, () => {
    // One app-wide channel: syncs fire for every join/leave/heartbeat of every user. Only a real change in
    // the online set reaches the screens.
    const next = new Set(Object.keys(ch.presenceState()))
    if (setsEqual(next, onlineIds)) return
    onlineIds = next
    for (const l of Array.from(listeners)) l(next)
  }).subscribe((status: string) => {
    if (status === 'SUBSCRIBED') {
      subscribed = true
      syncTrack()
    }
  })
}

function release() {
  refs--
  const ch = channel
  if (refs > 0 || !ch) return
  void createClient().removeChannel(ch)
  channel = null
  subscribed = false
  onlineIds = new Set()
  if (typeof document !== 'undefined' && visibilityBound) {
    document.removeEventListener('visibilitychange', onVisibility)
    visibilityBound = false
  }
}

function usePresenceListener(meId: string | null, broadcast: boolean, onChange: (ids: Set<string>) => void) {
  const cb = useRef(onChange)
  useEffect(() => {
    cb.current = onChange
  })
  useEffect(() => {
    if (!meId) return
    const listener = (s: Set<string>) => cb.current(s)
    acquire(meId)
    listeners.add(listener)
    cb.current(onlineIds)
    return () => {
      listeners.delete(listener)
      release()
    }
  }, [meId])
  useEffect(() => {
    if (!meId) return
    broadcasting = broadcast
    syncTrack()
  }, [meId, broadcast])
}

/** Ids currently online (tab visible). Pass `broadcast=false` to stay invisible. */
export function usePresence(meId: string | null, broadcast: boolean): Set<string> {
  const [ids, setIds] = useState<Set<string>>(() => onlineIds)
  usePresenceListener(meId, broadcast, setIds)
  return ids
}

/** One peer's online state: the caller re-renders only when that peer flips, not when anyone else comes or goes. */
export function usePeerOnline(meId: string | null, peerId: string | null, broadcast: boolean): boolean {
  const [online, setOnline] = useState(() => (peerId ? onlineIds.has(peerId) : false))
  const peerRef = useRef(peerId)
  useEffect(() => {
    peerRef.current = peerId
  }, [peerId])
  usePresenceListener(meId, broadcast, (s) => setOnline(peerRef.current ? s.has(peerRef.current) : false))
  useEffect(() => {
    setOnline(peerId ? onlineIds.has(peerId) : false)
  }, [peerId])
  return online
}

export interface ChatPrivacy {
  readReceipts: boolean
  onlineStatus: boolean
}

const DEFAULT_PRIVACY: ChatPrivacy = { readReceipts: true, onlineStatus: true }

/** Peer's privacy flags; defaults to "on" until loaded or if the columns are missing. */
export function useChatPrivacy(peerId: string | null): ChatPrivacy {
  const [p, setP] = useState<ChatPrivacy>(DEFAULT_PRIVACY)
  useEffect(() => {
    if (!peerId) return
    let alive = true
    setP(DEFAULT_PRIVACY)
    createClient()
      .from('profiles')
      .select('show_read_receipts, show_online_status')
      .eq('id', peerId)
      .maybeSingle()
      .then(({ data }: { data: { show_read_receipts?: boolean | null; show_online_status?: boolean | null } | null }) => {
        if (alive && data) {
          setP({ readReceipts: data.show_read_receipts ?? true, onlineStatus: data.show_online_status ?? true })
        }
      })
      .then(undefined, () => undefined)
    return () => {
      alive = false
    }
  }, [peerId])
  return p
}
