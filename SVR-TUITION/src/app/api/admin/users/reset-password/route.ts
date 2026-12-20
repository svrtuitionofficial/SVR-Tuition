import { NextRequest, NextResponse } from 'next/server'
import { requireAdmin, type AnyDb } from '@/lib/admin-control/auth'
import { createAdminClient } from '@/lib/supabase/admin'

export async function POST(request: NextRequest) {
  try {
    const viewer = await requireAdmin()
    if (viewer instanceof NextResponse) return viewer
    const { data: isOwner, error: scopeError } = await (viewer.supabase as AnyDb).rpc('is_full_admin')
    if (scopeError) return NextResponse.json({ error: 'Could not verify owner access' }, { status: 503 })
    if (isOwner !== true) return NextResponse.json({ error: 'Only the owner can reset passwords' }, { status: 403 })

    const body = await request.json().catch(() => null)
    const { userId, newPassword } = body ?? {}
    if (typeof userId !== 'string' || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(userId)
      || typeof newPassword !== 'string' || newPassword.length < 6) {
      return NextResponse.json({ error: 'A valid user ID and password of at least 6 characters are required' }, { status: 400 })
    }

    const admin = createAdminClient()
    if (!admin) return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })

    const requestId = crypto.randomUUID()
    const audit = (status: string) => (admin as AnyDb).from('audit_log').insert({
      actor: viewer.userId,
      action: 'UPDATE',
      table_name: 'auth_password_reset',
      row_id: userId,
      diff: { status: { old: null, new: status }, request_id: { old: null, new: requestId } },
    })
    const { error: auditError } = await audit('requested')
    if (auditError) {
      console.error('Password reset audit write failed', { requestId, code: auditError.code })
      return NextResponse.json({ error: 'Could not record the password reset' }, { status: 503 })
    }

    const { error } = await admin.auth.admin.updateUserById(userId, { password: newPassword })
    const { error: outcomeError } = await audit(error ? 'failed' : 'completed')
    if (outcomeError) {
      console.error('Password reset audit outcome write failed', { requestId, code: outcomeError.code })
    }
    if (error) return NextResponse.json({ error: error.message }, { status: 400 })
    return NextResponse.json({ success: true })
  } catch {
    return NextResponse.json({ error: 'Internal server error' }, { status: 500 })
  }
}
