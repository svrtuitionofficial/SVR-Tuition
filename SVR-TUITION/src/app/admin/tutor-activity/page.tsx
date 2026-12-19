'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { MessageCircle, Phone, RotateCcw, Search, UserCog } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import { Input } from '@/components/ui/input'
import { PageState } from '@/components/ui/PageState'
import { Skeleton } from '@/components/ui/skeleton'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { useDebouncedValue } from '@/hooks/use-debounced-search'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { getDaysAgoIST, getTodayIST, formatDisplayDateIST } from '@/lib/date-utils'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { createClient } from '@/lib/supabase/client'
import { isMissingSchema } from '@/lib/payment-activity'
import { isStagingWhatsAppBlocked } from '@/lib/staging-guard'
import { cn } from '@/lib/utils'
import {
  aggregateScorecard,
  formatHours,
  formatScorePct,
  scoreBand,
  scoreWeights,
  toWhatsAppNumber,
  tutorCompliance,
  tutorDue,
  tutorMarked,
  tutorOpenDoubts,
  tutorParts,
  tutorToGrade,
  type DbRow,
  type ScoreBand,
  type TutorScore,
} from '@/lib/tutor-scorecard'

// ---------------------------------------------------------------- loading

type Query = PromiseLike<{ data: unknown; error: unknown }>

async function rows(q: Query): Promise<DbRow[]> {
  const { data, error } = await q
  if (error) throw error
  return (data as DbRow[]) || []
}

/** Any failure (not migrated, RLS) = "not available". */
async function optional(q: Query): Promise<DbRow[] | null> {
  try {
    return await rows(q)
  } catch {
    return null
  }
}

/** PostgREST answers at most 1000 rows per request: page through, bounded by `cap`. */
async function allPages(page: (from: number, to: number) => Query, cap = 20000): Promise<DbRow[]> {
  const out: DbRow[] = []
  for (let from = 0; from < cap; from += 1000) {
    const chunk = await rows(page(from, from + 999))
    out.push(...chunk)
    if (chunk.length < 1000) break
  }
  return out
}

function embeddedBatch(r: DbRow): string | null {
  const v = r.parent
  const m = Array.isArray(v) ? (v.length === 0 ? null : v[0]) : v
  return m && typeof m === 'object' && typeof (m as DbRow).batch_id === 'string' ? ((m as DbRow).batch_id as string) : null
}

