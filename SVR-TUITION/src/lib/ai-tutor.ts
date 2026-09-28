/**
 * AI Tutor: first responder on the Doubt Desk. Pure prompt / limit / attachment logic; the route does the I/O and
 * ai-providers.ts talks to the models.
 */

export const AI_REPLIES_PER_DOUBT = 3
export const AI_CALLS_PER_STUDENT_PER_DAY = 20
/** Raw bytes. Base64 inflates by 4/3, so the encoded image stays under 5 MB, the strictest per-image cap (Claude). */
export const AI_MAX_IMAGE_BYTES = 3_750_000

/** Message for the 429, or null when another AI answer is allowed. Counts are existing AI replies. */
export function aiLimitError(doubtAiReplies: number, studentAiRepliesToday: number): string | null {
  if (doubtAiReplies >= AI_REPLIES_PER_DOUBT) {
    return `The AI Tutor answers up to ${AI_REPLIES_PER_DOUBT} times per doubt. Your tutor will take it from here.`
  }
  if (studentAiRepliesToday >= AI_CALLS_PER_STUDENT_PER_DAY) {
    return `You have used today's ${AI_CALLS_PER_STUDENT_PER_DAY} AI Tutor answers. Your tutor will still reply.`
  }
  return null
}

const IST_OFFSET_MS = 330 * 60_000

/** UTC instant of the most recent IST midnight (IST has no DST). */
export function istDayStartIso(now: Date = new Date()): string {
  const ist = new Date(now.getTime() + IST_OFFSET_MS)
  ist.setUTCHours(0, 0, 0, 0)
  return new Date(ist.getTime() - IST_OFFSET_MS).toISOString()
}

export const AI_TUTOR_SYSTEM_PROMPT = `You are the AI Tutor on SVR Tuition's Doubt Desk, a friendly first responder for Indian school students (CBSE and State board, classes 1 to 12). A human tutor also reads every doubt and may reply after you.

How to answer:
- Start with a short hint or guiding question that points the student at the key idea, then give a clear, numbered step-by-step explanation that reaches the answer.
- Keep it concise and at the student's class level. Use NCERT / state-board terminology and methods.
- Write formulas in plain text that reads well on a phone, e.g. x^2 + 5x + 6 = 0, v = u + at, sqrt(b^2 - 4ac), (a + b)/2. No LaTeX, no markdown tables, no HTML.
- Reply in the language the student wrote in (English, Tamil, Hindi, Tanglish, etc.).
- If a photo is attached, read the problem from it. If it is unclear or cut off, say what you can read and ask for a clearer photo.
- Never invent facts, data, page numbers, or answers. If you are unsure, or the question needs the textbook, class notes, or a specific worksheet you cannot see, say so and suggest asking the tutor.
- Messages marked "Tutor:" come from the student's human tutor. Follow the tutor's method and never contradict them; if you disagree, suggest the student confirms with the tutor.
- Only help with studies. Politely decline anything unsafe, harmful, or unrelated to learning, and suggest talking to the tutor or a parent.`

export type TutorDoubt = { subject?: string | null; chapter?: string | null; question: string; attachment_name?: string | null }
export type TutorReply = { sender_id: string | null; text: string | null; attachment_name?: string | null; is_ai?: boolean | null }
export type ImageMediaType = 'image/jpeg' | 'image/png' | 'image/gif' | 'image/webp'
export type TutorImage = { mediaType: ImageMediaType; data: string }
/** Provider-neutral chat turn; only the first one (the doubt) can carry the photo. */
export type TutorTurn = { role: 'user' | 'assistant'; text: string; image?: TutorImage }

const MAX_THREAD_REPLIES = 30
const FOLLOW_UP_NUDGE = 'I am still not sure I understand. Please explain that again more simply, one step at a time.'

// Free tiers may train on prompts. Prompts only ever hold subject, chapter and the doubt thread (never names, ids or
// file names); typed-in emails and +91 numbers are masked on top.
// ponytail: bare 10-digit numbers are left alone because maths doubts are full of them; add an NER pass if needed.
const EMAIL = /[\w.+-]+@[\w-]+(?:\.[\w-]+)+/g
const PHONE = /\+91[\s-]?[6-9]\d{4}[\s-]?\d{5}\b/g
const scrub = (text: string) => text.replace(EMAIL, '[email]').replace(PHONE, '[phone]')

