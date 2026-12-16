'use client'

import { useEffect, useMemo, useState } from 'react'
import { BellRing, Download, Trash2 } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import { formatDisplayDateIST } from '@/lib/date-utils'
import {
  attemptStatus,
  downloadTextFile,
  minutesLeft,
  percentOf,
  quizResultsCsv,
  summarizeQuiz,
  type AttemptStatus,
  type PublishedQuiz,
  type TutorQuizOverviewRow,
} from '@/lib/quiz-overview'
import { cn } from '@/lib/utils'
import { QuizAnswerReview } from './QuizAnswerReview'

const fmtTime = (s: string) => formatDisplayDateIST(s, { hour: 'numeric', minute: '2-digit' })
const n = (v: number | null) => (v === null ? '' : Number.isInteger(v) ? String(v) : String(v))

interface Props {
  quiz: PublishedQuiz | null
  rows: TutorQuizOverviewRow[]
  batchName: string
  canDelete: boolean
  onClose: () => void
  /** Resolves true when deleted (the dialog closes only then). */
  onDelete: (q: PublishedQuiz) => Promise<boolean>
}

/** Results sheet with live countdowns (Flutter `_DetailSheet`). */
export function QuizDetailDialog({ quiz, rows, batchName, canDelete, onClose, onDelete }: Props) {
  const [now, setNow] = useState(Date.now())
  const [reminding, setReminding] = useState(false)
  const [reviewStudent, setReviewStudent] = useState<string | null>(null)

  useEffect(() => {
    if (!quiz) return
    setReviewStudent(null)
    setNow(Date.now())
    if (!rows.some(r => r.started_at && !r.submitted_at)) return
    const t = setInterval(() => setNow(Date.now()), 15000)
    return () => clearInterval(t)
  }, [quiz, rows])

  const detailRows = useMemo(() => (quiz ? rows.map((r) => ({ row: r, status: attemptStatus(r, quiz, now) })) : []), [quiz, rows, now])
  if (!quiz) return null

  const s = summarizeQuiz(rows, quiz, now)
  const done = detailRows.filter((r) => r.status === 'done' || r.status === 'timed_out')
  const live = detailRows.filter((r) => r.status === 'in_progress' || r.status === 'expired')
  const pending = detailRows.filter((r) => r.status === 'pending')

  async function remindPending() {
    if (!quiz || !pending.length) return
    setReminding(true)
    try {
      const results = await Promise.allSettled(
        pending.map((r) =>
          fetch('/api/notifications/send', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
              title: `Reminder: ${quiz.title}`,
              message: `Please attempt "${quiz.title}" · ${quiz.duration_minutes}m · ${quiz.max_score} pts`,
              recipients: `student:${r.row.student_id}`,
              type: 'test',
              priority: 'high',
              relatedId: quiz.id,
              link: `/student/quizzes/${quiz.id}`,
            }),
          }).then((res) => {
            if (!res.ok) throw new Error('failed')
            return true
          })
        )
      )
      const ok = results.filter((r) => r.status === 'fulfilled').length
      if (ok) toast.success(`Reminded ${ok} student${ok === 1 ? '' : 's'}`)
      else toast.error('Could not send reminders')
    } finally {
      setReminding(false)
    }
  }

  function shareResults() {
    if (!quiz) return
    downloadTextFile(quizResultsCsv(quiz, rows, now), `${quiz.title}-results.csv`, 'text/csv')
  }

  const badge = (label: string, tone: 'destructive' | 'warning' | 'neutral' | 'success') => (
    <span
      className={cn(
        'inline-flex items-center rounded-full px-2 py-0.5 text-[11px] font-semibold',
        tone === 'destructive' && 'bg-red-100 text-red-700 dark:bg-red-900/40 dark:text-red-300',
        tone === 'warning' && 'bg-amber-100 text-amber-700 dark:bg-amber-900/40 dark:text-amber-300',
        tone === 'success' && 'bg-emerald-100 text-emerald-700 dark:bg-emerald-900/40 dark:text-emerald-300',
        tone === 'neutral' && 'bg-muted text-muted-foreground'
      )}
    >
      {label}
    </span>
  )

  function statusBadge(st: AttemptStatus, r: TutorQuizOverviewRow) {
    if (st === 'done' || st === 'timed_out') return null
    if (st === 'expired') return badge('Time ended', 'destructive')
    if (st === 'in_progress') return badge(`${minutesLeft(r.started_at, quiz!.duration_minutes, now)}m left`, 'warning')
    return badge('Pending', 'neutral')
  }

  const sectionTitle = (label: string, count: number, color: string) => (
    <div className="flex items-center justify-between gap-2 pt-2">
      <span className={cn('text-[11px] font-extrabold uppercase tracking-widest', color)}>{label}</span>
      {badge(String(count), 'neutral')}
    </div>
  )

  const renderRow = ({ row, status }: { row: TutorQuizOverviewRow; status: AttemptStatus }) => {
    const pct = percentOf(row.score, quiz.max_score)
    return (
      <div key={row.student_id} className="border-b border-border py-2 last:border-b-0">
      <div className="flex items-center gap-3">
        <div className="min-w-0 flex-1">
          <p className="truncate text-sm font-medium">{row.student_name}</p>
          {row.submitted_at ? (
            <p className="text-xs text-muted-foreground">{row.timed_out ? 'Time ended ' : 'Submitted '}{fmtTime(row.submitted_at)}</p>
          ) : row.started_at ? (
            <p className="text-xs text-muted-foreground">Started {fmtTime(row.started_at)}</p>
          ) : null}
        </div>
        {row.submitted_at ? (
          <div className="flex flex-col items-end gap-0.5">
            <span className={cn('text-base font-semibold', (pct ?? 0) >= 40 ? 'text-emerald-600' : 'text-rose-600')}>
              {n(row.score)}/{quiz.max_score}
            </span>
            {row.timed_out ? badge('Time ended', 'destructive') : <span className="text-xs text-muted-foreground">{pct}%</span>}
          </div>
        ) : (
          statusBadge(status, row)
        )}
        {row.submitted_at && <Button size="sm" variant="outline" onClick={() => setReviewStudent(reviewStudent === row.student_id ? null : row.student_id)}>View answers</Button>}
      </div>
      {reviewStudent === row.student_id && <QuizAnswerReview quizId={quiz.id} studentId={row.student_id} />}
      </div>
    )
  }

  return (
    <DialogBase open={!!quiz} onOpenChange={(o) => { if (!o) onClose() }} title={quiz.title} description={`${batchName} · ${quiz.duration_minutes}m · ${quiz.max_score} pts`} size="lg">
      <div className="space-y-1">
        <div className="mb-2 grid grid-cols-4 gap-1.5">
          {[
            { v: `${s.done}/${s.total}`, l: 'Done' },
            { v: s.avg === null ? '—' : `${s.avg}%`, l: 'Average' },
            { v: String(s.timedOut), l: 'Timed out' },
            { v: String(s.pending), l: 'Pending' },
          ].map((t) => (
            <div key={t.l} className="rounded-lg border border-border bg-muted/30 p-2 text-center">
              <p className="truncate text-base font-bold">{t.v}</p>
              <p className="text-[11px] text-muted-foreground">{t.l}</p>
            </div>
          ))}
        </div>
        <div className="max-h-[45vh] overflow-y-auto pr-1">
          {!detailRows.length ? <p className="text-sm text-muted-foreground">No students assigned.</p> : null}
          {done.length ? sectionTitle('Submitted', done.length, 'text-emerald-600') : null}
          {done.map(renderRow)}
          {live.length ? sectionTitle('Active', live.length, 'text-amber-600') : null}
          {live.map(renderRow)}
          {pending.length ? sectionTitle('Pending', pending.length, 'text-muted-foreground') : null}
          {pending.map(renderRow)}
        </div>
        <div className="flex gap-2 pt-4">
          <Button type="button" variant="outline" className="flex-1" onClick={shareResults} disabled={!detailRows.length}>
            <Download className="h-4 w-4" />
            CSV
          </Button>
          <Button type="button" variant="outline" className="flex-1" onClick={remindPending} disabled={!pending.length || reminding}>
            <BellRing className="h-4 w-4" />
            Remind
          </Button>
          {canDelete ? (
            <Button
              type="button"
              variant="destructive"
              className="flex-1"
              onClick={async () => {
                if (await onDelete(quiz)) onClose()
              }}
            >
              <Trash2 className="h-4 w-4" />
              Delete
            </Button>
          ) : null}
        </div>
      </div>
    </DialogBase>
  )
}
