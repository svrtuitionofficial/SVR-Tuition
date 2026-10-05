/** T1 AI Paper Generator: request validation, prompts and reply checks (pure; the route does the I/O). */
import type { TutorTurn } from '@/lib/ai-tutor'
import { cleanText } from '@/lib/sanitize'
import { isObj, num, text, textList, type Checked } from './json'

export const PAPERS_PER_DAY = 20
export const QUESTION_TYPES = ['mcq', 'short', 'long', 'case'] as const
export type QuestionType = (typeof QUESTION_TYPES)[number]
const TYPE_LABEL: Record<QuestionType, string> = { mcq: 'Multiple choice (4 options, one correct)', short: 'Short answer', long: 'Long answer', case: 'Case-based / source-based' }
const DIFFICULTIES = ['easy', 'medium', 'hard'] as const
type Difficulty = (typeof DIFFICULTIES)[number]

export interface PaperQuestion {
  type: QuestionType
  q: string
  /** Tamil version of the question when the paper is bilingual. */
  qTa?: string
  marks: number
  options?: string[]
  answerIndex?: number
  answer: string
  scheme: string[]
  difficulty: Difficulty
  topic: string
}
export interface PaperSection {
  title: string
  type: QuestionType
  questions: PaperQuestion[]
}
export interface Paper {
  title: string
  instructions: string[]
  sections: PaperSection[]
}

export interface PaperSpec {
  subject: string
  classLevel: string
  board: string
  chapters: string[]
  minutes: number
  mix: Array<{ type: QuestionType; count: number; marks: number }>
  difficulty: { easy: number; medium: number; hard: number }
  tamil: boolean
  notes: string
}

const isType = (v: unknown): v is QuestionType => QUESTION_TYPES.includes(v as QuestionType)
const isDifficulty = (v: unknown): v is Difficulty => DIFFICULTIES.includes(v as Difficulty)

/** The tutor's request, validated (error message for the app on failure). */
export function readPaperSpec(body: Record<string, unknown>): Checked<PaperSpec> {
  const subject = cleanText(body.subject, 80)
  if (!subject) return { ok: false, error: 'Choose the subject' }
  const chapters = textList(body.chapters, 15, 120)
  if (!chapters.length) return { ok: false, error: 'Add at least one chapter or topic' }
  const mixRaw = Array.isArray(body.mix) ? body.mix : []
  const mix: PaperSpec['mix'] = []
  for (const m of mixRaw) {
    if (!isObj(m) || !isType(m.type) || mix.some((x) => x.type === m.type)) continue
    const count = Math.round(num(m.count, 0, 40) ?? 0)
    const marks = num(m.marks, 0.5, 20)
    if (count > 0 && marks) mix.push({ type: m.type, count, marks })
  }
  if (!mix.length) return { ok: false, error: 'Add at least one question type' }
  if (mix.reduce((s, m) => s + m.count, 0) > 60) return { ok: false, error: 'At most 60 questions per paper' }
  const d = isObj(body.difficulty) ? body.difficulty : {}
  const easy = num(d.easy, 0, 100) ?? 30
  const medium = num(d.medium, 0, 100) ?? 50
  const hard = num(d.hard, 0, 100) ?? 20
  const sum = easy + medium + hard || 1
  return {
    ok: true,
    value: {
      subject,
      classLevel: cleanText(body.classLevel, 60) || 'Class 10',
      board: cleanText(body.board, 40) || 'CBSE',
      chapters,
      minutes: Math.round(num(body.minutes, 10, 240) ?? 60),
      mix,
      difficulty: { easy: Math.round((easy / sum) * 100), medium: Math.round((medium / sum) * 100), hard: Math.round((hard / sum) * 100) },
      tamil: body.tamil === true,
      notes: cleanText(body.notes, 400, true),
    },
  }
}

export const specTotal = (spec: Pick<PaperSpec, 'mix'>) => spec.mix.reduce((s, m) => s + m.count * m.marks, 0)

const QUESTION_SCHEMA = `{"type": "mcq"|"short"|"long"|"case", "q": string, "qTa": string (Tamil translation, only when asked), "marks": number, "options": string[4] (mcq only), "answerIndex": 0-3 (mcq only), "answer": string (model answer / correct option text), "scheme": string[] (marking scheme: one point per mark step), "difficulty": "easy"|"medium"|"hard", "topic": string}`

export const PAPER_SYSTEM = `You set question papers for Indian schools (CBSE and State boards, classes 1 to 12) at an Indian tuition centre.
Write original, syllabus-accurate questions in NCERT / state-board style, at the requested class level. Every question must be answerable from the listed chapters. Plain text only (x^2, sqrt(x), no LaTeX, no markdown). Case-based questions: a short passage or data followed by sub-parts (a), (b), (c) inside "q".
JSON schema:
{"title": string, "instructions": string[] (3-6 general instructions), "sections": [{"title": string (e.g. "Section A - Multiple Choice"), "type": "mcq"|"short"|"long"|"case", "questions": [${QUESTION_SCHEMA}]}]}`

