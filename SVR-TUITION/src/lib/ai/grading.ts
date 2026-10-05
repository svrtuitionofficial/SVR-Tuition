/** T2 AI-assisted grading: prompt and reply check (pure; the route does the I/O). */
import type { TutorImage, TutorTurn } from '@/lib/ai-tutor'
import { half, isObj, num, text, textList, type Checked } from './json'

export const GRADES_PER_DAY = 120
export const MAX_SCRIPT_PHOTOS = 6

export interface GradedQuestion {
  label: string
  awarded: number
  max: number
  reason: string
}
export interface GradingResult {
  questions: GradedQuestion[]
  /** Sum of `awarded` (recomputed, never the model's own sum). */
  total: number
  maxTotal: number
  confidence: 'low' | 'medium' | 'high'
  /** One or two sentences of feedback, used as the default marks remark. */
  summary: string
  unreadable: string[]
}

export const GRADING_SYSTEM = `You are an experienced Indian school examiner (CBSE and State board) helping a tutor mark a student's handwritten answer script from photos.
Mark question by question. Follow the tutor's marking scheme exactly when one is given; otherwise mark the way a board examiner would (step marks for method, key points, units and diagrams). Never invent questions that are not in the photos. If a part is unreadable, give it 0, list it in "unreadable" and lower the confidence. The tutor reviews every mark.
JSON schema:
{"questions": [{"label": string (e.g. "Q1", "Q2(b)"), "awarded": number (half marks allowed), "max": number, "reason": string (one short line)}], "confidence": "low"|"medium"|"high", "summary": string (1-2 encouraging sentences of feedback for the student, no marks), "unreadable": string[]}`

export function buildGradingTurns(input: { examName: string; maxMarks: number; scheme: string; images: TutorImage[] }): TutorTurn[] {
  const turns: TutorTurn[] = input.images.map((image, i) => ({ role: 'user', text: `Answer script page ${i + 1} of ${input.images.length}.`, image }))
  turns.push({
    role: 'user',
    text: [
      `Exam: ${input.examName}. Maximum marks for the whole paper: ${input.maxMarks}.`,
      input.scheme ? `Marking scheme / answer key from the tutor:\n${input.scheme}` : 'No marking scheme was given: infer the questions and their marks from the script.',
      'Mark every answered question and reply with the JSON.',
    ].join('\n\n'),
  })
  return turns
}

export function checkGrading(raw: unknown, maxMarks: number): Checked<GradingResult> {
  if (!isObj(raw) || !Array.isArray(raw.questions)) return { ok: false, error: 'expected {"questions": [...]}' }
  const questions: GradedQuestion[] = []
  for (const q of raw.questions.slice(0, 80)) {
    if (!isObj(q)) continue
    const max = num(q.max, 0, maxMarks)
    const awarded = num(q.awarded, 0, max ?? maxMarks)
    if (max == null || awarded == null) continue
    questions.push({ label: text(q.label, 30) || `Q${questions.length + 1}`, awarded: half(awarded), max, reason: text(q.reason, 300) })
  }
  if (!questions.length) return { ok: false, error: 'no question had numeric "awarded" and "max"' }
  const confidence = raw.confidence === 'high' || raw.confidence === 'low' ? raw.confidence : 'medium'
  const total = Math.min(maxMarks, half(questions.reduce((s, q) => s + q.awarded, 0)))
  return { ok: true, value: { questions, total, maxTotal: maxMarks, confidence, summary: text(raw.summary, 400), unreadable: textList(raw.unreadable, 10, 120) } }
}
