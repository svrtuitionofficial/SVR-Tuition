'use client'

import React, { useCallback, useEffect, useMemo, useState } from 'react'
import Link from 'next/link'
import { ArrowLeft, ArrowRight, CheckCircle2, Clock, ListChecks, RefreshCw, Trophy } from 'lucide-react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { PageState } from '@/components/ui/PageState'
import { ListSkeleton } from '@/components/ui/skeleton'
import { Button } from '@/components/ui/button'
import { useWindowed } from '@/lib/use-windowed'
import { ShowMore } from '@/components/student-learning/ShowMore'
import { cn } from '@/lib/utils'

/** One row of the `student_quizzes()` RPC (supabase/migrations/20260914_quiz_assign_timer.sql). */
export interface StudentQuiz {
  id: string
  batch_id: string
  batch_name: string
  title: string
  description: string | null
  duration_minutes: number
  max_score: number
  question_count: number
  created_at: string | null
  started_at: string | null
  submitted_at: string | null
  score: number | null
  timed_out: boolean
}

function toNum(v: unknown, fallback = 0): number {
  if (v === null || v === undefined || v === '') return fallback
  const n = typeof v === 'number' ? v : Number(v)
  return Number.isFinite(n) ? n : fallback
}

function normalizeQuiz(j: Record<string, unknown>): StudentQuiz {
  return {
    id: String(j.id ?? ''),
    batch_id: String(j.batch_id ?? ''),
    batch_name: String(j.batch_name ?? ''),
    title: String(j.title ?? ''),
    description: (j.description as string | null) ?? null,
    duration_minutes: Math.trunc(toNum(j.duration_minutes)),
    max_score: Math.trunc(toNum(j.max_score)),
    question_count: Math.trunc(toNum(j.question_count)),
    created_at: (j.created_at as string | null) ?? null,
    started_at: (j.started_at as string | null) ?? null,
    submitted_at: (j.submitted_at as string | null) ?? null,
    score: j.score === null || j.score === undefined ? null : toNum(j.score),
    timed_out: Boolean(j.timed_out),
  }
}

/** Flutter `_num`: drop a trailing ".0". */
const fmtNum = (v: number) => String(v)

