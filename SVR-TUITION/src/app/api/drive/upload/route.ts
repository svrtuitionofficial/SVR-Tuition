import { NextRequest, NextResponse } from 'next/server'
import { uploadFileToDrive, uploadFileToDriveInParentFolder } from '@/lib/google-drive'
import { isDriveConfigured } from '@/lib/google-auth'
import {
  getAnswerSubmissionsFolderId,
  getHomeworkDocumentsFolderId,
  getHomeworkSubmissionsFolderId,
  getChatAttachmentsFolderId,
  getDoubtsFolderId,
  getVoiceFolderId,
  getAvatarsFolderId,
  getMarksheetsFolderId,
  getTestPapersFolderId,
} from '@/lib/google-config'
import { tutorManagesStudent } from '@/lib/tutor-scope'
import { createAdminClient } from '@/lib/supabase/admin'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { getRateLimitIdentity, getRetryAfterSeconds, ratelimit } from '@/lib/rate-limit'
import { generateFileAccessToken } from '@/lib/secure-file-access'
import { sanitizeFilename } from '@/lib/sanitize'
import { logFileUploadEvent } from '@/lib/google-events'
import { isStaging } from '@/lib/staging-guard'
import { ALLOWED_EXTENSIONS, FILE_SIZE_LIMITS } from '@/types/database'
import { getFileExtension } from '@/lib/file-validation'

const AUDIO_EXTENSIONS = new Set(['webm', 'm4a', 'ogg', 'mp3', 'wav'])
const CHAT_MEDIA_ENTITY_TYPES = new Set(['chat_attachment', 'doubt_attachment', 'voice_note'])

function splitDriveSubPath(raw: string): string[] {
  return raw
    .split('/')
    .map((segment) => segment.replace(/[^a-zA-Z0-9._ -]/g, '_').trim())
    .filter((segment) => segment.length > 0 && segment !== '.' && segment !== '..')
}

function isVoiceNoteUpload(entityType: string, mimeType: string, fileName: string): boolean {
  if (entityType === 'voice_note') return true
  if (mimeType.toLowerCase().startsWith('audio/')) return true
  return AUDIO_EXTENSIONS.has(getFileExtension(fileName))
}

function isDoubtUpload(entityType: string, subPath: string): boolean {
  return entityType === 'doubt_attachment' || subPath === 'doubts' || subPath.startsWith('doubts/')
}

function isStorageQuotaExceededError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false

  const maybeMessage = (error as { message?: unknown }).message
  const message = typeof maybeMessage === 'string' ? maybeMessage.toLowerCase() : ''
  if (message.includes('storage quota') || message.includes('storagequotaexceeded')) {
    return true
  }

  const responseData = (error as { response?: { data?: unknown } }).response?.data
  if (!responseData || typeof responseData !== 'object') return false

  const nestedMessage = (responseData as { error?: { message?: unknown } }).error?.message
  if (typeof nestedMessage === 'string') {
    const lower = nestedMessage.toLowerCase()
    if (lower.includes('storage quota') || lower.includes('storagequotaexceeded')) {
      return true
    }
  }

  const reasons = (responseData as { error?: { errors?: Array<{ reason?: string }> } }).error?.errors
  return Array.isArray(reasons) && reasons.some((entry) => entry?.reason === 'storageQuotaExceeded')
}

