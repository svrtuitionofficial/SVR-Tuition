'use client'

import { useEffect, useState } from 'react'
import { createClient } from '@/lib/supabase/client'

export function formatLastSeenLabel(iso: string | null | undefined, now: Date = new Date()): string | null {
  if (!iso) return null
  const date = new Date(iso)
  if (Number.isNaN(date.getTime())) return null
  const time = date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
  const sameDay =
    date.getFullYear() === now.getFullYear() &&
    date.getMonth() === now.getMonth() &&
    date.getDate() === now.getDate()
  if (sameDay) return `Last seen today at ${time}`
  const yesterday = new Date(now)
  yesterday.setDate(now.getDate() - 1)
  const isYesterday =
    date.getFullYear() === yesterday.getFullYear() &&
    date.getMonth() === yesterday.getMonth() &&
    date.getDate() === yesterday.getDate()
  if (isYesterday) return `Last seen yesterday at ${time}`
  const day = date.toLocaleDateString([], { day: 'numeric', month: 'short' })
  return `Last seen ${day} at ${time}`
}

export function useActivityHeartbeat() {
  useEffect(() => {
    const db = createClient()
    const touch = () => {
      if (document.visibilityState === 'visible' && navigator.onLine) {
        void db.rpc('touch_activity').then(() => undefined, () => undefined)
      }
    }
    touch()
    const timer = setInterval(touch, 60000)
    document.addEventListener('visibilitychange', touch)
    return () => {
      clearInterval(timer)
      document.removeEventListener('visibilitychange', touch)
    }
  }, [])
}

export function useLastSeen(peerId: string | null | undefined) {
  const [value, setValue] = useState<string | null>(null)
  useEffect(() => {
    if (!peerId) {
      setValue(null)
      return
    }
    let active = true
    setValue(null)
    const load = async () => {
      if (document.visibilityState !== 'visible' || (typeof navigator !== 'undefined' && !navigator.onLine)) return
      const { data } = await createClient()
        .from('user_activity')
        .select('last_seen_at')
        .eq('user_id', peerId)
        .maybeSingle()
      if (active) setValue(data?.last_seen_at ?? null)
    }
    void load()
    const timer = setInterval(load, 60000)
    document.addEventListener('visibilitychange', load)
    return () => {
      active = false
      clearInterval(timer)
      document.removeEventListener('visibilitychange', load)
    }
  }, [peerId])
  return formatLastSeenLabel(value)
}
