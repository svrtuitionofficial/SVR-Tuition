import type { SupabaseClient } from '@supabase/supabase-js'
import { formatFileSize, getFileExtension, getMimeType } from '@/lib/file-validation'
import type { UploadResult } from '@/lib/upload-file'

/** Same picker filter as the Flutter upload sheet. */
export const MATERIAL_EXTENSIONS = ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png', 'webp'] as const
export const MATERIAL_MAX_BYTES = 10 * 1024 * 1024
export const MATERIAL_ACCEPT = MATERIAL_EXTENSIONS.map((e) => `.${e}`).join(',')

export function validateMaterialFile(file: File): string | null {
  if (!file || file.size === 0) return 'File is empty or not provided'
  const ext = getFileExtension(file.name)
  if (!(MATERIAL_EXTENSIONS as readonly string[]).includes(ext)) {
    return `File type ".${ext}" is not allowed. Allowed types: ${MATERIAL_EXTENSIONS.join(', ')}`
  }
  if (file.size > MATERIAL_MAX_BYTES) {
    return `File size (${formatFileSize(file.size)}) exceeds maximum allowed (${formatFileSize(MATERIAL_MAX_BYTES)})`
  }
  return null
}

/**
 * Upload a class material through `/api/drive/upload` (entityType `material`, filed under the batch, with
 * `batchId` so the `files` row links to the batch like the Flutter app's upload), falling back to Supabase
 * Storage (`homework` bucket, 7-day signed URL re-signed on open via `resolveStoredFileUrl`) when the route
 * fails. Mirrors `uploadFile(f, UploadEntityType.material, subPath: batchId, batchId: batchId)` in Flutter.
 */
export async function uploadMaterial(supabase: Pick<SupabaseClient, 'storage'>, file: File, batchId: string): Promise<UploadResult> {
  try {
    return await uploadViaRoute(file, batchId)
  } catch (err) {
    console.warn('[uploadMaterial] Drive upload failed, falling back to Supabase Storage:', err instanceof Error ? err.message : err)
    return uploadToStorage(supabase, file, batchId)
  }
}

async function uploadViaRoute(file: File, batchId: string): Promise<UploadResult> {
  const formData = new FormData()
  formData.append('file', file)
  formData.append('entityType', 'material')
  formData.append('subPath', batchId)
  formData.append('batchId', batchId)
  const res = await fetch('/api/drive/upload', { method: 'POST', body: formData })
  if (!res.ok) {
    const errorData = await res.json().catch(() => ({ error: `Upload failed (HTTP ${res.status})` }))
    const primaryError = typeof errorData?.error === 'string' ? errorData.error.trim() : ''
    const detailError = typeof errorData?.details === 'string' ? errorData.details.trim() : ''
    throw new Error(primaryError && primaryError.toLowerCase() !== 'upload failed' ? primaryError : detailError || primaryError || 'Upload failed')
  }
  return res.json() as Promise<UploadResult>
}

async function uploadToStorage(supabase: Pick<SupabaseClient, 'storage'>, file: File, batchId: string): Promise<UploadResult> {
  const bucket = 'homework'
  const cleanSubPath = (batchId || 'general').replace(/[^a-zA-Z0-9_-]/g, '_')
  const rawName = file.name || `file-${Date.now()}`
  const cleanFileName = rawName.replace(/[^a-zA-Z0-9._-]/g, '_')
  const storagePath = `${cleanSubPath}/${Date.now()}-${cleanFileName}`
  const mimeType = file.type || getMimeType(getFileExtension(cleanFileName))

  const { error } = await supabase.storage.from(bucket).upload(storagePath, file, { contentType: mimeType, cacheControl: '3600', upsert: false })
  if (error) throw new Error(error.message || 'Storage upload failed')

  const { data: signed } = await supabase.storage.from(bucket).createSignedUrl(storagePath, 60 * 60 * 24 * 7)
  const url = signed?.signedUrl || supabase.storage.from(bucket).getPublicUrl(storagePath).data.publicUrl
  return { url, downloadUrl: url, fileName: cleanFileName, storage: 'supabase' }
}
