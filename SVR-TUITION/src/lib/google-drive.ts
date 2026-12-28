import { drive as googleDrive, type drive_v3 } from '@googleapis/drive'
import { Readable } from 'stream'
import {
  getGoogleAuth,
  getGoogleDriveAuth,
  hasGoogleDriveOAuthConfig,
  hasGoogleServiceAccountConfig,
} from './google-auth'
import { getConfiguredDriveRootFolderId, getAnswerSubmissionsFolderId } from './google-config'

const DRIVE_SCOPES = [
  'https://www.googleapis.com/auth/drive',
  'https://www.googleapis.com/auth/drive.file',
]

const SHARED_DRIVE_LIST_OPTIONS = {
  supportsAllDrives: true,
  includeItemsFromAllDrives: true,
  corpora: 'allDrives' as const,
}

const SHARED_DRIVE_FILE_OPTIONS = {
  supportsAllDrives: true,
}

function getDriveClient(): drive_v3.Drive {
  const auth = getGoogleDriveAuth(DRIVE_SCOPES)
  return googleDrive({ version: 'v3', auth })
}

function getDriveClientWithServiceAccount(): drive_v3.Drive {
  const auth = getGoogleAuth(DRIVE_SCOPES)
  return googleDrive({ version: 'v3', auth })
}

function isOAuthAuthError(error: unknown): boolean {
  const isAuthError = (value: unknown): boolean =>
    typeof value === 'string' && (
      value.toLowerCase().includes('invalid_grant') ||
      value.toLowerCase().includes('unauthorized_client') ||
      value.toLowerCase().includes('invalid_client')
    )

  if (error instanceof Error && isAuthError(error.message)) {
    return true
  }

  if (typeof error !== 'object' || error === null) {
    return false
  }

  const maybeResponse = (error as { response?: { data?: unknown } }).response
  if (!maybeResponse) {
    return false
  }

  const data = maybeResponse.data
  if (isAuthError(data)) {
    return true
  }

  if (typeof data !== 'object' || data === null) {
    return false
  }

  const { error: code, error_description: description } = data as {
    error?: unknown
    error_description?: unknown
  }

  return isAuthError(code) || isAuthError(description)
}

async function withDriveClient<T>(operation: (drive: drive_v3.Drive) => Promise<T>): Promise<T> {
  const shouldRetryWithServiceAccount = hasGoogleDriveOAuthConfig() && hasGoogleServiceAccountConfig()

  try {
    return await operation(getDriveClient())
  } catch (error) {
    if (!isOAuthAuthError(error)) {
      throw error
    }

    if (!shouldRetryWithServiceAccount) {
      throw new Error(
        'Google Drive OAuth authentication failed (invalid_grant / unauthorized_client). Update GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN, or remove GOOGLE_DRIVE_OAUTH_* variables to use service-account credentials.'
      )
    }

    console.warn('[Google Drive] OAuth credentials rejected. Falling back to service-account credentials.')
    return operation(getDriveClientWithServiceAccount())
  }
}

// Convert a Buffer or Uint8Array to a Readable stream
function bufferToStream(buffer: Buffer): Readable {
  const readable = new Readable()
  readable.push(buffer)
  readable.push(null)
  return readable
}

/**
 * Find a folder by name inside a parent folder.
 * Returns the folder ID or null if not found.
 */
async function findFolder(drive: drive_v3.Drive, name: string, parentId: string): Promise<string | null> {
  const res = await drive.files.list({
    q: `name='${name}' and mimeType='application/vnd.google-apps.folder' and '${parentId}' in parents and trashed=false`,
    fields: 'files(id, name)',
    spaces: 'drive',
    ...SHARED_DRIVE_LIST_OPTIONS,
  })
  const files = res.data.files ?? []
  return files.length > 0 ? files[0].id! : null
}

/**
 * Create a folder inside a parent folder.
 * Returns the new folder ID.
 */
async function createFolder(drive: drive_v3.Drive, name: string, parentId: string): Promise<string> {
  const res = await drive.files.create({
    requestBody: {
      name,
      mimeType: 'application/vnd.google-apps.folder',
      parents: [parentId],
    },
    fields: 'id',
    ...SHARED_DRIVE_FILE_OPTIONS,
  })
  return res.data.id!
}

/**
 * Ensure a folder exists (find or create) inside parent.
 * Returns folder ID.
 */
async function ensureFolder(drive: drive_v3.Drive, name: string, parentId: string): Promise<string> {
  const existing = await findFolder(drive, name, parentId)
  if (existing) return existing
  return createFolder(drive, name, parentId)
}

