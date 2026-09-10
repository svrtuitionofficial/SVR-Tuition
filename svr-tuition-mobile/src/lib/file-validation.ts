/**
 * File validation (ported from web src/lib/file-validation.ts) for picked native files.
 */
import { ALLOWED_EXTENSIONS, FILE_SIZE_LIMITS, MAX_FILES_PER_ENTITY, type FileEntityType } from '../types/database'

export type PickedFile = { uri: string; name: string; size?: number | null; mimeType?: string | null }

export interface FileValidationResult {
  valid: boolean
  error?: string
  errorCode?: 'FILE_TOO_LARGE' | 'INVALID_EXTENSION' | 'TOO_MANY_FILES' | 'EMPTY_FILE'
}

export function getFileExtension(filename: string): string {
  const parts = filename.split('.')
  return parts.length > 1 ? parts.pop()!.toLowerCase() : ''
}

export function validateFile(file: PickedFile | null | undefined, entityType: FileEntityType, existingFileCount = 0): FileValidationResult {
  if (!file || file.size === 0) return { valid: false, error: 'File is empty or not provided', errorCode: 'EMPTY_FILE' }
  const maxSize = FILE_SIZE_LIMITS[entityType]
  if (typeof file.size === 'number' && file.size > maxSize) {
    const maxSizeMB = maxSize / (1024 * 1024)
    const fileSizeMB = (file.size / (1024 * 1024)).toFixed(2)
    return { valid: false, error: `File size (${fileSizeMB}MB) exceeds maximum allowed (${maxSizeMB}MB)`, errorCode: 'FILE_TOO_LARGE' }
  }
  const extension = getFileExtension(file.name)
  const allowed = ALLOWED_EXTENSIONS[entityType] as readonly string[]
  if (!allowed.includes(extension)) {
    return { valid: false, error: `File type ".${extension}" is not allowed. Allowed types: ${allowed.join(', ')}`, errorCode: 'INVALID_EXTENSION' }
  }
  const maxFiles = MAX_FILES_PER_ENTITY[entityType]
  if (existingFileCount >= maxFiles) return { valid: false, error: `Maximum number of files (${maxFiles}) already uploaded`, errorCode: 'TOO_MANY_FILES' }
  return { valid: true }
}

export function formatFileSize(bytes: number): string {
  if (!bytes) return '0 Bytes'
  const k = 1024
  const sizes = ['Bytes', 'KB', 'MB', 'GB']
  const i = Math.floor(Math.log(bytes) / Math.log(k))
  return `${parseFloat((bytes / Math.pow(k, i)).toFixed(2))} ${sizes[i]}`
}

export function getFileLimitDescription(entityType: FileEntityType): string {
  const maxSize = FILE_SIZE_LIMITS[entityType] / (1024 * 1024)
  const maxFiles = MAX_FILES_PER_ENTITY[entityType]
  const extensions = ALLOWED_EXTENSIONS[entityType]
  return `Max ${maxFiles} file${maxFiles > 1 ? 's' : ''}, up to ${maxSize}MB each. Allowed: ${extensions.join(', ')}`
}

export function isImageFile(filename: string): boolean {
  return ['jpg', 'jpeg', 'png', 'gif', 'webp', 'svg'].includes(getFileExtension(filename))
}

export function isDocumentFile(filename: string): boolean {
  return ['pdf', 'doc', 'docx', 'txt', 'rtf'].includes(getFileExtension(filename))
}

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
    txt: 'text/plain',
    csv: 'text/csv',
    ics: 'text/calendar',
    zip: 'application/zip',
  }
  return mimeTypes[extension] || 'application/octet-stream'
}
