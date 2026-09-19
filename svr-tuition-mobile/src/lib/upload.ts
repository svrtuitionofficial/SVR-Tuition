/**
 * File picking + upload via the existing `/api/drive/upload` route
 * (replaces web `<input type="file">` + src/lib/upload-file.ts).
 */
import * as DocumentPicker from 'expo-document-picker'
import * as ImagePicker from 'expo-image-picker'
import { File, UploadType, type UploadProgress } from 'expo-file-system'
import * as FileSystemLegacy from 'expo-file-system/legacy'
import { toByteArray } from 'base64-js'
import { Alert } from 'react-native'
import { ENV } from './env'
import { getAccessToken, supabase } from './supabase'
import { ApiError, resolveFileUrl } from './api'
import { getFileExtension, getMimeType, type PickedFile } from './file-validation'
import { finishUploadJob, startUploadJob, updateUploadJob } from './upload-progress'
import { ensurePermission } from './permissions'

export interface UploadResult {
  url: string
  downloadUrl?: string
  fileId?: string
  fileName: string
  storage: 'google_drive' | 'supabase'
  secure?: boolean
}

export type UploadEntityType = 'test_paper' | 'test_submission' | 'marksheet' | 'homework' | 'homework_submission' | 'chat_attachment' | 'avatar' | 'payment_proof' | 'material'

const EXT_TO_MIME: Record<string, string[]> = {
  pdf: ['application/pdf'],
  doc: ['application/msword'],
  docx: ['application/vnd.openxmlformats-officedocument.wordprocessingml.document'],
  jpg: ['image/jpeg'],
  jpeg: ['image/jpeg'],
  png: ['image/png'],
  webp: ['image/webp'],
}

const BUCKET_MAP: Record<UploadEntityType, string> = {
  avatar: 'avatars',
  chat_attachment: 'chat-attachments',
  payment_proof: 'payment-proofs',
  material: 'homework',
  homework: 'homework',
  homework_submission: 'homework',
  marksheet: 'homework',
  test_paper: 'test-papers',
  test_submission: 'test-submissions',
}

const STORAGE_OBJECT_RE = /\/storage\/v1\/object\/(?:public|sign|authenticated)\/([^/?]+)\/([^?]+)/

/**
 * Turn a stored file URL into something viewable now. Supabase Storage objects (other than public avatars)
 * get a fresh short-lived signed URL minted with the viewer's session, so Storage RLS decides access and
 * old signed links in the DB never need to stay valid. Backend `/api/files/*` tokens go through resolveFileUrl.
 */
export async function resolveStoredFileUrl(url: string, ttlSeconds = 600): Promise<string> {
  const m = url.match(STORAGE_OBJECT_RE)
  if (m && m[1] !== 'avatars') {
    const { data, error } = await supabase.storage.from(m[1]).createSignedUrl(decodeURIComponent(m[2]), ttlSeconds)
    if (error || !data?.signedUrl) throw new ApiError(403, 'You do not have access to this file')
    return data.signedUrl
  }
  return resolveFileUrl(url)
}

/** Pick a document from the system picker. `accept` = extensions like ['pdf','doc']. */
export async function pickDocument(accept?: string[]): Promise<PickedFile | null> {
  const type = accept?.flatMap((ext) => EXT_TO_MIME[ext.toLowerCase()] ?? []) ?? ['*/*']
  const result = await DocumentPicker.getDocumentAsync({ type: type.length ? type : ['*/*'], copyToCacheDirectory: true, multiple: false })
  if (result.canceled || !result.assets?.length) return null
  const a = result.assets[0]
  return { uri: a.uri, name: a.name, size: a.size ?? null, mimeType: a.mimeType ?? getMimeType(getFileExtension(a.name)) }
}

/** Pick an image from the gallery or camera (used for answer-sheet scans and marksheet photos). */
export async function pickImage(source: 'library' | 'camera' = 'library'): Promise<PickedFile | null> {
  if (!(await ensurePermission(source === 'camera' ? 'camera' : 'photos'))) return null
  const result = source === 'camera'
    ? await ImagePicker.launchCameraAsync({ mediaTypes: ['images'], quality: 0.7 })
    : await ImagePicker.launchImageLibraryAsync({ mediaTypes: ['images'], quality: 0.7 })
  if (result.canceled || !result.assets?.length) return null
  const a = result.assets[0]
  let name = a.fileName || `photo-${Date.now()}.jpg`
  const ext = getFileExtension(name)
  if (!ext || !['jpg', 'jpeg', 'png', 'webp'].includes(ext)) {
    name = `${name}.jpg`
  }
  const mimeType = a.mimeType || getMimeType(getFileExtension(name)) || 'image/jpeg'
  return { uri: a.uri, name, size: a.fileSize ?? null, mimeType }
}

