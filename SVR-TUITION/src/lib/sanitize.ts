/**
 * Input sanitization utilities for SVR Tuition
 * Prevents XSS, SQL injection, and other attacks
 */

/**
 * HTML entities to escape
 */
const HTML_ENTITIES: Record<string, string> = {
  '&': '&amp;',
  '<': '&lt;',
  '>': '&gt;',
  '"': '&quot;',
  "'": '&#x27;',
  '/': '&#x2F;',
  '`': '&#x60;',
  '=': '&#x3D;',
}

/**
 * Escape HTML special characters to prevent XSS
 */
export function escapeHtml(str: string): string {
  return str.replace(/[&<>"'`=/]/g, (char) => HTML_ENTITIES[char] || char)
}

/**
 * Strip all HTML tags from string
 */
export function stripHtml(str: string): string {
  return str.replace(/<[^>]*>/g, '')
}

/**
 * Sanitize user input - strips HTML and dangerous content
 */
export function sanitizeInput(input: string | null | undefined): string {
  if (!input) return ''
  
  let sanitized = String(input)
  
  // Remove null bytes
  sanitized = sanitized.replace(/\0/g, '')
  
  // Strip HTML tags
  sanitized = stripHtml(sanitized)
  
  // Escape remaining special characters
  sanitized = escapeHtml(sanitized)
  
  // Remove potential script injections
  sanitized = sanitized.replace(/javascript:/gi, '')
  sanitized = sanitized.replace(/data:/gi, '')
  sanitized = sanitized.replace(/vbscript:/gi, '')
  sanitized = sanitized.replace(/on\w+\s*=/gi, '')
  
  // Trim whitespace
  sanitized = sanitized.trim()
  
  return sanitized
}

/**
 * Sanitize description/notes - strips HTML but doesn't escape characters like slashes or quotes.
 * This prevents double-encoding when React renders the string.
 */
export function sanitizeDescription(input: string | null | undefined): string {
  if (!input) return ''
  
  let sanitized = String(input)
  
  // Remove null bytes
  sanitized = sanitized.replace(/\0/g, '')
  
  // Strip HTML tags
  sanitized = stripHtml(sanitized)
  
  // Remove potential script injections
  sanitized = sanitized.replace(/javascript:/gi, '')
  sanitized = sanitized.replace(/data:/gi, '')
  sanitized = sanitized.replace(/vbscript:/gi, '')
  sanitized = sanitized.replace(/on\w+\s*=/gi, '')
  
  // Trim whitespace
  sanitized = sanitized.trim()
  
  return sanitized
}

/**
 * Decode HTML entities back to their original characters
 */
export function decodeHtml(str: string | null | undefined): string {
  if (!str) return ''
  
  let decoded = String(str)
  
  // Handle common entities
  decoded = decoded.replace(/&amp;/g, '&')
  decoded = decoded.replace(/&lt;/g, '<')
  decoded = decoded.replace(/&gt;/g, '>')
  decoded = decoded.replace(/&quot;/g, '"')
  decoded = decoded.replace(/&#x27;/g, "'")
  decoded = decoded.replace(/&#x2F;/g, '/')
  decoded = decoded.replace(/&#x60;/g, '`')
  decoded = decoded.replace(/&#x3D;/g, '=')
  
  return decoded
}

/**
 * Sanitize message content for chat
 * More lenient than general sanitization - allows newlines
 */
export function sanitizeMessage(text: string | null | undefined): string {
  if (!text) return ''
  
  let sanitized = String(text)
  
  // Remove null bytes
  sanitized = sanitized.replace(/\0/g, '')
  
  // Strip HTML tags
  sanitized = stripHtml(sanitized)
  
  // Remove script-related content
  sanitized = sanitized.replace(/javascript:/gi, '')
  sanitized = sanitized.replace(/on\w+\s*=/gi, '')
  
  // Limit consecutive newlines to 2
  sanitized = sanitized.replace(/\n{3,}/g, '\n\n')
  
  // Limit consecutive spaces to 2
  sanitized = sanitized.replace(/  {2,}/g, '  ')
  
  // Trim
  sanitized = sanitized.trim()
  
  return sanitized
}

/**
 * Sanitize email address
 */
export function sanitizeEmail(email: string | null | undefined): string {
  if (!email) return ''
  
  return String(email)
    .toLowerCase()
    .trim()
    .replace(/[^a-z0-9@._+-]/g, '')
}

/**
 * Sanitize phone number (keep only digits and +)
 */
export function sanitizePhone(phone: string | null | undefined): string {
  if (!phone) return ''
  
  return String(phone)
    .replace(/[^0-9+]/g, '')
    .slice(0, 15) // Max phone length
}

/**
 * Sanitize filename for storage
 */
export function sanitizeFilename(filename: string): string {
  // Get extension
  const lastDot = filename.lastIndexOf('.')
  const ext = lastDot > 0 ? filename.slice(lastDot) : ''
  const name = lastDot > 0 ? filename.slice(0, lastDot) : filename
  
  // Sanitize name
  const sanitizedName = name
    .replace(/[^a-zA-Z0-9-_]/g, '_') // Only alphanumeric, dash, underscore
    .replace(/_+/g, '_') // Remove consecutive underscores
    .slice(0, 50) // Limit length
  
  // Sanitize extension
  const sanitizedExt = ext
    .toLowerCase()
    .replace(/[^a-z0-9.]/g, '')
    .slice(0, 10)
  
  return `${sanitizedName}${sanitizedExt}` || 'file'
}

/**
 * Sanitize search query
 */
export function sanitizeSearchQuery(query: string | null | undefined): string {
  if (!query) return ''
  
  return String(query)
    .trim()
    .replace(/[<>'"`;]/g, '') // Remove dangerous chars
    .slice(0, 100) // Limit length
}

/**
 * Validate and sanitize UUID
 */
export function sanitizeUUID(uuid: string | null | undefined): string | null {
  if (!uuid) return null
  
  const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
  const cleaned = String(uuid).trim().toLowerCase()
  
  return uuidRegex.test(cleaned) ? cleaned : null
}

/**
 * Sanitize URL (allow only http/https)
 */
export function sanitizeUrl(url: string | null | undefined): string | null {
  if (!url) return null
  
  try {
    const parsed = new URL(String(url))
    if (!['http:', 'https:'].includes(parsed.protocol)) {
      return null
    }
    return parsed.toString()
  } catch {
    return null
  }
}

/**
 * Sanitize number input
 */
export function sanitizeNumber(
  value: unknown,
  options: { min?: number; max?: number; default?: number } = {}
): number {
  const num = Number(value)
  
  if (isNaN(num)) {
    return options.default ?? 0
  }
  
  let result = num
  
  if (options.min !== undefined && result < options.min) {
    result = options.min
  }
  
  if (options.max !== undefined && result > options.max) {
    result = options.max
  }
  
  return result
}

/**
 * Check for common spam/malicious patterns
 */
export function containsSpamPatterns(text: string): boolean {
  const spamPatterns = [
    /(.)\1{10,}/, // Same char repeated 10+ times
    /\b(buy|sell|earn|free money|click here|act now|limited time|winner)\b/i,
    /(https?:\/\/[^\s]+){5,}/, // 5+ URLs
    /[\u0600-\u06FF\u0750-\u077F]{20,}/, // Long Arabic text (often spam)
    /[А-Яа-я]{50,}/, // Long Cyrillic text
    /\$\d+.*\$\d+.*\$\d+/, // Multiple dollar amounts
  ]
  
  return spamPatterns.some(pattern => pattern.test(text))
}

/**
 * Validate password strength
 */
export function validatePasswordStrength(password: string): {
  valid: boolean
  errors: string[]
  strength: 'weak' | 'medium' | 'strong'
} {
  const errors: string[] = []
  
  if (password.length < 8) {
    errors.push('Password must be at least 8 characters')
  }
  
  if (!/[A-Z]/.test(password)) {
    errors.push('Password must contain an uppercase letter')
  }
  
  if (!/[a-z]/.test(password)) {
    errors.push('Password must contain a lowercase letter')
  }
  
  if (!/[0-9]/.test(password)) {
    errors.push('Password must contain a number')
  }
  
  if (!/[^A-Za-z0-9]/.test(password)) {
    errors.push('Password must contain a special character')
  }
  
  // Check for common weak passwords
  const commonPasswords = [
    'password', '12345678', 'qwerty123', 'admin123', 
    'letmein', 'welcome', 'monkey123', 'dragon123'
  ]
  
  if (commonPasswords.includes(password.toLowerCase())) {
    errors.push('Password is too common')
  }
  
  let strength: 'weak' | 'medium' | 'strong' = 'weak'
  if (errors.length === 0) {
    strength = password.length >= 12 ? 'strong' : 'medium'
  } else if (errors.length <= 2) {
    strength = 'medium'
  }
  
  return {
    valid: errors.length === 0,
    errors,
    strength
  }
}

/**
 * Plain text for fields React renders: trimmed, length-capped, control characters removed (newlines/tabs kept
 * when `multiline`). Not HTML-escaped: React escapes on render, and escaping on write stored "&" as "&amp;".
 */
export function cleanText(raw: unknown, max: number, multiline = false): string {
  if (typeof raw !== 'string') return ''
  const stripped = multiline
    ? raw.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, '')
    : raw.replace(/[\u0000-\u001F\u007F]+/g, ' ')
  return stripped.trim().slice(0, max).trim()
}
