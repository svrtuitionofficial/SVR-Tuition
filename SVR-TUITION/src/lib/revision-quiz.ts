/**
 * Weekly revision quiz — pure selection logic (no I/O). The DB orchestration lives in
 * src/app/api/revision-quizzes/generate.ts. Schedules are in IST (UTC+5:30, no DST).
 *
 * Quiz questions are MCQ: { prompt, options: string[], correctIndex, points?, explanation? }.
 * quiz_submissions.answers is an array of chosen option indexes (null = skipped), graded server-side by
 * comparing `answers[i]` and `correctIndex` as text — mirrored here with String().
 */

import { createHash } from 'node:crypto'

const IST_OFFSET_MS = 330 * 60_000
const DAY_MS = 86_400_000
export const REVISION_TITLE_PREFIX = 'Weekly Revision · '
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']

export interface RevisionSchedule {
  batch_id: string
  weekday: number // 0 = Sunday
  time_ist: string // HH:MM
  duration_minutes: number
  question_count: number
  enabled: boolean
  updated_by: string | null
  updated_at: string
}

export interface QuizQuestion {
  prompt: string
  options: string[]
  correctIndex: number
  points?: number
  explanation?: string
}

export interface SourceQuiz {
  id: string
  questions: unknown
  student_ids: string[] | null
  created_at: string
}

export interface SourceSubmission {
  quiz_id: string
  student_id: string
  answers: unknown
  submitted_at: string | null
}

function parseTime(timeIst: string): [number, number] | null {
  const m = /^([01]\d|2[0-3]):([0-5]\d)$/.exec((timeIst || '').trim())
  return m ? [Number(m[1]), Number(m[2])] : null
}

/** Latest scheduled run at or before `now` (always within the last 7 days). */
export function latestRun(weekday: number, timeIst: string, now: Date): Date | null {
  const t = parseTime(timeIst)
  if (!t || !Number.isInteger(weekday) || weekday < 0 || weekday > 6) return null
  const ist = new Date(now.getTime() + IST_OFFSET_MS) // read IST wall clock through getUTC*
  const back = (ist.getUTCDay() - weekday + 7) % 7
  let run = Date.UTC(ist.getUTCFullYear(), ist.getUTCMonth(), ist.getUTCDate() - back, t[0], t[1]) - IST_OFFSET_MS
  if (run > now.getTime()) run -= 7 * DAY_MS
  return new Date(run)
}

/** The run to generate now, or null: disabled, malformed, or the latest slot predates the last save. */
export function dueRun(s: Pick<RevisionSchedule, 'weekday' | 'time_ist' | 'enabled' | 'updated_at'>, now: Date): Date | null {
  if (!s.enabled) return null
  const run = latestRun(s.weekday, s.time_ist, now)
  if (!run) return null
  const saved = Date.parse(s.updated_at)
  return Number.isFinite(saved) && run.getTime() < saved ? null : run
}

/** YYYY-MM-DD of an instant in IST. */
export function istDate(d: Date): string {
  return new Date(d.getTime() + IST_OFFSET_MS).toISOString().slice(0, 10)
}

/** Monday (IST) of the week containing `run` — the per-student duplicate key. */
export function weekStartIST(run: Date): string {
  const ist = new Date(run.getTime() + IST_OFFSET_MS)
  const back = (ist.getUTCDay() + 6) % 7
  return new Date(Date.UTC(ist.getUTCFullYear(), ist.getUTCMonth(), ist.getUTCDate() - back)).toISOString().slice(0, 10)
}

/** "Weekly Revision · 27 Sep" */
export function revisionTitle(run: Date): string {
  const [, m, d] = istDate(run).split('-').map(Number)
  return `${REVISION_TITLE_PREFIX}${d} ${MONTHS[m - 1]}`
}

/**
 * One shared exam row per batch-week (instead of the quiz trigger's one-exam-per-quiz), with a deterministic id so
 * concurrent generators all land on the same row: insert-if-missing on the primary key is race-free.
 */
