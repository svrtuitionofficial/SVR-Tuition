import { beforeEach, describe, expect, it, vi } from 'vitest'
import { NextRequest } from 'next/server'
import { fakeSupabase, type FakeCall } from '@/test/fake-supabase'

vi.mock('@/lib/supabase/server', () => ({ createClient: vi.fn() }))

import { handleFileTokenRequest, isDriveFileId } from '@/lib/file-token-access'
import { generateFileAccessToken } from '@/lib/secure-file-access'
import { createClient } from '@/lib/supabase/server'

const DRIVE_ID = '1AbCdEfGhIjKlMnOpQrStUvWxYz_012345'
const UUID = '3f2b8c1e-9a4d-4e2f-8b7a-1c2d3e4f5a6b'

function setup(opts: { storedIn?: string; filesRow?: Record<string, unknown> | null } = {}) {
  const f = fakeSupabase((c: FakeCall) => {
    if (c.table === 'files') return opts.filesRow ? { data: opts.filesRow } : { error: { message: 'relation "files" does not exist' } }
    if (c.table === 'file_access_logs') return { error: { message: 'relation "file_access_logs" does not exist' } }
    if (c.table === 'profiles') return { data: { role: 'student' } }
    if (c.filters.some((x) => x[0] === 'like')) return { data: c.table === opts.storedIn ? [{ id: 'row-1' }] : [] }
    return {}
  }, { id: 'student-1' })
  vi.mocked(createClient).mockResolvedValue(f.client as never)
  return f.calls
}

const open = (token: string, mode: 'view' | 'download' = 'view') =>
  handleFileTokenRequest(new NextRequest(`http://localhost/api/files/${mode}?token=${token}`), mode)

describe('isDriveFileId', () => {
  it('accepts Drive ids and rejects UUIDs', () => {
    expect(isDriveFileId(DRIVE_ID)).toBe(true)
    expect(isDriveFileId(UUID)).toBe(false)
    expect(isDriveFileId('short')).toBe(false)
  })
})

describe('handleFileTokenRequest', () => {
  beforeEach(() => vi.clearAllMocks())

  it('redirects a fresh own token for a Drive id without the files table', async () => {
    setup()
    const res = await open(generateFileAccessToken(DRIVE_ID, 'student-1', 'student', 'view'))
    expect(res.status).toBe(307)
    expect(res.headers.get('location')).toBe(`https://drive.google.com/file/d/${DRIVE_ID}/preview`)
  })

  it('uses the download URL for download tokens', async () => {
    setup()
    const res = await open(generateFileAccessToken(DRIVE_ID, 'student-1', 'student', 'download'), 'download')
    expect(res.headers.get('location')).toBe(`https://drive.google.com/uc?export=download&id=${DRIVE_ID}`)
  })

  it("honours a tutor's stored token when the viewer can read the row that stores it", async () => {
    setup({ storedIn: 'homework' })
    const res = await open(generateFileAccessToken(DRIVE_ID, 'tutor-1', 'tutor', 'view', -5))
    expect(res.status).toBe(307)
  })

  it('rejects an expired or foreign token nobody stored for this viewer', async () => {
    setup()
    expect((await open(generateFileAccessToken(DRIVE_ID, 'student-1', 'student', 'view', -5))).status).toBe(401)
    expect((await open(generateFileAccessToken(DRIVE_ID, 'tutor-1', 'tutor', 'view'))).status).toBe(403)
  })

  it('answers 410 (not a bogus Drive redirect) for a files-row id when the table is gone', async () => {
    setup()
    const res = await open(generateFileAccessToken(UUID, 'student-1', 'student', 'view'))
    expect(res.status).toBe(410)
  })

  it('still resolves through a files row where the table exists', async () => {
    setup({ filesRow: { id: UUID, drive_file_id: DRIVE_ID, category: 'homework' } })
    const res = await open(generateFileAccessToken(UUID, 'student-1', 'student', 'download'), 'download')
    expect(res.headers.get('location')).toContain(DRIVE_ID)
  })

  it('rejects a tampered token', async () => {
    setup()
    const token = generateFileAccessToken(DRIVE_ID, 'student-1', 'student', 'view')
    const forged = Buffer.from(JSON.stringify({ ...JSON.parse(Buffer.from(token, 'base64url').toString()), u: 'x' })).toString('base64url')
    expect((await open(forged)).status).toBe(401)
  })
})