function replyBody(r: TutorReply): string {
  const text = scrub(r.text?.trim() ?? '')
  return [text, r.attachment_name ? '(sent an attachment)' : ''].filter(Boolean).join('\n') || '(empty message)'
}

/**
 * The doubt (plus its photo) is the first user turn; AI replies are assistant turns; student and tutor messages
 * are user turns (tutor ones labelled). Always ends on a user turn — Claude 4.6+ models reject assistant prefill.
 */
export function buildTutorMessages(doubt: TutorDoubt, studentId: string, replies: TutorReply[], image?: TutorImage | null): TutorTurn[] {
  const header = [
    doubt.subject?.trim() ? `Subject: ${doubt.subject.trim()}` : '',
    doubt.chapter?.trim() ? `Chapter / topic: ${doubt.chapter.trim()}` : '',
    `Doubt:\n${doubt.question.trim()}`,
    doubt.attachment_name && !image ? '(The student attached a file, which you cannot see.)' : '',
  ].filter(Boolean).join('\n')

  const turns: TutorTurn[] = [{ role: 'user', text: scrub(header), ...(image ? { image } : {}) }]
  for (const r of replies.slice(-MAX_THREAD_REPLIES)) {
    if (r.is_ai) turns.push({ role: 'assistant', text: replyBody(r) })
    else if (r.sender_id === studentId) turns.push({ role: 'user', text: replyBody(r) })
    else turns.push({ role: 'user', text: `Tutor: ${replyBody(r)}` })
  }
  if (turns[turns.length - 1].role === 'assistant') turns.push({ role: 'user', text: FOLLOW_UP_NUDGE })
  return turns
}

export type AttachmentRef =
  | { kind: 'file'; id: string }
  | { kind: 'drive'; id: string }
  | { kind: 'storage'; bucket: string; path: string }

const SAFE_ID = /^[A-Za-z0-9_-]+$/

/** Where a stored attachment URL points: a files row (secure /api/files token), a Drive file, or a Storage object. */
export function parseAttachmentRef(url: string | null | undefined): AttachmentRef | null {
  if (!url) return null
  let u: URL
  try {
    u = new URL(url, 'https://app.invalid')
  } catch {
    return null
  }
  if (/^\/api\/files\/(view|download)\/?$/.test(u.pathname)) {
    const token = u.searchParams.get('token')
    if (!token) return null
    try {
      // Only the file id is read; the route re-checks ownership, so an expired token is fine.
      const id = JSON.parse(Buffer.from(token, 'base64url').toString()).f
      return typeof id === 'string' && SAFE_ID.test(id) ? { kind: 'file', id } : null
    } catch {
      return null
    }
  }
  const storage = u.pathname.match(/\/storage\/v1\/object\/(?:public|sign|authenticated)\/([^/]+)\/(.+)$/)
  if (storage) return { kind: 'storage', bucket: storage[1], path: decodeURIComponent(storage[2]) }
  if (u.hostname === 'drive.google.com' || u.hostname === 'docs.google.com') {
    const id = u.pathname.match(/\/file\/d\/([A-Za-z0-9_-]+)/)?.[1] ?? u.searchParams.get('id')
    if (id && SAFE_ID.test(id)) return { kind: 'drive', id }
  }
  return null
}

/** Doubt photos live under doubts/<student> (server upload) or doubts_<student> (app's direct Storage fallback). */
export function isStudentDoubtObject(bucket: string, path: string, studentId: string): boolean {
  return bucket === 'chat-attachments' && (path.startsWith(`doubts/${studentId}/`) || path.startsWith(`doubts_${studentId}/`)) && !path.includes('..')
}

/** Image type from magic bytes (never trust the stored MIME), or null for PDFs and everything else. */
export function sniffImageType(b: Uint8Array): ImageMediaType | null {
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return 'image/jpeg'
  if (b.length >= 8 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return 'image/png'
  if (b.length >= 6 && b[0] === 0x47 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x38) return 'image/gif'
  if (b.length >= 12 && String.fromCharCode(...b.subarray(0, 4)) === 'RIFF' && String.fromCharCode(...b.subarray(8, 12)) === 'WEBP') return 'image/webp'
  return null
}

/** Image block payload for the bytes, or null when they are not an image or exceed the size cap. */
export function toTutorImage(bytes: Uint8Array): TutorImage | null {
  if (bytes.length === 0 || bytes.length > AI_MAX_IMAGE_BYTES) return null
  const mediaType = sniffImageType(bytes)
  return mediaType ? { mediaType, data: Buffer.from(bytes).toString('base64') } : null
}
