import { createClient as createServerClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { NextRequest, NextResponse } from 'next/server'
import { addPrivateCacheHeaders } from '@/lib/api-cache'
import { ilikeTerm, profileSearchOr } from '@/lib/admin-search'
import { usersPageSize as USERS_PAGE_SIZE } from '@/lib/admin-users-paging'

const PHONE_PATTERN = /^\+?[0-9]{10,15}$/

function isValidDateOfBirth(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    return false
  }

  const dobDate = new Date(`${value}T00:00:00`)
  const today = new Date()
  today.setHours(0, 0, 0, 0)

  return !Number.isNaN(dobDate.getTime()) && dobDate <= today
}

async function requireAdmin() {
  const supabase = await createServerClient()
  if (!supabase) {
    return { error: NextResponse.json({ error: 'Service unavailable' }, { status: 503 }) }
  }

  const { data: { user } } = await supabase.auth.getUser()
  if (!user) {
    return { error: NextResponse.json({ error: 'Unauthorized' }, { status: 401 }) }
  }

  const { data: profile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .single()

  if (profile?.role !== 'admin') {
    return { error: NextResponse.json({ error: 'Forbidden' }, { status: 403 }) }
  }

  return { user }
}

export async function GET(request: NextRequest) {
  const adminCheck = await requireAdmin()
  if (adminCheck.error) return adminCheck.error

  const role = request.nextUrl.searchParams.get('role')
  if (!role || !['student', 'tutor', 'parent'].includes(role)) {
    return NextResponse.json({ error: 'Invalid role' }, { status: 400 })
  }

  const adminClient = createAdminClient()
  if (!adminClient) {
    return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  }

  // Server-side search + paging (`?q=&page=&pageSize=`, the Flutter UserManager and /admin/parents): one page of
  // rows plus the exact total as `count`. Without `page` the full roster is returned as before (no `count`), which
  // older clients and the students/tutors pages rely on.
  const pageParam = request.nextUrl.searchParams.get('page')
  if (pageParam !== null) {
    const page = Math.max(0, parseInt(pageParam, 10) || 0)
    const pageSize = Math.min(100, Math.max(1, parseInt(request.nextUrl.searchParams.get('pageSize') || '', 10) || USERS_PAGE_SIZE))
    const term = ilikeTerm(request.nextUrl.searchParams.get('q') || '')
    let query = adminClient
      .from('profiles')
      .select('*', { count: 'exact' })
      .eq('role', role as 'student' | 'tutor' | 'parent')
    if (term) query = query.or(profileSearchOr(role as 'student' | 'tutor' | 'parent', term))
    const { data, count, error } = await query
      .order('created_at', { ascending: false })
      .order('id', { ascending: true })
      .range(page * pageSize, page * pageSize + pageSize - 1)
    if (error) {
      return NextResponse.json({ error: error.message }, { status: 400 })
    }
    return addPrivateCacheHeaders(NextResponse.json({ data: data || [], count: count ?? (data || []).length }))
  }

  // PostgREST returns at most 1000 rows per request: page through so a large centre's roster is never truncated
  // (same order and shape as before). Hard stop at 20k rows.
  const PAGE = 1000
  const data: unknown[] = []
  for (let from = 0; from < 20_000; from += PAGE) {
    const { data: page, error } = await adminClient
      .from('profiles')
      .select('*')
      .eq('role', role as 'student' | 'tutor' | 'parent')
      .order('created_at', { ascending: false })
      .order('id', { ascending: true })
      .range(from, from + PAGE - 1)

    if (error) {
      return NextResponse.json({ error: error.message }, { status: 400 })
    }
    data.push(...(page || []))
    if (!page || page.length < PAGE) break
  }

  return addPrivateCacheHeaders(NextResponse.json({ data }))
}

export async function PATCH(request: NextRequest) {
  const adminCheck = await requireAdmin()
  if (adminCheck.error) return adminCheck.error

  const body = await request.json()
  const {
    id,
    full_name,
    phone,
    father_name,
    father_phone,
    mother_name,
    mother_phone,
    address,
    date_of_birth,
    is_active,
  } = body

  if (!id) {
    return NextResponse.json({ error: 'Missing user id' }, { status: 400 })
  }

  const adminClient = createAdminClient()
  if (!adminClient) {
    return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  }

  if (typeof phone === 'string' && phone.trim() && !PHONE_PATTERN.test(phone.trim())) {
    return NextResponse.json({ error: 'Invalid student mobile number' }, { status: 400 })
  }

  if (typeof father_phone === 'string' && father_phone.trim() && !PHONE_PATTERN.test(father_phone.trim())) {
    return NextResponse.json({ error: "Invalid father's mobile number" }, { status: 400 })
  }

  if (typeof mother_phone === 'string' && mother_phone.trim() && !PHONE_PATTERN.test(mother_phone.trim())) {
    return NextResponse.json({ error: "Invalid mother's mobile number" }, { status: 400 })
  }

  if (typeof date_of_birth === 'string' && date_of_birth.trim() && !isValidDateOfBirth(date_of_birth.trim())) {
    return NextResponse.json({ error: 'Invalid date of birth' }, { status: 400 })
  }

  if (typeof address === 'string' && address.trim() && address.trim().length < 10) {
    return NextResponse.json({ error: 'Address must be at least 10 characters' }, { status: 400 })
  }

  // Build update payload with proper typing
  const updateData: Partial<{
    full_name: string | null
    phone: string | null
    father_name: string | null
    father_phone: string | null
    mother_name: string | null
    mother_phone: string | null
    address: string | null
    date_of_birth: string | null
    is_active: boolean
  }> = {}
  
  if (typeof full_name === 'string') updateData.full_name = full_name.trim() || null
  if (typeof phone === 'string') updateData.phone = phone.trim() || null
  if (typeof father_name === 'string') updateData.father_name = father_name.trim() || null
  if (typeof father_phone === 'string') updateData.father_phone = father_phone.trim() || null
  if (typeof mother_name === 'string') updateData.mother_name = mother_name.trim() || null
  if (typeof mother_phone === 'string') updateData.mother_phone = mother_phone.trim() || null
  if (typeof address === 'string') updateData.address = address.trim() || null
  if (typeof date_of_birth === 'string') updateData.date_of_birth = date_of_birth.trim() || null
  if (typeof is_active === 'boolean') updateData.is_active = is_active

  // Use type assertion to bypass strict typing on generated types
  const { error } = await (adminClient as any)
    .from('profiles')
    .update(updateData)
    .eq('id', id)

  if (error) {
    return NextResponse.json({ error: error.message }, { status: 400 })
  }

  return NextResponse.json({ success: true })
}

export async function POST(request: NextRequest) {
  try {
    // Verify the requesting user is an admin
    const adminCheck = await requireAdmin()
    if (adminCheck.error) return adminCheck.error

    // Get request body
    const body = await request.json()
    const {
      email,
      password,
      full_name,
      phone,
      father_name,
      father_phone,
      mother_name,
      mother_phone,
      address,
      date_of_birth,
      role,
    } = body

    if (!email || !password || !full_name) {
      return NextResponse.json({ error: 'Missing required fields' }, { status: 400 })
    }

    if (role === 'parent') {
      return NextResponse.json(
        { error: 'Student and parent share one account. Create a student account and enter parent contact details there.' },
        { status: 400 }
      )
    }

    if (!['student', 'tutor'].includes(role)) {
      return NextResponse.json({ error: 'Invalid role' }, { status: 400 })
    }

    const normalizedPhone = typeof phone === 'string' ? phone.trim() : ''
    const normalizedFatherPhone = typeof father_phone === 'string' ? father_phone.trim() : ''
    const normalizedMotherPhone = typeof mother_phone === 'string' ? mother_phone.trim() : ''
    const normalizedDob = typeof date_of_birth === 'string' ? date_of_birth.trim() : ''
    const normalizedAddress = typeof address === 'string' ? address.trim() : ''

    if (normalizedPhone && !PHONE_PATTERN.test(normalizedPhone)) {
      return NextResponse.json({ error: 'Invalid student mobile number' }, { status: 400 })
    }

    if (normalizedFatherPhone && !PHONE_PATTERN.test(normalizedFatherPhone)) {
      return NextResponse.json({ error: "Invalid father's mobile number" }, { status: 400 })
    }

    if (normalizedMotherPhone && !PHONE_PATTERN.test(normalizedMotherPhone)) {
      return NextResponse.json({ error: "Invalid mother's mobile number" }, { status: 400 })
    }

    if (normalizedDob && !isValidDateOfBirth(normalizedDob)) {
      return NextResponse.json({ error: 'Invalid date of birth' }, { status: 400 })
    }

    if (normalizedAddress && normalizedAddress.length < 10) {
      return NextResponse.json({ error: 'Address must be at least 10 characters' }, { status: 400 })
    }

    // Use admin client to create user
    const adminClient = createAdminClient()
    if (!adminClient) {
      return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
    }

    // Create user in auth
    const { data: authData, error: authError } = await adminClient.auth.admin.createUser({
      email,
      password,
      email_confirm: true, // Auto-confirm email
      user_metadata: {
        full_name,
        phone: normalizedPhone || null,
        father_name: typeof father_name === 'string' ? father_name.trim() || null : null,
        father_phone: normalizedFatherPhone || null,
        mother_name: typeof mother_name === 'string' ? mother_name.trim() || null : null,
        mother_phone: normalizedMotherPhone || null,
        address: normalizedAddress || null,
        date_of_birth: normalizedDob || null,
      },
    })

    if (authError) {
      return NextResponse.json({ error: authError.message }, { status: 400 })
    }

    if (!authData.user) {
      return NextResponse.json({ error: 'Failed to create user' }, { status: 500 })
    }

    // Create profile with specified role
    const { error: profileError } = await (adminClient as any)
      .from('profiles')
      .upsert({
        id: authData.user.id,
        email,
        full_name,
        phone: normalizedPhone || null,
        father_name: typeof father_name === 'string' ? father_name.trim() || null : null,
        father_phone: normalizedFatherPhone || null,
        mother_name: typeof mother_name === 'string' ? mother_name.trim() || null : null,
        mother_phone: normalizedMotherPhone || null,
        address: normalizedAddress || null,
        date_of_birth: normalizedDob || null,
        role,
        is_active: true,
      })

    if (profileError) {
      // Try to delete the auth user if profile creation fails
      await adminClient.auth.admin.deleteUser(authData.user.id)
      return NextResponse.json({ error: profileError.message }, { status: 400 })
    }

    return NextResponse.json({ 
      success: true, 
      user: { 
        id: authData.user.id, 
        email,
        full_name,
        role 
      } 
    })
  } catch (error) {
    console.error('Error creating user:', error)
    return NextResponse.json({ error: 'Internal server error' }, { status: 500 })
  }
}

export async function DELETE(request: NextRequest) {
  const adminCheck = await requireAdmin()
  if (adminCheck.error) return adminCheck.error

  const { searchParams } = new URL(request.url)
  const id = searchParams.get('id')

  if (!id) {
    return NextResponse.json({ error: 'Missing user id' }, { status: 400 })
  }

  if (id === adminCheck.user?.id) {
    return NextResponse.json({ error: 'You cannot delete your own account here' }, { status: 400 })
  }

  const adminClient = createAdminClient()
  if (!adminClient) {
    return NextResponse.json({ error: 'Admin client unavailable' }, { status: 503 })
  }

  // Only student accounts may be deleted here; admins, tutors and parents are deactivated instead.
  const { data: target, error: targetError } = await adminClient
    .from('profiles')
    .select('role')
    .eq('id', id)
    .maybeSingle()

  if (targetError) {
    return NextResponse.json({ error: targetError.message }, { status: 500 })
  }
  if (!target) {
    return NextResponse.json({ error: 'User not found' }, { status: 404 })
  }
  if ((target as { role: string }).role !== 'student') {
    return NextResponse.json(
      { error: 'Only student accounts can be deleted. Deactivate admins, tutors and parents instead.' },
      { status: 400 }
    )
  }

  // Delete the user from auth (this should cascade to profiles if configured, 
  // but we'll check if we need to delete from profiles explicitly if it fails)
  const { error: deleteError } = await adminClient.auth.admin.deleteUser(id)

  if (deleteError) {
    // If auth deletion fails, maybe the user doesn't exist in auth but exists in profiles
    // Try deleting from profiles explicitly as a fallback
    const { error: profileError } = await adminClient
      .from('profiles')
      .delete()
      .eq('id', id)

    if (profileError) {
      return NextResponse.json({ error: deleteError.message }, { status: 400 })
    }
  }

  return NextResponse.json({ success: true })
}