async function ensureFolderPathFromParentWithDrive(
  drive: drive_v3.Drive,
  parentId: string,
  pathSegments: string[]
): Promise<string> {
  let currentId = parentId

  for (const segment of pathSegments) {
    currentId = await ensureFolder(drive, segment, currentId)
  }

  return currentId
}

/**
 * Resolve a folder path array like ['SVR Tuition', 'Test Papers', 'Batch A'].
 * Starts from the root folder ID in env vars (creates it if needed at Drive root).
 * Returns the deepest folder ID.
 */
async function ensureFolderPathWithDrive(drive: drive_v3.Drive, pathSegments: string[]): Promise<string> {
  // Get or create root "SVR Tuition" folder
  let rootId = getConfiguredDriveRootFolderId() || ''

  if (!rootId) {
    // Find or create at Drive root
    const rootRes = await drive.files.list({
      q: `name='SVR Tuition' and mimeType='application/vnd.google-apps.folder' and 'root' in parents and trashed=false`,
      fields: 'files(id)',
      ...SHARED_DRIVE_LIST_OPTIONS,
    })
    const rootFiles = rootRes.data.files ?? []
    if (rootFiles.length > 0) {
      rootId = rootFiles[0].id!
    } else {
      const created = await drive.files.create({
        requestBody: {
          name: 'SVR Tuition',
          mimeType: 'application/vnd.google-apps.folder',
        },
        fields: 'id',
        ...SHARED_DRIVE_FILE_OPTIONS,
      })
      rootId = created.data.id!
    }
    // Log it so the admin knows to set it
    console.info(`[Google Drive] Root folder created/found: ${rootId}. Set GOOGLE_DRIVE_ROOT_FOLDER_ID=${rootId} in .env.local (optional override).`)
  }

  // Walk through path segments starting after root
  let currentId = rootId
  for (const segment of pathSegments) {
    currentId = await ensureFolder(drive, segment, currentId)
  }

  return currentId
}

export async function ensureFolderPath(pathSegments: string[]): Promise<string> {
  return withDriveClient((drive) => ensureFolderPathWithDrive(drive, pathSegments))
}

export interface DriveUploadResult {
  fileId: string
  viewUrl: string
  downloadUrl: string
  fileName: string
}

/**
 * Upload a file to Google Drive.
 * - pathSegments: folder path relative to SVR Tuition root
 * - fileBuffer: file contents
 * - fileName: name for the file in Drive
 * - mimeType: MIME type of the file
 */
export async function uploadFileToDrive(
  pathSegments: string[],
  fileBuffer: Buffer,
  fileName: string,
  mimeType: string
): Promise<DriveUploadResult> {
  return withDriveClient(async (drive) => {
    const folderId = await ensureFolderPathWithDrive(drive, pathSegments)

    const res = await drive.files.create({
      requestBody: {
        name: fileName,
        parents: [folderId],
      },
      media: {
        mimeType,
        body: bufferToStream(fileBuffer),
      },
      fields: 'id, name, webViewLink, webContentLink',
      ...SHARED_DRIVE_FILE_OPTIONS,
    })

    const fileId = res.data.id!

    // Make the file publicly viewable (anyone with the link can view)
    try {
      await drive.permissions.create({
        fileId,
        requestBody: {
          role: 'reader',
          type: 'anyone',
        },
        ...SHARED_DRIVE_FILE_OPTIONS,
      })
    } catch (error) {
      // Some shared drives disallow public link permissions; upload should still succeed.
      console.warn('[Google Drive] Could not set public read permission:', error)
    }

    return {
      fileId,
      viewUrl: `https://drive.google.com/file/d/${fileId}/view`,
      downloadUrl: `https://drive.google.com/uc?export=download&id=${fileId}`,
      fileName,
    }
  })
}

/**
 * Upload a file inside a specific parent Drive folder.
 * Useful when a feature must store files under a fixed shared folder.
 */
