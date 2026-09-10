import { describe, expect, it } from 'vitest'

const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

function validateEmail(val: string): { isValid: boolean; error: string | null } {
  const trimmed = val.trim()
  if (!trimmed) {
    return { isValid: false, error: 'Please enter your email address.' }
  }
  if (!EMAIL_REGEX.test(trimmed)) {
    return { isValid: false, error: 'Please enter a valid email address (e.g. name@example.com).' }
  }
  return { isValid: true, error: null }
}

function buildRecoveryRedirectUrl(origin: string): string {
  return `${origin}/auth/callback?next=/reset-password`
}

function mapSupabaseResetError(errorMessage?: string): string {
  const msg = errorMessage?.toLowerCase() || ''
  if (msg.includes('rate') || msg.includes('too many')) {
    return 'Too many password reset attempts. Please wait a few minutes before trying again.'
  }
  return 'Unable to send password reset email. Please check your internet connection and try again.'
}

describe('Forgot Password Flow (P0-2)', () => {
  describe('Email Input Validation', () => {
    it('rejects empty and whitespace-only email', () => {
      expect(validateEmail('').isValid).toBe(false)
      expect(validateEmail('   ').isValid).toBe(false)
      expect(validateEmail('').error).toBe('Please enter your email address.')
    })

    it('rejects invalid email formats', () => {
      expect(validateEmail('plainaddress').isValid).toBe(false)
      expect(validateEmail('@missingusername.com').isValid).toBe(false)
      expect(validateEmail('username@.com').isValid).toBe(false)
      expect(validateEmail('username@domain').isValid).toBe(false)
      expect(validateEmail('user with spaces@domain.com').isValid).toBe(false)
    })

    it('accepts valid email formats', () => {
      expect(validateEmail('student@svrtuition.com').isValid).toBe(true)
      expect(validateEmail('parent.user+tag@gmail.com').isValid).toBe(true)
      expect(validateEmail('  tutor123@example.org  ').isValid).toBe(true)
    })
  })

  describe('Redirect URL Configuration', () => {
    it('builds the correct callback redirect URL with next=/reset-password', () => {
      const url = buildRecoveryRedirectUrl('https://svrtuition.com')
      expect(url).toBe('https://svrtuition.com/auth/callback?next=/reset-password')

      const localhostUrl = buildRecoveryRedirectUrl('http://localhost:3000')
      expect(localhostUrl).toBe('http://localhost:3000/auth/callback?next=/reset-password')
    })
  })

  describe('Error Mapping & Rate Limiting', () => {
    it('maps rate limit errors to friendly user message', () => {
      expect(mapSupabaseResetError('rate limit exceeded: email rate limit')).toBe(
        'Too many password reset attempts. Please wait a few minutes before trying again.'
      )
      expect(mapSupabaseResetError('too many requests received')).toBe(
        'Too many password reset attempts. Please wait a few minutes before trying again.'
      )
    })

    it('maps generic errors without revealing account enumeration', () => {
      expect(mapSupabaseResetError('Network error')).toBe(
        'Unable to send password reset email. Please check your internet connection and try again.'
      )
    })
  })
})
