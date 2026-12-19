/**
 * Secure file access utilities for SVR Tuition
 * Generates time-limited, signed tokens for accessing Drive files
 * Prevents students from seeing actual file URLs
 */

import { createHmac, randomBytes } from 'crypto'
import { getEnvironmentDiagnostics, isStaging } from '@/lib/staging-guard'

const TOKEN_EXPIRY_MINUTES = 30 // Tokens expire after 30 minutes

let devFallbackSecret: string | null = null
let hasWarnedMissingSecret = false

function getFileAccessSecret(): string {
  const configuredSecret = process.env.FILE_ACCESS_SECRET?.trim()
  if (configuredSecret) {
    return configuredSecret
  }

  const envErrors = getEnvironmentDiagnostics()
  if (envErrors.length > 0) {
    throw new Error(`Invalid environment configuration: ${envErrors.join('; ')}`)
  }

  if (isStaging()) {
    throw new Error('FILE_ACCESS_SECRET must be configured in staging')
  }

  if (process.env.NODE_ENV === 'production') {
    throw new Error('FILE_ACCESS_SECRET must be configured in production')
  }

  if (!hasWarnedMissingSecret) {
    console.warn('FILE_ACCESS_SECRET is not set; using an ephemeral dev secret for this process')
    hasWarnedMissingSecret = true
  }

  if (!devFallbackSecret) {
    devFallbackSecret = randomBytes(32).toString('hex')
  }

  return devFallbackSecret
}

export interface FileAccessToken {
  fileId: string
  userId: string
  role: string
  type: 'view' | 'download'
  expiresAt: number
  signature: string
}

/**
 * Generate a secure, time-limited file access token
 */
export function generateFileAccessToken(
  fileId: string,
  userId: string,
  role: string,
  type: 'view' | 'download' = 'view',
  expiryMinutes: number = TOKEN_EXPIRY_MINUTES
): string {
  const secretKey = getFileAccessSecret()
  const expiresAt = Date.now() + expiryMinutes * 60 * 1000
  
  // Create payload
  const payload = {
    f: fileId,
    u: userId,
    r: role,
    t: type,
    e: expiresAt,
  }
  
  // Create signature
  const dataToSign = JSON.stringify(payload)
  const signature = createHmac('sha256', secretKey)
    .update(dataToSign)
    .digest('hex')
    .slice(0, 16) // Truncate for shorter URLs
  
  // Encode token
  const token = Buffer.from(JSON.stringify({ ...payload, s: signature })).toString('base64url')
  
  return token
}

/**
 * Decode a file access token, checking only its signature. `expired` says whether it is past its expiry;
 * callers decide whether an expired or another user's token may still be honoured.
 */
export function decodeFileAccessToken(token: string): (FileAccessToken & { expired: boolean }) | null {
  try {
    const secretKey = getFileAccessSecret()
    const decoded = JSON.parse(Buffer.from(token, 'base64url').toString())
    const { f: fileId, u: userId, r: role, t: type, e: expiresAt, s: providedSig } = decoded

    const payload = { f: fileId, u: userId, r: role, t: type, e: expiresAt }
    const expectedSig = createHmac('sha256', secretKey)
      .update(JSON.stringify(payload))
      .digest('hex')
      .slice(0, 16)

    if (typeof fileId !== 'string' || providedSig !== expectedSig) {
      return null
    }

    return { fileId, userId, role, type, expiresAt, signature: providedSig, expired: !(Date.now() <= expiresAt) }
  } catch {
    return null
  }
}

/**
 * Verify and decode a file access token (signature and expiry).
 */
export function verifyFileAccessToken(token: string): FileAccessToken | null {
  const claims = decodeFileAccessToken(token)
  if (!claims || claims.expired) return null
  const { expired: _expired, ...rest } = claims
  return rest
}

/**
 * Generate a secure URL for file access
 */
export function getSecureFileUrl(
  fileId: string,
  userId: string,
  role: string,
  type: 'view' | 'download' = 'view'
): string {
  const token = generateFileAccessToken(fileId, userId, role, type)
  return `/api/files/${type}?token=${token}`
}

/**
 * Check if a user role has permission to access a file type
 */
export function canAccessFileType(
  role: string,
  fileType: 'test_paper' | 'answer_script' | 'homework' | 'material' | 'announcement'
): boolean {
  const permissions: Record<string, string[]> = {
    admin: ['test_paper', 'answer_script', 'homework', 'material', 'announcement'],
    tutor: ['test_paper', 'answer_script', 'homework', 'material', 'announcement'],
    student: ['test_paper', 'homework', 'material', 'announcement'], // No answer_script direct access
    parent: ['material', 'announcement'], // Limited access
  }
  
  return permissions[role]?.includes(fileType) ?? false
}

/**
 * Generate a random file reference ID (to hide actual file IDs in URLs)
 */
export function generateFileRefId(): string {
  return randomBytes(12).toString('hex')
}

/**
 * Sanitize filename for secure storage
 */
export function sanitizeFilename(filename: string): string {
  // Remove path separators and special characters
  return filename
    .replace(/[/\\:*?"<>|]/g, '_')
    .replace(/\s+/g, '_')
    .replace(/_+/g, '_')
    .slice(0, 100) // Limit length
}