/** One parallel round of narrow, period-bounded queries. */
async function loadScorecard(days: number): Promise<TutorScore[]> {
  const supabase = createClient()
  const today = getTodayIST()
  const start = getDaysAgoIST(days - 1)
  const from = `${start}T00:00:00+05:30`
  // The grading backlog is "now", not the period: what is still waiting from the last 120 days.
  const backlogSince = `${getDaysAgoIST(120)}T00:00:00+05:30`

  const batches = async (): Promise<DbRow[]> => {
    const { data, error } = await supabase.from('batches').select('id, name, schedule').eq('is_active', true).order('name').limit(1000)
    if (!error) return (data as DbRow[]) || []
    if (!isMissingSchema(error)) throw error
    return rows(supabase.from('batches').select('id, name').eq('is_active', true).order('name').limit(1000))
  }
  const createdIn = (table: string, by: string) => optional(supabase.from(table).select(by).gte('created_at', from).limit(5000))
  const gradedIn = (table: string, cols: string, at: string) => optional(supabase.from(table).select(cols).gte(at, from).not('graded_by', 'is', null).limit(5000))
  const ungraded = (table: string, embed: string) =>
    optional(supabase.from(table).select(`id, ${embed}`).or('grade.is.null,grade.eq.').gte('submitted_at', backlogSince).limit(5000))

  const required = Promise.all([
    rows(supabase.from('profiles').select('id, full_name, email, phone, is_active').eq('role', 'tutor').order('full_name').order('id').limit(500)),
    rows(supabase.from('batch_tutors').select('batch_id, tutor_id').limit(5000)),
    batches(),
    allPages((f, t) => supabase.from('enrollments').select('batch_id, student_id').eq('is_active', true).order('id').range(f, t)),
    allPages((f, t) => supabase.from('attendance').select('batch_id, date, marked_by, created_at').gte('date', start).lte('date', today).order('id').range(f, t), 30000),
  ])
  const optionalAll = Promise.all([
    optional(supabase.from('attendance_checkins').select('tutor_id, source').gte('checkin_date', start).lte('checkin_date', today).in('source', ['save', 'manual']).limit(5000)),
    createdIn('homework', 'created_by'),
    createdIn('test_papers', 'uploaded_by'),
    createdIn('exams', 'created_by'),
    createdIn('quizzes', 'created_by'),
    ungraded('homework_submissions', 'parent:homework_id(batch_id)'),
    ungraded('test_submissions', 'parent:test_paper_id(batch_id)'),
    gradedIn('homework_submissions', 'graded_by, graded_at, submitted_at', 'graded_at'),
    gradedIn('test_submissions', 'graded_by, graded_at, submitted_at', 'graded_at'),
    gradedIn('marks', 'graded_by, updated_at', 'updated_at'),
    optional(supabase.from('doubt_replies').select('sender_id, doubt_id').gte('created_at', from).limit(5000)),
    // Open now (any age) + everything raised in the period (first-response clock).
    optional(supabase.from('doubts').select('batch_id, status, created_at, first_response_at').or(`status.eq.open,created_at.gte.${from}`).limit(5000)),
    // Embedded marks: one request, no exam-id list to chunk.
    optional(supabase.from('exams').select('batch_id, total_marks, marks(score)').gte('exam_date', start).lte('exam_date', today).limit(1000)),
  ])
  const [tutors, links, batchRows, enrollments, attendance] = await required
  const [checkins, hw, tp, ex, qz, hwPending, tsPending, hwGraded, tsGraded, mkGraded, replies, doubts, exams] = await optionalAll

  const list = (r: DbRow[] | null) => r ?? []
  return aggregateScorecard({
    tutors,
    batchTutors: links,
    batches: batchRows,
    enrollments,
    attendance,
    checkins,
    replies,
    doubts,
    exams,
    created: [
      ...list(hw).map((h) => ({ kind: 'homework', by: h.created_by })),
      ...list(tp).map((t) => ({ kind: 'test', by: t.uploaded_by })),
      ...[...list(ex), ...list(qz)].map((t) => ({ kind: 'test', by: t.created_by })),
    ],
    pendingBatchIds: [...list(hwPending), ...list(tsPending)].map(embeddedBatch).filter((b): b is string => b !== null),
    graded: [
      ...[...list(hwGraded), ...list(tsGraded)].map((g) => ({ by: g.graded_by, at: g.graded_at, submitted_at: g.submitted_at })),
      ...list(mkGraded).map((g) => ({ by: g.graded_by, at: g.updated_at })),
    ],
    today,
    days,
  })
}

// ---------------------------------------------------------------- UI

const periods = [7, 30, 90]

const bandText: Record<ScoreBand, string> = {
  good: 'text-emerald-600 dark:text-emerald-400',
  fair: 'text-amber-600 dark:text-amber-400',
  low: 'text-rose-600 dark:text-rose-400',
  none: 'text-slate-500 dark:text-slate-400',
}
const bandBorder: Record<ScoreBand, string> = {
  good: 'border-emerald-600 bg-emerald-500/10 dark:border-emerald-400',
  fair: 'border-amber-600 bg-amber-500/10 dark:border-amber-400',
  low: 'border-rose-600 bg-rose-500/10 dark:border-rose-400',
  none: 'border-slate-500 bg-slate-500/10 dark:border-slate-400',
}
const bandBar: Record<ScoreBand, string> = {
  good: 'bg-emerald-600 dark:bg-emerald-400',
  fair: 'bg-amber-600 dark:bg-amber-400',
  low: 'bg-rose-600 dark:bg-rose-400',
  none: 'bg-slate-500 dark:bg-slate-400',
}

