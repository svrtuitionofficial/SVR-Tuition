'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { useRouter } from 'next/navigation'
import { AlertTriangle, Calendar, CheckCircle2, Search, SearchX, Users, X } from 'lucide-react'
import { Input } from '@/components/ui/input'
import { SelectField } from '@/components/ui/select-field'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { PageState } from '@/components/ui/PageState'
import { ListSkeleton } from '@/components/ui/skeleton'
import { StudentQuickSheet, type QuickStudent } from '@/components/students/StudentQuickSheet'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { getDaysAgoIST, getISTDateParts } from '@/lib/date-utils'
import { isPaidLikePaymentStatus, isPendingPaymentStatus } from '@/lib/payment-status'
import { loadChurnRisk, type RiskFlag, type StudentRisk } from '@/lib/churn-risk'
import {
  LOW_ATTENDANCE_PERCENT,
  absentStreakOf,
  assessAttention,
  attentionName,
  filterAttentionStudents,
  marksTrendOf,
  rankNeedsAttention,
  type AttentionStudent,
} from '@/lib/students-attention'
import { cn } from '@/lib/utils'

type Row = Record<string, any>

/** An unpaid month only counts against the student after the default due day (matches churn-risk / reminders). */
const FEE_DUE_DAY = 10

interface Roster {
  batches: Array<{ id: string; name: string }>
  students: AttentionStudent[]
  /** Attendance, marks, fees or the dropout radar could not be read: some signals are missing. */
  partial: boolean
}

type View = 'attention' | 'all'

const str = (v: unknown): string | null => (typeof v === 'string' && v.trim() ? v.trim() : null)

/** Every row of a paged query (PostgREST caps a response at 1000). */
async function all(page: (from: number, to: number) => PromiseLike<{ data: Row[] | null; error: unknown }>, cap = 20000): Promise<Row[]> {
  const rows: Row[] = []
  for (let from = 0; from < cap; from += 1000) {
    const { data, error } = await page(from, from + 999)
    if (error) throw error
    rows.push(...(data ?? []))
    if ((data ?? []).length < 1000) break
  }
  return rows
}

/** `.in()` lists of 200 ids, in parallel. */
async function chunked(ids: string[], query: (chunk: string[]) => Promise<Row[]>): Promise<Row[]> {
  const parts: Promise<Row[]>[] = []
  for (let i = 0; i < ids.length; i += 200) parts.push(query(ids.slice(i, i + 200)))
  return (await Promise.all(parts)).flat()
}

/** Decorating reads: a missing table/column (or RLS denial) hides that signal instead of failing the roster. */
async function optional<T>(p: Promise<T>): Promise<T | null> {
  try {
    return await p
  } catch {
    return null
  }
}

const unwrap = async (p: PromiseLike<{ data: Row[] | null; error: unknown }>): Promise<Row[]> => {
  const { data, error } = await p
  if (error) throw error
  return data ?? []
}

async function loadRoster(supabase: ReturnType<typeof createClient>, uid: string): Promise<Roster> {
  const links = await unwrap(supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid))
  const linked = [...new Set(links.map((l) => String(l.batch_id ?? '')).filter(Boolean))]
  if (linked.length === 0) return { batches: [], students: [], partial: false }

  const [batchRows, enrollmentRows] = await Promise.all([
    unwrap(supabase.from('batches').select('id, name').in('id', linked).eq('is_active', true).order('name')),
    all((f, t) => supabase.from('enrollments').select('batch_id, student_id').in('batch_id', linked).eq('is_active', true).order('student_id').order('batch_id').range(f, t), 5000),
  ])
  const batches = batchRows.map((b) => ({ id: String(b.id ?? ''), name: String(b.name ?? '') }))
  const active = new Set(batches.map((b) => b.id))
  const enrolled = enrollmentRows.filter((e) => active.has(String(e.batch_id)))
  const ids = [...new Set(enrolled.map((e) => String(e.student_id ?? '')).filter(Boolean))]
  if (ids.length === 0) return { batches, students: [], partial: false }

  const now = getISTDateParts()
  const d30 = getDaysAgoIST(30)
  const [profiles, attendance, marks, payments, churn] = await Promise.all([
    chunked(ids, (c) => unwrap(supabase.from('profiles').select('id, full_name, email, phone, father_phone, mother_phone, avatar_url').in('id', c).eq('is_active', true))),
    optional(all((f, t) => supabase.from('attendance').select('student_id, date, status').in('batch_id', [...active]).gte('date', getDaysAgoIST(42)).order('id').range(f, t))),
    optional(
      chunked(ids, (c) =>
        all((f, t) => supabase.from('marks').select('student_id, score, created_at, exam:exam_id(total_marks)').in('student_id', c).gte('created_at', `${getDaysAgoIST(180)}T00:00:00+05:30`).order('created_at', { ascending: false }).range(f, t), 5000)
      )
    ),
    optional(chunked(ids, (c) => unwrap(supabase.from('payments').select('student_id, status, proof_url, transaction_id').in('student_id', c).eq('month', now.month).eq('year', now.year).limit(1000)))),
    // Homework streak, last-test and overdue-fee flags: the shared dropout radar, not a second copy of it.
    optional(Promise.all(Array.from({ length: Math.ceil(ids.length / 200) }, (_, i) => loadChurnRisk(supabase, ids.slice(i * 200, i * 200 + 200)))).then((r) => r.flat())),
  ])
  const feeDayPassed = now.day > FEE_DUE_DAY
  const students = fold(profiles, enrolled, attendance, marks, payments, churn, d30, feeDayPassed)
  return { batches, students, partial: attendance == null || marks == null || payments == null || churn == null }
}

