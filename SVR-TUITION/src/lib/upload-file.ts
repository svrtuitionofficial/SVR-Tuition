/**
 * Client-side utility for uploading files via /api/drive/upload.
 * Test papers and test submissions require Google Drive.
 * Other file types can fall back to Supabase Storage when Drive is unavailable.
 */

export interface UploadResult {
  url: string
  downloadUrl?: string
  fileId?: string
  fileName: string
  storage: 'google_drive' | 'supabase'
}

export type UploadEntityType =
  | 'test_paper'
  | 'test_submission'
  | 'marksheet'
  | 'homework'
  | 'homework_submission'
  | 'corrected_submission'
  | 'chat_attachment'
  | 'avatar'

/**
 * Upload a file with server-side storage routing.
 * @param file - The File object to upload
 * @param entityType - Category for folder organization
 * @param subPath - Sub-folder name (e.g. batch name, student name)
 */
export async function uploadFile(
  file: File,
  entityType: UploadEntityType,
  subPath: string = 'general'
): Promise<UploadResult> {
  const formData = new FormData()
  formData.append('file', file)
  formData.append('entityType', entityType)
  formData.append('subPath', subPath)

  const res = await fetch('/api/drive/upload', {
    method: 'POST',
    body: formData,
  })

  if (!res.ok) {
    const errorData = await res.json().catch(() => ({ error: 'Upload failed' }))
    const primaryError = typeof errorData?.error === 'string' ? errorData.error.trim() : ''
    const detailError = typeof errorData?.details === 'string' ? errorData.details.trim() : ''

    // Prefer actionable backend details when the top-level error is generic.
    const message =
      primaryError && primaryError.toLowerCase() !== 'upload failed'
        ? primaryError
        : detailError || primaryError || 'Upload failed'

    throw new Error(message)
  }

  return res.json() as Promise<UploadResult>
}