export async function uploadFileToDriveInParentFolder(
  parentFolderId: string,
  pathSegments: string[],
  fileBuffer: Buffer,
  fileName: string,
  mimeType: string,
  options: { publicLink?: boolean } = {}
): Promise<DriveUploadResult> {
  const publicLink = options.publicLink ?? true
  return withDriveClient(async (drive) => {
    const folderId = await ensureFolderPathFromParentWithDrive(drive, parentFolderId, pathSegments)

    const res = await drive.files.create({
      requestBody: {
        name: fileName,
        parents: [folderId],
      },
      media: {
        mimeType,
        body: bufferToStream(fileBuffer),
      },
      fields: 'id, name, webViewLink, webContentLink',
      ...SHARED_DRIVE_FILE_OPTIONS,
    })

    const fileId = res.data.id!

    // Private files (payment proofs) keep the folder's own sharing only and are served through an
    // access-checked API route instead of an "anyone with the link" URL.
    if (publicLink) {
      try {
        await drive.permissions.create({
          fileId,
          requestBody: {
            role: 'reader',
            type: 'anyone',
          },
          ...SHARED_DRIVE_FILE_OPTIONS,
        })
      } catch (error) {
        // Some shared drives disallow public link permissions; upload should still succeed.
        console.warn('[Google Drive] Could not set public read permission:', error)
      }
    }

    return {
      fileId,
      viewUrl: `https://drive.google.com/file/d/${fileId}/view`,
      downloadUrl: `https://drive.google.com/uc?export=download&id=${fileId}`,
      fileName,
    }
  })
}

/**
 * Upload an answer submission directly to the shared answer submissions folder.
 * This folder is shared externally so students can submit answer sheets.
 * Organizes files into subfolders by test paper ID and student name.
 */
export async function uploadAnswerSubmission(
  fileBuffer: Buffer,
  fileName: string,
  mimeType: string,
  testPaperTitle: string,
  studentName: string
): Promise<DriveUploadResult> {
  return withDriveClient(async (drive) => {
    const answerFolderId = getAnswerSubmissionsFolderId()

    // Create subfolder structure: Answer Submissions / Test Paper Title / Student Name
    const testPaperFolderId = await ensureFolder(drive, testPaperTitle, answerFolderId)
    const studentFolderId = await ensureFolder(drive, studentName, testPaperFolderId)

    const res = await drive.files.create({
      requestBody: {
        name: fileName,
        parents: [studentFolderId],
      },
      media: {
        mimeType,
        body: bufferToStream(fileBuffer),
      },
      fields: 'id, name, webViewLink, webContentLink',
      ...SHARED_DRIVE_FILE_OPTIONS,
    })

    const fileId = res.data.id!

    // Make the file publicly viewable (anyone with the link can view)
    try {
      await drive.permissions.create({
        fileId,
        requestBody: {
          role: 'reader',
          type: 'anyone',
        },
        ...SHARED_DRIVE_FILE_OPTIONS,
      })
    } catch (error) {
      // Some shared drives disallow public link permissions; upload should still succeed.
      console.warn('[Google Drive] Could not set public read permission:', error)
    }

    return {
      fileId,
      viewUrl: `https://drive.google.com/file/d/${fileId}/view`,
      downloadUrl: `https://drive.google.com/uc?export=download&id=${fileId}`,
      fileName,
    }
  })
}

/**
 * Delete a file from Google Drive by its file ID.
 */
export async function deleteFileFromDrive(fileId: string): Promise<void> {
  await withDriveClient(async (drive) => {
    await drive.files.delete({ fileId, ...SHARED_DRIVE_FILE_OPTIONS })
  })
}

/**
 * Extract a Google Drive file ID from a view URL.
 * Handles: https://drive.google.com/file/d/FILE_ID/view
 */
export function extractDriveFileId(url: string): string | null {
  const trimmed = url.trim()
  const mediaMatch = trimmed.match(/\/api\/drive\/media\/([a-zA-Z0-9_-]{10,})/)
  if (mediaMatch) return mediaMatch[1]
  const match = trimmed.match(/\/file\/d\/([a-zA-Z0-9_-]+)/)
  if (match) return match[1]
  try {
    const parsed = new URL(trimmed, 'http://localhost')
    const idParam = parsed.searchParams.get('id')
    if (
      idParam &&
      /^[a-zA-Z0-9_-]{10,}$/.test(idParam) &&
      (parsed.hostname.includes('drive.google.com') || parsed.pathname.includes('/thumbnail'))
    ) {
      return idParam
    }
  } catch {
    // ignore malformed URL
  }
  return null
}

export interface DriveMediaStreamResult {
  stream: Readable
  status: number
  contentType: string
  contentLength?: string
  contentRange?: string
  fileName?: string
}

/**
 * Stream a file's raw bytes from Google Drive, forwarding HTTP Range headers so
 * `<audio>` seeking and iOS Safari playback receive `206 Partial Content`.
 */