const errorText = (e: unknown, fallback: string) =>
  e && typeof e === 'object' && 'message' in e && typeof (e as { message: unknown }).message === 'string' ? (e as { message: string }).message : fallback

export default function AdminTutorActivityPage() {
  const [days, setDays] = useState(30)
  const [onlyLow, setOnlyLow] = useState(false)
  const [search, setSearch] = useState('')
  const q = useDebouncedValue(search, 300).trim().toLowerCase()
  const [all, setAll] = useState<TutorScore[] | null>(null)
  const [error, setError] = useState<unknown>(null)
  const [refreshing, setRefreshing] = useState(false)
  const [selected, setSelected] = useState<TutorScore | null>(null)
  const cacheKey = `admin-tutor-scorecard:${days}`

  const load = useCallback(async (d: number) => {
    setRefreshing(true)
    try {
      const out = await loadScorecard(d)
      setAll(out)
      setError(null)
      void writeOfflineCache(`admin-tutor-scorecard:${d}`, out)
    } catch (e) {
      setError(e)
    } finally {
      setRefreshing(false)
    }
  }, [])

  useEffect(() => {
    let cancelled = false
    setAll(null)
    setError(null)
    readOfflineCache<TutorScore[]>(cacheKey).then((cached) => {
      if (!cancelled && cached) setAll((prev) => prev ?? cached)
    })
    void load(days)
    return () => {
      cancelled = true
    }
  }, [days, cacheKey, load])

  const refresh = useCallback(() => {
    void load(days)
  }, [load, days])
  useOnlineSync(refresh)

  const flagged = useMemo(() => all?.filter((t) => t.active && scoreBand(tutorParts(t).score) === 'low').length ?? 0, [all])
  const shown = useMemo(
    () =>
      (all ?? []).filter(
        (t) => (!onlyLow || (t.active && scoreBand(tutorParts(t).score) === 'low')) && (q.length === 0 || t.name.toLowerCase().includes(q) || t.email.toLowerCase().includes(q))
      ),
    [all, onlyLow, q]
  )
  // A batch shared by two tutors shows in both cards: count each batch once in the totals.
  const summary = useMemo(() => {
    if (!all || all.length === 0) return null
    const batches = new Map(all.flatMap((t) => t.batches).map((b) => [b.id, b]))
    const vals = [...batches.values()]
    const due = vals.reduce((a, b) => a + b.due, 0)
    const marked = vals.reduce((a, b) => a + b.marked, 0)
    return {
      working: all.filter((t) => t.lastActive !== null).length,
      compliance: due === 0 ? null : (marked / due) * 100,
      toGrade: vals.reduce((a, b) => a + b.toGrade, 0),
      open: vals.reduce((a, b) => a + b.openDoubts, 0),
    }
  }, [all])

  return (
    <div className="space-y-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Tutor Scorecard</h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1">Registers, grading, doubts and marks for every tutor, ranked.</p>
        </div>
        <Button type="button" variant="outline" size="icon" aria-label="Refresh scorecard" onClick={refresh} disabled={refreshing}>
          <RotateCcw className={cn('h-4 w-4', refreshing && 'animate-spin')} />
        </Button>
      </div>

      <div className="inline-flex rounded-xl border border-border bg-card p-1">
        {periods.map((d) => (
          <button
            key={d}
            type="button"
            onClick={() => setDays(d)}
            aria-pressed={days === d}
            className={cn('rounded-lg px-4 py-1.5 text-sm font-medium transition', days === d ? 'bg-primary text-primary-foreground' : 'text-muted-foreground hover:text-foreground')}
          >
            {d} days
          </button>
        ))}
      </div>

      <div className="relative">
        <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
        <Input type="search" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Search tutor by name or email..." className="pl-9" aria-label="Search tutors" />
      </div>

      <div className="flex flex-wrap gap-2">
        <Chip selected={!onlyLow} onClick={() => setOnlyLow(false)}>
          All{all ? ` (${all.length})` : ''}
        </Chip>
        <Chip selected={onlyLow} onClick={() => setOnlyLow(true)}>
          Needs a look{all ? ` (${flagged})` : ''}
        </Chip>
      </div>

      {all === null && error === null ? (
        <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
          {Array.from({ length: 4 }).map((_, i) => (
            <Skeleton key={i} className="h-44 w-full rounded-2xl" />
          ))}
        </div>
      ) : all === null ? (
        <PageState isError error={errorText(error, 'Failed to load tutor activity')} onRetry={refresh} />
      ) : (
        <>
          {summary && (
            <>
              <div className="grid grid-cols-2 gap-3 md:grid-cols-4 md:gap-4">
                <StatTile label="Tutors active" value={`${summary.working}/${all.length}`} sub="Saved a register or graded" className="text-emerald-600 dark:text-emerald-400" />
                <StatTile label="Registers on time" value={formatScorePct(summary.compliance)} sub="Class days marked" className="text-blue-600 dark:text-blue-400" />
                <StatTile label="Waiting to be graded" value={String(summary.toGrade)} sub="Homework and tests" className="text-amber-600 dark:text-amber-400" />
                <StatTile label="Doubts still open" value={String(summary.open)} sub="In all batches" className="text-teal-600 dark:text-teal-400" />
              </div>
              <p className="text-xs text-muted-foreground">
                Score: {scoreWeights.attendance}% registers · {scoreWeights.grading}% grading · {scoreWeights.doubts}% doubts · {scoreWeights.marks}% marks
              </p>
            </>
          )}
          {shown.length === 0 ? (
            <PageState
              isEmpty
              emptyTitle={all.length === 0 ? 'No tutors yet' : 'No tutor matches'}
              emptyDescription={
                all.length === 0
                  ? 'Add tutors from the Tutors page to see their activity here.'
                  : onlyLow && q.length === 0
                    ? `Every tutor is doing fine for the last ${days} days.`
                    : 'Try another name, or switch back to All.'
              }
              emptyAction={
                all.length === 0
                  ? { label: 'Refresh', onClick: refresh, icon: <RotateCcw className="h-4 w-4" /> }
                  : {
                      label: 'Show all',
                      onClick: () => {
                        setSearch('')
                        setOnlyLow(false)
                      },
                      icon: <UserCog className="h-4 w-4" />,
                    }
              }
            />
          ) : (
            <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
              {shown.map((t, i) => (
                <TutorScoreCard key={t.id} tutor={t} rank={i + 1} onOpen={() => setSelected(t)} />
              ))}
            </div>
          )}
        </>
      )}

      <DialogBase
        open={selected !== null}
        onOpenChange={(open) => {
          if (!open) setSelected(null)
        }}
        title={selected?.name ?? ''}
        description={`Last ${days} days`}
        size="lg"
      >
        {selected && <TutorScoreDetails tutor={selected} />}
      </DialogBase>
    </div>
  )
}

