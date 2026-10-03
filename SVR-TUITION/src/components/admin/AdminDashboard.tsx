'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import Link from 'next/link'
import {
  Calendar,
  ChevronRight,
  ClipboardCheck,
  CreditCard,
  FileChartColumn,
  FileSpreadsheet,
  FileUp,
  Gauge,
  Grid3x3,
  History,
  Hourglass,
  IndianRupee,
  Link2,
  BarChart3,
  Search,
  ShieldAlert,
  ShieldCheck,
  UserCog,
  UserRound,
  Users,
  Wallet,
  Clock,
  type LucideIcon,
} from 'lucide-react'
import { Button } from '@/components/ui/button'
import { Skeleton } from '@/components/ui/skeleton'
import { TodayTuitionScheduleWidget } from '@/components/timings/TodayTuitionScheduleWidget'
import { useAdminScope } from '@/hooks/use-admin-scope'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { adminCanOpen } from '@/lib/admin-scope'
import {
  type AdminOverview,
  adminOverviewCacheKey,
  adminRiskCacheKey,
  overviewToJson,
  parseAdminOverview,
  visibleQuickActions,
  withPending,
} from '@/lib/admin-overview'
import { type AdminRisk, fetchAdminOverview, legacyDashboardOverview, loadAdminRisk } from '@/lib/admin-overview-data'
import { getTodayIST } from '@/lib/date-utils'
import { formatRupees } from '@/lib/finance-math'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { createClient } from '@/lib/supabase/client'
import { cn } from '@/lib/utils'
import type { TuitionTiming } from '@/types/database'

interface Dashboard {
  overview: AdminOverview
  todayTiming: TuitionTiming | null
}

interface CachedDashboard {
  overview: Record<string, unknown>
  todayTiming: TuitionTiming | null
}

const iconByPath: Record<string, LucideIcon> = {
  '/admin/search': Search,
  '/admin/finance': Wallet,
  '/admin/tutor-activity': Gauge,
  '/admin/activity': History,
  '/admin/import': FileUp,
  '/admin/capacity': Grid3x3,
  '/admin/report-cards': FileChartColumn,
  '/admin/access': ShieldCheck,
  '/admin/timings': Clock,
  '/admin/analytics': BarChart3,
  '/admin/sheets': FileSpreadsheet,
  '/admin/linking': Link2,
}

const tone: Record<string, { bg: string; fg: string; border: string }> = {
  blue: { bg: 'bg-blue-500/12 dark:bg-blue-400/20', fg: 'text-blue-600 dark:text-blue-300', border: 'border-blue-500/30 dark:border-blue-400/40' },
  emerald: { bg: 'bg-emerald-500/12 dark:bg-emerald-400/20', fg: 'text-emerald-600 dark:text-emerald-300', border: 'border-emerald-500/30 dark:border-emerald-400/40' },
  teal: { bg: 'bg-teal-500/12 dark:bg-teal-400/20', fg: 'text-teal-600 dark:text-teal-300', border: 'border-teal-500/30 dark:border-teal-400/40' },
  slate: { bg: 'bg-slate-500/12 dark:bg-slate-400/20', fg: 'text-slate-600 dark:text-slate-300', border: 'border-slate-500/30 dark:border-slate-400/40' },
  cyan: { bg: 'bg-cyan-500/12 dark:bg-cyan-400/20', fg: 'text-cyan-600 dark:text-cyan-300', border: 'border-cyan-500/30 dark:border-cyan-400/40' },
  indigo: { bg: 'bg-indigo-500/12 dark:bg-indigo-400/20', fg: 'text-indigo-600 dark:text-indigo-300', border: 'border-indigo-500/30 dark:border-indigo-400/40' },
  rose: { bg: 'bg-rose-500/12 dark:bg-rose-400/20', fg: 'text-rose-600 dark:text-rose-300', border: 'border-rose-500/30 dark:border-rose-400/40' },
  violet: { bg: 'bg-violet-500/12 dark:bg-violet-400/20', fg: 'text-violet-600 dark:text-violet-300', border: 'border-violet-500/30 dark:border-violet-400/40' },
  amber: { bg: 'bg-amber-500/12 dark:bg-amber-400/20', fg: 'text-amber-600 dark:text-amber-300', border: 'border-amber-500/30 dark:border-amber-400/40' },
}