export function buildPaperTurns(spec: PaperSpec): TutorTurn[] {
  const lines = [
    `Board: ${spec.board}. Class: ${spec.classLevel}. Subject: ${spec.subject}.`,
    `Chapters / topics: ${spec.chapters.join('; ')}.`,
    `Time: ${spec.minutes} minutes. Total marks: ${specTotal(spec)}.`,
    'Sections, in this order (exact counts and marks):',
    ...spec.mix.map((m, i) => `${String.fromCharCode(65 + i)}. ${TYPE_LABEL[m.type]} ("${m.type}"): ${m.count} question${m.count === 1 ? '' : 's'} of ${m.marks} mark${m.marks === 1 ? '' : 's'} each`),
    `Difficulty mix: about ${spec.difficulty.easy}% easy, ${spec.difficulty.medium}% medium, ${spec.difficulty.hard}% hard.`,
    'Spread the questions across all the chapters. Every question needs its answer and a marking scheme.',
    spec.tamil ? 'Bilingual paper: also give every question in Tamil in "qTa".' : 'English only: leave out "qTa".',
    spec.notes ? `Tutor's notes: ${spec.notes}` : '',
  ]
  return [{ role: 'user', text: lines.filter(Boolean).join('\n') }]
}

/** One question, normalised; null when unusable. [type]/[marks] force the requested shape. */
export function checkQuestion(raw: unknown, type: QuestionType, marks: number, tamil: boolean): PaperQuestion | null {
  if (!isObj(raw)) return null
  const q = text(raw.q, 3000)
  if (!q) return null
  const out: PaperQuestion = {
    type,
    q,
    marks,
    answer: text(raw.answer, 3000),
    scheme: textList(raw.scheme, 12, 300),
    difficulty: isDifficulty(raw.difficulty) ? raw.difficulty : 'medium',
    topic: text(raw.topic, 120),
  }
  const qTa = tamil ? text(raw.qTa, 3000) : ''
  if (qTa) out.qTa = qTa
  if (type === 'mcq') {
    const options = textList(raw.options, 4, 300)
    const idx = num(raw.answerIndex, 0, 3)
    if (options.length !== 4 || idx == null || !Number.isInteger(idx)) return null
    out.options = options
    out.answerIndex = idx
    if (!out.answer) out.answer = options[idx]
  }
  if (!out.answer) return null
  return out
}

/** The whole paper, with each section's marks forced to the request and extra questions dropped. */
export function checkPaper(raw: unknown, spec: PaperSpec): Checked<Paper> {
  if (!isObj(raw) || !Array.isArray(raw.sections)) return { ok: false, error: 'expected {"title", "instructions", "sections": [...]}' }
  const sections: PaperSection[] = []
  const rawSections = raw.sections.filter(isObj)
  for (const want of spec.mix) {
    const src = rawSections.find((s) => s.type === want.type) ?? rawSections[spec.mix.indexOf(want)]
    if (!src || !Array.isArray(src.questions)) return { ok: false, error: `section "${want.type}" is missing` }
    const questions = src.questions.map((q) => checkQuestion(q, want.type, want.marks, spec.tamil)).filter((q): q is PaperQuestion => q !== null)
    const missing = want.count - questions.length
    if (missing > Math.max(1, Math.floor(want.count / 4))) {
      return { ok: false, error: `section "${want.type}" needs ${want.count} complete questions (with answer${want.type === 'mcq' ? ', 4 options and answerIndex' : ''}), got ${questions.length}` }
    }
    sections.push({ title: text(src.title, 120) || TYPE_LABEL[want.type], type: want.type, questions: questions.slice(0, want.count) })
  }
  return {
    ok: true,
    value: {
      title: text(raw.title, 160) || `${spec.subject} - ${spec.classLevel}`,
      instructions: textList(raw.instructions, 8, 300),
      sections,
    },
  }
}

export interface OneQuestionSpec {
  subject: string
  classLevel: string
  board: string
  chapters: string[]
  type: QuestionType
  marks: number
  difficulty: Difficulty
  tamil: boolean
  avoid: string[]
}

export function readOneQuestionSpec(body: Record<string, unknown>): Checked<OneQuestionSpec> {
  const subject = cleanText(body.subject, 80)
  const chapters = textList(body.chapters, 15, 120)
  const marks = num(body.marks, 0.5, 20)
  if (!subject || !chapters.length || !isType(body.type) || !marks) return { ok: false, error: 'Missing subject, chapters, type or marks' }
  return {
    ok: true,
    value: {
      subject,
      classLevel: cleanText(body.classLevel, 60) || 'Class 10',
      board: cleanText(body.board, 40) || 'CBSE',
      chapters,
      type: body.type,
      marks,
      difficulty: isDifficulty(body.difficulty) ? body.difficulty : 'medium',
      tamil: body.tamil === true,
      avoid: textList(body.avoid, 60, 200),
    },
  }
}

export const ONE_QUESTION_SYSTEM = `You set exam questions for Indian schools (CBSE and State boards). Write ONE new original question in NCERT / state-board style. Plain text only, no LaTeX.
JSON schema: ${QUESTION_SCHEMA}`

export function buildOneQuestionTurns(s: OneQuestionSpec): TutorTurn[] {
  return [
    {
      role: 'user',
      text: [
        `Board: ${s.board}. Class: ${s.classLevel}. Subject: ${s.subject}. Chapters: ${s.chapters.join('; ')}.`,
        `Type: ${TYPE_LABEL[s.type]} ("${s.type}"), ${s.marks} marks, ${s.difficulty}.`,
        s.tamil ? 'Also give the question in Tamil in "qTa".' : '',
        s.avoid.length ? `It must be different from these existing questions:\n- ${s.avoid.join('\n- ')}` : '',
      ]
        .filter(Boolean)
        .join('\n'),
    },
  ]
}