function Chip({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-pressed={selected}
      className={cn(
        'rounded-full border px-3.5 py-1.5 text-sm font-medium transition',
        selected ? 'border-primary bg-primary text-primary-foreground' : 'border-border bg-card text-foreground hover:bg-accent'
      )}
    >
      {children}
    </button>
  )
}

function StatTile({ label, value, sub, className }: { label: string; value: string; sub?: string; className?: string }) {
  return (
    <div className="rounded-2xl border border-border/50 bg-card p-4">
      <p className={cn('text-2xl font-bold tabular-nums', className)}>{value}</p>
      <p className="mt-1 text-xs font-medium text-foreground">{label}</p>
      {sub && <p className="text-xs text-muted-foreground">{sub}</p>}
    </div>
  )
}

function Figure({ label, value, alert = false }: { label: string; value: string; alert?: boolean }) {
  return (
    <div className={cn('min-w-[84px] rounded-lg border px-2 py-1.5', alert ? 'border-rose-500/40 bg-rose-500/10' : 'border-border/50 bg-muted/50')}>
      <p className={cn('text-sm font-extrabold tabular-nums', alert && 'text-rose-700 dark:text-rose-400')}>{value}</p>
      <p className="text-xs text-muted-foreground whitespace-nowrap">{label}</p>
    </div>
  )
}

