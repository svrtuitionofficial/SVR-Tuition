import { Readable } from 'stream'
import { NextRequest } from 'next/server'
import { beforeEach, describe, expect, it, vi } from 'vitest'

const mockCreateClient = vi.fn()
const mockViewerCanReadStoredRef = vi.fn()
const mockStreamFileFromDrive = vi.fn()

vi.mock('@/lib/supabase/server', () => ({
  createClient: () => mockCreateClient(),
}))

vi.mock('@/lib/file-token-access', () => ({
  viewerCanReadStoredRef: (...args: unknown[]) => mockViewerCanReadStoredRef(...args),
}))

vi.mock('@/lib/google-drive', () => ({
  streamFileFromDrive: (...args: unknown[]) => mockStreamFileFromDrive(...args),
}))

import { GET } from './route'
import { buildDriveMediaHeaders } from '@/lib/drive-media-response'

const VALID_ID = '1fyLQGRC1GDKNAaiIsdUBSSyImlr8hpbk'

function makeRequest(url: string, headers?: Record<string, string>) {
  return new NextRequest(url, { headers })
}

describe('buildDriveMediaHeaders', () => {
  it('sets inline immutable cache headers for images and forces attachment for SVG/downloads', () => {
    const img = buildDriveMediaHeaders({
      contentType: 'image/jpeg',
      contentLength: '1234',
      fileName: 'photo.jpg',
      download: false,
    })
    expect(img.get('Content-Type')).toBe('image/jpeg')
    expect(img.get('Content-Disposition')).toBe('inline; filename="photo.jpg"')
    expect(img.get('Accept-Ranges')).toBe('bytes')
    expect(img.get('X-Content-Type-Options')).toBe('nosniff')
    expect(img.get('Cache-Control')).toBe('private, max-age=604800, immutable')
    expect(img.get('Content-Security-Policy')).toBeNull()

    const svg = buildDriveMediaHeaders({
      contentType: 'image/svg+xml',
      fileName: 'evil.svg',
      download: false,
    })
    expect(svg.get('Content-Disposition')).toBe('attachment; filename="evil.svg"')
    expect(svg.get('Content-Security-Policy')).toBe("default-src 'none'; sandbox")

    const dl = buildDriveMediaHeaders({
      contentType: 'application/pdf',
      fileName: 'notes/ch1.pdf',
      download: true,
    })
    expect(dl.get('Content-Disposition')).toBe('attachment; filename="notes_ch1.pdf"')
  })
})

describe('GET /api/drive/media/[fileId]', () => {
  beforeEach(() => {
    vi.clearAllMocks()
  })

  it('rejects malformed file IDs with 400', async () => {
    const res = await GET(makeRequest('https://app.test/api/drive/media/bad'), {
      params: Promise.resolve({ fileId: 'bad' }),
    })
    expect(res.status).toBe(400)
  })

  it('returns 401 when unauthenticated', async () => {
    mockCreateClient.mockResolvedValue({
      auth: { getUser: async () => ({ data: { user: null } }) },
    })
    const res = await GET(makeRequest(`https://app.test/api/drive/media/${VALID_ID}`), {
      params: Promise.resolve({ fileId: VALID_ID }),
    })
    expect(res.status).toBe(401)
  })

  it('returns 403 when RLS denies access to the attachment', async () => {
    mockCreateClient.mockResolvedValue({
      auth: { getUser: async () => ({ data: { user: { id: 'u1' } } }) },
    })
    mockViewerCanReadStoredRef.mockResolvedValue(false)
    const res = await GET(makeRequest(`https://app.test/api/drive/media/${VALID_ID}`), {
      params: Promise.resolve({ fileId: VALID_ID }),
    })
    expect(res.status).toBe(403)
    expect(mockStreamFileFromDrive).not.toHaveBeenCalled()
  })

  it('streams audio Range requests as 206 Partial Content for authorized viewers', async () => {
    mockCreateClient.mockResolvedValue({
      auth: { getUser: async () => ({ data: { user: { id: 'u1' } } }) },
    })
    mockViewerCanReadStoredRef.mockResolvedValue(true)
    mockStreamFileFromDrive.mockResolvedValue({
      stream: Readable.from([Buffer.from('audio-chunk')]),
      status: 206,
      contentType: 'audio/webm',
      contentLength: '11',
      contentRange: 'bytes 0-10/100',
      fileName: 'voice-note.webm',
    })

    const res = await GET(
      makeRequest(`https://app.test/api/drive/media/${VALID_ID}`, { range: 'bytes=0-10' }),
      { params: Promise.resolve({ fileId: VALID_ID }) }
    )
    expect(res.status).toBe(206)
    expect(res.headers.get('Content-Range')).toBe('bytes 0-10/100')
    expect(res.headers.get('Accept-Ranges')).toBe('bytes')
    expect(res.headers.get('Content-Type')).toBe('audio/webm')
    expect(mockStreamFileFromDrive).toHaveBeenCalledWith(VALID_ID, 'bytes=0-10')
    expect(Buffer.from(await res.arrayBuffer()).toString()).toBe('audio-chunk')
  })

  it('forces attachment download header when ?download=1 is passed', async () => {
    mockCreateClient.mockResolvedValue({
      auth: { getUser: async () => ({ data: { user: { id: 'u1' } } }) },
    })
    mockViewerCanReadStoredRef.mockResolvedValue(true)
    mockStreamFileFromDrive.mockResolvedValue({
      stream: Readable.from([Buffer.from('img')]),
      status: 200,
      contentType: 'image/png',
      contentLength: '3',
      fileName: 'drive-name.png',
    })

    const res = await GET(
      makeRequest(`https://app.test/api/drive/media/${VALID_ID}?download=1&name=solution.png`),
      { params: Promise.resolve({ fileId: VALID_ID }) }
    )
    expect(res.status).toBe(200)
    expect(res.headers.get('Content-Disposition')).toBe('attachment; filename="solution.png"')
  })
})