// Fallback: upload to Supabase Storage when Drive is not configured
async function uploadToSupabase(
  fileBuffer: Buffer,
  fileName: string,
  mimeType: string,
  entityType: string,
  subPath: string
): Promise<string> {
  const supabase = createAdminClient()
  if (!supabase) {
    throw new Error('Supabase admin client unavailable for storage upload')
  }

  const bucketMap: Record<string, string> = {
    test_paper: 'test-papers',
    test_submission: 'test-submissions',
    marksheet: 'homework',
    homework: 'homework',
    homework_submission: 'homework',
    corrected_submission: 'homework',
    chat_attachment: 'chat-attachments',
    doubt_attachment: 'chat-attachments',
    voice_note: 'chat-attachments',
    payment_proof: 'payment-proofs',
    material: 'homework',
    avatar: 'avatars',
  }

  const bucket = bucketMap[entityType] ?? 'homework'
  const cleanSegments = splitDriveSubPath(subPath)
  const folderPrefix = cleanSegments.length > 0 ? cleanSegments.join('/') : 'general'
  const path = `${folderPrefix}/${Date.now()}-${fileName}`

  const { error } = await supabase.storage.from(bucket).upload(path, fileBuffer, { contentType: mimeType })
  if (error) throw error

  // Only `avatars` is public. Every other bucket is private, so returning getPublicUrl() would 400.
  if (bucket === 'avatars') {
    const { data: urlData } = supabase.storage.from(bucket).getPublicUrl(path)
    return urlData.publicUrl
  }

  // Chat / doubt / voice notes return the same-origin signing proxy URL so <img>, <audio>, and downloads work.
  if (CHAT_MEDIA_ENTITY_TYPES.has(entityType)) {
    return `/api/storage/media?bucket=${encodeURIComponent(bucket)}&path=${encodeURIComponent(path)}`
  }

  // Other private buckets store the authenticated object URL; viewers mint a signed URL with their session.
  return `${process.env.NEXT_PUBLIC_SUPABASE_URL}/storage/v1/object/authenticated/${bucket}/${path}`
}

// Map entity type to Drive folder path
function getDrivePath(entityType: string, subPath: string): string[] {
  const folderMap: Record<string, string[]> = {
    test_paper: ['Test Papers', subPath],
    test_submission: ['Submissions', 'Test Papers', subPath],
    marksheet: ['Result Marksheets', subPath],
    homework: ['Homework', subPath],
    homework_submission: ['Submissions', 'Homework', subPath],
    corrected_submission: ['Corrected Submissions', subPath],
    chat_attachment: ['Chat Attachments'],
    payment_proof: ['Payment Proofs', subPath],
    material: ['Class Materials', subPath],
    avatar: ['Avatars'],
  }
  return folderMap[entityType] ?? ['Uploads', subPath]
}

function mapEntityToCategory(entityType: string): string {
  const categoryMap: Record<string, string> = {
    test_paper: 'question_paper',
    test_submission: 'answer_script',
    marksheet: 'answer_script',
    homework: 'homework',
    homework_submission: 'answer_script',
    corrected_submission: 'corrected_submission',
    chat_attachment: 'material',
    avatar: 'other',
  }

  return categoryMap[entityType] ?? 'other'
}

const DRIVE_REQUIRED_ENTITY_TYPES = new Set(['test_paper', 'test_submission', 'homework', 'marksheet'])

/** Drive uploads of up to 25 MB can be slow. */
export const maxDuration = 60