/** The shell tab roots (students / tutors / batches / payments) plus parents: the people & money areas. */
const coreLinks: { path: string; label: string; icon: LucideIcon; color: string }[] = [
  { path: '/admin/students', label: 'Students', icon: Users, color: 'blue' },
  { path: '/admin/tutors', label: 'Tutors', icon: UserCog, color: 'teal' },
  { path: '/admin/parents', label: 'Parents', icon: UserRound, color: 'violet' },
  { path: '/admin/batches', label: 'Batches', icon: Calendar, color: 'indigo' },
  { path: '/admin/payments', label: 'Payments', icon: CreditCard, color: 'amber' },
]

async function loadDashboard(): Promise<Dashboard> {
  const supabase = createClient()
  // admin_overview() + today's centre timing in one parallel round.
  const [overview, timing] = await Promise.all([
    fetchAdminOverview(supabase),
    supabase.from('tuition_timings').select('*').eq('date', getTodayIST()).is('batch_id', null).maybeSingle(),
  ])
  if (timing.error) throw timing.error
  return { overview: overview ?? (await legacyDashboardOverview(supabase)), todayTiming: (timing.data as TuitionTiming | null) ?? null }
}

export function AdminDashboard() {
  const scope = useAdminScope()
  const can = useCallback((path: string) => adminCanOpen(scope, path), [scope])
  const [data, setData] = useState<Dashboard | null>(null)
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [risk, setRisk] = useState<AdminRisk | null>(null)
  const [riskLoading, setRiskLoading] = useState(false)
  const canRisk = can('/admin/analytics')

  const load = useCallback(async () => {
    setRefreshing(true)
    try {
      const d = await loadDashboard()
      setData(d)
      setError(null)
      void writeOfflineCache<CachedDashboard>(adminOverviewCacheKey, { overview: overviewToJson(d.overview), todayTiming: d.todayTiming })
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Failed to load dashboard')
    } finally {
      setLoading(false)
      setRefreshing(false)
    }
  }, [])

  // The churn scan is heavy: load once per mount (and on refresh), never on every refocus. Same cache key as
  // Analytics, so opening the radar afterwards paints instantly.
  const loadRisk = useCallback(async () => {
    setRiskLoading(true)
    try {
      const r = await loadAdminRisk(createClient())
      setRisk(r)
      void writeOfflineCache<AdminRisk>(adminRiskCacheKey, r)
    } catch {
      // keep the cached scan (if any); the card says the scan is unavailable otherwise
    } finally {
      setRiskLoading(false)
    }
  }, [])

  useEffect(() => {
    let cancelled = false
    void (async () => {
      const cached = await readOfflineCache<CachedDashboard>(adminOverviewCacheKey)
      if (!cancelled && cached && !data) {
        setData({ overview: parseAdminOverview(cached.overview), todayTiming: cached.todayTiming ?? null })
        setLoading(false)
      }
      await load()
    })()
    return () => {
      cancelled = true
    }
  }, [load])

  useEffect(() => {
    if (!canRisk) return
    let cancelled = false
    void (async () => {
      const cached = await readOfflineCache<AdminRisk>(adminRiskCacheKey)
      if (!cancelled && cached) setRisk(cached)
      await loadRisk()
    })()
    return () => {
      cancelled = true
    }
  }, [canRisk, loadRisk])

  const refreshAll = useCallback(() => {
    void load()
    if (canRisk) void loadRisk()
  }, [load, loadRisk, canRisk])
  useOnlineSync(refreshAll)

  // Live pending tile: only while mounted, only when the RPC supplies the pending numbers.
  const livePending = data?.overview.pendingCount != null && can('/admin/payments')
  const debounceRef = useRef<ReturnType<typeof setTimeout> | null>(null)
  useEffect(() => {
    if (!livePending) return
    const supabase = createClient()
    let alive = true
    const onChange = () => {
      // A bulk import fires one event per row: collapse the burst into one RPC.
      if (debounceRef.current) clearTimeout(debounceRef.current)
      debounceRef.current = setTimeout(async () => {
        try {
          const o = await fetchAdminOverview(supabase)
          if (alive && o) setData((prev) => (prev ? { ...prev, overview: withPending(prev.overview, o.pendingCount, o.pendingAmount) } : prev))
        } catch {
          // Offline / transient: the next refresh catches up.
        }
      }, 2000)
    }
    let channel: ReturnType<typeof supabase.channel> | null = null
    try {
      channel = supabase
        .channel('admin-dashboard-pending')
        .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'payments', filter: 'status=eq.pending' }, onChange)
        .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'payments', filter: 'status=eq.pending' }, onChange)
        .subscribe()
    } catch {
      // Realtime unavailable: the tile still refreshes on reload.
    }
    return () => {
      alive = false
      if (debounceRef.current) clearTimeout(debounceRef.current)
      if (channel) void supabase.removeChannel(channel)
    }
  }, [livePending])

  const o = data?.overview
  const actions = useMemo(() => visibleQuickActions(scope), [scope])
  const core = useMemo(() => coreLinks.filter((l) => can(l.path)), [can])

  return (
    <div className="space-y-4 lg:space-y-6">
      {can('/admin/search') && (
        <Link
          href="/admin/search"
          aria-label="Search students, tutors, parents and batches"
          className="flex min-h-11 items-center gap-2 rounded-xl border border-border/60 bg-background px-4 py-2.5 text-sm text-muted-foreground shadow-sm transition-colors hover:border-border hover:bg-muted/40"
        >
          <Search className="h-4 w-4 shrink-0" />
          <span className="truncate">Search students, tutors, parents...</span>
        </Link>
      )}

      {loading && !data ? (
        <div className="space-y-4">
          <Skeleton className="h-28 w-full rounded-2xl" />
          <Skeleton className="h-40 w-full rounded-2xl" />
          <Skeleton className="h-52 w-full rounded-2xl" />
        </div>
      ) : error && !data ? (
        <div className="rounded-2xl border border-destructive/30 bg-destructive/5 p-6 text-center">
          <p className="text-sm font-medium text-foreground">Could not load the dashboard</p>
          <p className="mt-1 text-xs text-muted-foreground">{error}</p>
          <Button className="mt-4" variant="outline" onClick={refreshAll}>
            Try again
          </Button>
        </div>
      ) : o ? (
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
          {can('/admin/finance') && (
            <HeroTile
              href="/admin/finance"
              label="Month revenue"
              value={formatRupees(o.monthRevenue)}
              sub="Collected this month"
              icon={IndianRupee}
              color="emerald"
            />
          )}
          {o.pendingCount != null && can('/admin/payments') && (
            <HeroTile
              href="/admin/payments"
              label="Pending dues"
              value={formatRupees(o.pendingAmount ?? 0)}
              sub={`${o.pendingCount} payment${o.pendingCount === 1 ? '' : 's'} pending`}
              icon={Hourglass}
              color="amber"
            />
          )}
          {o.attendance && (
            <div className="sm:col-span-2">
              <AttendanceTodayCard counts={o.attendance} />
            </div>
          )}
          <div className="sm:col-span-2">
            <PeopleCountsCard overview={o} can={can} />
          </div>
          {can('/admin/analytics') && (
            <div className="sm:col-span-2">
              <AtRiskCard risk={risk} loading={riskLoading && !risk} />
            </div>
          )}
          {(actions.length > 0 || core.length > 0) && (
            <div className="sm:col-span-2 lg:col-span-4">
              <QuickActionsCard core={core} actions={actions} />
            </div>
          )}
          <div className="sm:col-span-2 lg:col-span-4">
            <TodayTuitionScheduleWidget timing={data?.todayTiming ?? null} role="admin" manageHref="/admin/timings" />
          </div>
        </div>
      ) : null}

      {refreshing && data && <p className="text-center text-xs text-muted-foreground">Refreshing...</p>}
    </div>
  )
}

