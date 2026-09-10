import { NextRequest, NextResponse } from 'next/server'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { UserRole } from '@/types/database'

const ALLOWED_SELF_DELETE_ROLES: UserRole[] = ['student', 'parent', 'tutor']

export async function POST(request: NextRequest) {
  try {
    const supabase = await createServerClient()
    if (!supabase) {
      return NextResponse.json({ error: 'Service unavailable' }, { status: 503 })
    }

    // 1. Enforce authenticated session
    const {
      data: { user },
      error: authError,
    } = await supabase.auth.getUser()

    if (authError || !user) {
      return NextResponse.json(
        { error: 'Unauthorized: Valid authenticated session is required' },
        { status: 401 }
      )
    }

    // 2. Parse request body and never trust client-supplied identity
    const body = await request.json().catch(() => ({}))
    const clientEmail = (body.email as string | undefined)?.trim().toLowerCase()
    const clientUserId = (body.userId || body.targetUserId) as string | undefined
    const reason = (body.reason as string | undefined)?.trim() || 'User initiated account deletion'

    // If client supplied an email, it MUST match the authenticated user's email
    if (clientEmail && user.email && clientEmail !== user.email.toLowerCase()) {
      return NextResponse.json(
        { error: 'Forbidden: You cannot delete another user account' },
        { status: 403 }
      )
    }

    // If client supplied a userId, it MUST match the authenticated user's ID
    if (clientUserId && clientUserId !== user.id) {
      return NextResponse.json(
        { error: 'Forbidden: You cannot delete another user account' },
        { status: 403 }
      )
    }

    // 3. Verify user profile and server-side role authorization
    const { data: profile, error: profileError } = await supabase
      .from('profiles')
      .select('id, email, role, is_active')
      .eq('id', user.id)
      .single()

    if (profileError || !profile) {
      return NextResponse.json({ error: 'User profile not found' }, { status: 404 })
    }

    // Root admin accounts cannot be deleted via the consumer self-deletion endpoint
    if (profile.role === 'admin') {
      return NextResponse.json(
        {
          error:
            'Forbidden: Admin accounts cannot be deleted via self-service. Please use the Admin Console.',
        },
        { status: 403 }
      )
    }

    if (!ALLOWED_SELF_DELETE_ROLES.includes(profile.role as UserRole)) {
      return NextResponse.json(
        { error: 'Forbidden: Unauthorized role for account self-deletion' },
        { status: 403 }
      )
    }

    // 4. Secure server-side account deletion
    const adminClient = createAdminClient()
    if (!adminClient) {
      return NextResponse.json({ error: 'Admin service unavailable' }, { status: 503 })
    }

    const userId = user.id

    // Log deletion event for compliance audit before records are erased
    console.log(
      `[Account Deletion Executed] User ID: ${userId}, Email: ${user.email}, Role: ${profile.role}, Reason: ${reason}`
    )

    // Delete from profiles (cascades to related tables via foreign key CASCADE)
    const { error: deleteProfileError } = await (adminClient as any)
      .from('profiles')
      .delete()
      .eq('id', userId)

    if (deleteProfileError) {
      console.error('Error deleting profile record:', deleteProfileError)
      return NextResponse.json(
        { error: 'Failed to delete account profile records' },
        { status: 500 }
      )
    }

    // Delete from Supabase Auth
    const { error: deleteAuthError } = await adminClient.auth.admin.deleteUser(userId)
    if (deleteAuthError) {
      console.error('Error deleting auth user:', deleteAuthError)
      return NextResponse.json(
        { error: 'Failed to delete authentication records' },
        { status: 500 }
      )
    }

    // Sign out session locally
    try {
      await supabase.auth.signOut({ scope: 'local' })
    } catch {
      // Non-fatal if session is already invalidated
    }

    return NextResponse.json({
      success: true,
      message: 'Your account and personal records have been permanently deleted.',
    })
  } catch (error: any) {
    console.error('Account deletion error:', error)
    return NextResponse.json(
      { error: error?.message || 'Internal server error processing deletion request' },
      { status: 500 }
    )
  }
}