export async function POST(request: NextRequest): Promise<NextResponse> {
  // Rate limiting for uploads
  const clientId = getRateLimitIdentity(request) // per session: a centre shares one IP
  const rateLimitResult = await ratelimit.upload(clientId)
  
  if (!rateLimitResult.success) {
    return NextResponse.json(
        { error: 'Too many uploads. Please try again later.' },
        { status: 429, headers: { 'Retry-After': String(getRetryAfterSeconds(rateLimitResult.reset)) } }
      )
  }

  try {
    const supabase = await createServerClient()
    if (!supabase) {
      return NextResponse.json(
        { error: 'Service unavailable' },
        { status: 503 }
      )
    }

    const {
      data: { user },
    } = await supabase.auth.getUser()

    if (!user) {
      return NextResponse.json(
        { error: 'Authentication required' },
        { status: 401 }
      )
    }

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single()

    const formData = await request.formData()
    const file = formData.get('file') as File | null
    const entityType = (formData.get('entityType') as string) || 'homework'
    let subPath = (formData.get('subPath') as string) || 'general'
    const batchId = (formData.get('batchId') as string) || null
    const userRole = profile?.role ?? 'student'

    if (!file) {
      return NextResponse.json({ error: 'No file provided' }, { status: 400 })
    }

    if (entityType === 'corrected_submission') {
      if (!['tutor', 'admin'].includes(userRole)) {
        return NextResponse.json({ error: 'Only tutors and admins can upload corrected files' }, { status: 403 })
      }
      const ext = file.name.split('.').pop()?.toLowerCase() ?? ''
      if (['exe', 'bat', 'cmd', 'msi', 'sh', 'ps1', 'vbs', 'js', 'mjs', 'cjs', 'com', 'scr', 'jar', 'apk', 'dll', 'dmg', 'pkg', 'deb', 'rpm'].includes(ext)) {
        return NextResponse.json({ error: `Executable files (.${ext}) are not allowed.` }, { status: 400 })
      }
    }

    // Validate chat/doubt/voice attachment limits and allowed extensions server-side.
    if (CHAT_MEDIA_ENTITY_TYPES.has(entityType)) {
      if (file.size === 0) {
        return NextResponse.json({ error: 'File is empty or not provided' }, { status: 400 })
      }
      if (file.size > FILE_SIZE_LIMITS.chat_attachment) {
        const maxMb = FILE_SIZE_LIMITS.chat_attachment / (1024 * 1024)
        return NextResponse.json({ error: `File too large. Maximum ${maxMb}MB allowed.` }, { status: 400 })
      }
      const ext = getFileExtension(file.name)
      const allowed = ALLOWED_EXTENSIONS.chat_attachment as readonly string[]
      if (!ext || !allowed.includes(ext)) {
        return NextResponse.json(
          { error: `File type ".${ext || 'unknown'}" is not allowed. Allowed types: ${allowed.join(', ')}` },
          { status: 400 }
        )
      }
    }

    // Validate file size (max 25MB)
    if (file.size > 25 * 1024 * 1024) {
      return NextResponse.json({ error: 'File too large. Maximum 25MB allowed.' }, { status: 400 })
    }

    // Sanitize and generate safe file name
    const sanitizedName = sanitizeFilename(file.name)
    const safeName = `${Date.now()}-${sanitizedName}`

    // Read file into buffer
    const bytes = await file.arrayBuffer()
    const buffer = Buffer.from(bytes)

    const category = mapEntityToCategory(entityType)

    // Payment proofs are filed under the student they belong to (<student_id>/...): Storage RLS on the private
    // payment-proofs bucket keys access on that folder. Pin it to a student the uploader actually pays for.
    if (entityType === 'payment_proof') {
      if (userRole === 'student') {
        subPath = user.id
      } else if (userRole === 'parent') {
        const { data: link } = await supabase.from('parent_student').select('student_id').eq('parent_id', user.id).eq('student_id', subPath).maybeSingle()
        if (!link) return NextResponse.json({ error: 'You can only upload proofs for your linked students' }, { status: 403 })
      } else if (userRole === 'tutor') {
        if (!(await tutorManagesStudent(supabase, user.id, subPath))) {
          return NextResponse.json({ error: 'Student is not enrolled in one of your batches' }, { status: 403 })
        }
      } else if (userRole !== 'admin') {
        return NextResponse.json({ error: 'Not allowed to upload payment proofs' }, { status: 403 })
      }
    }

    // Question papers and answer sheets must always be stored in Google Drive outside staging.
    // In staging, when Google Drive is intentionally disabled, route to staging Supabase Storage.
    if (DRIVE_REQUIRED_ENTITY_TYPES.has(entityType) && !isDriveConfigured() && !isStaging()) {
      return NextResponse.json(
        {
          error: 'Google Drive is required for homework, question papers, answer sheets, and marksheets. Please configure Drive integration.',
        },
        { status: 503 }
      )
    }

    // Try Google Drive first using configured folders. If Drive rejects uploads due service-account
    // storage quota (My Drive limitation), gracefully fall back to Supabase for continuity.
    // Payment proofs always go to the private Supabase bucket: a Drive copy could only be served through a
    // `files` row, and that table does not exist (the upload used to land in Supabase after a wasted Drive trip).
    const shouldUseDrive = isDriveConfigured() && entityType !== 'payment_proof'
    let driveUploadResult: {
      fileId: string
      viewUrl: string
      downloadUrl: string
      fileName: string
    } | null = null

    if (shouldUseDrive) {
      try {
        const mime = file.type || 'application/octet-stream'
        // One configured folder per kind of upload (env overrides the defaults in google-config.ts).
        driveUploadResult = await (() => {
          switch (entityType) {
            case 'homework':
              return uploadFileToDriveInParentFolder(getHomeworkDocumentsFolderId(), ['Assignments', subPath], buffer, safeName, mime)
            case 'homework_submission':
              return uploadFileToDriveInParentFolder(getHomeworkSubmissionsFolderId(), [subPath], buffer, safeName, mime)
            case 'corrected_submission':
              return uploadFileToDriveInParentFolder(getHomeworkSubmissionsFolderId(), ['Corrected', subPath], buffer, safeName, mime)
            case 'test_paper':
              return uploadFileToDriveInParentFolder(getTestPapersFolderId(), [subPath], buffer, safeName, mime)
            case 'test_submission':
              return uploadFileToDriveInParentFolder(getAnswerSubmissionsFolderId(), [subPath], buffer, safeName, mime)
            case 'marksheet':
              return uploadFileToDriveInParentFolder(getMarksheetsFolderId(), [subPath], buffer, safeName, mime)
            case 'chat_attachment':
            case 'doubt_attachment':
            case 'voice_note': {
              const segments = splitDriveSubPath(subPath)
              if (isVoiceNoteUpload(entityType, mime, sanitizedName)) {
                return uploadFileToDriveInParentFolder(
                  getVoiceFolderId(),
                  segments,
                  buffer,
                  safeName,
                  mime,
                  { publicLink: false }
                )
              }
              if (isDoubtUpload(entityType, subPath)) {
                const doubtSegments = segments[0] === 'doubts' ? segments.slice(1) : segments
                return uploadFileToDriveInParentFolder(
                  getDoubtsFolderId(),
                  doubtSegments,
                  buffer,
                  safeName,
                  mime,
                  { publicLink: false }
                )
              }
              return uploadFileToDriveInParentFolder(
                getChatAttachmentsFolderId(),
                segments,
                buffer,
                safeName,
                mime,
                { publicLink: false }
              )
            }
            case 'avatar':
              return uploadFileToDriveInParentFolder(getAvatarsFolderId(), [], buffer, safeName, mime)
            default:
              return uploadFileToDrive(getDrivePath(entityType, subPath), buffer, safeName, mime)
          }
        })()
      } catch (driveError) {
        // Always prefer Google Drive, but fall back to Supabase Storage on Drive failures
        // (quota limits, auth/network errors, etc.) so user uploads keep working.
        if (entityType === 'marksheet' && isStorageQuotaExceededError(driveError)) {
          throw new Error('Google Drive quota exceeded while uploading marksheet. Please free space in the configured Drive folder and retry.')
        }

        const reason = driveError instanceof Error ? driveError.message : String(driveError)
        console.warn(`[Drive Upload] Drive failed for ${entityType}; falling back to Supabase Storage:`, reason)
      }
    }

    if (driveUploadResult) {
      // Chat and Doubt Desk attachments use permanent same-origin Drive media proxy URLs:
      // streams real image/audio bytes (Range/206 supported), enforces RLS without needing the
      // legacy `files` table, and never expires.
      if (CHAT_MEDIA_ENTITY_TYPES.has(entityType)) {
        const mediaUrl = `/api/drive/media/${driveUploadResult.fileId}`
        const downloadUrl = `${mediaUrl}?download=1&name=${encodeURIComponent(sanitizedName)}`
        void logFileUploadEvent({
          entityType,
          category,
          originalName: file.name,
          storedName: safeName,
          storage: 'google_drive',
          viewUrl: mediaUrl,
          downloadUrl,
          driveFileId: driveUploadResult.fileId,
          uploadedBy: user.id,
          uploaderRole: userRole,
          subPath,
          batchId,
          notes: 'Stored in Google Drive (served via /api/drive/media proxy)',
        })

        return NextResponse.json({
          url: mediaUrl,
          downloadUrl,
          fileId: driveUploadResult.fileId,
          fileName: driveUploadResult.fileName,
          storage: 'google_drive',
          secure: true,
        })
      }

      // Store file metadata for secure token validation and access audits.
      const { data: fileRecord, error: fileInsertError } = await supabase
        .from('files')
        .insert({
          name: safeName,
          type: file.type || 'application/octet-stream',
          category,
          drive_file_id: driveUploadResult.fileId,
          uploaded_by: user.id,
          batch_id: batchId,
          metadata: {
            entityType,
            subPath,
            originalName: file.name,
          },
        })
        .select('id')
        .single()

      if (fileInsertError || !fileRecord) {
        // Graceful fallback in case the files table is unavailable.
        void logFileUploadEvent({
          entityType,
          category,
          originalName: file.name,
          storedName: safeName,
          storage: 'google_drive',
          viewUrl: driveUploadResult.viewUrl,
          downloadUrl: driveUploadResult.downloadUrl,
          driveFileId: driveUploadResult.fileId,
          uploadedBy: user.id,
          uploaderRole: userRole,
          subPath,
          batchId,
          notes: fileInsertError ? `files table insert failed: ${fileInsertError.message}` : 'files table unavailable',
        })

        return NextResponse.json({
          url: driveUploadResult.viewUrl,
          downloadUrl: driveUploadResult.downloadUrl,
          fileId: driveUploadResult.fileId,
          fileName: driveUploadResult.fileName,
          storage: 'google_drive',
          secure: false,
        })
      }
      
      // Avatars need direct permanent image URLs so <img> tags can render them without expiring tokens or HTML redirects
      if (entityType === 'avatar') {
        const directAvatarUrl = `https://drive.google.com/thumbnail?id=${driveUploadResult.fileId}&sz=w800`
        void logFileUploadEvent({
          entityType,
          category,
          originalName: file.name,
          storedName: safeName,
          storage: 'google_drive',
          viewUrl: directAvatarUrl,
          downloadUrl: directAvatarUrl,
          driveFileId: driveUploadResult.fileId,
          uploadedBy: user.id,
          uploaderRole: userRole,
          subPath,
          batchId,
          notes: 'Stored in Google Drive (profile avatar, direct image URL)',
        })

        return NextResponse.json({
          url: directAvatarUrl,
          downloadUrl: directAvatarUrl,
          fileId: driveUploadResult.fileId,
          fileName: driveUploadResult.fileName,
          storage: 'google_drive',
          secure: false,
        })
      }

      // Generate secure access tokens (URLs that hide the actual Drive file ID)
      if (DRIVE_REQUIRED_ENTITY_TYPES.has(entityType)) {
        void logFileUploadEvent({
          entityType,
          category,
          originalName: file.name,
          storedName: safeName,
          storage: 'google_drive',
          viewUrl: driveUploadResult.viewUrl,
          downloadUrl: driveUploadResult.downloadUrl,
          driveFileId: driveUploadResult.fileId,
          uploadedBy: user.id,
          uploaderRole: userRole,
          subPath,
          batchId,
          notes: 'Stored in Google Drive (assessment file, stable Drive URL)',
        })

        return NextResponse.json({
          url: driveUploadResult.viewUrl,
          downloadUrl: driveUploadResult.downloadUrl,
          fileId: driveUploadResult.fileId,
          fileName: driveUploadResult.fileName,
          storage: 'google_drive',
          secure: false,
        })
      }

      const secureViewUrl = `/api/files/view?token=${generateFileAccessToken(fileRecord.id, user.id, userRole, 'view')}`
      const secureDownloadUrl = `/api/files/download?token=${generateFileAccessToken(fileRecord.id, user.id, userRole, 'download')}`

      void logFileUploadEvent({
        entityType,
        category,
        originalName: file.name,
        storedName: safeName,
        storage: 'google_drive',
        viewUrl: secureViewUrl,
        downloadUrl: secureDownloadUrl,
        driveFileId: driveUploadResult.fileId,
        uploadedBy: user.id,
        uploaderRole: userRole,
        subPath,
        batchId,
        notes: 'Stored in Google Drive with secure token URLs',
      })
      
      return NextResponse.json({
        // Return secure URLs that don't expose the actual Drive file ID
        url: secureViewUrl,
        downloadUrl: secureDownloadUrl,
        // Use file record ID for token-bound access.
        fileId: fileRecord.id,
        fileName: driveUploadResult.fileName,
        storage: 'google_drive',
        secure: true,
        // Token expiry info
        tokenExpiresIn: '30 minutes',
      })
    }

    // Fallback to Supabase Storage
    const url = await uploadToSupabase(buffer, safeName, file.type || 'application/octet-stream', entityType, subPath)

    if (entityType === 'payment_proof' || CHAT_MEDIA_ENTITY_TYPES.has(entityType)) {
      const downloadUrl =
        CHAT_MEDIA_ENTITY_TYPES.has(entityType)
          ? `${url}&download=1&name=${encodeURIComponent(sanitizedName)}`
          : url
      void logFileUploadEvent({
        entityType,
        category,
        originalName: file.name,
        storedName: safeName,
        storage: 'supabase',
        viewUrl: url,
        downloadUrl,
        uploadedBy: user.id,
        uploaderRole: userRole,
        subPath,
        batchId,
        notes: 'Stored in private Supabase Storage fallback bucket',
      })
      return NextResponse.json({ url, downloadUrl, fileName: safeName, storage: 'supabase', secure: true })
    }

    const { data: fileRecord } = await supabase
      .from('files')
      .insert({
        name: safeName,
        type: file.type || 'application/octet-stream',
        category,
        url,
        uploaded_by: user.id,
        batch_id: batchId,
        metadata: {
          entityType,
          subPath,
          originalName: file.name,
        },
      })
      .select('id')
      .single()

    if (fileRecord) {
      if (entityType === 'avatar') {
        void logFileUploadEvent({
          entityType,
          category,
          originalName: file.name,
          storedName: safeName,
          storage: 'supabase',
          viewUrl: url,
          downloadUrl: url,
          uploadedBy: user.id,
          uploaderRole: userRole,
          subPath,
          batchId,
          notes: 'Stored in Supabase avatars bucket (direct public URL)',
        })

        return NextResponse.json({
          url,
          downloadUrl: url,
          fileId: fileRecord.id,
          fileName: safeName,
          storage: 'supabase',
          secure: false,
        })
      }

      const secureViewUrl = `/api/files/view?token=${generateFileAccessToken(fileRecord.id, user.id, userRole, 'view')}`
      const secureDownloadUrl = `/api/files/download?token=${generateFileAccessToken(fileRecord.id, user.id, userRole, 'download')}`

      void logFileUploadEvent({
        entityType,
        category,
        originalName: file.name,
        storedName: safeName,
        storage: 'supabase',
        viewUrl: secureViewUrl,
        downloadUrl: secureDownloadUrl,
        uploadedBy: user.id,
        uploaderRole: userRole,
        subPath,
        batchId,
        notes: 'Stored in Supabase fallback storage',
      })

      return NextResponse.json({
        url: secureViewUrl,
        downloadUrl: secureDownloadUrl,
        fileId: fileRecord.id,
        fileName: safeName,
        storage: 'supabase',
        secure: true,
        tokenExpiresIn: '30 minutes',
      })
    }

    void logFileUploadEvent({
      entityType,
      category,
      originalName: file.name,
      storedName: safeName,
      storage: 'supabase',
      viewUrl: url,
      uploadedBy: user.id,
      uploaderRole: userRole,
      subPath,
      batchId,
      notes: 'Stored in Supabase fallback storage without files table record',
    })

    return NextResponse.json({
      url,
      fileName: safeName,
      storage: 'supabase',
      secure: false,
    })
  } catch (error) {
    console.error('[Drive Upload] Error:', error)
    const details = error instanceof Error ? error.message : String(error)
    const message = isStorageQuotaExceededError(error)
      ? 'Google Drive upload failed: service accounts cannot upload to My Drive due storage quota. Use Shared Drive folders or configure Google Drive OAuth (GOOGLE_DRIVE_OAUTH_CLIENT_ID / SECRET / REFRESH_TOKEN).'
      : details?.trim() || 'Upload failed'

    return NextResponse.json(
      { error: message, details },
      { status: 500 }
    )
  }
}
