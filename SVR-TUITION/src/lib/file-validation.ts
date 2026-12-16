/**
 * File validation utilities for SVR Tuition
 * Enforces file size limits, extension restrictions, and upload counts
 */

import { FileEntityType, FILE_SIZE_LIMITS, ALLOWED_EXTENSIONS, MAX_FILES_PER_ENTITY } from '@/types/database'

export const BLOCKED_CORRECTED_EXTENSIONS = new Set([
  'exe', 'bat', 'cmd', 'msi', 'sh', 'ps1', 'vbs', 'js', 'mjs', 'cjs', 'com', 'scr', 'jar', 'apk', 'dll', 'dmg', 'pkg', 'deb', 'rpm',
])

export interface FileValidationResult {
  valid: boolean
  error?: string
  errorCode?: 'FILE_TOO_LARGE' | 'INVALID_EXTENSION' | 'TOO_MANY_FILES' | 'EMPTY_FILE'
}

/**
 * Validates a file against entity-specific limits
 */
export function validateFile(
  file: File,
  entityType: FileEntityType,
  existingFileCount: number = 0
): FileValidationResult {
  // Check if file exists and has content
  if (!file || file.size === 0) {
    return {
      valid: false,
      error: 'File is empty or not provided',
      errorCode: 'EMPTY_FILE'
    }
  }

  // Check file size
  const maxSize = FILE_SIZE_LIMITS[entityType]
  if (file.size > maxSize) {
    const maxSizeMB = maxSize / (1024 * 1024)
    const fileSizeMB = (file.size / (1024 * 1024)).toFixed(2)
    return {
      valid: false,
      error: `File size (${fileSizeMB}MB) exceeds maximum allowed (${maxSizeMB}MB)`,
      errorCode: 'FILE_TOO_LARGE'
    }
  }

  // Check file extension (corrected_submission allows any non-executable file)
  const extension = getFileExtension(file.name)
  if (entityType === 'corrected_submission') {
    if (extension && BLOCKED_CORRECTED_EXTENSIONS.has(extension)) {
      return {
        valid: false,
        error: `Executable files (.${extension}) are not allowed for safety.`,
        errorCode: 'INVALID_EXTENSION',
      }
    }
  } else {
    const allowedExtensions = ALLOWED_EXTENSIONS[entityType] as readonly string[]
    if (!allowedExtensions.includes(extension)) {
      return {
        valid: false,
        error: `File type ".${extension}" is not allowed. Allowed types: ${allowedExtensions.join(', ')}`,
        errorCode: 'INVALID_EXTENSION',
      }
    }
  }

  // Check file count
  const maxFiles = MAX_FILES_PER_ENTITY[entityType]
  if (existingFileCount >= maxFiles) {
    return {
      valid: false,
      error: `Maximum number of files (${maxFiles}) already uploaded`,
      errorCode: 'TOO_MANY_FILES'
    }
  }

  return { valid: true }
}

/**
 * Validates multiple files at once
 */
export function validateFiles(
  files: File[],
  entityType: FileEntityType,
  existingFileCount: number = 0
): FileValidationResult {
  const maxFiles = MAX_FILES_PER_ENTITY[entityType]
  const totalFiles = existingFileCount + files.length

  if (totalFiles > maxFiles) {
    return {
      valid: false,
      error: `Cannot upload ${files.length} files. Maximum allowed: ${maxFiles}, already uploaded: ${existingFileCount}`,
      errorCode: 'TOO_MANY_FILES'
    }
  }

  for (const file of files) {
    const result = validateFile(file, entityType, existingFileCount)
    if (!result.valid) {
      return result
    }
  }

  return { valid: true }
}

/**
 * Gets file extension from filename (lowercase)
 */
export function getFileExtension(filename: string): string {
  const parts = filename.split('.')
  return parts.length > 1 ? parts.pop()!.toLowerCase() : ''
}

/**
 * Formats file size for display
 */
export function formatFileSize(bytes: number): string {
  if (bytes === 0) return '0 Bytes'
  
  const k = 1024
  const sizes = ['Bytes', 'KB', 'MB', 'GB']
  const i = Math.floor(Math.log(bytes) / Math.log(k))
  
  return parseFloat((bytes / Math.pow(k, i)).toFixed(2)) + ' ' + sizes[i]
}

/**
 * Gets human-readable limit description for an entity type
 */
export function getFileLimitDescription(entityType: FileEntityType): string {
  const maxSize = FILE_SIZE_LIMITS[entityType] / (1024 * 1024)
  const maxFiles = MAX_FILES_PER_ENTITY[entityType]
  const extensions = ALLOWED_EXTENSIONS[entityType]
  
  return `Max ${maxFiles} file${maxFiles > 1 ? 's' : ''}, up to ${maxSize}MB each. Allowed: ${extensions.join(', ')}`
}

/**
 * Checks if a file type is an image
 */
export function isImageFile(filename: string): boolean {
  const imageExtensions = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'svg']
  const extension = getFileExtension(filename)
  return imageExtensions.includes(extension)
}

/**
 * Checks if a file type is a document
 */
export function isDocumentFile(filename: string): boolean {
  const docExtensions = ['pdf', 'doc', 'docx', 'txt', 'rtf']
  const extension = getFileExtension(filename)
  return docExtensions.includes(extension)
}

/**
 * Generates a safe filename for storage
 */
export function generateSafeFilename(originalName: string, userId: string): string {
  const timestamp = Date.now()
  const extension = getFileExtension(originalName)
  const safeName = originalName
    .replace(/\.[^/.]+$/, '') // Remove extension
    .replace(/[^a-zA-Z0-9-_]/g, '_') // Replace special chars
    .substring(0, 50) // Limit length
  
  return `${userId}/${timestamp}_${safeName}.${extension}`
}

/**
 * Gets the appropriate bucket name for an entity type
 */
export function getBucketName(entityType: FileEntityType): string {
  const bucketMap: Record<FileEntityType, string> = {
    homework: 'homework',
    homework_submission: 'submissions',
    test_paper: 'test-papers',
    test_submission: 'submissions',
    chat_attachment: 'chat-attachments',
    avatar: 'avatars',
    corrected_submission: 'homework',
  }
  return bucketMap[entityType]
}

/**
 * MIME type validation
 */
export function getMimeType(extension: string): string {
  const mimeTypes: Record<string, string> = {
    pdf: 'application/pdf',
    doc: 'application/msword',
    docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    jpg: 'image/jpeg',
    jpeg: 'image/jpeg',
    png: 'image/png',
    gif: 'image/gif',
    webp: 'image/webp',
    txt: 'text/plain'
  }
  return mimeTypes[extension] || 'application/octet-stream'
}

/**
 * Validates MIME type matches extension
 */
export function validateMimeType(file: File): boolean {
  const extension = getFileExtension(file.name)
  const expectedMime = getMimeType(extension)
  
  // Allow some flexibility for MIME type detection
  if (file.type === expectedMime) return true
  
  // Common variations
  if (extension === 'jpg' && file.type === 'image/jpeg') return true
  if (extension === 'jpeg' && file.type === 'image/jpeg') return true
  
  // If browser doesn't provide MIME type, trust the extension
  if (!file.type || file.type === 'application/octet-stream') return true
  
  return false
}