export function weeklyExamId(batchId: string, weekStart: string): string {
  const h = createHash('sha256').update(`revision-quiz:${batchId}:${weekStart}`).digest('hex')
  const variant = ((parseInt(h[16], 16) & 0x3) | 0x8).toString(16)
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-5${h.slice(13, 16)}-${variant}${h.slice(17, 20)}-${h.slice(20, 32)}`
}

/** Quizzes from the 7 days before the run; if the batch had none, the 30 days before it. */
export function windowQuizzes<T extends Pick<SourceQuiz, 'created_at'>>(quizzes: T[], run: Date): T[] {
  const within = (days: number) =>
    quizzes.filter(q => {
      const t = Date.parse(q.created_at)
      return t < run.getTime() && t >= run.getTime() - days * DAY_MS
    })
  const week = within(7)
  return week.length ? week : within(30)
}

export function validQuestion(q: unknown): q is QuizQuestion {
  if (!q || typeof q !== 'object') return false
  const x = q as Partial<QuizQuestion>
  return (
    typeof x.prompt === 'string' &&
    x.prompt.trim().length > 0 &&
    Array.isArray(x.options) &&
    x.options.length >= 2 &&
    x.options.every(o => typeof o === 'string') &&
    Number.isInteger(x.correctIndex) &&
    (x.correctIndex as number) >= 0 &&
    (x.correctIndex as number) < x.options.length
  )
}

/** Wrong or skipped, graded exactly like student_quiz_submit (text compare). No submitted attempt = all missed. */
export function isMissed(q: QuizQuestion, index: number, sub: SourceSubmission | undefined): boolean {
  if (!sub || !sub.submitted_at) return true
  const answers = Array.isArray(sub.answers) ? sub.answers : []
  const a = answers[index]
  return a === null || a === undefined || String(a) !== String(q.correctIndex)
}

function shuffle<T>(items: T[], rand: () => number): T[] {
  const a = [...items]
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(rand() * (i + 1))
    ;[a[i], a[j]] = [a[j], a[i]]
  }
  return a
}

const keyOf = (q: QuizQuestion) =>
  [q.prompt, ...q.options].map(s => s.toLowerCase().replace(/\s+/g, ' ').trim()).join('\u0001')

/**
 * The student's personal set: their missed questions first (random subset when more than `count`), topped up with
 * random questions they got right; only from quizzes assigned to them; duplicate prompts collapsed.
 * Every question is worth 1 point so the shared weekly exam's total is simply the question count.
 */
export function pickRevisionQuestions(
  quizzes: SourceQuiz[],
  submissions: SourceSubmission[],
  studentId: string,
  count: number,
  rand: () => number = Math.random
): QuizQuestion[] {
  const subs = new Map(submissions.filter(s => s.student_id === studentId).map(s => [s.quiz_id, s]))
  const missed: QuizQuestion[] = []
  const rest: QuizQuestion[] = []
  for (const quiz of quizzes) {
    if (quiz.student_ids && !quiz.student_ids.includes(studentId)) continue
    const list: unknown[] = Array.isArray(quiz.questions) ? quiz.questions : []
    list.forEach((q, i) => {
      if (validQuestion(q)) (isMissed(q, i, subs.get(quiz.id)) ? missed : rest).push(q)
    })
  }
  const seen = new Set<string>()
  const unique = (qs: QuizQuestion[]) =>
    qs.filter(q => {
      const k = keyOf(q)
      if (seen.has(k)) return false
      seen.add(k)
      return true
    })
  const m = unique(shuffle(missed, rand))
  const r = unique(shuffle(rest, rand))
  const picked = [...m, ...r].slice(0, Math.max(0, Math.floor(count)))
  return shuffle(picked, rand).map(q => ({
    prompt: q.prompt,
    options: q.options,
    correctIndex: q.correctIndex,
    points: 1,
    ...(typeof q.explanation === 'string' && q.explanation.trim() ? { explanation: q.explanation } : {}),
  }))
}
