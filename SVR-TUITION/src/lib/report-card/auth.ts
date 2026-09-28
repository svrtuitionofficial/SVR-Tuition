import { NextResponse } from 'next/server'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import type { Db } from './data'

export type ServerClient = NonNullable<Awaited<ReturnType<typeof createClient>>>

export interface Viewer {
  userId: string
  role: string | null
  /** The caller's own client (RLS applies). */
  supabase: ServerClient
  /** Service-role client for report data. */
  admin: Db
}

/** Signed-in caller (Bearer from the app, or cookie) plus a service client; an error response otherwise. */
export async function getViewer(): Promise<Viewer | NextResponse> {
  const supabase = await createClient()
  const admin = createAdminClient()
  if (!supabase || !admin) return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
  const {
    data: { user },
  } = await supabase.auth.getUser()
  if (!user) return NextResponse.json({ error: 'Authentication required' }, { status: 401 })
  const { data: profile } = await supabase.from('profiles').select('role').eq('id', user.id).maybeSingle()
  return { userId: user.id, role: (profile as { role?: string } | null)?.role ?? null, supabase, admin: admin as unknown as Db }
}
