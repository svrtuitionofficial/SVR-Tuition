import { useCallback, useEffect, useState } from 'react'
import { useAuth } from '../../../auth/AuthProvider'
import { useAsyncData } from '../../../hooks/useAsyncData'
import { supabase } from '../../../lib/supabase'
import { storage } from '../../../lib/storage'
import type { Profile } from '../../../types/database'

const selectionKey = (uid: string) => `svr:parent:selected-student:${uid}`

/** Web loadStudents(): parent_student → profiles (cache offline:parent-students:${uid}). */
export async function fetchLinkedStudents(uid: string): Promise<Profile[]> {
  const { data: links, error } = await supabase.from('parent_student').select('student_id').eq('parent_id', uid)
  if (error) throw error
  const ids = (links ?? []).map((l) => l.student_id)
  if (!ids.length) return []
  const { data, error: pErr } = await supabase.from('profiles').select('*').in('id', ids)
  if (pErr) throw pErr
  return (data ?? []) as Profile[]
}

/** Linked children + the persisted "currently viewed child" shared by every parent screen. */
export function useLinkedStudents() {
  const { profile } = useAuth()
  const uid = profile!.id
  const q = useAsyncData(() => fetchLinkedStudents(uid), { cacheKey: `parent-students:${uid}`, deps: [uid] })
  const [picked, setPicked] = useState<string | null>(null)

  useEffect(() => {
    let alive = true
    storage.getJSON<string | null>(selectionKey(uid), null).then((id) => { if (alive && id) setPicked(id) })
    return () => { alive = false }
  }, [uid])

  const students = q.data ?? []
  const selectedId = students.some((s) => s.id === picked) ? picked : students[0]?.id ?? null
  const selected = students.find((s) => s.id === selectedId) ?? null
  const select = useCallback((id: string) => { setPicked(id); storage.setJSON(selectionKey(uid), id) }, [uid])

  return { uid, students, selected, selectedId, select, loading: q.loading, refreshing: q.refreshing, error: q.error, refresh: q.refresh, refetch: q.refetch }
}
