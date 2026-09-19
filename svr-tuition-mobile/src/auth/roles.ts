import type { Profile, UserRole } from '../types/database'

// Ported from src/lib/role-permissions.ts + auth/callback isProfileComplete.
export const ROLES: UserRole[] = ['admin', 'tutor', 'student', 'parent']

export function isProfileComplete(profile: Partial<Profile> | null | undefined): boolean {
  if (!profile) return false
  if (profile.role && profile.role !== 'student') return true
  return Boolean(
    profile.full_name && profile.phone && profile.father_name && profile.father_phone &&
    profile.mother_name && profile.mother_phone && profile.address && profile.date_of_birth,
  )
}

/**
 * Mirrors the web chat-discipline rules + `enforce_chat_discipline` DB trigger: suspension and payment lock
 * restrict sending chat messages (not sign-in — payment-locked families must still reach Fees). Admins exempt.
 */
export function chatRestriction(profile: Partial<Profile> | null | undefined): string | null {
  if (!profile || profile.role === 'admin') return null
  if (profile.is_suspended) return 'Your account is currently suspended'
  if (profile.is_payment_locked) return 'Chat access restricted due to pending payments'
  return null
}

export const PHONE_RE = /^\+?[0-9]{10,15}$/
export const DATE_RE = /^\d{4}-\d{2}-\d{2}$/

export function validateStudentDetails(f: { fullName: string; phone: string; fatherName: string; fatherPhone: string; motherName: string; motherPhone: string; address: string; dateOfBirth: string }): string | null {
  if (!f.fullName || !f.phone || !f.fatherName || !f.fatherPhone || !f.motherName || !f.motherPhone || !f.address || !f.dateOfBirth) return 'All fields are required.'
  if (!PHONE_RE.test(f.phone)) return 'Please enter a valid mobile number.'
  if (!PHONE_RE.test(f.fatherPhone)) return "Please enter a valid father's mobile number."
  if (!PHONE_RE.test(f.motherPhone)) return "Please enter a valid mother's mobile number."
  if (!DATE_RE.test(f.dateOfBirth)) return 'Please enter a valid date of birth.'
  const dob = new Date(`${f.dateOfBirth}T00:00:00`)
  const today = new Date(); today.setHours(0, 0, 0, 0)
  if (Number.isNaN(dob.getTime()) || dob > today) return 'Date of birth cannot be in the future.'
  if (f.address.length < 10) return 'Please enter a complete address.'
  return null
}