function ScoreDial({ score }: { score: number | null }) {
  const band = scoreBand(score)
  return (
    <div
      role="img"
      aria-label={score === null ? 'No score yet' : `Score ${score} out of 100`}
      className={cn('flex h-[52px] w-[52px] shrink-0 items-center justify-center rounded-full border-[2.5px] text-lg font-extrabold tabular-nums', bandBorder[band], bandText[band])}
    >
      {score === null ? '—' : score}
    </div>
  )
}

/** Ranked tutor card: score dial (coloured band), headline figures; tap opens the details sheet. */
function TutorScoreCard({ tutor: t, rank, onOpen }: { tutor: TutorScore; rank: number; onOpen: () => void }) {
  const parts = tutorParts(t)
  const band = scoreBand(parts.score)
  const due = tutorDue(t)
  const marked = tutorMarked(t)
  const compliance = tutorCompliance(t)
  const toGrade = tutorToGrade(t)
  const openDoubts = tutorOpenDoubts(t)
  return (
    <button type="button" onClick={onOpen} className="w-full rounded-2xl border border-border/50 bg-card p-4 text-left transition hover:border-border hover:shadow-lg">
      <div className="flex items-center gap-3">
        <ScoreDial score={parts.score} />
        <div className="min-w-0 flex-1">
          <p className="truncate text-base font-bold">
            #{rank}&nbsp;&nbsp;{t.name}
          </p>
          <p className="truncate text-xs text-muted-foreground">{t.lastActive ? `Last active ${formatDisplayDateIST(t.lastActive)}` : 'No activity in this period'}</p>
        </div>
        {!t.active ? <StatusBadge status="Inactive" variant="error" /> : band === 'low' ? <StatusBadge status="Needs a look" variant="warning" /> : null}
      </div>
      <div className="mt-4 flex flex-wrap gap-2">
        <Figure label="Batches · students" value={`${t.batches.length} · ${t.students}`} />
        <Figure label="Registers" value={compliance === null ? '—' : formatScorePct(compliance * 100)} alert={due - marked > 0} />
        <Figure label="Grading time" value={formatHours(t.gradingHours)} alert={(t.gradingHours ?? 0) > 72} />
        <Figure label="To grade" value={String(toGrade)} alert={toGrade >= 10} />
        <Figure label="First reply" value={formatHours(t.responseHours)} alert={(t.responseHours ?? 0) > 24} />
        <Figure label="Open doubts" value={String(openDoubts)} alert={openDoubts >= 5} />
        <Figure label="Avg marks" value={formatScorePct(t.marksPct)} />
      </div>
    </button>
  )
}

