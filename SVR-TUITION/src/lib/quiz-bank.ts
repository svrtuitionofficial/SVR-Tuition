/**
 * Question bank = every question in the quizzes RLS lets this tutor read (no schema of its own).
 * Port of the pure helpers in the Flutter app's `lib/screens/tutor/components/question_bank_sheet.dart`.
 */
import type { ParsedQuestion } from '@/lib/quiz-parse'

export const QUIZ_LETTERS = ['A', 'B', 'C', 'D', 'E', 'F']

/** One past question tagged with its source quiz. */
export type BankQuestion = {
  key: string
  question: ParsedQuestion
  quizId: string
  quizTitle: string
  subject: string
  /** Lowercase + collapsed whitespace prompt: the identity used for dedupe against the draft and within the bank. */
  norm: string
  /** Precomputed once so a search keystroke is a plain substring scan. */
  haystack: string
}

/** Lowercase + collapsed whitespace. */
export function normalizeQuestion(s: string): string {
  return s.toLowerCase().replace(/\s+/g, ' ').trim()
}

function str(v: unknown): string | null {
  if (typeof v === 'string') return v
  if (typeof v === 'number') return String(v)
  if (v && typeof v === 'object') {
    const o = v as Record<string, unknown>
    const t = o.text ?? o.label ?? o.value
    return t === undefined || t === null ? null : String(t)
  }
  return null
}

/**
 * One stored question JSON (`{prompt, options, correctIndex, points, explanation?}`) → ParsedQuestion, or null when
 * malformed. Blank options are dropped (correctIndex remapped, like the builder's save payload); >6 options or a
 * missing/blank answer are skipped since the editor can't represent them.
 */
export function parseBankQuestion(raw: unknown): ParsedQuestion | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null
  const r = raw as Record<string, unknown>
  const prompt = (str(r.prompt) ?? str(r.question) ?? '').trim()
  const opts = r.options
  if (!prompt || !Array.isArray(opts)) return null
  const ci = r.correctIndex ?? r.correct_index
  const correct = typeof ci === 'number' ? Math.trunc(ci) : typeof ci === 'string' ? (Number.isNaN(parseInt(ci, 10)) ? -1 : parseInt(ci, 10)) : -1
  const kept: string[] = []
  let mapped = -1
  for (let i = 0; i < opts.length; i++) {
    const o = (str(opts[i]) ?? '').trim()
    if (!o) continue
    if (i === correct) mapped = kept.length
    kept.push(o)
  }
  if (kept.length < 2 || kept.length > QUIZ_LETTERS.length || mapped < 0) return null
  const p = typeof r.points === 'number' ? Math.trunc(r.points) : 1
  const expl = str(r.explanation)?.trim()
  return { prompt, options: kept, correctIndex: mapped, points: p < 1 ? 1 : p, ...(expl ? { explanation: expl } : {}) }
}

export type BankQuizRow = {
  id?: string | null
  title?: string | null
  questions?: unknown
  subject?: string | null
  batch?: { subject?: string | null } | { subject?: string | null }[] | null
}

/** Quiz rows (newest first) → flat, deduped bank. The first (newest) copy of a repeated question wins. */
export function flattenQuizBank(quizzes: BankQuizRow[]): BankQuestion[] {
  const seen = new Set<string>()
  const out: BankQuestion[] = []
  for (const quiz of quizzes) {
    const id = String(quiz.id ?? '')
    let qs: unknown = quiz.questions
    if (typeof qs === 'string') {
      try {
        qs = JSON.parse(qs)
      } catch {
        continue
      }
    }
    if (!Array.isArray(qs)) continue
    const batch = Array.isArray(quiz.batch) ? quiz.batch[0] : quiz.batch
    const subject = ((batch && str(batch.subject)) || str(quiz.subject) || '').trim()
    const title = (str(quiz.title) ?? '').trim()
    for (let i = 0; i < qs.length; i++) {
      const q = parseBankQuestion(qs[i])
      if (!q) continue
      const norm = normalizeQuestion(q.prompt)
      if (seen.has(norm)) continue
      seen.add(norm)
      const quizTitle = title || 'Untitled test'
      out.push({
        key: `${id}#${i}`,
        question: q,
        quizId: id,
        quizTitle,
        subject,
        norm,
        haystack: [norm, ...q.options.map((o) => o.toLowerCase()), quizTitle.toLowerCase()].join('\n'),
      })
    }
  }
  return out
}

/** Search (prompt / options / quiz title), subject + source-quiz filters, minus anything already in the draft. */
export function filterBank(
  bank: BankQuestion[],
  opts: { query?: string; subject?: string | null; quizId?: string | null; exclude?: ReadonlySet<string> } = {}
): BankQuestion[] {
  const q = normalizeQuestion(opts.query ?? '')
  const exclude = opts.exclude ?? new Set<string>()
  return bank.filter(
    (b) =>
      !exclude.has(b.norm) &&
      (!opts.subject || b.subject === opts.subject) &&
      (!opts.quizId || b.quizId === opts.quizId) &&
      (!q || b.haystack.includes(q))
  )
}

/** [n] distinct questions in random order (all of them when the pool is smaller). Pass a seeded [rng] for tests. */
export function pickRandom<T>(pool: T[], n: number, rng: () => number = Math.random): T[] {
  const a = [...pool]
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(rng() * (i + 1))
    ;[a[i], a[j]] = [a[j], a[i]]
  }
  return a.slice(0, n)
}
