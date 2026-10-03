'use client'

import { useEffect, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { adminScopeCacheKey, adminSectionList, parseAdminSections, type AdminSection } from '@/lib/admin-scope'

/**
 * The signed-in admin's workspace scope (port of the Flutter `adminScopeProvider`):
 * `null` = full admin (also every non-admin role, and while the `admin_scopes` table is not deployed).
 * Paints from the last known value (localStorage `admin-scope:<uid>`), then refreshes from the server.
 * App-level only: database RLS still treats the account as an admin.
 */
export function useAdminScope(): Set<AdminSection> | null {
  const [scope, setScope] = useState<Set<AdminSection> | null>(null)

  useEffect(() => {
    let cancelled = false
    const supabase = createClient()

    async function load() {
      const {
        data: { user },
      } = await supabase.auth.getUser()
      if (cancelled || !user) return
      const uid = user.id

      setScope(readCachedScope(uid))

      try {
        const { data: profile } = await supabase.from('profiles').select('role').eq('id', uid).maybeSingle()
        if (cancelled) return
        if (profile?.role !== 'admin') {
          setScope(null)
          return
        }
        const { data: row, error } = await supabase.from('admin_scopes').select('sections').eq('admin_id', uid).maybeSingle()
        if (cancelled || error) return // missing table (migration not applied) or offline: keep the last known scope
        const next = row == null ? null : (parseAdminSections(row.sections) ?? new Set<AdminSection>())
        writeCachedScope(uid, next)
        setScope(next)
      } catch {
        // keep the last known scope
      }
    }

    void load()
    return () => {
      cancelled = true
    }
  }, [])

  return scope
}

export function readCachedScope(uid: string): Set<AdminSection> | null {
  try {
    const raw = typeof window === 'undefined' ? null : window.localStorage.getItem(adminScopeCacheKey(uid))
    if (!raw) return null
    const parsed: unknown = JSON.parse(raw)
    return parsed && typeof parsed === 'object' ? parseAdminSections((parsed as { sections?: unknown }).sections) : null
  } catch {
    return null
  }
}

export function writeCachedScope(uid: string, scope: Set<AdminSection> | null): void {
  try {
    if (typeof window === 'undefined') return
    const key = adminScopeCacheKey(uid)
    if (scope == null) window.localStorage.removeItem(key)
    else window.localStorage.setItem(key, JSON.stringify({ sections: adminSectionList(scope) }))
  } catch {
    // storage unavailable (private mode / quota): ignore
  }
}