/** Sheet body: score breakdown, per-batch figures, Call / WhatsApp. (No admin chat route exists, so no Message.) */
function TutorScoreDetails({ tutor: t }: { tutor: TutorScore }) {
  const p = tutorParts(t)
  const phone = toWhatsAppNumber(t.phone)
  const saves = (t.qrSaves ?? 0) + (t.manualSaves ?? 0)
  const due = tutorDue(t)
  const marked = tutorMarked(t)
  const toGrade = tutorToGrade(t)
  const openDoubts = tutorOpenDoubts(t)
  const headline: Record<ScoreBand, string> = {
    good: 'On track',
    fair: 'Mostly on track',
    low: 'Needs a look',
    none: 'Not enough activity to score',
  }

  const part = (label: string, v: number | null, weight: number, detail: string) => {
    const band = v === null ? 'none' : scoreBand(Math.round(v * 100))
    return (
      <div className="space-y-1">
        <div className="flex items-center justify-between gap-2 text-sm font-medium">
          <span>
            {label} · {weight}%
          </span>
          <span className={cn('tabular-nums', bandText[band])}>{v === null ? 'No data' : Math.round(v * 100)}</span>
        </div>
        <div className="h-1.5 w-full overflow-hidden rounded-full bg-muted">
          <div className={cn('h-full rounded-full', bandBar[band])} style={{ width: `${(v ?? 0) * 100}%` }} />
        </div>
        <p className="text-xs text-muted-foreground">{detail}</p>
      </div>
    )
  }

  return (
    <div className="space-y-5">
      <div className="flex items-center gap-3">
        <ScoreDial score={p.score} />
        <p className="text-base font-semibold">{headline[scoreBand(p.score)]}</p>
      </div>
      {part('Registers', p.attendance, scoreWeights.attendance, `${marked} of ${due} class days marked · ${t.sheets} registers saved by ${t.name.split(' ')[0]}`)}
      {part('Grading', p.grading, scoreWeights.grading, `Median ${formatHours(t.gradingHours)} to grade (${t.graded} graded) · ${toGrade} waiting`)}
      {part(
        'Doubts',
        p.doubts,
        scoreWeights.doubts,
        `First reply in ${formatHours(t.responseHours)} (median) · ${openDoubts} open${t.doubtsAnswered !== null ? ` · ${t.doubtsAnswered} answered` : ''}`
      )}
      {part('Marks', p.marks, scoreWeights.marks, `Batch average ${formatScorePct(t.marksPct)} in exams this period`)}
      <p className="text-sm text-muted-foreground">
        Work set: {t.homework} homework · {t.tests} tests
        {saves > 0 ? ` · attendance ${t.qrSaves ?? 0} QR / ${t.manualSaves ?? 0} manual` : ''}
      </p>

      <div>
        <h3 className="mb-2 text-sm font-semibold uppercase tracking-wide text-muted-foreground">Batches</h3>
        {t.batches.length === 0 ? (
          <p className="text-sm text-muted-foreground">No active batches assigned.</p>
        ) : (
          <div className="space-y-2">
            {t.batches.map((b) => (
              <div key={b.id}>
                <p className="text-sm font-medium">{b.name}</p>
                <p className={cn('text-xs tabular-nums', b.due - b.marked > 0 ? 'text-destructive' : 'text-muted-foreground')}>
                  {[
                    `${b.students} students`,
                    `${b.marked}/${b.due} days marked`,
                    b.toGrade > 0 ? `${b.toGrade} to grade` : null,
                    b.openDoubts > 0 ? `${b.openDoubts} open doubts` : null,
                    b.marksPct !== null ? `avg ${formatScorePct(b.marksPct)}` : null,
                  ]
                    .filter(Boolean)
                    .join(' · ')}
                </p>
              </div>
            ))}
          </div>
        )}
      </div>

      {phone && (
        <div className="flex flex-wrap gap-2">
          {isStagingWhatsAppBlocked() ? (
            <Button disabled variant="outline" title="Outbound phone calls are sandboxed in staging">
              <Phone className="h-4 w-4" />
              Call (Sandboxed)
            </Button>
          ) : (
            <Button asChild variant="outline">
              <a href={`tel:+${phone}`}>
                <Phone className="h-4 w-4" />
                Call
              </a>
            </Button>
          )}
          {isStagingWhatsAppBlocked() ? (
            <Button disabled variant="outline" title="WhatsApp handoff is sandboxed in staging">
              <MessageCircle className="h-4 w-4" />
              WhatsApp (Sandboxed)
            </Button>
          ) : (
            <Button asChild className="bg-emerald-600 text-white hover:bg-emerald-600/90 shadow-emerald-600/25">
              <a href={`https://wa.me/${phone}?text=${encodeURIComponent(`Hello ${t.name}, this is SVR Tuition.`)}`} target="_blank" rel="noopener noreferrer">
                <MessageCircle className="h-4 w-4" />
                WhatsApp
              </a>
            </Button>
          )}
        </div>
      )}
    </div>
  )
}
