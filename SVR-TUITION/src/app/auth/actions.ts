'use server'

import { cache } from 'react'
import { revalidatePath } from 'next/cache'
import { redirect } from 'next/navigation'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { Profile } from '@/types/database'
import { canRoleAccessPath, getDashboardPathForRole } from '@/lib/role-permissions'

function sanitizeRedirectPath(value: string | null | undefined): string | null {
  if (!value) {
    return null
  }

  const trimmed = value.trim()
  if (!trimmed.startsWith('/')) {
    return null
  }

  if (trimmed.startsWith('//')) {
    return null
  }

  if (trimmed.startsWith('/auth/')) {
    return null
  }

  return trimmed
}

export async function login(formData: FormData) {
  const requestedRedirect = sanitizeRedirectPath(formData.get('redirectTo') as string | null)

  const supabase = await createClient()

  if (!supabase) {
    return { error: 'Supabase is not configured. Please add your Supabase credentials to .env.local' }
  }

  const email = ((formData.get('email') as string | null) ?? '').trim().toLowerCase()
  const password = (formData.get('password') as string | null) ?? ''

  if (!email || !password) {
    return { error: 'Email and password are required.' }
  }

  const data = {
    email,
    password,
  }

  let signInData, error
  try {
    ({ data: signInData, error } = await supabase.auth.signInWithPassword(data))
  } catch (networkError) {
    return { error: 'Unable to connect to the server. Please check your internet connection and try again.' }
  }

  if (error) {
    if (error.message.toLowerCase().includes('invalid login credentials')) {
      return { error: 'Invalid email or password.' }
    }

    return { error: error.message }
  }

  const signedInUser = signInData?.user
  const userId = signedInUser?.id
  if (!signedInUser || !userId) {
    return { error: 'Unable to load your account after sign in. Please try again.' }
  }

  const { data: profile, error: profileError } = await supabase
    .from('profiles')
    .select('role, is_active')
    .eq('id', userId)
    .maybeSingle()

  if (profileError) {
    redirect('/')
  }

  if (!profile) {
    const fullName = (signedInUser.user_metadata?.full_name as string | undefined) || ''
    await supabase
      .from('profiles')
      .upsert(
        {
          id: userId,
          email,
          full_name: fullName,
          role: 'student',
          is_active: true,
        },
        { onConflict: 'id' }
      )

    redirect('/student')
  }

  if (!profile.is_active) {
    await supabase.auth.signOut({ scope: 'local' })
    return { error: 'Your account is disabled. Please contact support.' }
  }

  if (requestedRedirect && canRoleAccessPath(profile.role, requestedRedirect)) {
    redirect(requestedRedirect)
  }

  redirect(getDashboardPathForRole(profile.role))
}

export async function signup(formData: FormData) {
  const adminClient = createAdminClient()

  if (!adminClient) {
    return { error: 'Signup is temporarily unavailable. Please contact support.' }
  }

  const email = ((formData.get('email') as string | null) ?? '').trim().toLowerCase()
  const password = formData.get('password') as string
  const fullName = (formData.get('fullName') as string | null)?.trim() || ''
  const phone = (formData.get('phone') as string | null)?.trim() || ''
  const fatherName = (formData.get('fatherName') as string | null)?.trim() || ''
  const fatherPhone = (formData.get('fatherPhone') as string | null)?.trim() || ''
  const motherName = (formData.get('motherName') as string | null)?.trim() || ''
  const motherPhone = (formData.get('motherPhone') as string | null)?.trim() || ''
  const address = (formData.get('address') as string | null)?.trim() || ''
  const dateOfBirth = (formData.get('dateOfBirth') as string | null)?.trim() || ''

  if (!email || !password || !fullName || !phone || !fatherName || !fatherPhone || !motherName || !motherPhone || !address || !dateOfBirth) {
    return { error: 'All fields are required.' }
  }

  if (!/^\+?[0-9]{10,15}$/.test(phone)) {
    return { error: 'Please enter a valid mobile number.' }
  }

  if (!/^\+?[0-9]{10,15}$/.test(fatherPhone)) {
    return { error: "Please enter a valid father's mobile number." }
  }

  if (!/^\+?[0-9]{10,15}$/.test(motherPhone)) {
    return { error: "Please enter a valid mother's mobile number." }
  }

  if (!/^\d{4}-\d{2}-\d{2}$/.test(dateOfBirth)) {
    return { error: 'Please enter a valid date of birth.' }
  }

  const dobDate = new Date(`${dateOfBirth}T00:00:00`)
  const today = new Date()
  today.setHours(0, 0, 0, 0)

  if (Number.isNaN(dobDate.getTime()) || dobDate > today) {
    return { error: 'Date of birth cannot be in the future.' }
  }

  if (address.length < 10) {
    return { error: 'Please enter a complete address.' }
  }

  if (password.length < 6) {
    return { error: 'Password must be at least 6 characters.' }
  }

  let userId: string | null = null
  try {
    const { data: authData, error: authError } = await adminClient.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
      user_metadata: {
        full_name: fullName,
        phone,
        father_name: fatherName,
        father_phone: fatherPhone,
        mother_name: motherName,
        mother_phone: motherPhone,
        address,
        date_of_birth: dateOfBirth,
      },
    })

    if (authError) {
      const normalizedError = authError.message.toLowerCase()
      if (normalizedError.includes('already') || normalizedError.includes('registered') || normalizedError.includes('exists')) {
        return { error: 'An account with this email already exists. Please sign in instead.' }
      }

      return { error: authError.message }
    }

    if (!authData.user) {
      return { error: 'Unable to create account right now. Please try again.' }
    }

    userId = authData.user.id
  } catch (networkError) {
    return { error: 'Unable to connect to the server. Please check your internet connection and try again.' }
  }

  if (!userId) {
    return { error: 'Unable to create account right now. Please try again.' }
  }

  // Create or update profile with default 'student' role
  const { error: profileError } = await (adminClient as any)
    .from('profiles')
    .upsert({
      id: userId,
      email,
      full_name: fullName,
      phone,
      father_name: fatherName,
      father_phone: fatherPhone,
      mother_name: motherName,
      mother_phone: motherPhone,
      address,
      date_of_birth: dateOfBirth,
      role: 'student',
      is_active: true,
    }, { onConflict: 'id' })

  if (profileError) {
    console.error('Error creating profile:', profileError)
    // Not fatal — profile can be created on first login
  }

  revalidatePath('/', 'layout')
  return { success: 'Welcome to SVR Tuition! Your account has been created. Please sign in to continue.' }
}

