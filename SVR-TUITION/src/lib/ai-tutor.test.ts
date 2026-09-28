import { describe, expect, it } from 'vitest'
import {
  AI_MAX_IMAGE_BYTES,
  aiLimitError,
  buildTutorMessages,
  isStudentDoubtObject,
  istDayStartIso,
  parseAttachmentRef,
  sniffImageType,
  toTutorImage,
} from '@/lib/ai-tutor'

const JPEG = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3])
const PDF = new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x2d])

describe('aiLimitError', () => {
  it('caps 3 AI replies per doubt and 20 per student per day', () => {
    expect(aiLimitError(0, 0)).toBeNull()
    expect(aiLimitError(2, 19)).toBeNull()
    expect(aiLimitError(3, 0)).toMatch(/3 times per doubt/)
    expect(aiLimitError(0, 20)).toMatch(/today's 20/)
  })
})

describe('istDayStartIso', () => {
  it('returns the last IST midnight in UTC', () => {
    expect(istDayStartIso(new Date('2026-09-27T10:00:00Z'))).toBe('2026-09-26T18:30:00.000Z')
    // 20:00 UTC is already the next IST day.
    expect(istDayStartIso(new Date('2026-09-27T20:00:00Z'))).toBe('2026-09-27T18:30:00.000Z')
  })
})

describe('buildTutorMessages', () => {
  const doubt = { subject: 'Maths', chapter: 'Quadratics', question: 'How do I factorise x^2+5x+6?', attachment_name: 'q.jpg' }

  it('puts the photo on the doubt turn, labels tutors, maps AI replies to assistant turns', () => {
    const turns = buildTutorMessages(doubt, 's1', [
      { sender_id: null, text: 'Hint: find two numbers…', is_ai: true },
      { sender_id: 't1', text: 'Use splitting the middle term', is_ai: false },
      { sender_id: 's1', text: null, attachment_name: 'work.pdf', is_ai: false },
    ], { mediaType: 'image/jpeg', data: 'AAA' })
    expect(turns.map((t) => t.role)).toEqual(['user', 'assistant', 'user', 'user'])
    expect(turns[0].image).toEqual({ mediaType: 'image/jpeg', data: 'AAA' })
    expect(turns[0].text).toContain('Subject: Maths')
    expect(turns[0].text).not.toContain('cannot see')
    expect(turns[2].text).toBe('Tutor: Use splitting the middle term')
    expect(turns[3].text).toBe('(sent an attachment)')
  })

  it('always ends on a user turn and mentions an unreadable attachment', () => {
    const turns = buildTutorMessages(doubt, 's1', [{ sender_id: null, text: 'Answer', is_ai: true }], null)
    expect(turns[turns.length - 1].role).toBe('user')
    expect(turns[0].image).toBeUndefined()
    expect(turns[0].text).toContain('cannot see')
  })

  it('keeps personal data out: no file names, typed emails or +91 numbers, but maths numbers stay', () => {
    const turns = buildTutorMessages(
      { ...doubt, question: 'Mail ravi.k@gmail.com or call +91 98765 43210. Is 9876543210 divisible by 9?', attachment_name: 'Ravi Kumar.pdf' },
      's1',
      [{ sender_id: 't1', text: 'WhatsApp me on +919876543210', attachment_name: 'priya-notes.pdf', is_ai: false }],
    )
    const text = turns.map((t) => t.text).join('\n')
    expect(text).not.toMatch(/Ravi|ravi\.k@|98765 43210|\+919876543210|priya/)
    expect(text).toContain('Mail [email] or call [phone]. Is 9876543210 divisible by 9?')
    expect(text).toContain('Tutor: WhatsApp me on [phone]\n(sent an attachment)')
  })
})

describe('attachments', () => {
  it('parses secure file tokens, storage objects and Drive links', () => {
    const token = Buffer.from(JSON.stringify({ f: 'file-1', u: 's1', r: 'student', t: 'view', e: 1, s: 'x' })).toString('base64url')
    expect(parseAttachmentRef(`/api/files/view?token=${token}`)).toEqual({ kind: 'file', id: 'file-1' })
    expect(parseAttachmentRef('https://x.supabase.co/storage/v1/object/sign/chat-attachments/doubts/s1/1-a%20b.jpg?token=t')).toEqual({ kind: 'storage', bucket: 'chat-attachments', path: 'doubts/s1/1-a b.jpg' })
    expect(parseAttachmentRef('https://drive.google.com/file/d/abc_123/view')).toEqual({ kind: 'drive', id: 'abc_123' })
    expect(parseAttachmentRef('/api/files/view?token=garbage')).toBeNull()
    expect(parseAttachmentRef('https://evil.example/pic.jpg')).toBeNull()
    expect(parseAttachmentRef(null)).toBeNull()
  })

  it('only accepts the student own doubt folder', () => {
    expect(isStudentDoubtObject('chat-attachments', 'doubts/s1/1-a.jpg', 's1')).toBe(true)
    expect(isStudentDoubtObject('chat-attachments', 'doubts_s1/1-a.jpg', 's1')).toBe(true)
    expect(isStudentDoubtObject('chat-attachments', 'doubts/s2/1-a.jpg', 's1')).toBe(false)
    expect(isStudentDoubtObject('payment-proofs', 'doubts/s1/1-a.jpg', 's1')).toBe(false)
  })

  it('sniffs images, skips PDFs and oversize files', () => {
    expect(sniffImageType(JPEG)).toBe('image/jpeg')
    expect(sniffImageType(PDF)).toBeNull()
    expect(toTutorImage(JPEG)).toEqual({ mediaType: 'image/jpeg', data: Buffer.from(JPEG).toString('base64') })
    expect(toTutorImage(PDF)).toBeNull()
    const big = new Uint8Array(AI_MAX_IMAGE_BYTES + 1)
    big.set(JPEG)
    expect(toTutorImage(big)).toBeNull()
  })
})
