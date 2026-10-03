'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import type { Profile } from '@/types/database'

function selectionKey(uid: string) {
  return `svr:parent:selected-student:${uid}`
}

export interface LinkedStudents {
  uid: string | null
  students: Profile[]
  selected: Profile | null
  selectedId: string | null
  select: (id: string) => void
  loading: boolean
  refreshing: boolean
  error: string | null
  refresh: () => Promise<void>
}

/**
 * Linked children + the persisted "currently viewed child" shared by every parent page
 * (port of the Flutter `useLinkedStudents`). parent_student → profiles, cached offline.
 */
export function useLinkedStudents(): LinkedStudents {
  const supabase = useMemo(() => createClient(), [])
  const [uid, setUid] = useState<string | null>(null)
  const [students, setStudents] = useState<Profile[]>([])
  const [picked, setPicked] = useState<string | null>(null)
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(
    async (isRefresh = false) => {
      if (isRefresh) setRefreshing(true)
      try {
        const {
          data: { user },
        } = await supabase.auth.getUser()
        if (!user) return
        setUid(user.id)
        try {
          setPicked(localStorage.getItem(selectionKey(user.id)))
        } catch {
          /* storage unavailable */
        }
        const cacheKey = `offline:parent-students:${user.id}`
        const cached = await readOfflineCache<Profile[]>(cacheKey)
        if (cached && cached.length > 0) {
          setStudents(cached)
          setLoading(false)
          if (typeof navigator !== 'undefined' && !navigator.onLine) return
        }
        const { data: links, error: linkError } = await supabase.from('parent_student').select('student_id').eq('parent_id', user.id)
        if (linkError) throw linkError
        const ids = (links || []).map((l: { student_id: string }) => l.student_id)
        if (ids.length === 0) {
          setStudents([])
          setError(null)
          return
        }
        const { data: profiles, error: profileError } = await supabase.from('profiles').select('*').in('id', ids)
        if (profileError) throw profileError
        const list = (profiles || []) as Profile[]
        setStudents(list)
        setError(null)
        await writeOfflineCache(cacheKey, list, 30 * 60 * 1000)
      } catch (e) {
        setError(e instanceof Error ? e.message : 'Could not load linked students')
      } finally {
        setLoading(false)
        setRefreshing(false)
      }
    },
    [supabase]
  )

  useEffect(() => {
    void load()
  }, [load])

  const selectedId = students.some((s) => s.id === picked) ? picked : students[0]?.id ?? null
  const selected = students.find((s) => s.id === selectedId) ?? null

  const select = useCallback(
    (id: string) => {
      setPicked(id)
      try {
        if (uid) localStorage.setItem(selectionKey(uid), id)
      } catch {
        /* storage unavailable */
      }
    },
    [uid]
  )

  return { uid, students, selected, selectedId, select, loading, refreshing, error, refresh: () => load(true) }
}