function Panel({ children, className, tint }: { children: React.ReactNode; className?: string; tint?: string }) {
  const t = tint ? tone[tint] : null
  return (
    <div className={cn('h-full rounded-2xl border p-4 lg:p-5', t ? cn(t.bg, t.border) : 'border-border/60 bg-card', className)}>{children}</div>
  )
}

function HeroTile({ href, label, value, sub, icon: Icon, color }: { href: string; label: string; value: string; sub: string; icon: LucideIcon; color: string }) {
  const t = tone[color]
  return (
    <Link href={href} aria-label={`${label} ${value}, ${sub}`} className="block transition-transform hover:-translate-y-0.5">
      <Panel tint={color}>
        <div className="flex items-center gap-2">
          <span className={cn('inline-flex h-8 w-8 items-center justify-center rounded-lg', t.bg)}>
            <Icon className={cn('h-[18px] w-[18px]', t.fg)} />
          </span>
          <p className={cn('text-sm font-semibold', t.fg)}>{label}</p>
        </div>
        <p className="mt-2 truncate text-2xl font-bold tabular-nums tracking-tight text-foreground">{value}</p>
        <p className="mt-0.5 text-xs text-muted-foreground tabular-nums">{sub}</p>
      </Panel>
    </Link>
  )
}

/** Today's attendance marks as one stacked bar (present / late / absent) plus legend. */
function AttendanceTodayCard({ counts }: { counts: NonNullable<AdminOverview['attendance']> }) {
  const a = counts
  const rate = a.total === 0 ? 0 : Math.round((a.present / a.total) * 100)
  const parts = [
    { label: 'Present', n: a.present, color: 'bg-green-500' },
    { label: 'Late', n: a.late, color: 'bg-amber-500' },
    { label: 'Absent', n: a.absent, color: 'bg-rose-500' },
  ]
  const rateClass = rate >= 80 ? 'text-green-600 dark:text-green-400' : rate >= 60 ? 'text-amber-600 dark:text-amber-400' : 'text-rose-600 dark:text-rose-400'
  return (
    <Panel>
      <div className="flex items-center gap-2">
        <ClipboardCheck className="h-[18px] w-[18px] text-muted-foreground" />
        <p className="flex-1 text-sm font-semibold">Today&apos;s attendance</p>
        {a.total > 0 && <p className={cn('text-sm font-semibold tabular-nums', rateClass)}>{rate}% present</p>}
      </div>
      {a.total === 0 ? (
        <p className="mt-2 text-xs text-muted-foreground">No attendance marked yet today.</p>
      ) : (
        <>
          <div className="mt-3 flex h-2.5 overflow-hidden rounded-full bg-muted" role="img" aria-label={`${a.present} present, ${a.late} late, ${a.absent} absent`}>
            {parts.filter((p) => p.n > 0).map((p) => (
              <div key={p.label} className={p.color} style={{ flex: p.n }} />
            ))}
          </div>
          <div className="mt-2 flex flex-wrap gap-x-4 gap-y-1">
            {parts.map((p) => (
              <span key={p.label} className="inline-flex items-center gap-1.5 text-xs text-muted-foreground tabular-nums">
                <span className={cn('h-2 w-2 rounded-full', p.color)} />
                {p.label} {p.n}
              </span>
            ))}
          </div>
        </>
      )}
    </Panel>
  )
}

