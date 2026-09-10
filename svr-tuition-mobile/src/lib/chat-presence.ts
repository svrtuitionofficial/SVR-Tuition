/**
 * Online status via Supabase Realtime Presence (one shared channel, refcounted) and
 * peer privacy flags (read receipts / online status) from `profiles`.
 * A user who turns off "online status" never tracks presence, so nobody can see them online.
 */
import { useEffect, useState } from 'react'
import { AppState } from 'react-native'
import type { RealtimeChannel } from '@supabase/supabase-js'
import { supabase } from './supabase'

let channel: RealtimeChannel | null = null
let refs = 0
let broadcasting = false
let onlineIds = new Set<string>()
const listeners = new Set<(ids: Set<string>) => void>()

function syncTrack() {
  if (!channel) return
  const active = broadcasting && AppState.currentState === 'active'
  ;(active ? channel.track({ at: Date.now() }) : channel.untrack()).catch(() => {})
}

function acquire(meId: string) {
  refs++
  if (channel) return
  const ch = supabase.channel('presence:chat', { config: { presence: { key: meId } } })
  channel = ch
  ch.on('presence', { event: 'sync' }, () => {
    onlineIds = new Set(Object.keys(ch.presenceState()))
    listeners.forEach((l) => l(onlineIds))
  }).subscribe((status) => { if (status === 'SUBSCRIBED') syncTrack() })
}

function release() {
  refs--
  if (refs > 0 || !channel) return
  supabase.removeChannel(channel)
  channel = null
  onlineIds = new Set()
}

const appStateSub = AppState.addEventListener('change', syncTrack)
void appStateSub

/** Ids currently online (app in foreground). Pass `broadcast=false` to stay invisible. */
export function usePresence(meId: string, broadcast: boolean): Set<string> {
  const [ids, setIds] = useState(onlineIds)
  useEffect(() => {
    acquire(meId)
    listeners.add(setIds)
    setIds(onlineIds)
    return () => { listeners.delete(setIds); release() }
  }, [meId])
  useEffect(() => { broadcasting = broadcast; syncTrack() }, [broadcast])
  return ids
}

export type ChatPrivacy = { readReceipts: boolean; onlineStatus: boolean }

/** Peer's privacy flags; defaults to "on" until loaded or if the columns are missing. */
export function useChatPrivacy(peerId: string): ChatPrivacy {
  const [p, setP] = useState<ChatPrivacy>({ readReceipts: true, onlineStatus: true })
  useEffect(() => {
    let alive = true
    supabase.from('profiles').select('show_read_receipts, show_online_status').eq('id', peerId).maybeSingle()
      .then(({ data }) => {
        if (alive && data) setP({ readReceipts: data.show_read_receipts ?? true, onlineStatus: data.show_online_status ?? true })
      })
    return () => { alive = false }
  }, [peerId])
  return p
}
