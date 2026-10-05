import { NextResponse } from 'next/server'
import { getViewer, type Viewer } from '@/lib/report-card/auth'
import { sendPushToUsers } from '@/lib/send-push'

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export type AnyDb = any

/** Signed-in admin (any scope); an error response otherwise. */
export async function requireAdmin(): Promise<Viewer | NextResponse> {
  const viewer = await getViewer()
  if (viewer instanceof NextResponse) return viewer
  if (viewer.role !== 'admin') return NextResponse.json({ error: 'Admins only' }, { status: 403 })
  return viewer
}

/**
 * The owner: an admin without an admin_scopes row (public.is_full_admin(), checked with the caller's own token).
 * Before 20261003_admin_scopes.sql exists every admin counts as full, like the app.
 */
export async function requireFullAdmin(): Promise<Viewer | NextResponse> {
  const viewer = await requireAdmin()
  if (viewer instanceof NextResponse) return viewer
  const { data, error } = await (viewer.supabase as AnyDb).rpc('is_full_admin')
  if (error) {
    const missing = /42883|PGRST202|does not exist|Could not find the function/i.test(`${error.code ?? ''} ${error.message ?? ''}`)
    if (!missing) return NextResponse.json({ error: 'Could not check your access' }, { status: 500 })
    return viewer
  }
  if (data !== true) return NextResponse.json({ error: 'Only the owner (full admin) can do this' }, { status: 403 })
  return viewer
}

/** Owner accounts: active admins without an admin_scopes row. */
export async function fullAdminIds(db: AnyDb): Promise<string[]> {
  const { data: admins } = await db.from('profiles').select('id').eq('role', 'admin').eq('is_active', true).limit(200)
  const ids = ((admins ?? []) as Array<{ id: string }>).map((a) => a.id)
  if (!ids.length) return []
  const { data: scoped, error } = await db.from('admin_scopes').select('admin_id').in('admin_id', ids)
  if (error) return ids
  const limited = new Set(((scoped ?? []) as Array<{ admin_id: string }>).map((s) => s.admin_id))
  return ids.filter((id) => !limited.has(id))
}

/** In-app notification rows + push (best effort: a delivery failure never fails the caller). */
export async function notifyUsers(
  db: AnyDb,
  userIds: string[],
  note: { title: string; message: string; link: string; senderId?: string; relatedId?: string | null; priority?: 'normal' | 'high' }
): Promise<number> {
  const ids = [...new Set(userIds.filter(Boolean))]
  if (!ids.length) return 0
  const createdAt = new Date().toISOString()
  const rows = ids.map((user_id) => ({
    user_id,
    sender_id: note.senderId ?? null,
    title: note.title.slice(0, 100),
    message: note.message.slice(0, 500),
    type: 'system',
    priority: note.priority ?? 'normal',
    related_id: note.relatedId ?? null,
    link: note.link,
    read: false,
    created_at: createdAt,
  }))
  for (let i = 0; i < rows.length; i += 500) {
    const { error } = await db.from('notifications').insert(rows.slice(i, i + 500))
    if (error) console.warn('[admin-control] notification insert failed:', error.message)
  }
  try {
    await sendPushToUsers(ids, { title: note.title, body: note.message, url: note.link, tag: 'system' })
  } catch (error) {
    console.warn('[admin-control] push failed:', error instanceof Error ? error.message : error)
  }
  return ids.length
}
