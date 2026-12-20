'use client'

import { useEffect, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { formatDisplayDateIST } from '@/lib/date-utils'

interface ReviewQuestion {
  prompt?: string
  options?: string[]
  correctIndex?: number
  points?: number
  explanation?: string
}

interface QuizReviewPayload {
  questions?: ReviewQuestion[] | null
  answers?: Array<number | null> | null
  score?: number | null
  max_score?: number | null
  submitted_at?: string | null
}

export function QuizAnswerReview({ quizId, studentId }: { quizId: string; studentId: string }) {
  const [result, setResult] = useState<QuizReviewPayload | null>(null)
  const [error, setError] = useState('')
  const [remark, setRemark] = useState<string | null>(null)
  const [saved, setSaved] = useState('')
  const [saving, setSaving] = useState(false)
  const [feedback, setFeedback] = useState('')

  useEffect(() => {
    let active = true
    setResult(null)
    setError('')
    setRemark(null)
    setFeedback('')
    void createClient().rpc('staff_quiz_remark', { p_quiz_id: quizId, p_student_id: studentId }).then(({ data, error }: { data: string | null; error: { message: string } | null }) => {
      if (!active) return
      if (error) setFeedback('Could not load the staff remark.')
      else { setRemark(data ?? ''); setSaved(data ?? '') }
    })
    createClient()
      .rpc('staff_quiz_review', { p_quiz_id: quizId, p_student_id: studentId })
      .then(({ data, error: rpcError }: { data: QuizReviewPayload | null; error: { message: string } | null }) => {
        if (!active) return
        if (rpcError) setError(rpcError.message)
        else if (!data) setError('No submitted answers found.')
        else setResult(data)
      })
    return () => {
      active = false
    }
  }, [quizId, studentId])

  async function saveRemark() {
    if (remark === null || saving) return
    setSaving(true)
    try {
      const { data, error } = await createClient().rpc('staff_quiz_remark', {
        p_quiz_id: quizId, p_student_id: studentId, p_remark: remark.trim(),
      })
      if (error) throw error
      setSaved(data ?? '')
      setRemark(data ?? '')
      setFeedback('Staff remark saved.')
    } catch {
      setFeedback('Could not save the remark. Please try again.')
    } finally {
      setSaving(false)
    }
  }

  if (error) return <p role="alert" className="py-2 text-xs text-rose-600 dark:text-rose-400">{error}</p>
  if (!result) return <p role="status" className="py-2 text-xs text-muted-foreground">Loading answers…</p>

  const questions = Array.isArray(result.questions) ? result.questions : []
  const answers = Array.isArray(result.answers) ? result.answers : []

  if (questions.length === 0) {
    return <p className="py-2 text-xs text-muted-foreground">No questions found for this attempt.</p>
  }

  return (
    <div className="mt-2 space-y-2.5 rounded-xl bg-muted/40 p-3">
      {(result.score != null || result.submitted_at) && (
        <div className="flex flex-wrap items-center justify-between gap-2 border-b border-border/60 pb-2 text-xs text-muted-foreground">
          {result.score != null && result.max_score != null && (
            <span className="font-semibold text-foreground">
              Score: {result.score}/{result.max_score}
            </span>
          )}
          {result.submitted_at && (
            <span>Submitted {formatDisplayDateIST(result.submitted_at, { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' })}</span>
          )}
        </div>
      )}
      {remark !== null && (
        <div className="space-y-2">
          <label className="block text-sm font-medium">
            Staff remark
            <textarea value={remark} maxLength={1000} disabled={saving} rows={3}
              onChange={event => setRemark(event.target.value)}
              className="mt-1 block w-full rounded-md border bg-background p-2 text-sm" />
          </label>
          <button type="button" disabled={saving || remark.trim() === saved} onClick={() => void saveRemark()}
            className="rounded-md border bg-background px-3 py-1.5 text-sm disabled:opacity-50">
            {saving ? 'Saving…' : 'Save remark'}
          </button>
        </div>
      )}
      {feedback && <p role="status" className="text-sm">{feedback}</p>}
      {questions.map((q, i) => {
        const options = Array.isArray(q.options) ? q.options : []
        const answer = i < answers.length ? answers[i] : null
        const hasCorrect = typeof q.correctIndex === 'number' && q.correctIndex >= 0 && q.correctIndex < options.length
        const answered = typeof answer === 'number' && answer >= 0 && answer < options.length
        const correct = hasCorrect && answered && answer === q.correctIndex
        const points = typeof q.points === 'number' && q.points > 0 ? q.points : 1
        return (
          <div key={i} className="space-y-1 rounded-xl border border-border bg-background p-3 text-xs sm:text-sm">
            <div className="flex items-start justify-between gap-2">
              <p className="font-semibold text-foreground">{i + 1}. {q.prompt || 'Question'}</p>
              <span className={correct ? 'shrink-0 font-bold text-emerald-600 dark:text-emerald-400' : 'shrink-0 font-semibold text-rose-600 dark:text-rose-400'}>
                {correct ? points : 0}/{points} pts
              </span>
            </div>
            <p className={correct ? 'text-emerald-600 dark:text-emerald-400' : answered ? 'text-rose-600 dark:text-rose-400' : 'text-amber-600 dark:text-amber-400'}>
              Student answer: {answered ? options[answer as number] : 'Unanswered'}
            </p>
            {hasCorrect && (
              <p className="text-muted-foreground">
                Correct answer: <span className="font-medium text-foreground">{options[q.correctIndex as number]}</span>
              </p>
            )}
            {q.explanation && <p className="text-xs text-muted-foreground">{q.explanation}</p>}
          </div>
        )
      })}
    </div>
  )
}