function fold(profiles: Row[], enrolled: Row[], attendance: Row[] | null, marks: Row[] | null, payments: Row[] | null, churn: StudentRisk[] | null, d30: string, feeDayPassed: boolean): AttentionStudent[] {
  const by = (rows: Row[] | null) => {
    const m = new Map<string, Row[]>()
    for (const r of rows ?? []) {
      const k = String(r.student_id ?? '')
      if (!m.has(k)) m.set(k, [])
      m.get(k)!.push(r)
    }
    return m
  }
  const batchesOf = new Map<string, string[]>()
  for (const e of enrolled) {
    const sid = String(e.student_id ?? '')
    const b = String(e.batch_id ?? '')
    const list = batchesOf.get(sid) ?? []
    if (!list.includes(b)) list.push(b)
    batchesOf.set(sid, list)
  }
  const attBy = by(attendance)
  const marksBy = by(marks)
  const fees = new Map<string, 'paid' | 'awaiting'>()
  for (const p of payments ?? []) {
    const id = String(p.student_id ?? '')
    if (isPaidLikePaymentStatus(p.status)) {
      fees.set(id, 'paid')
    } else if (fees.get(id) !== 'paid' && isPendingPaymentStatus(p.status) && (str(p.proof_url) || str(p.transaction_id))) {
      fees.set(id, 'awaiting')
    }
  }
  const churnBy = new Map<string, Partial<Record<RiskFlag, string>>>()
  for (const r of churn ?? []) {
    const m: Partial<Record<RiskFlag, string>> = {}
    for (let i = 0; i < r.flags.length && i < r.reasons.length; i++) m[r.flags[i]] = r.reasons[i]
    churnBy.set(r.studentId, m)
  }

  return profiles
    .map((p): AttentionStudent => {
      const id = String(p.id ?? '')
      const att = [...(attBy.get(id) ?? [])].sort((a, b) => String(b.date ?? '').localeCompare(String(a.date ?? '')))
      const recent = att.filter((a) => String(a.date ?? '') >= d30)
      const attended = recent.filter((a) => a.status === 'present' || a.status === 'late').length
      const pct = attendance != null && recent.length ? Math.round((attended / recent.length) * 100) : null
      const pcts = (marksBy.get(id) ?? []).map((m) => {
        const exam = Array.isArray(m.exam) ? m.exam[0] : m.exam
        const total = Number(exam?.total_marks ?? 0)
        return (Number(m.score ?? 0) / (total || 100)) * 100
      })
      const fee = payments == null ? null : (fees.get(id) ?? 'due')
      const a = assessAttention({
        attendancePct: pct,
        absentStreak: absentStreakOf(att.map((r) => r.status as string | null)),
        marksDelta: marksTrendOf(pcts),
        feeDue: fee === 'due' && feeDayPassed,
        churn: churnBy.get(id) ?? {},
      })
      return {
        id,
        fullName: str(p.full_name),
        email: String(p.email ?? ''),
        phone: str(p.phone),
        parentPhone: str(p.father_phone) ?? str(p.mother_phone),
        avatarUrl: str(p.avatar_url),
        batchIds: batchesOf.get(id) ?? [],
        attendancePct: pct,
        fee,
        risk: a.score,
        reasons: a.reasons,
      }
    })
    .sort((a, b) => attentionName(a).toLowerCase().localeCompare(attentionName(b).toLowerCase()))
}

