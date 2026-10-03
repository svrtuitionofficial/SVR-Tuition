'use client'

import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useParams, useRouter } from 'next/navigation'
import {
  ArrowLeft,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  Flag,
  Loader2,
  RefreshCw,
  Send,
  Timer,
  TimerOff,
  Trophy,
  XCircle,
} from 'lucide-react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import { Button } from '@/components/ui/button'
import { useVibration } from '@/hooks/use-vibration'
import { useWindowed } from '@/lib/use-windowed'
import { ShowMore } from '@/components/student-learning/ShowMore'
import { ConfirmDialog } from '@/components/student-learning/ConfirmDialog'
import { cn } from '@/lib/utils'

/** One MCQ of a student quiz attempt. */
interface QuizQuestion {
  prompt: string
  options: string[]
  points: number | null
  correctIndex: number | null
  explanation: string | null
}

/** `student_quiz_open` / `student_quiz_submit` payload. */
interface OpenQuiz {
  id: string
  title: string
  description: string | null
  duration_minutes: number
  max_score: number
  started_at: string
  submitted_at: string | null
  score: number | null
  answers: (number | null)[] | null
  server_now: string
  questions: QuizQuestion[]
  timed_out: boolean
}

const LETTERS = 'ABCDEF'
const draftKey = (id: string) => `svr-quiz-attempt:${id}`

function asInt(v: unknown): number | null {
  if (v === null || v === undefined || v === '') return null
  const n = typeof v === 'number' ? v : Number(v)
  return Number.isFinite(n) ? Math.trunc(n) : null
}
function asDouble(v: unknown): number | null {
  if (v === null || v === undefined || v === '') return null
  const n = typeof v === 'number' ? v : Number(v)
  return Number.isFinite(n) ? n : null
}
function asStr(v: unknown): string {
  return v === null || v === undefined ? '' : String(v)
}

function parseQuestion(j: Record<string, unknown>): QuizQuestion {
  return {
    prompt: asStr(j.prompt),
    options: Array.isArray(j.options) ? j.options.map((o) => asStr(o)) : [],
    points: asInt(j.points),
    correctIndex: asInt(j.correctIndex),
    explanation: typeof j.explanation === 'string' ? j.explanation : null,
  }
}

function parseOpenQuiz(j: Record<string, unknown>): OpenQuiz {
  return {
    id: asStr(j.id),
    title: asStr(j.title),
    description: typeof j.description === 'string' ? j.description : null,
    duration_minutes: asInt(j.duration_minutes) ?? 0,
    max_score: asInt(j.max_score) ?? 0,
    started_at: asStr(j.started_at),
    submitted_at: typeof j.submitted_at === 'string' ? j.submitted_at : null,
    score: asDouble(j.score),
    answers: Array.isArray(j.answers) ? j.answers.map(asInt) : null,
    server_now: asStr(j.server_now),
    questions: (Array.isArray(j.questions) ? j.questions : [])
      .filter((q): q is Record<string, unknown> => !!q && typeof q === 'object')
      .map(parseQuestion),
    timed_out: Boolean(j.timed_out),
  }
}