/** Ask the user: camera or gallery or document. */
export function pickAttachment(options: { allowDocuments?: boolean; documentExtensions?: string[]; allowCamera?: boolean } = {}): Promise<PickedFile | null> {
  const { allowDocuments = true, documentExtensions, allowCamera = true } = options
  return new Promise((resolve) => {
    const buttons: { text: string; onPress?: () => void; style?: 'cancel' }[] = []
    if (allowCamera) buttons.push({ text: 'Take Photo', onPress: () => pickImage('camera').then(resolve) })
    buttons.push({ text: 'Choose Photo', onPress: () => pickImage('library').then(resolve) })
    if (allowDocuments) buttons.push({ text: 'Choose Document', onPress: () => pickDocument(documentExtensions).then(resolve) })
    buttons.push({ text: 'Cancel', style: 'cancel', onPress: () => resolve(null) })
    Alert.alert('Attach file', undefined, buttons, { cancelable: true, onDismiss: () => resolve(null) })
  })
}

export type UploadFileOptions = {
  batchId?: string
  /** Byte-level progress (0..1). The global UploadProgressBanner shows it regardless. */
  onProgress?: (fraction: number, progress: UploadProgress) => void
  /** Hide from the global banner (e.g. tiny avatar uploads). */
  silent?: boolean
}

export class UploadCancelledError extends Error {
  constructor() { super('Upload cancelled'); this.name = 'UploadCancelledError' }
}

function parseUploadError(status: number, bodyText: string): ApiError {
  // Non-JSON body = the request never reached the route (e.g. proxy 307 -> /login when the
  // deployed API lacks Bearer support). Surface the status so it is diagnosable from the toast.
  let errorData: any = { error: `Upload failed (HTTP ${status})` }
  try { errorData = bodyText ? JSON.parse(bodyText) : errorData } catch {}
  const primaryError = typeof errorData?.error === 'string' ? errorData.error.trim() : ''
  const detailError = typeof errorData?.details === 'string' ? errorData.details.trim() : ''
  // Mirrors web uploadFile error precedence (details over generic "Upload failed").
  const message = primaryError && primaryError.toLowerCase() !== 'upload failed' ? primaryError : detailError || primaryError || 'Upload failed'
  return new ApiError(status, message, errorData)
}

/** Reads the bytes of a local file safely using Expo 57 native File API with fallbacks. */
export async function getFileBytes(uri: string): Promise<Uint8Array> {
  // 1. Try modern Expo 57 File API
  try {
    const file = new File(uri)
    const bytes = await file.bytes()
    if (bytes && bytes.byteLength > 0) return bytes
  } catch {}

  // 2. Try legacy FileSystem API with base64
  try {
    const base64 = await FileSystemLegacy.readAsStringAsync(uri, {
      encoding: FileSystemLegacy.EncodingType.Base64,
    })
    if (base64) {
      return toByteArray(base64)
    }
  } catch {}

  // 3. Fallback to fetch()
  try {
    const res = await fetch(uri)
    const buf = await res.arrayBuffer()
    return new Uint8Array(buf)
  } catch {}

  throw new Error('Unable to read selected file from device')
}

/**
 * Upload a file directly to Supabase Storage.
 * Used directly for avatars, and as a resilient fallback when Drive/Next.js API is unreachable.
 */
export async function uploadToSupabaseStorage(
  file: PickedFile,
  entityType: UploadEntityType,
  subPath = 'general',
  options: UploadFileOptions = {}
): Promise<UploadResult> {
  const bucket = BUCKET_MAP[entityType] ?? 'homework'
  const cleanSubPath = (subPath || 'general').replace(/[^a-zA-Z0-9_-]/g, '_')
  const rawName = file.name || `file-${Date.now()}`
  const cleanFileName = rawName.replace(/[^a-zA-Z0-9._-]/g, '_')
  const storagePath = `${cleanSubPath}/${Date.now()}-${cleanFileName}`
  const mimeType = file.mimeType || getMimeType(getFileExtension(cleanFileName)) || 'application/octet-stream'

  let cancelled = false
  const jobId = options.silent ? null : startUploadJob(file.name, file.size ?? 0, () => { cancelled = true })

  try {
    const bytes = await getFileBytes(file.uri)
    if (cancelled) throw new UploadCancelledError()

    const arrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer

    if (jobId) updateUploadJob(jobId, Math.floor(bytes.byteLength * 0.5), bytes.byteLength)
    options.onProgress?.(0.5, { bytesSent: Math.floor(bytes.byteLength * 0.5), totalBytes: bytes.byteLength })

    const { error } = await supabase.storage.from(bucket).upload(storagePath, arrayBuffer, {
      contentType: mimeType,
      cacheControl: '3600',
      upsert: false,
    })

    if (error) {
      throw new ApiError(400, error.message || 'Storage upload failed', error)
    }

    if (cancelled) throw new UploadCancelledError()

    if (jobId) updateUploadJob(jobId, bytes.byteLength, bytes.byteLength)
    options.onProgress?.(1, { bytesSent: bytes.byteLength, totalBytes: bytes.byteLength })

    let accessUrl: string
    let isSecure = false

    if (bucket === 'avatars') {
      const { data: urlData } = supabase.storage.from(bucket).getPublicUrl(storagePath)
      accessUrl = urlData.publicUrl
    } else if (bucket === 'payment-proofs') {
      // Store a token-free object reference, never a bearer link: every viewer re-signs it with their own
      // session through resolveStoredFileUrl, so Storage RLS decides who sees the screenshot.
      accessUrl = `${ENV.supabaseUrl.replace(/\/$/, '')}/storage/v1/object/authenticated/${bucket}/${storagePath}`
      isSecure = true
    } else {
      // Everything else gets a signed URL; viewers re-sign on open via resolveStoredFileUrl (RLS decides access).
      const { data: signedData, error: signError } = await supabase.storage
        .from(bucket)
        .createSignedUrl(storagePath, 60 * 60 * 24 * 7)

      if (!signError && signedData?.signedUrl) {
        accessUrl = signedData.signedUrl
        isSecure = true
      } else {
        const { data: urlData } = supabase.storage.from(bucket).getPublicUrl(storagePath)
        accessUrl = urlData.publicUrl
      }
    }

    return {
      url: accessUrl,
      downloadUrl: accessUrl,
      fileName: cleanFileName,
      storage: 'supabase',
      secure: isSecure,
    }
  } catch (err) {
    if (cancelled) throw new UploadCancelledError()
    throw err
  } finally {
    if (jobId) finishUploadJob(jobId)
  }
}

