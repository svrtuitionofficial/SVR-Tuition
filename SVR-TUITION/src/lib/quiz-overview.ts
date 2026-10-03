/**
 * Tutor quiz overview maths — port of the status / summary helpers in the Flutter app's
 * `lib/screens/tutor/quiz_builder_screen.dart` (RPC `tutor_quiz_overview`, migration 20260914_quiz_assign_timer.sql).
 */

/** One row of the `tutor_quiz_overview` RPC. */
export type TutorQuizOverviewRow = {
  quiz_id: string
  student_id: string
  student_name: string
  started_at: string | null
  submitted_at: string | null
  score: number | null
  timed_out: boolean
}

export type PublishedQuiz = {
  id: string
  title: string
  batch_id: string
  max_score: number
  created_at: string
  duration_minutes: number
  student_ids: string[] | null
  /** Who created it: RLS only lets the owner delete, so a co-tutor must not be offered the button. */
  created_by?: string | null
}

export type AttemptStatus = 'done' | 'timed_out' | 'expired' | 'in_progress' | 'pending'

export const ATTEMPT_STATUS_LABEL: Record<AttemptStatus, string> = {
  done: 'Submitted',
  timed_out: 'Time ended',
  expired: 'Time ended',
  in_progress: 'In progress',
  pending: 'Not attempted',
}

export function ms(iso: string | null | undefined): number {
  if (!iso) return 0
  const t = new Date(iso).getTime()
  return Number.isNaN(t) ? 0 : t
}

export function attemptStatus(r: TutorQuizOverviewRow, q: Pick<PublishedQuiz, 'duration_minutes'>, now: number): AttemptStatus {
  if (r.submitted_at) return r.timed_out ? 'timed_out' : 'done'
  if (r.started_at) return ms(r.started_at) + q.duration_minutes * 60000 < now ? 'expired' : 'in_progress'
  return 'pending'
}

export type QuizSummary = { total: number; done: number; timedOut: number; inProgress: number; pending: number; avg: number | null }

export function summarizeQuiz(rows: TutorQuizOverviewRow[], q: Pick<PublishedQuiz, 'duration_minutes' | 'max_score'>, now: number): QuizSummary {
  const st = rows.map((r) => attemptStatus(r, q, now))
  const done = rows.filter((r) => r.submitted_at)
  const avg = done.length && q.max_score ? Math.round((done.reduce((s, r) => s + (r.score || 0), 0) / done.length / q.max_score) * 100) : null
  return {
    total: rows.length,
    done: done.length,
    timedOut: st.filter((s) => s === 'timed_out' || s === 'expired').length,
    inProgress: st.filter((s) => s === 'in_progress').length,
    pending: st.filter((s) => s === 'pending').length,
    avg,
  }
}

/** Minutes left on an in-progress attempt (never negative). */
export function minutesLeft(startedAt: string | null, durationMinutes: number, now: number): number {
  return Math.max(0, Math.ceil((ms(startedAt) + durationMinutes * 60000 - now) / 60000))
}

/** Percent score rounded, or null when not submitted / zero max. */
export function percentOf(score: number | null, maxScore: number): number | null {
  return score !== null && maxScore ? Math.round((score / maxScore) * 100) : null
}

function csvCell(v: unknown): string {
  const s = v === null || v === undefined ? '' : String(v)
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s
}

/** RFC-4180-ish CSV text (port of the Flutter `toCsv`). */
export function toCsv(headers: string[], rows: unknown[][]): string {
  return [headers, ...rows].map((r) => r.map(csvCell).join(',')).join('\n')
}

/** Results CSV for one quiz: Student, Score, Max Score, Percentage, Status. */
export function quizResultsCsv(quiz: Pick<PublishedQuiz, 'duration_minutes' | 'max_score'>, rows: TutorQuizOverviewRow[], now: number): string {
  return toCsv(
    ['Student', 'Score', 'Max Score', 'Percentage', 'Status'],
    rows.map((r) => {
      const pct = percentOf(r.score, quiz.max_score)
      return [r.student_name, r.score ?? '', quiz.max_score, pct === null ? '' : `${pct}%`, ATTEMPT_STATUS_LABEL[attemptStatus(r, quiz, now)]]
    })
  )
}

/** Browser download of a text file (web counterpart of the Flutter `shareTextFile`). */
export function downloadTextFile(text: string, filename: string, mime = 'text/plain'): void {
  if (typeof document === 'undefined') return
  const blob = new Blob([text], { type: `${mime};charset=utf-8` })
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = filename
  document.body.appendChild(a)
  a.click()
  document.body.removeChild(a)
  URL.revokeObjectURL(url)
}
