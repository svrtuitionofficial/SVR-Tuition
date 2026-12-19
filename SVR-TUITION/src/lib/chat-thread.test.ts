import { describe, expect, it } from 'vitest'
import {
  applyMessageUpdate,
  buildThreadRows,
  chatDayLabel,
  chatRestriction,
  extractDriveIdFromUrl,
  isAudioAttachment,
  isImageAttachment,
  lastMessagePreview,
  mergeNewestPage,
  mergeOlderPage,
  oldestSettled,
  resolveChatMediaUrl,
  type ChatMessage,
} from './chat-thread'

function msg(id: string, at: string, extra: Partial<ChatMessage> = {}): ChatMessage {
  return {
    id,
    sender_id: 'a',
    receiver_id: 'b',
    text: `m${id}`,
    attachment_url: null,
    attachment_name: null,
    is_read: false,
    created_at: at,
    ...extra,
  }
}

describe('chatRestriction', () => {
  it('mirrors the Flutter rule (admins exempt, suspension before payment lock)', () => {
    expect(chatRestriction(null)).toBeNull()
    expect(chatRestriction({ role: 'admin', is_suspended: true })).toBeNull()
    expect(chatRestriction({ role: 'student', is_suspended: true, is_payment_locked: true })).toBe('Your account is currently suspended')
    expect(chatRestriction({ role: 'student', is_payment_locked: true })).toBe('Chat access restricted due to pending payments')
    expect(chatRestriction({ role: 'tutor' })).toBeNull()
  })
})

describe('applyMessageUpdate', () => {
  it('stamps ticks and clears content on delete-for-everyone', () => {
    const base = msg('1', '2026-01-01T10:00:00Z', { attachment_url: 'u', attachment_name: 'n' })
    expect(applyMessageUpdate(base, { is_read: true }).is_read).toBe(true)
    expect(applyMessageUpdate(base, { delivered_at: 'x' }).delivered_at).toBe('x')
    const deleted = applyMessageUpdate(base, { deleted_at: 'd' })
    expect(deleted.deleted_at).toBe('d')
    expect(deleted.text).toBeNull()
    expect(deleted.attachment_url).toBeNull()
    expect(deleted.attachment_name).toBeNull()
  })
})

describe('isImageAttachment', () => {
  it('matches by name first, then url, ignoring query strings', () => {
    expect(isImageAttachment('photo.JPG', null)).toBe(true)
    expect(isImageAttachment(null, 'https://x/y.png?token=1')).toBe(true)
    expect(isImageAttachment('notes.pdf', 'https://x/y.png')).toBe(false)
    expect(isImageAttachment(null, null)).toBe(false)
  })
})

describe('isAudioAttachment', () => {
  it('matches voice note extensions by name or url, ignoring query strings', () => {
    expect(isAudioAttachment('voice-note-1.webm', null)).toBe(true)
    expect(isAudioAttachment('clip.M4A', null)).toBe(true)
    expect(isAudioAttachment(null, 'https://x/y.ogg?token=1')).toBe(true)
    expect(isAudioAttachment('notes.pdf', 'https://x/y.webm')).toBe(false)
    expect(isAudioAttachment(null, null)).toBe(false)
  })
})

describe('chatDayLabel / buildThreadRows', () => {
  const now = new Date(2026, 2, 14, 12, 0, 0)
  it('labels today, yesterday and older days', () => {
    expect(chatDayLabel(new Date(2026, 2, 14, 9).toISOString(), now)).toBe('Today')
    expect(chatDayLabel(new Date(2026, 2, 13, 23).toISOString(), now)).toBe('Yesterday')
    expect(chatDayLabel(new Date(2026, 2, 1, 9).toISOString(), now)).toBe('Mar 1')
  })
  it('inserts a day chip whenever the calendar day changes', () => {
    const rows = buildThreadRows(
      [msg('1', new Date(2026, 2, 13, 9).toISOString()), msg('2', new Date(2026, 2, 13, 10).toISOString()), msg('3', new Date(2026, 2, 14, 9).toISOString())],
      now
    )
    expect(rows.map((r) => (r.kind === 'day' ? r.label : r.id))).toEqual(['Yesterday', '1', '2', 'Today', '3'])
  })
})

