import { NextResponse } from 'next/server'
import { getViewer } from '@/lib/report-card/auth'

type Db = any

export type Staff = { userId: string; role: 'admin' | 'tutor'; name: string; db: Db }

/** Signed-in admin (or tutor when [tutors]) with the service client; an error response otherwise. */
export async function requireStaff(opts: { tutors: boolean }): Promise<Staff | NextResponse> {
  const viewer = await getViewer()
  if (viewer instanceof NextResponse) return viewer
  const allowed = opts.tutors ? ['admin', 'tutor'] : ['admin']
  if (!viewer.role || !allowed.includes(viewer.role)) {
    return NextResponse.json({ error: opts.tutors ? 'Only admins and tutors can do this' : 'Only admins can do this' }, { status: 403 })
  }
  const { data } = await (viewer.admin as Db).from('profiles').select('full_name').eq('id', viewer.userId).maybeSingle()
  return { userId: viewer.userId, role: viewer.role as 'admin' | 'tutor', name: (data?.full_name as string | undefined)?.trim() || 'SVR Tuition', db: viewer.admin }
}

/** Postgres "table/column missing": the ops migration has not been applied. */
export function missingSchema(error: { code?: string; message?: string } | null | undefined): boolean {
  if (!error) return false
  return /^(42P01|42703|42883|PGRST202|PGRST204|PGRST205)$/.test(error.code ?? '') || /does not exist|Could not find the/i.test(error.message ?? '')
}

/** 404-style answer the app turns into "needs a one-time update". */
export const setupNeeded = () => NextResponse.json({ error: 'Run 20261006_ops.sql in Supabase first', code: 'unavailable' }, { status: 503 })