function PeopleCountsCard({ overview: o, can }: { overview: AdminOverview; can: (p: string) => boolean }) {
  const items = [
    can('/admin/students') && { label: 'Students', value: String(o.studentsActive), icon: Users, color: 'blue', path: '/admin/students' },
    can('/admin/tutors') && { label: 'Tutors', value: String(o.tutorsActive), icon: UserCog, color: 'teal', path: '/admin/tutors' },
    can('/admin/parents') && { label: 'Parents', value: o.parentsTotal == null ? '—' : String(o.parentsTotal), icon: UserRound, color: 'violet', path: '/admin/parents' },
    can('/admin/batches') && { label: 'Batches', value: String(o.batchesActive), icon: Calendar, color: 'indigo', path: '/admin/batches' },
  ].filter(Boolean) as { label: string; value: string; icon: LucideIcon; color: string; path: string }[]
  if (items.length === 0) return null
  return (
    <Panel>
      <div className="grid grid-cols-2 gap-2 lg:grid-cols-4">
        {items.map((p) => (
          <Link
            key={p.path}
            href={p.path}
            aria-label={`${p.value} active ${p.label.toLowerCase()}`}
            className="flex min-h-11 items-center gap-2 rounded-xl bg-muted/50 p-2.5 transition-colors hover:bg-muted"
          >
            <p.icon className={cn('h-[18px] w-[18px] shrink-0', tone[p.color].fg)} />
            <span className="min-w-0">
              <span className="block truncate text-lg font-bold leading-tight tabular-nums">{p.value}</span>
              <span className="block truncate text-xs text-muted-foreground">{p.label}</span>
            </span>
          </Link>
        ))}
      </div>
    </Panel>
  )
}