/**
 * Upload a picked file to `/api/drive/upload` (multipart, Bearer auth) with real byte progress.
 */
async function uploadToDrive(
  file: PickedFile,
  entityType: UploadEntityType,
  subPath: string,
  opts: UploadFileOptions
): Promise<UploadResult> {
  const token = await getAccessToken()
  const mimeType = file.mimeType || getMimeType(getFileExtension(file.name))
  const headers: Record<string, string> = { Accept: 'application/json' }
  if (token) headers.Authorization = `Bearer ${token}`
  const parameters: Record<string, string> = { entityType, subPath }
  if (opts.batchId) parameters.batchId = opts.batchId
  const url = `${ENV.apiUrl}/api/drive/upload`

  let task: ReturnType<File['createUploadTask']> | null = null
  try {
    task = new File(file.uri).createUploadTask(url, { httpMethod: 'POST', uploadType: UploadType.MULTIPART, fieldName: 'file', mimeType, parameters, headers })
  } catch {
    task = null
  }

  if (!task) {
    // Fallback: plain multipart fetch (no progress).
    const form = new FormData()
    form.append('file', { uri: file.uri, name: file.name, type: mimeType } as any)
    Object.entries(parameters).forEach(([k, v]) => form.append(k, v))
    const res = await fetch(url, { method: 'POST', headers: token ? { Authorization: `Bearer ${token}` } : {}, body: form })
    const text = await res.text()
    if (!res.ok) throw parseUploadError(res.status, text)
    return JSON.parse(text) as UploadResult
  }

  let cancelled = false
  const jobId = opts.silent ? null : startUploadJob(file.name, file.size ?? 0, () => { cancelled = true; task?.cancel() })
  const sub = task.addListener('progress', (p) => {
    if (jobId) updateUploadJob(jobId, p.bytesSent, p.totalBytes)
    opts.onProgress?.(p.totalBytes ? p.bytesSent / p.totalBytes : 0, p)
  })
  try {
    const result = await task.uploadAsync()
    if (result.status < 200 || result.status >= 300) throw parseUploadError(result.status, result.body)
    try {
      return JSON.parse(result.body) as UploadResult
    } catch {
      throw new ApiError(result.status, 'Upload failed: unexpected server response', result.body)
    }
  } catch (e) {
    if (cancelled) throw new UploadCancelledError()
    throw e
  } finally {
    sub.remove()
    task.release?.()
    if (jobId) finishUploadJob(jobId)
  }
}

/**
 * Upload a picked file. Avatars upload directly to Supabase Storage's public bucket.
 * Other files attempt Drive upload first, falling back to Supabase Storage if the endpoint fails.
 */
export async function uploadFile(file: PickedFile, entityType: UploadEntityType, subPath = 'general', options: UploadFileOptions | string = {}): Promise<UploadResult> {
  const opts: UploadFileOptions = typeof options === 'string' ? { batchId: options } : options

  // Avatars always upload directly to Supabase Storage's public 'avatars' bucket.
  // Payment proofs go straight to the private 'payment-proofs' bucket under <student_id>/: the Drive route makes
  // files "anyone with the link" readable and returns an uploader-bound token admins cannot open.
  if (entityType === 'avatar' || entityType === 'payment_proof') {
    return uploadToSupabaseStorage(file, entityType, subPath, opts)
  }

  // Attempt Google Drive upload first; fall back to Supabase Storage if the endpoint fails.
  try {
    return await uploadToDrive(file, entityType, subPath, opts)
  } catch (driveErr: any) {
    if (driveErr instanceof UploadCancelledError) throw driveErr
    console.warn('[uploadFile] Drive upload failed, falling back to Supabase Storage:', driveErr?.message)
    return await uploadToSupabaseStorage(file, entityType, subPath, opts)
  }
}
