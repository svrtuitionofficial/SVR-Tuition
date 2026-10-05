/** S6 AI Answer Check: prompt and reply check (pure; the route does the I/O). */
import type { TutorImage, TutorTurn } from '@/lib/ai-tutor'
import { half, isObj, num, text, textList, type Checked } from './json'

export const ANSWER_CHECKS_PER_DAY = 15

export interface AnswerFeedback {
  estimatedMarks: number
  maxMarks: number
  verdict: string
  whatWasGood: string[]
  missingSteps: string[]
  mistakes: string[]
  tips: string[]
  modelAnswerOutline: string
  /** False when the photo could not be read; the lists then explain what to retake. */
  readable: boolean
}

export const ANSWER_FEEDBACK_SYSTEM = `You are an experienced Indian school examiner (CBSE and State board, classes 1 to 12) checking ONE student answer from a photo.
Mark it the way a board examiner would: step marks for correct method, key terms and units; deduct for missing steps, wrong working or missing units. Be encouraging but honest. Use simple English a student understands. Write formulas in plain text (x^2, sqrt(b^2 - 4ac)), no LaTeX.
If the answer photo is unreadable, blank or not a school answer, set "readable": false, give 0 marks and say what to retake in "tips".
JSON schema:
{"estimatedMarks": number (0 to maxMarks, half marks allowed), "maxMarks": number, "verdict": string (one short sentence), "whatWasGood": string[] (0-4), "missingSteps": string[] (0-5), "mistakes": string[] (0-5), "tips": string[] (1-4), "modelAnswerOutline": string (the ideal answer as 3-8 short numbered points), "readable": boolean}`

export interface AnswerRequest {
  subject: string
  chapter: string
  question: string
  maxMarks: number | null
  questionImage: TutorImage | null
  answerImages: TutorImage[]
}

/** Question + photos as user turns (one photo per turn: the provider chain carries one image per turn). */
export function buildAnswerTurns(r: AnswerRequest): TutorTurn[] {
  const header = [
    r.subject ? `Subject: ${r.subject}` : '',
    r.chapter ? `Chapter: ${r.chapter}` : '',
    r.question ? `Question:\n${r.question}` : 'The question is in the first photo.',
    r.maxMarks ? `Maximum marks: ${r.maxMarks}` : 'Maximum marks: not given, choose what a board paper would give this question (1 to 6).',
  ]
    .filter(Boolean)
    .join('\n')
  const turns: TutorTurn[] = []
  if (r.questionImage) turns.push({ role: 'user', text: 'Photo of the question.', image: r.questionImage })
  r.answerImages.forEach((image, i) =>
    turns.push({ role: 'user', text: `Photo ${i + 1} of ${r.answerImages.length} of the student's written answer.`, image })
  )
  turns.push({ role: 'user', text: `${header}\n\nCheck the student's answer in the photo${r.answerImages.length > 1 ? 's' : ''} and reply with the JSON.` })
  return turns
}

export function checkAnswerFeedback(raw: unknown, maxMarks: number | null): Checked<AnswerFeedback> {
  if (!isObj(raw)) return { ok: false, error: 'expected a JSON object' }
  const max = maxMarks ?? num(raw.maxMarks, 0.5, 100)
  if (!max) return { ok: false, error: '"maxMarks" must be a positive number' }
  const marks = num(raw.estimatedMarks, 0, max)
  if (marks == null) return { ok: false, error: '"estimatedMarks" must be a number' }
  const verdict = text(raw.verdict, 240)
  if (!verdict) return { ok: false, error: '"verdict" is required' }
  return {
    ok: true,
    value: {
      estimatedMarks: half(marks),
      maxMarks: max,
      verdict,
      whatWasGood: textList(raw.whatWasGood, 4, 300),
      missingSteps: textList(raw.missingSteps, 5, 300),
      mistakes: textList(raw.mistakes, 5, 300),
      tips: textList(raw.tips, 4, 300),
      modelAnswerOutline: text(raw.modelAnswerOutline, 2000),
      readable: raw.readable !== false,
    },
  }
}