export default function StudentQuizzesPage() {
  const supabase = useMemo(() => createClient(), [])
  const [data, setData] = useState<StudentQuiz[] | null>(null)
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const fetchData = useCallback(async (opts: { refresh?: boolean } = {}) => {
    if (opts.refresh) setRefreshing(true)
    try {
      let userId: string | null = null
      try {
        const { data: { user } } = await supabase.auth.getUser()
        userId = user?.id ?? null
        if (userId && typeof localStorage !== 'undefined') localStorage.setItem('svr:last-user-id', userId)
      } catch { /* offline */ }
      if (!userId && typeof localStorage !== 'undefined') userId = localStorage.getItem('svr:last-user-id')
      if (!userId) {
        setLoading(false)
        return
      }

      const cacheKey = `offline:student-quizzes:${userId}`
      const cached = await readOfflineCache<StudentQuiz[]>(cacheKey)
      if (cached) {
        setData(cached)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }

      const { data: rows, error: rpcErr } = await supabase.rpc('student_quizzes')
      if (rpcErr) throw rpcErr
      const next = ((rows as unknown[]) || [])
        .filter((r): r is Record<string, unknown> => !!r && typeof r === 'object')
        .map(normalizeQuiz)
      setData(next)
      setError(null)
      await writeOfflineCache(cacheKey, next, 7 * 24 * 60 * 60 * 1000)
    } catch (err) {
      const msg = err instanceof Error ? err.message : (err as { message?: string })?.message || 'Unable to load quizzes right now.'
      setError(msg)
      if (data) toast.error('Unable to load quizzes right now.')
    } finally {
      setLoading(false)
      setRefreshing(false)
    }
  }, [supabase])

  useEffect(() => {
    fetchData()
  }, [fetchData])

  useOnlineSync(() => fetchData())

  const open = useMemo(() => (data ?? []).filter((q) => q.submitted_at === null), [data])
  const done = useMemo(() => (data ?? []).filter((q) => q.submitted_at !== null), [data])
  // Completed quizzes only ever grow: mount a page at a time.
  const doneRows = useWindowed(done)

  return (
    <div className="space-y-4 max-w-2xl mx-auto pb-20">
      <div className="flex items-center justify-between gap-2">
        <Link
          href="/student"
          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-bold text-foreground bg-card hover:bg-muted border border-border transition-all active:scale-95 shrink-0"
        >
          <ArrowLeft className="w-3.5 h-3.5" />
          <span>Back</span>
        </Link>
        <Button
          type="button"
          variant="outline"
          size="icon-sm"
          aria-label="Refresh quizzes"
          onClick={() => fetchData({ refresh: true })}
          disabled={refreshing}
        >
          <RefreshCw className={cn('w-4 h-4', refreshing && 'animate-spin')} />
        </Button>
      </div>

      {/* Header with stat pills (pills wrap under the title on narrow phones) */}
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h1 className="text-[22px] font-extrabold text-foreground leading-tight">Quizzes</h1>
        <div className="flex flex-wrap gap-1.5">
          <StatPill tone="violet" label={`${open.length} Pending`} />
          <StatPill tone="emerald" label={`${done.length} Completed`} />
        </div>
      </div>

      {loading && !data ? (
        <ListSkeleton items={3} />
      ) : error && !data ? (
        <PageState isError error={error} onRetry={() => fetchData()} />
      ) : (data ?? []).length === 0 ? (
        <div className="rounded-2xl border border-border bg-card p-8 text-center">
          <div className="mx-auto mb-4 flex h-14 w-14 items-center justify-center rounded-full bg-muted">
            <ListChecks className="h-6 w-6 text-muted-foreground" />
          </div>
          <h3 className="text-base font-semibold text-foreground">No quizzes available</h3>
          <p className="mt-1 text-sm text-muted-foreground">Batch quizzes will appear here when assigned by your tutor.</p>
        </div>
      ) : (
        <div className="space-y-6">
          {/* Section 1: to attempt */}
          <section className="space-y-2">
            <SectionHead title="TO ATTEMPT" badge={open.length} badgeTone={open.length ? 'violet' : 'success'} />
            {open.length ? (
              open.map((q) => <QuizCard key={q.id} quiz={q} />)
            ) : (
              <div className="flex items-center gap-2 rounded-2xl border border-emerald-200 bg-emerald-50 p-4 dark:border-emerald-500/30 dark:bg-emerald-500/10">
                <CheckCircle2 className="h-[18px] w-[18px] text-emerald-600" />
                <span className="text-[13px] font-bold text-emerald-700 dark:text-emerald-300">All quizzes completed!</span>
              </div>
            )}
          </section>

          {/* Section 2: completed */}
          {done.length > 0 && (
            <section className="space-y-2">
              <SectionHead title="COMPLETED" badge={done.length} badgeTone="neutral" />
              {doneRows.visible.map((q) => (
                <QuizCard key={q.id} quiz={q} />
              ))}
              <ShowMore remaining={doneRows.remaining} pageSize={doneRows.pageSize} onTap={doneRows.showMore} />
            </section>
          )}
        </div>
      )}
    </div>
  )
}

function StatPill({ tone, label }: { tone: 'violet' | 'emerald'; label: string }) {
  const cls =
    tone === 'violet'
      ? 'bg-violet-50 text-violet-700 dark:bg-violet-500/15 dark:text-violet-300'
      : 'bg-emerald-50 text-emerald-700 dark:bg-emerald-500/15 dark:text-emerald-300'
  const dot = tone === 'violet' ? 'bg-violet-500' : 'bg-emerald-500'
  return (
    <span className={cn('inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[11px] font-bold tracking-wide', cls)}>
      <span className={cn('h-1.5 w-1.5 rounded-full', dot)} />
      {label}
    </span>
  )
}