describe('paging merges', () => {
  it('keeps paged history and unsent bubbles when a full newest page lands', () => {
    const older = msg('o', '2026-01-01T00:00:00Z')
    const pending = msg('tmp', '2026-01-03T00:00:00Z', { is_pending: true })
    const fresh = Array.from({ length: 3 }, (_, i) => msg(`f${i}`, `2026-01-02T00:0${i}:00Z`))
    const merged = mergeNewestPage([older, ...fresh.slice(0, 1), pending], fresh, 3)
    expect(merged.map((m) => m.id)).toEqual(['o', 'f0', 'f1', 'f2', 'tmp'])
  })
  it('drops stale history when the newest page is short (thread fully loaded)', () => {
    const older = msg('o', '2026-01-01T00:00:00Z')
    const fresh = [msg('f0', '2026-01-02T00:00:00Z')]
    expect(mergeNewestPage([older], fresh, 3).map((m) => m.id)).toEqual(['f0'])
  })
  it('prepends only unknown older rows', () => {
    const prev = [msg('b', '2026-01-02T00:00:00Z')]
    expect(mergeOlderPage(prev, [msg('a', '2026-01-01T00:00:00Z'), msg('b', '2026-01-02T00:00:00Z')]).map((m) => m.id)).toEqual(['a', 'b'])
    expect(mergeOlderPage(prev, [msg('b', '2026-01-02T00:00:00Z')])).toBe(prev)
  })
  it('oldestSettled skips pending/failed bubbles', () => {
    expect(oldestSettled([msg('p', 'x', { is_pending: true }), msg('s', 'y')])?.id).toBe('s')
    expect(oldestSettled([msg('p', 'x', { is_failed: true })])).toBeNull()
  })
})

describe('lastMessagePreview', () => {
  it('prefers text, then attachment, then the deleted placeholder', () => {
    expect(lastMessagePreview({ text: 'hi' })).toBe('hi')
    expect(lastMessagePreview({ text: null, attachment_name: 'a.pdf' })).toBe('📎 a.pdf')
    expect(lastMessagePreview({ text: null, attachment_url: null })).toBe('🚫 Message deleted')
  })
})

describe('extractDriveIdFromUrl / resolveChatMediaUrl', () => {
  const id = '1fyLQGRC1GDKNAaiIsdUBSSyImlr8hpbk'

  it('extracts Drive IDs from view, preview, uc, thumbnail, and proxy URLs', () => {
    expect(extractDriveIdFromUrl(`https://drive.google.com/file/d/${id}/view`)).toBe(id)
    expect(extractDriveIdFromUrl(`https://drive.google.com/file/d/${id}/preview`)).toBe(id)
    expect(extractDriveIdFromUrl(`https://drive.google.com/uc?export=download&id=${id}`)).toBe(id)
    expect(extractDriveIdFromUrl(`https://drive.google.com/thumbnail?id=${id}&sz=w800`)).toBe(id)
    expect(extractDriveIdFromUrl(`/api/drive/media/${id}`)).toBe(id)
    expect(extractDriveIdFromUrl('https://example.supabase.co/storage/v1/object/public/chat-attachments/a.png')).toBeNull()
  })

  it('rewrites Google Drive URLs to the same-origin streaming proxy and preserves non-Drive URLs', () => {
    expect(resolveChatMediaUrl(`https://drive.google.com/file/d/${id}/view`)).toBe(`/api/drive/media/${id}`)
    expect(resolveChatMediaUrl(`https://drive.google.com/file/d/${id}/view`, { download: true, name: 'photo.jpg' })).toBe(
      `/api/drive/media/${id}?download=1&name=photo.jpg`
    )
    expect(resolveChatMediaUrl(`/api/drive/media/${id}`, { download: true, name: 'note.webm' })).toBe(
      `/api/drive/media/${id}?download=1&name=note.webm`
    )
    expect(resolveChatMediaUrl('/api/files/view?token=abc')).toBe('/api/files/view?token=abc')
    expect(resolveChatMediaUrl('https://proj.supabase.co/storage/v1/object/public/chat-attachments/u1/a.png')).toBe(
      '/api/storage/media?bucket=chat-attachments&path=u1%2Fa.png'
    )
    expect(
      resolveChatMediaUrl('https://proj.supabase.co/storage/v1/object/public/homework/doubts/u1/q.jpg', {
        download: true,
        name: 'q.jpg',
      })
    ).toBe('/api/storage/media?bucket=homework&path=doubts%2Fu1%2Fq.jpg&download=1&name=q.jpg')
    expect(
      resolveChatMediaUrl('/api/storage/media?bucket=chat-attachments&path=u1%2Fa.png', {
        download: true,
        name: 'a.png',
      })
    ).toBe('/api/storage/media?bucket=chat-attachments&path=u1%2Fa.png&download=1&name=a.png')
    expect(resolveChatMediaUrl('https://proj.supabase.co/storage/v1/object/public/avatars/u1.png')).toBe(
      'https://proj.supabase.co/storage/v1/object/public/avatars/u1.png'
    )
    expect(resolveChatMediaUrl('blob:https://app/123')).toBe('blob:https://app/123')
    expect(resolveChatMediaUrl(null)).toBe('')
  })
})
