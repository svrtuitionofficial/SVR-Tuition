import { Readable } from 'stream'
import { NextRequest, NextResponse } from 'next/server'
import { streamFileFromDrive } from '@/lib/google-drive'

const SAFE_DOWNLOAD_NAME_RE = /[^a-zA-Z0-9._ -]/g

function sanitizeDownloadFilename(name: string): string {
  const cleaned = name.replace(/[/\\]/g, '_').replace(SAFE_DOWNLOAD_NAME_RE, '_').trim()
  return cleaned.slice(0, 120) || 'attachment'
}

function isDriveNotFoundError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false
  const e = error as { code?: unknown; status?: unknown; response?: { status?: unknown }; message?: unknown }
  if (e.code === 404 || e.status === 404 || e.response?.status === 404) return true
  return typeof e.message === 'string' && /not found|404/i.test(e.message)
}

export function buildDriveMediaHeaders(opts: {
  contentType: string
  contentLength?: string
  contentRange?: string
  fileName: string
  download: boolean
}): Headers {
  const headers = new Headers()
  const lowerMime = opts.contentType.toLowerCase()
  const forceAttachment = opts.download || lowerMime === 'image/svg+xml' || lowerMime === 'text/html'
  const safeName = sanitizeDownloadFilename(opts.fileName)

  headers.set('Content-Type', opts.contentType)
  headers.set('Accept-Ranges', 'bytes')
  headers.set('X-Content-Type-Options', 'nosniff')
  headers.set('Cache-Control', 'private, max-age=604800, immutable')
  headers.set('Content-Disposition', `${forceAttachment ? 'attachment' : 'inline'}; filename="${safeName}"`)

  if (forceAttachment) {
    headers.set('Content-Security-Policy', "default-src 'none'; sandbox")
  }
  if (opts.contentLength) headers.set('Content-Length', opts.contentLength)
  if (opts.contentRange) headers.set('Content-Range', opts.contentRange)

  return headers
}

/**
 * Stream a Google Drive file directly as a `NextResponse` with Range support,
 * private immutable caching, and safe `Content-Disposition` headers.
 */
export async function streamDriveMediaResponse(
  fileId: string,
  request: NextRequest,
  options: { download?: boolean; name?: string | null } = {}
): Promise<NextResponse> {
  try {
    const rangeHeader = request.headers.get('range')
    const media = await streamFileFromDrive(fileId, rangeHeader)
    const fileName = options.name?.trim() || media.fileName || 'attachment'
    const headers = buildDriveMediaHeaders({
      contentType: media.contentType,
      contentLength: media.contentLength,
      contentRange: media.contentRange,
      fileName,
      download: Boolean(options.download),
    })

    const webStream = Readable.toWeb(media.stream) as ReadableStream<Uint8Array>
    return new NextResponse(webStream, { status: media.status, headers })
  } catch (error) {
    if (isDriveNotFoundError(error)) {
      return NextResponse.json({ error: 'File not found in Google Drive' }, { status: 404 })
    }
    console.error('[Drive Media] Stream error:', error)
    return NextResponse.json({ error: 'Failed to load file from Google Drive' }, { status: 502 })
  }
}