export async function streamFileFromDrive(
  fileId: string,
  rangeHeader?: string | null
): Promise<DriveMediaStreamResult> {
  return withDriveClient(async (drive) => {
    const meta = await drive.files.get({
      fileId,
      fields: 'id, name, mimeType, size',
      ...SHARED_DRIVE_FILE_OPTIONS,
    })

    const headers: Record<string, string> = {}
    if (rangeHeader && /^bytes=\d*-\d*(,\s*\d*-\d*)*$/i.test(rangeHeader.trim())) {
      headers.Range = rangeHeader.trim()
    }

    const res = await drive.files.get(
      { fileId, alt: 'media', ...SHARED_DRIVE_FILE_OPTIONS },
      {
        responseType: 'stream',
        headers: Object.keys(headers).length > 0 ? headers : undefined,
        validateStatus: (status) => (status >= 200 && status < 300) || status === 206,
      }
    )

    const resHeaders = (res.headers ?? {}) as Record<string, unknown>
    const readHeader = (k: string): string | undefined => {
      const v = resHeaders[k] ?? resHeaders[k.toLowerCase()]
      return typeof v === 'string' && v.length > 0 ? v : undefined
    }

    const rawMime = meta.data.mimeType || readHeader('content-type') || 'application/octet-stream'
    const contentType = rawMime.split(';')[0].trim() || 'application/octet-stream'

    return {
      stream: res.data as Readable,
      status: res.status === 206 ? 206 : 200,
      contentType,
      contentLength: readHeader('content-length') ?? (meta.data.size ? String(meta.data.size) : undefined),
      contentRange: readHeader('content-range'),
      fileName: meta.data.name ?? undefined,
    }
  })
}

/**
 * List all subfolders in a specific folder.
 */
export async function listSubfolders(parentId: string) {
  return withDriveClient(async (drive) => {
    const res = await drive.files.list({
      q: `'${parentId}' in parents and mimeType='application/vnd.google-apps.folder' and trashed=false`,
      fields: 'files(id, name, description)',
      orderBy: 'name',
      ...SHARED_DRIVE_LIST_OPTIONS,
    })
    return res.data.files ?? []
  })
}

/**
 * List all files in a specific folder.
 */
export async function listFilesInFolder(folderId: string) {
  return withDriveClient(async (drive) => {
    const res = await drive.files.list({
      q: `'${folderId}' in parents and mimeType != 'application/vnd.google-apps.folder' and trashed=false`,
      fields: 'files(id, name, mimeType, webViewLink, webContentLink, thumbnailLink)',
      orderBy: 'name',
      ...SHARED_DRIVE_LIST_OPTIONS,
    })
    return res.data.files ?? []
  })
}

/**
 * List both subfolders and files inside a folder in a single API call.
 * More efficient than calling listSubfolders + listFilesInFolder separately.
 */
export async function listFolderContents(folderId: string) {
  return withDriveClient(async (drive) => {
    const res = await drive.files.list({
      q: `'${folderId}' in parents and trashed=false`,
      fields: 'files(id, name, mimeType, webViewLink, webContentLink, thumbnailLink)',
      orderBy: 'folder,name',
      ...SHARED_DRIVE_LIST_OPTIONS,
    })
    const allItems = res.data.files ?? []
    return {
      folders: allItems.filter(f => f.mimeType === 'application/vnd.google-apps.folder'),
      files: allItems.filter(f => f.mimeType !== 'application/vnd.google-apps.folder'),
    }
  })
}

/**
 * Walk up the parent chain of a folder to check ancestry.
 * Returns true if targetFolderId is equal to or a descendant of one of rootFolderIds.
 * Max depth prevents infinite loops on mis-configured drives.
 */
export async function isDescendantOfAny(
  targetFolderId: string,
  rootFolderIds: string[],
  maxDepth = 10
): Promise<boolean> {
  if (rootFolderIds.includes(targetFolderId)) return true

  return withDriveClient(async (drive) => {
    let currentId = targetFolderId
    for (let depth = 0; depth < maxDepth; depth++) {
      const res = await drive.files.get({
        fileId: currentId,
        fields: 'parents',
        ...SHARED_DRIVE_FILE_OPTIONS,
      })
      const parents = res.data.parents
      if (!parents || parents.length === 0) return false

      const parentId = parents[0]
      if (rootFolderIds.includes(parentId)) return true
      currentId = parentId
    }
    return false
  })
}

/**
 * Download a file from Google Drive as a Buffer.
 */
export async function downloadFileBufferFromDrive(fileId: string): Promise<Buffer> {
  return withDriveClient(async (drive) => {
    const res = await drive.files.get(
      { fileId, alt: 'media', ...SHARED_DRIVE_FILE_OPTIONS },
      { responseType: 'arraybuffer' }
    )
    return Buffer.from(res.data as ArrayBuffer)
  })
}