/** Tutor "My Students": everyone across active batches, ranked by who needs attention first (port of Flutter students_screen.dart). */
export default function TutorStudentsPageClient() {
  const supabase = createClient()
  const router = useRouter()
  const [data, setData] = useState<Roster | null>(null)
  const [fromCache, setFromCache] = useState(false)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [view, setView] = useState<View>('attention')
  const [batch, setBatch] = useState<string | null>(null)
  const [search, setSearch] = useState('')
  const [quick, setQuick] = useState<QuickStudent | null>(null)
  const [quickOpen, setQuickOpen] = useState(false)

  const fetchData = useCallback(async () => {
    const {
      data: { user },
    } = await supabase.auth.getUser()
    if (!user) {
      setLoading(false)
      return
    }
    const cacheKey = `offline:tutor-students:v1:${user.id}`
    const cached = await readOfflineCache<Roster>(cacheKey)
    if (cached) {
      setData(cached)
      setFromCache(true)
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) return
    }
    try {
      const roster = await loadRoster(supabase, user.id)
      setData(roster)
      setFromCache(false)
      setError(null)
      await writeOfflineCache(cacheKey, roster, 20 * 60 * 1000)
    } catch (err) {
      if (!cached) setError(err instanceof Error ? err.message : 'Could not load students')
    } finally {
      setLoading(false)
    }
  }, [supabase])

  useEffect(() => {
    fetchData()
  }, [fetchData])
  useOnlineSync(fetchData)

  const allStudents = useMemo(() => data?.students ?? [], [data])
  const batches = useMemo(() => data?.batches ?? [], [data])
  const attention = useMemo(() => rankNeedsAttention(allStudents), [allStudents])
  const batchName = useMemo(() => new Map(batches.map((b) => [b.id, b.name])), [batches])
  // A batch this tutor no longer teaches (stale cache) shows everyone instead of an empty list.
  const batchKey = batch && batchName.has(batch) ? batch : null
  const shown = useMemo(() => filterAttentionStudents(view === 'attention' ? attention : allStudents, { query: search, batchId: batchKey }), [view, attention, allStudents, search, batchKey])
  const filtering = search.trim().length > 0 || batchKey != null

  const clearFilters = () => {
    setSearch('')
    setBatch(null)
  }

  const openStudent = (s: AttentionStudent) => {
    setQuick({ id: s.id, fullName: s.fullName, email: s.email, avatarUrl: s.avatarUrl })
    setQuickOpen(true)
  }

  const placeholder = () => {
    if (loading && !data) return <ListSkeleton />
    if (error && !data) return <PageState isError error={error} onRetry={fetchData} />
    if (batches.length === 0) {
      return <PageState isEmpty emptyTitle="No batches assigned yet" emptyDescription="Ask an admin to link you to a batch first." emptyAction={{ label: 'Contact admin', onClick: () => router.push('/contact'), icon: <Calendar className="h-4 w-4" /> }} />
    }
    if (allStudents.length === 0) {
      return <PageState isEmpty emptyTitle="No students yet" emptyDescription="Students appear here once they are enrolled in your batches." emptyAction={{ label: 'View my batches', onClick: () => router.push('/tutor/batches'), icon: <Users className="h-4 w-4" /> }} />
    }
    if (filtering) {
      return <PageState isEmpty emptyTitle="No students match" emptyDescription="Try another name, phone number or batch." emptyAction={{ label: 'Clear filters', onClick: clearFilters, icon: <SearchX className="h-4 w-4" /> }} />
    }
    return (
      <PageState
        isEmpty
        emptyTitle="Everyone is on track"
        emptyDescription="No absence streaks, falling marks, missed homework or overdue fees right now."
        emptyAction={{ label: 'View all students', onClick: () => setView('all'), icon: <CheckCircle2 className="h-4 w-4" /> }}
      />
    )
  }

  return (
    <div className="space-y-6">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-indigo-50 via-white to-sky-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-indigo-500/10 blur-3xl" />
        <div className="relative">
          <h1 className="text-2xl font-bold tracking-tight text-foreground sm:text-3xl">My Students</h1>
          <p className="mt-1 text-sm text-muted-foreground">Everyone across your active batches, ranked by who needs attention first.</p>
        </div>
      </section>

      <div className="space-y-3">
        <div className="grid grid-cols-2 gap-1 rounded-xl bg-muted p-1 md:max-w-sm" role="tablist" aria-label="View">
          {(
            [
              ['attention', 'Needs attention'],
              ['all', 'All students'],
            ] as Array<[View, string]>
          ).map(([v, label]) => (
            <button key={v} type="button" role="tab" aria-selected={view === v} onClick={() => setView(v)} className={cn('h-9 rounded-lg text-sm font-medium transition', view === v ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground')}>
              {label}
            </button>
          ))}
        </div>
        <div className="flex flex-col gap-3 md:flex-row">
          <div className="relative flex-1">
            <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
            <Input type="search" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Search by name or phone" className="rounded-xl pl-9 pr-9" aria-label="Search students" />
            {search && (
              <button type="button" aria-label="Clear search" onClick={() => setSearch('')} className="absolute right-2 top-1/2 -translate-y-1/2 rounded-md p-1 text-muted-foreground hover:text-foreground">
                <X className="h-4 w-4" />
              </button>
            )}
          </div>
          {batches.length > 1 && (
            <SelectField value={batchKey ?? ''} onChange={(e) => setBatch(e.target.value || null)} aria-label="Filter by batch" className="md:w-64">
              <option value="">All batches</option>
              {batches.map((b) => (
                <option key={b.id} value={b.id}>
                  {b.name}
                </option>
              ))}
            </SelectField>
          )}
        </div>
        {data && allStudents.length > 0 && (
          <p className="text-xs tabular-nums text-muted-foreground">
            {view === 'attention' ? `${shown.length} need attention` : `${shown.length} of ${allStudents.length} students`}
            {fromCache ? ' · offline copy' : ''}
          </p>
        )}
        {data?.partial && (
          <div className="flex items-start gap-2 rounded-xl border border-amber-200 bg-amber-50 p-3 text-sm text-amber-700 dark:border-amber-500/35 dark:bg-amber-500/10 dark:text-amber-400">
            <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-600" />
            <span>Some signals (attendance, marks, homework or fees) could not load. Pull to refresh.</span>
          </div>
        )}
      </div>

      {shown.length === 0 ? (
        placeholder()
      ) : (
        <div className="space-y-2">
          {shown.map((s) => {
            const name = attentionName(s)
            const pct = s.attendancePct
            const pctColor = pct == null ? 'text-muted-foreground' : pct >= LOW_ATTENDANCE_PERCENT ? 'text-green-600 dark:text-green-400' : pct >= 50 ? 'text-amber-600 dark:text-amber-400' : 'text-red-600 dark:text-red-400'
            const subtitle = s.batchIds.map((b) => batchName.get(b)).filter(Boolean).join(', ') || s.email
            return (
              <button
                key={s.id}
                type="button"
                onClick={() => openStudent(s)}
                aria-label={`${name}${s.reasons.length ? `, ${s.reasons.join(', ')}` : ''}. Open summary`}
                className="flex w-full items-center gap-3 rounded-2xl border border-border/60 bg-card p-3 text-left shadow-sm transition hover:bg-accent/40"
              >
                <UserAvatar name={name} avatarUrl={s.avatarUrl} size="md" />
                <div className="min-w-0 flex-1">
                  <p className="truncate text-sm font-semibold text-foreground">{name}</p>
                  <p className="truncate text-xs text-muted-foreground">{subtitle}</p>
                  <div className="mt-1 flex flex-wrap gap-1">
                    {s.reasons.map((r, i) => (
                      <StatusBadge key={i} status={r} variant={i === 0 && s.risk >= 3 ? 'error' : 'warning'} />
                    ))}
                    {s.reasons.length === 0 && (s.fee === 'awaiting' ? <StatusBadge status="Fee awaiting approval" variant="info" /> : <StatusBadge status="On track" variant="success" />)}
                  </div>
                </div>
                {pct != null && (
                  <div className="shrink-0 text-right">
                    <p className={cn('text-base font-bold tabular-nums', pctColor)}>{pct}%</p>
                    <p className="text-[11px] text-muted-foreground">30 days</p>
                  </div>
                )}
              </button>
            )
          })}
        </div>
      )}

      <StudentQuickSheet
        student={quick}
        open={quickOpen}
        onOpenChange={setQuickOpen}
        onChat={(qs) => router.push(`/tutor/chat?student=${encodeURIComponent(qs.id)}`)}
        onRecordFee={(qs) => router.push(`/tutor/fees?studentId=${encodeURIComponent(qs.id)}`)}
      />
    </div>
  )
}