const mmss = (ms: number) => {
  const s = ms <= 0 ? 0 : Math.ceil(ms / 1000)
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`
}
const fmtNum = (v: number) => String(v)
const pts = (points: number | null) => `${points ?? 1} pt${(points ?? 1) === 1 ? '' : 's'}`
const epoch = (iso: string) => {
  const t = Date.parse(iso)
  return Number.isNaN(t) ? Date.now() : t
}
const errorMessage = (e: unknown, fallback: string) => {
  const m = e instanceof Error ? e.message : (e as { message?: unknown })?.message
  return typeof m === 'string' && m.trim() ? m.replace(/^\w+Exception: /, '') : fallback
}

function readDraft(id: string): { answers: (number | null)[] | null; flagged: number[] } {
  try {
    const raw = localStorage.getItem(draftKey(id))
    if (!raw) return { answers: null, flagged: [] }
    const j = JSON.parse(raw) as { answers?: unknown; flagged?: unknown }
    return {
      answers: Array.isArray(j.answers) ? j.answers.map(asInt) : null,
      flagged: Array.isArray(j.flagged) ? j.flagged.map(asInt).filter((x): x is number => x !== null) : [],
    }
  } catch {
    return { answers: null, flagged: [] }
  }
}
function writeDraft(id: string, answers: (number | null)[], flagged: number[]) {
  try {
    localStorage.setItem(draftKey(id), JSON.stringify({ answers, flagged }))
  } catch { /* storage unavailable */ }
}
function removeDraft(id: string) {
  try {
    localStorage.removeItem(draftKey(id))
  } catch { /* storage unavailable */ }
}

type ConfirmState = { kind: 'leave' | 'submit'; message: string } | null

export default function StudentQuizAttemptPage() {
  const params = useParams<{ id: string }>()
  const id = params.id
  const router = useRouter()
  const supabase = useMemo(() => createClient(), [])
  const { lightClick, successPattern } = useVibration()

  const [quiz, setQuiz] = useState<OpenQuiz | null>(null)
  const [error, setError] = useState<unknown>(null)
  const [answers, setAnswers] = useState<(number | null)[]>([])
  const [flagged, setFlagged] = useState<number[]>([])
  const [index, setIndex] = useState(0)
  const [submitting, setSubmitting] = useState(false)
  const [confirm, setConfirm] = useState<ConfirmState>(null)
  const [skew, setSkew] = useState(0) // server clock minus device clock, so a wrong device clock can't extend the timer
  const submittingRef = useRef(false)
  const autoFired = useRef(false)
  const submitRef = useRef<((auto: boolean) => Promise<void>) | null>(null)
  const dirty = useRef(false)

  const load = useCallback(async () => {
    setError(null)
    let raw: Record<string, unknown>
    try {
      const { data, error: rpcErr } = await supabase.rpc('student_quiz_open', { p_quiz_id: id })
      if (rpcErr) throw rpcErr
      if (!data || typeof data !== 'object') throw new Error('Could not open this quiz')
      raw = data as Record<string, unknown>
    } catch (e) {
      setError(e)
      return
    }
    const q = parseOpenQuiz(raw)
    setSkew(epoch(q.server_now) - Date.now())
    if (q.submitted_at !== null) {
      setAnswers(q.answers ?? [])
      setQuiz(q)
      return
    }
    const draft = readDraft(id)
    setAnswers(draft.answers && draft.answers.length === q.questions.length ? draft.answers : Array<number | null>(q.questions.length).fill(null))
    setFlagged(draft.flagged)
    dirty.current = false
    setQuiz(q)
  }, [id, supabase])

  useEffect(() => {
    load()
  }, [load])

  const attempting = quiz !== null && quiz.submitted_at === null

  // Answers survive reloads; the server-side started_at keeps the clock honest.
  useEffect(() => {
    if (attempting) writeDraft(id, answers, flagged)
  }, [attempting, answers, flagged, id])

  // Mirror answers to the server (debounced) so the tutor's "time ended" auto-submit grades what was picked so far.
  useEffect(() => {
    if (!attempting) return
    if (!dirty.current) {
      dirty.current = true // skip the initial hydrate
      return
    }
    const t = setTimeout(() => {
      supabase.rpc('student_quiz_save', { p_quiz_id: id, p_answers: answers }).then(() => {}, () => {})
    }, 1500)
    return () => clearTimeout(t)
  }, [attempting, answers, id, supabase])

  // The browser's own "leave page?" prompt while an attempt is in progress (Flutter: PopScope).
  useEffect(() => {
    if (!attempting) return
    const onBeforeUnload = (e: BeforeUnloadEvent) => {
      if (submittingRef.current) return
      e.preventDefault()
    }
    window.addEventListener('beforeunload', onBeforeUnload)
    return () => window.removeEventListener('beforeunload', onBeforeUnload)
  }, [attempting])

  const submit = useCallback(
    async (auto: boolean) => {
      const q = quiz
      if (!q || submittingRef.current) return
      submittingRef.current = true
      setSubmitting(true)
      try {
        const { data, error: rpcErr } = await supabase.rpc('student_quiz_submit', { p_quiz_id: q.id, p_answers: answers })
        if (rpcErr) throw rpcErr
        const next = parseOpenQuiz((data ?? {}) as Record<string, unknown>)
        setAnswers(next.answers ?? answers)
        setQuiz(next)
        removeDraft(q.id)
        successPattern()
        if (auto) toast.info("Time's up! Your answers were submitted.")
      } catch (e) {
        submittingRef.current = false
        toast.error(errorMessage(e, 'Could not submit. Check your connection and tap Submit again.'))
      } finally {
        setSubmitting(false)
      }
    },
    [quiz, answers, supabase, successPattern]
  )
  useEffect(() => {
    submitRef.current = submit
  }, [submit])

  // Opened straight from a deep link there may be nothing to go back to: go to the quizzes list instead.
  const goBack = useCallback(() => {
    if (typeof window !== 'undefined' && window.history.length > 1) router.back()
    else router.push('/student/quizzes')
  }, [router])

  const leave = useCallback(() => {
    if (!attempting || submittingRef.current) {
      goBack()
      return
    }
    setConfirm({ kind: 'leave', message: 'The timer keeps running and your answers stay saved on this phone.' })
  }, [attempting, goBack])

  const choose = (qi: number, oi: number) => {
    lightClick()
    setAnswers((prev) => prev.map((a, i) => (i === qi ? oi : a)))
  }
  const clearAnswer = (qi: number) => setAnswers((prev) => prev.map((a, i) => (i === qi ? null : a)))
  const toggleFlag = (qi: number) => setFlagged((prev) => (prev.includes(qi) ? prev.filter((x) => x !== qi) : [...prev, qi]))

  const onSubmit = () => {
    const unanswered = answers.filter((a) => a === null).length
    setConfirm({
      kind: 'submit',
      message:
        unanswered > 0
          ? `${unanswered} question${unanswered === 1 ? '' : 's'} unanswered. Submit anyway?`
          : 'You cannot change answers after submitting.',
    })
  }

  const onConfirm = () => {
    const c = confirm
    setConfirm(null)
    if (!c) return
    if (c.kind === 'leave') goBack()
    else submit(false)
  }

  // Review list can be 100 questions long; page it (hook must run before early returns).
  const reviewQuestions = useMemo(() => quiz?.questions ?? [], [quiz])
  const reviewWindow = useWindowed(reviewQuestions)

  const header = (
    <div className="flex items-center gap-2">
      <Button type="button" variant="outline" size="icon-sm" aria-label="Back" onClick={leave}>
        <ArrowLeft className="h-4 w-4" />
      </Button>
      <h1 className="min-w-0 flex-1 truncate text-[17px] font-bold text-foreground">{quiz?.title ?? 'Quiz'}</h1>
    </div>
  )

  const confirmDialog = (
    <ConfirmDialog
      open={confirm !== null}
      title={confirm?.kind === 'leave' ? 'Leave quiz?' : 'Submit quiz?'}
      message={confirm?.message ?? ''}
      confirmLabel={confirm?.kind === 'leave' ? 'Leave' : 'Submit'}
      destructive={confirm?.kind === 'leave'}
      onConfirm={onConfirm}
      onCancel={() => setConfirm(null)}
    />
  )

  // ---------------- Error / loading ----------------
  if (error !== null) {
    return (
      <div className="space-y-4 max-w-2xl mx-auto pb-20">
        {header}
        <div className="rounded-2xl border border-border bg-card p-8 text-center">
          <div className="mx-auto mb-4 flex h-14 w-14 items-center justify-center rounded-full bg-rose-500/10">
            <XCircle className="h-6 w-6 text-rose-600" />
          </div>
          <h3 className="text-base font-semibold text-foreground">Could not open this quiz</h3>
          <p className="mt-1 text-sm text-muted-foreground">{errorMessage(error, 'Something went wrong.')}</p>
          <Button type="button" className="mt-6" onClick={load}>
            <RefreshCw className="h-4 w-4" />
            Try Again
          </Button>
        </div>
      </div>
    )
  }
  if (quiz === null) {
    return (
      <div className="space-y-4 max-w-2xl mx-auto pb-20">
        {header}
        <div className="flex min-h-[40vh] flex-col items-center justify-center gap-3">
          <Loader2 className="h-8 w-8 animate-spin text-primary" />
          <p className="text-sm font-medium text-muted-foreground">Opening quiz…</p>
        </div>
      </div>
    )
  }
  const q = quiz

  // ---------------- Result ----------------
  if (q.submitted_at !== null) {
    const pct = q.max_score > 0 ? Math.round(((q.score ?? 0) / q.max_score) * 100) : 0
    const tone = pct >= 75 ? 'text-emerald-600' : pct >= 40 ? 'text-amber-600' : 'text-rose-600'
    let correct = 0
    for (let i = 0; i < q.questions.length; i++) {
      if (i < answers.length && answers[i] !== null && answers[i] === q.questions[i].correctIndex) correct++
    }
    return (
      <div className="space-y-4 max-w-2xl mx-auto pb-20">
        {header}
        {q.timed_out && (
          <TimerBarShell alert icon={<TimerOff className="h-[18px] w-[18px] text-rose-600" />}>
            <p className="text-sm font-semibold text-rose-600">Time ended — the answers you had picked were submitted automatically.</p>
          </TimerBarShell>
        )}
        <div className="flex flex-col items-center gap-1.5 rounded-2xl border border-border bg-card p-5 text-center shadow-sm">
          <Trophy className={cn('h-9 w-9', tone)} />
          <h2 className="text-lg font-bold text-foreground">{q.title}</h2>
          <p className={cn('text-4xl font-extrabold', tone)}>
            {fmtNum(q.score ?? 0)}/{q.max_score}
          </p>
          <p className="text-sm font-semibold text-muted-foreground">
            {correct} of {q.questions.length} correct · {pct}% Score
          </p>
        </div>
        {reviewWindow.visible.map((question, qi) => {
          const chosen = qi < answers.length ? answers[qi] : null
          const right = chosen !== null && chosen === question.correctIndex
          return (
            <div key={`q${qi}`} className="space-y-2 rounded-2xl border border-border bg-card p-4 shadow-sm">
              <div className="flex items-center justify-between gap-2">
                <span className="text-sm font-semibold text-muted-foreground">
                  Q{qi + 1} · {pts(question.points)}
                </span>
                {right ? <CheckCircle2 className="h-[18px] w-[18px] text-emerald-600" /> : <XCircle className="h-[18px] w-[18px] text-rose-600" />}
              </div>
              <p className="text-base font-semibold text-foreground">{question.prompt}</p>
              {question.options.map((opt, oi) => {
                const isCorrect = oi === question.correctIndex
                const isWrongPick = oi === chosen && !isCorrect
                return (
                  <div
                    key={oi}
                    className={cn(
                      'flex min-h-12 items-center gap-2 rounded-xl border p-4',
                      isCorrect
                        ? 'border-emerald-500 bg-emerald-50 dark:bg-emerald-500/20'
                        : isWrongPick
                          ? 'border-rose-500 bg-rose-50 dark:bg-rose-500/20'
                          : 'border-border bg-transparent'
                    )}
                  >
                    <span className="w-5 text-sm font-semibold text-foreground">{LETTERS[oi]}.</span>
                    <span className="flex-1 text-sm text-foreground">{opt}</span>
                    {oi === chosen && <span className="text-xs text-muted-foreground">Your answer</span>}
                  </div>
                )
              })}
              {chosen === null && <p className="text-xs text-amber-600">Not answered</p>}
              {question.explanation && (
                <div className="rounded-lg bg-muted p-3">
                  <p className="text-xs text-muted-foreground">{question.explanation}</p>
                </div>
              )}
            </div>
          )
        })}
        <ShowMore remaining={reviewWindow.remaining} pageSize={reviewWindow.pageSize} onTap={reviewWindow.showMore} />
        <Button type="button" variant="outline" className="w-full" onClick={leave}>
          Back to quizzes
        </Button>
        {confirmDialog}
      </div>
    )
  }

  // ---------------- Attempt ----------------
  if (q.questions.length === 0) {
    return (
      <div className="space-y-4 max-w-2xl mx-auto pb-20">
        {header}
        <div className="rounded-2xl border border-border bg-card p-8 text-center">
          <h3 className="text-base font-semibold text-foreground">This quiz has no questions yet</h3>
          <p className="mt-1 text-sm text-muted-foreground">Your tutor is still building it. Check back later.</p>
        </div>
        <Button type="button" variant="outline" className="w-full" onClick={leave}>
          Back to quizzes
        </Button>
        {confirmDialog}
      </div>
    )
  }

  const question = q.questions[index]
  const answeredCount = answers.filter((a) => a !== null).length
  const last = index === q.questions.length - 1
  const isFlagged = flagged.includes(index)
  const current = index < answers.length ? answers[index] : null
  const deadline = epoch(q.started_at) + q.duration_minutes * 60000

  return (
    <div className="space-y-4 max-w-2xl mx-auto pb-20">
      {header}
      {/* Only this bar re-renders each second. */}
      <TimerBar
        deadline={deadline}
        skew={skew}
        onExpire={() => {
          if (autoFired.current) return
          autoFired.current = true
          submitRef.current?.(true)
        }}
        trailing={
          <span className="truncate text-xs text-muted-foreground">
            {answeredCount}/{q.questions.length} answered
          </span>
        }
      />

      <div className="flex flex-wrap gap-1.5">
        {q.questions.map((_, i) => {
          const isCurrent = i === index
          const answered = i < answers.length && answers[i] !== null
          const flag = flagged.includes(i)
          return (
            <button
              key={i}
              type="button"
              aria-label={`Question ${i + 1}${answered ? ', answered' : ''}${flag ? ', flagged' : ''}`}
              aria-current={isCurrent ? 'step' : undefined}
              onClick={() => setIndex(i)}
              className={cn(
                'flex h-[38px] w-[38px] items-center justify-center rounded-lg border text-xs font-bold text-foreground transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50',
                answered ? 'bg-violet-100 dark:bg-violet-500/25' : 'bg-muted',
                isCurrent ? 'border-2 border-violet-600' : flag ? 'border-amber-500' : 'border-border'
              )}
            >
              {i + 1}
            </button>
          )
        })}
      </div>

      <QuizQuestionCard
        question={question}
        index={index}
        total={q.questions.length}
        selected={current}
        flagged={isFlagged}
        onChoose={(oi) => choose(index, oi)}
        onToggleFlag={() => toggleFlag(index)}
        onClear={() => clearAnswer(index)}
      />

      <div className="flex gap-2">
        <Button
          type="button"
          variant="outline"
          className="flex-1"
          onClick={() => setIndex((i) => Math.max(0, i - 1))}
          disabled={index === 0}
        >
          <ChevronLeft className="h-4 w-4" />
          Prev
        </Button>
        {last ? (
          <Button type="button" className="flex-1 bg-violet-600 text-white hover:bg-violet-600/95 shadow-violet-600/25" onClick={onSubmit} disabled={submitting}>
            {submitting ? <Loader2 className="h-4 w-4 animate-spin" /> : <Send className="h-4 w-4" />}
            {submitting ? 'Submitting…' : 'Submit'}
          </Button>
        ) : (
          <Button type="button" className="flex-1" onClick={() => setIndex((i) => Math.min(q.questions.length - 1, i + 1))}>
            Next
            <ChevronRight className="h-4 w-4" />
          </Button>
        )}
      </div>
      {!last && (
        <Button type="button" variant="outline" className="w-full" onClick={onSubmit} disabled={submitting}>
          {submitting && <Loader2 className="h-4 w-4 animate-spin" />}
          {submitting ? 'Submitting…' : 'Submit now'}
        </Button>
      )}
      {confirmDialog}
    </div>
  )
}

function TimerBarShell({ alert, icon, children, trailing }: { alert: boolean; icon: React.ReactNode; children: React.ReactNode; trailing?: React.ReactNode }) {
  return (
    <div
      className={cn(
        'flex items-center gap-2 rounded-xl border p-4',
        alert ? 'border-rose-400 bg-rose-50 dark:bg-rose-500/20' : 'border-border bg-card'
      )}
    >
      {icon}
      <div className="min-w-0 flex-1">{children}</div>
      {trailing}
    </div>
  )
}

/** Ticks at 1 Hz on its own so the rest of the attempt screen does not re-render every second. */
function TimerBar({ deadline, skew, onExpire, trailing }: { deadline: number; skew: number; onExpire: () => void; trailing: React.ReactNode }) {
  const [remaining, setRemaining] = useState<number | null>(null)
  const expireRef = useRef(onExpire)
  useEffect(() => {
    expireRef.current = onExpire
  }, [onExpire])
  useEffect(() => {
    const tick = () => {
      const left = deadline - (Date.now() + skew)
      setRemaining(left)
      // Auto-submit fires from the tick itself (no render needed to notice the deadline).
      if (left <= 0) expireRef.current()
    }
    tick()
    const t = setInterval(tick, 1000)
    return () => clearInterval(t)
  }, [deadline, skew])
  const low = remaining !== null && remaining < 60000
  return (
    <TimerBarShell alert={low} icon={<Timer className={cn('h-[18px] w-[18px]', low ? 'text-rose-600' : 'text-foreground')} />} trailing={trailing}>
      <p className={cn('text-lg font-bold tabular-nums', low ? 'text-rose-600' : 'text-foreground')} aria-live="polite">
        {remaining === null ? '--:--' : mmss(remaining)}
      </p>
    </TimerBarShell>
  )
}

/** The question being answered: prompt, options, flag and clear. */
function QuizQuestionCard({
  question,
  index,
  total,
  selected,
  flagged,
  onChoose,
  onToggleFlag,
  onClear,
}: {
  question: QuizQuestion
  index: number
  total: number
  selected: number | null
  flagged: boolean
  onChoose: (oi: number) => void
  onToggleFlag: () => void
  onClear: () => void
}) {
  return (
    <div className="space-y-2 rounded-2xl border border-border bg-card p-4 shadow-sm">
      <div className="flex items-center justify-between gap-2">
        <span className="min-w-0 flex-1 text-sm font-semibold text-muted-foreground">
          Question {index + 1} of {total} · {pts(question.points)}
        </span>
        <button
          type="button"
          aria-label={flagged ? 'Unflag question' : 'Flag for review'}
          aria-pressed={flagged}
          onClick={onToggleFlag}
          className="flex shrink-0 items-center gap-1.5 rounded-lg px-1.5 py-1 text-xs text-muted-foreground hover:bg-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50"
        >
          <Flag className={cn('h-4 w-4', flagged ? 'fill-amber-500 text-amber-600' : 'text-muted-foreground')} />
          <span className="truncate">{flagged ? 'Flagged' : 'Review later'}</span>
        </button>
      </div>
      <p className="text-base font-semibold text-foreground">{question.prompt}</p>
      <div role="radiogroup" aria-label={`Question ${index + 1} options`} className="space-y-2">
        {question.options.map((opt, oi) => {
          const isSelected = selected === oi
          return (
            <button
              key={`opt-${oi}`}
              type="button"
              role="radio"
              aria-checked={isSelected}
              onClick={() => onChoose(oi)}
              className={cn(
                'flex min-h-12 w-full items-center gap-2 rounded-xl border p-4 text-left transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50',
                isSelected ? 'border-violet-600 bg-violet-50 dark:bg-violet-500/20' : 'border-border bg-transparent hover:bg-muted/60'
              )}
            >
              <span
                className={cn(
                  'flex h-7 w-7 shrink-0 items-center justify-center rounded-full border-2 text-xs font-bold',
                  isSelected ? 'border-violet-600 bg-violet-600 text-white' : 'border-input bg-transparent text-foreground'
                )}
              >
                {LETTERS[oi]}
              </span>
              <span className="flex-1 text-sm text-foreground">{opt}</span>
            </button>
          )
        })}
      </div>
      {selected !== null && (
        <div>
          <Button type="button" variant="ghost" size="sm" onClick={onClear}>
            Clear answer
          </Button>
        </div>
      )}
    </div>
  )
}