export async function signOut() {
  const supabase = await createClient()
  if (supabase) {
    await supabase.auth.signOut({ scope: 'local' })
  }
  redirect('/login')
}

const loadCurrentUserCached = cache(async (): Promise<Profile | null> => {
  const supabase = await createClient()
  if (!supabase) return null

  const { data: { user } } = await supabase.auth.getUser()

  if (!user) return null

  const { data: profile } = await supabase
    .from('profiles')
    .select('*')
    .eq('id', user.id)
    .single()

  return profile
})

export async function getCurrentUser(): Promise<Profile | null> {
  return loadCurrentUserCached()
}

export async function completeGoogleProfile(formData: FormData) {
  const supabase = await createClient()

  if (!supabase) {
    return { error: 'Supabase is not configured. Please add your Supabase credentials to .env.local' }
  }

  const { data: { user }, error: userError } = await supabase.auth.getUser()

  if (userError || !user) {
    return { error: 'Session expired. Please sign in with Google again.' }
  }

  const fullName = (formData.get('fullName') as string | null)?.trim() || ''
  const phone = (formData.get('phone') as string | null)?.trim() || ''
  const fatherName = (formData.get('fatherName') as string | null)?.trim() || ''
  const fatherPhone = (formData.get('fatherPhone') as string | null)?.trim() || ''
  const motherName = (formData.get('motherName') as string | null)?.trim() || ''
  const motherPhone = (formData.get('motherPhone') as string | null)?.trim() || ''
  const address = (formData.get('address') as string | null)?.trim() || ''
  const dateOfBirth = (formData.get('dateOfBirth') as string | null)?.trim() || ''

  if (!fullName || !phone || !fatherName || !fatherPhone || !motherName || !motherPhone || !address || !dateOfBirth) {
    return { error: 'All fields are required.' }
  }

  if (!/^\+?[0-9]{10,15}$/.test(phone)) {
    return { error: 'Please enter a valid mobile number.' }
  }

  if (!/^\+?[0-9]{10,15}$/.test(fatherPhone)) {
    return { error: "Please enter a valid father's mobile number." }
  }

  if (!/^\+?[0-9]{10,15}$/.test(motherPhone)) {
    return { error: "Please enter a valid mother's mobile number." }
  }

  if (!/^\d{4}-\d{2}-\d{2}$/.test(dateOfBirth)) {
    return { error: 'Please enter a valid date of birth.' }
  }

  const dobDate = new Date(`${dateOfBirth}T00:00:00`)
  const today = new Date()
  today.setHours(0, 0, 0, 0)

  if (Number.isNaN(dobDate.getTime()) || dobDate > today) {
    return { error: 'Date of birth cannot be in the future.' }
  }

  if (address.length < 10) {
    return { error: 'Please enter a complete address.' }
  }

  // Check if profile already has a role assigned or preserve existing role if any
  const { data: existingProfile } = await supabase
    .from('profiles')
    .select('role')
    .eq('id', user.id)
    .maybeSingle()

  const role = existingProfile?.role || 'student'

  const { error: profileError } = await supabase
    .from('profiles')
    .upsert({
      id: user.id,
      email: user.email || '',
      full_name: fullName,
      phone,
      father_name: fatherName,
      father_phone: fatherPhone,
      mother_name: motherName,
      mother_phone: motherPhone,
      address,
      date_of_birth: dateOfBirth,
      role,
      is_active: true,
    }, { onConflict: 'id' })

  if (profileError) {
    console.error('Error completing profile:', profileError)
    return { error: 'Failed to update profile details. Please try again.' }
  }

  revalidatePath('/', 'layout')
  redirect(getDashboardPathForRole(role))
}