/** Churn alert: flagged count + the three highest-risk names, tap through to the Analytics radar. */
function AtRiskCard({ risk: r, loading }: { risk: AdminRisk | null; loading: boolean }) {
  const n = r?.risks.length ?? 0
  const color = n === 0 ? 'emerald' : 'rose'
  const top = r ? r.risks.slice(0, 3).map((s) => r.names[s.studentId] ?? 'Student') : []
  const Icon = n === 0 && r ? ShieldCheck : ShieldAlert
  return (
    <Link href="/admin/analytics" aria-label={n === 0 ? 'At-risk students: none. Open analytics' : `${n} at-risk students. Open analytics`} className="block h-full transition-transform hover:-translate-y-0.5">
      <Panel tint={r ? color : undefined}>
        <div className="flex items-center gap-2">
          <Icon className={cn('h-[18px] w-[18px]', r ? tone[color].fg : 'text-muted-foreground')} />
          <p className="flex-1 text-sm font-semibold">At-risk students</p>
          {r && <p className={cn('text-lg font-bold tabular-nums', tone[color].fg)}>{n}</p>}
          <ChevronRight className="h-4 w-4 text-muted-foreground" />
        </div>
        <div className="mt-2 space-y-1">
          {loading ? (
            <>
              <Skeleton className="h-3 w-3/4" />
              <Skeleton className="h-3 w-1/2" />
            </>
          ) : !r ? (
            <p className="text-xs text-muted-foreground">Risk scan unavailable right now. Pull to refresh.</p>
          ) : n === 0 ? (
            <p className="text-xs text-muted-foreground">No students show warning signs.</p>
          ) : (
            <>
              {top.map((name, i) => (
                <p key={i} className="truncate text-xs">
                  {name}
                </p>
              ))}
              {n > 3 && <p className="text-xs text-muted-foreground tabular-nums">+{n - 3} more on the risk radar</p>}
            </>
          )}
        </div>
      </Panel>
    </Link>
  )
}

function QuickActionsCard({ core, actions }: { core: typeof coreLinks; actions: ReturnType<typeof visibleQuickActions> }) {
  const tiles = [...core, ...actions.map((a) => ({ path: a.path, label: a.label, icon: iconByPath[a.path] ?? Link2, color: a.color }))]
  return (
    <Panel>
      <p className="text-sm font-semibold">Quick actions</p>
      <div className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-6">
        {tiles.map((a) => (
          <Link
            key={a.path}
            href={a.path}
            aria-label={a.label}
            className="flex min-h-[84px] flex-col items-center justify-center gap-1.5 rounded-xl bg-muted/50 px-1 py-2 text-center transition-colors hover:bg-muted"
          >
            <span className={cn('inline-flex h-9 w-9 items-center justify-center rounded-lg', tone[a.color].bg)}>
              <a.icon className={cn('h-[18px] w-[18px]', tone[a.color].fg)} />
            </span>
            <span className="line-clamp-2 text-xs">{a.label}</span>
          </Link>
        ))}
      </div>
    </Panel>
  )
}