function SectionHead({ title, badge, badgeTone }: { title: string; badge: number; badgeTone: 'violet' | 'success' | 'neutral' }) {
  const cls =
    badgeTone === 'violet'
      ? 'bg-violet-100 text-violet-700 dark:bg-violet-500/20 dark:text-violet-300'
      : badgeTone === 'success'
        ? 'bg-emerald-100 text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300'
        : 'bg-muted text-muted-foreground'
  return (
    <div className="flex items-center justify-between px-0.5">
      <h2 className="text-[11px] font-extrabold tracking-[0.12em] text-foreground">{title}</h2>
      <span className={cn('rounded-full px-2 py-0.5 text-[11px] font-bold', cls)}>{badge}</span>
    </div>
  )
}

function MicroChip({ children }: { children: React.ReactNode }) {
  return (
    <span className="inline-flex items-center gap-1 rounded-md bg-muted px-[7px] py-[2px] text-[11px] font-semibold text-muted-foreground">
      {children}
    </span>
  )
}

function ActionPill({ label, tone }: { label: string; tone: 'amber' | 'violet' }) {
  return (
    <span
      className={cn(
        'inline-flex items-center gap-1 rounded-full px-3 py-[7px] text-xs font-bold text-white',
        tone === 'amber' ? 'bg-amber-600' : 'bg-violet-600'
      )}
    >
      {label}
      <ArrowRight className="h-3 w-3" />
    </span>
  )
}

function QuizCard({ quiz: q }: { quiz: StudentQuiz }) {
  const isDone = q.submitted_at !== null
  const pct = isDone && q.max_score > 0 ? Math.round(((q.score ?? 0) / q.max_score) * 100) : null
  const pass = (pct ?? 0) >= 40
  const iconBg = isDone
    ? pass
      ? 'bg-emerald-50 dark:bg-emerald-500/15'
      : 'bg-rose-50 dark:bg-rose-500/15'
    : 'bg-violet-50 dark:bg-violet-500/15'
  const accent = isDone ? (pass ? 'text-emerald-600' : 'text-rose-600') : 'text-violet-600 dark:text-violet-400'
  const Icon = isDone ? Trophy : ListChecks

  return (
    <Link
      href={`/student/quizzes/${q.id}`}
      aria-label={q.title}
      className="flex items-center gap-4 rounded-2xl border border-border bg-card p-4 shadow-sm transition-all hover:bg-muted/40 active:scale-[0.99] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50"
    >
      <span className={cn('flex h-[42px] w-[42px] shrink-0 items-center justify-center rounded-xl', iconBg)}>
        <Icon className={cn('h-[19px] w-[19px]', accent)} />
      </span>
      <span className="min-w-0 flex-1 space-y-1.5">
        <span className="block truncate text-[15px] font-bold text-foreground">{q.title}</span>
        <span className="flex flex-wrap gap-1.5">
          <MicroChip>{q.question_count} Qs</MicroChip>
          <MicroChip>
            <Clock className="h-2.5 w-2.5" />
            {q.duration_minutes}m
          </MicroChip>
          <MicroChip>{q.max_score} pts</MicroChip>
        </span>
      </span>
      {isDone ? (
        <span className="flex shrink-0 flex-col items-end gap-0.5">
          <span
            className={cn(
              'rounded-full border px-2.5 py-1 text-[11px] font-extrabold',
              pass
                ? 'border-emerald-200 bg-emerald-50 text-emerald-600 dark:border-emerald-500/40 dark:bg-emerald-500/20'
                : 'border-rose-200 bg-rose-50 text-rose-600 dark:border-rose-500/40 dark:bg-rose-500/20'
            )}
          >
            {fmtNum(q.score ?? 0)}/{q.max_score} ({pct}%)
          </span>
          {q.timed_out && <span className="text-xs font-semibold text-rose-600">Time ended</span>}
        </span>
      ) : q.started_at !== null ? (
        <ActionPill label="Resume" tone="amber" />
      ) : (
        <ActionPill label="Start" tone="violet" />
      )}
    </Link>
  )
}
