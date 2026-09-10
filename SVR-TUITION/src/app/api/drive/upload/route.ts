import { NextRequest, NextResponse } from 'next/server'
import { uploadFileToDrive, uploadFileToDriveInParentFolder } from '@/lib/google-drive'
import { isDriveConfigured } from '@/lib/google-auth'
import {
  getAnswerSubmissionsFolderId,
  getHomeworkDocumentsFolderId,
  getHomeworkSubmissionsFolderId,
  getChatAttachmentsFolderId,
  getAvatarsFolderId,
  getQuestionPapersFolderId,
} from '@/lib/google-config'
import { createClient } from '@supabase/supabase-js'
import type { Database } from '@/types/database'
import { createClient as createServerClient } from '@/lib/supabase/server'
import { ratelimit, getClientIdentifier } from '@/lib/rate-limit'
import { generateFileAccessToken } from '@/lib/secure-file-access'
import { sanitizeFilename } from '@/lib/sanitize'
import { logFileUploadEvent } from '@/lib/google-events'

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
  const supabase = createClient<Database>(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.SUPABASE_SERVICE_ROLE_KEY!
  )

  const bucketMap: Record<string, string> = {
    test_paper: 'test-papers',
    test_submission: 'test-submissions',
    marksheet: 'homework',
    homework: 'homework',
    homework_submission: 'homework',
    chat_attachment: 'chat-attachments',
    payment_proof: 'payment-proofs',
    material: 'homework',
    avatar: 'avatars',
  }

  const bucket = bucketMap[entityType] ?? 'homework'
  const path = `${subPath}/${Date.now()}-${fileName}`

  const { error } = await supabase.storage.from(bucket).upload(path, fileBuffer, { contentType: mimeType })
  if (error) throw error

  const { data: urlData } = supabase.storage.from(bucket).getPublicUrl(path)
  return urlData.publicUrl
}

// Map entity type to Drive folder path
function getDrivePath(entityType: string, subPath: string): string[] {
  const folderMap: Record<string, string[]> = {
    test_paper: ['Test Papers', subPath],
    test_submission: ['Submissions', 'Test Papers', subPath],
    marksheet: ['Result Marksheets', subPath],
    homework: ['Homework', subPath],
    homework_submission: ['Submissions', 'Homework', subPath],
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
    chat_attachment: 'material',
    avatar: 'other',
  }

  return categoryMap[entityType] ?? 'other'
}

const DRIVE_REQUIRED_ENTITY_TYPES = new Set(['test_paper', 'test_submission', 'homework', 'marksheet'])

export async function POST(request: NextRequest): Promise<NextResponse> {
  // Rate limiting for uploads
  const clientId = getClientIdentifier(request)
  const rateLimitResult = await ratelimit.upload(clientId)
  
  if (!rateLimitResult.success) {
    return NextResponse.json(
      { error: 'Too many uploads. Please try again later.' },
      { status: 429 }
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
    const subPath = (formData.get('subPath') as string) || 'general'
    const batchId = (formData.get('batchId') as string) || null
    const userRole = profile?.role ?? 'student'

    if (!file) {
      return NextResponse.json({ error: 'No file provided' }, { status: 400 })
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

    // Question papers and answer sheets must always be stored in Google Drive.
    if (DRIVE_REQUIRED_ENTITY_TYPES.has(entityType) && !isDriveConfigured()) {
      return NextResponse.json(
        {
          error: 'Google Drive is required for homework, question papers, answer sheets, and marksheets. Please configure Drive integration.',
        },
        { status: 503 }
      )
    }

    // Try Google Drive first using configured folders. If Drive rejects uploads due service-account
    // storage quota (My Drive limitation), gracefully fall back to Supabase for continuity.
    const shouldUseDrive = isDriveConfigured()
    let driveUploadResult: {
      fileId: string
      viewUrl: string
      downloadUrl: string
      fileName: string
    } | null = null

    if (shouldUseDrive) {
      try {
        driveUploadResult = entityType === 'homework'
          ? await uploadFileToDriveInParentFolder(
              getHomeworkDocumentsFolderId(),
              ['Assignments', subPath],
              buffer,
              safeName,
              file.type || 'application/octet-stream'
            )
          : entityType === 'homework_submission'
            ? await uploadFileToDriveInParentFolder(
                getHomeworkSubmissionsFolderId(),
                [subPath],
                buffer,
                safeName,
                file.type || 'application/octet-stream'
              )
            : entityType === 'test_paper'
              ? await uploadFileToDriveInParentFolder(
                  getQuestionPapersFolderId(),
                  [subPath],
                  buffer,
                  safeName,
                  file.type || 'application/octet-stream'
                )
            : entityType === 'marksheet'
              ? await uploadFileToDriveInParentFolder(
                  getAnswerSubmissionsFolderId(),
                  ['Result Marksheets', subPath],
                  buffer,
                  safeName,
                  file.type || 'application/octet-stream'
                )
            : entityType === 'chat_attachment'
              ? await uploadFileToDriveInParentFolder(
                  getChatAttachmentsFolderId(),
                  [subPath],
                  buffer,
                  safeName,
                  file.type || 'application/octet-stream'
                )
            : entityType === 'avatar'
              ? await uploadFileToDriveInParentFolder(
                  getAvatarsFolderId(),
                  [],
                  buffer,
                  safeName,
                  file.type || 'application/octet-stream'
                )
            : await uploadFileToDrive(
                getDrivePath(entityType, subPath),
                buffer,
                safeName,
                file.type || 'application/octet-stream'
              )
      } catch (driveError) {
        if (!isStorageQuotaExceededError(driveError)) {
          throw driveError
        }

        if (entityType === 'marksheet') {
          throw new Error('Google Drive quota exceeded while uploading marksheet. Please free space in the configured Drive folder and retry.')
        }

        console.warn('[Drive Upload] Falling back to Supabase due Drive storage quota limits')
      }
    }

    if (driveUploadResult) {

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
