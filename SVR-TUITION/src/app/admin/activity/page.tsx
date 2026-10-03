'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { ChevronDown, CirclePlus, CircleCheck, CircleX, History, Info, PenLine, RefreshCw, RotateCcw, Trash2, type LucideIcon } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { PageState } from '@/components/ui/PageState'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { Skeleton } from '@/components/ui/skeleton'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { formatPaymentStatusLabel } from '@/lib/payment-status'
import { cn } from '@/lib/utils'
import {
  activityPage,
  auditEntry,
  auditKeyset,
  entryHasDiff,
  formatRelativeTime,
  formatRupees,
  isMissingSchema,
  legacyEntries,
  legacyNotice,
  monthYearLabel,
  paymentMethodLabel,
  type ActivityEntry,
  type ActivityFeed,
  type AuditAction,
  type People,
} from '@/lib/payment-activity'

type Row = Record<string, unknown>

/** One profiles query per 200 unseen ids; misses become 'Deleted user' so later pages do not ask again. */
async function resolvePeople(people: People, ids: Iterable<unknown>) {
  const supabase = createClient()
  const missing = [...new Set([...ids].filter((id): id is string => typeof id === 'string' && !people.has(id)))]
  for (let i = 0; i < missing.length; i += 200) {
    const chunk = missing.slice(i, i + 200)
    const { data, error } = await supabase.from('profiles').select('id, full_name, email, role').in('id', chunk)
    if (error) throw error
    for (const r of (data as Row[]) || []) {
      const name = typeof r.full_name === 'string' ? r.full_name.trim() : ''
      people.set(String(r.id), { name: name.length > 0 ? name : typeof r.email === 'string' ? r.email : 'Unknown', role: typeof r.role === 'string' ? r.role : null })
    }
  }
  for (const id of missing) {
    if (!people.has(id)) people.set(id, { name: 'Deleted user', role: null })
  }
}

async function loadLegacy(filter: AuditAction | null, offset: number, limit: number, people: People): Promise<ActivityFeed> {
  if (filter !== null && filter !== 'recorded' && filter !== 'approved' && filter !== 'rejected') {
    return { items: [], legacy: true, more: false, rows: 0 }
  }
  const supabase = createClient()
  const verification = filter === 'approved' || filter === 'rejected'
  let q = supabase.from('payments').select('id, student_id, amount, status, payment_method, month, year, paid_by, verified_by, created_at, verified_at')
  if (verification) q = q.eq('status', filter === 'approved' ? 'paid' : 'failed').not('verified_at', 'is', null)
  const { data, error } = await q.order(verification ? 'verified_at' : 'created_at', { ascending: false }).range(offset, offset + limit - 1)
  if (error) throw error
  const rows = (data as Row[]) || []
  await resolvePeople(people, rows.flatMap((r) => [r.paid_by, r.verified_by, r.student_id]))
  return { items: legacyEntries(rows, filter, people), legacy: true, more: rows.length === limit, rows: rows.length }
}

/** One page, newest first. `after` = keyset cursor (audit); `offset` = rows already consumed (legacy). */
async function loadActivity(opts: { filter: AuditAction | null; limit: number; people: People; legacy?: boolean; offset?: number; after?: ActivityEntry | null }): Promise<ActivityFeed> {
  const { filter, limit, people, legacy = false, offset = 0, after = null } = opts
  if (!legacy) {
    const supabase = createClient()
    let q = supabase
      .from('payment_audit')
      .select('id, student_id, actor_id, actor_role, action, old_status, new_status, amount, old_amount, payment_method, month, year, created_at')
    if (filter !== null) q = q.eq('action', filter)
    if (after) q = q.or(auditKeyset(after.at, after.id))
    const { data, error } = await q.order('created_at', { ascending: false }).order('id', { ascending: false }).range(0, limit - 1)
    if (!error) {
      const rows = (data as Row[]) || []
      await resolvePeople(people, rows.flatMap((r) => [r.actor_id, r.student_id]))
      return { items: rows.map((r) => auditEntry(r, people)), legacy: false, more: rows.length === limit, rows: rows.length }
    }
    if (!isMissingSchema(error)) throw error
  }
  return loadLegacy(filter, offset, limit, people)
}

const filters: Array<[AuditAction | null, string]> = [
  [null, 'All'],
  ['recorded', 'Recorded'],
  ['approved', 'Approved'],
  ['rejected', 'Rejected'],
  ['edited', 'Edited'],
  ['deleted', 'Deleted'],
  ['status_changed', 'Status changed'],
]

const errorMessage = (e: unknown, fallback: string) => (e instanceof Error && e.message ? e.message : typeof e === 'object' && e && 'message' in e && typeof (e as { message: unknown }).message === 'string' ? (e as { message: string }).message : fallback)

export default function AdminActivityPage() {
  const [filter, setFilter] = useState<AuditAction | null>(null)
  const [data, setData] = useState<ActivityFeed | null>(null)
  const [error, setError] = useState<unknown>(null)
  const [refreshing, setRefreshing] = useState(false)
  const [loadingMore, setLoadingMore] = useState(false)
  // Names cached across pages and filters: each page asks profiles only for ids it has not seen.
  const people = useRef<People>(new Map())
  // Source rows on screen: a revalidation refetches the whole window so paged rows stay put.
  const windowSize = useRef(activityPage)
  const requestId = useRef(0)
  const cacheKey = `admin:payment-activity:${filter ?? 'all'}`

  const fetchFeed = useCallback(
    async (f: AuditAction | null) => {
      const id = ++requestId.current
      setRefreshing(true)
      try {
        const feed = await loadActivity({ filter: f, limit: windowSize.current, people: people.current })
        if (id !== requestId.current) return
        setData(feed)
        setError(null)
        void writeOfflineCache(`admin:payment-activity:${f ?? 'all'}`, feed)
      } catch (e) {
        if (id !== requestId.current) return
        setError(e)
      } finally {
        if (id === requestId.current) setRefreshing(false)
      }
    },
    []
  )

  useEffect(() => {
    let cancelled = false
    setData(null)
    setError(null)
    readOfflineCache<ActivityFeed>(cacheKey).then((cached) => {
      if (!cancelled && cached) setData((prev) => prev ?? cached)
    })
    void fetchFeed(filter)
    return () => {
      cancelled = true
    }
  }, [filter, cacheKey, fetchFeed])

  const refresh = useCallback(() => {
    void fetchFeed(filter)
  }, [fetchFeed, filter])
  useOnlineSync(refresh)

  const loadMore = useCallback(async () => {
    if (!data || !data.more || loadingMore) return
    setLoadingMore(true)
    const f = filter
    try {
      const page = await loadActivity({
        filter: f,
        limit: activityPage,
        people: people.current,
        legacy: data.legacy,
        offset: data.rows,
        after: data.legacy || data.items.length === 0 ? null : data.items[data.items.length - 1],
      })
      windowSize.current = data.rows + page.rows
      setData((prev) => {
        const base = prev ?? data
        const seen = new Set(base.items.map((i) => i.id))
        return { items: [...base.items, ...page.items.filter((i) => !seen.has(i.id))], legacy: page.legacy, more: page.more, rows: base.rows + page.rows }
      })
    } catch (e) {
      toast.error('Could not load older activity', { description: errorMessage(e, '') || undefined })
    } finally {
      setLoadingMore(false)
    }
  }, [data, filter, loadingMore])

  // Infinite scroll: fetch the next page while the user is still ~a screen away from the end.
  const sentinel = useRef<HTMLDivElement | null>(null)
  useEffect(() => {
    const el = sentinel.current
    if (!el || !data?.more) return
    const io = new IntersectionObserver(
      (entries) => {
        if (entries.some((e) => e.isIntersecting)) void loadMore()
      },
      { rootMargin: '600px 0px' }
    )
    io.observe(el)
    return () => io.disconnect()
  }, [data?.more, loadMore])

  const items = useMemo(() => data?.items ?? [], [data])
  // Legacy feed cannot know edits / deletions / status changes: those filters have nothing until the migration runs.
  const notSetUp = data !== null && data.legacy && filter !== null && filter !== 'recorded' && filter !== 'approved' && filter !== 'rejected'

  return (
    <div className="space-y-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Payment Activity</h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1">Who recorded, approved, rejected, edited or deleted each fee</p>
        </div>
        <Button type="button" variant="outline" size="icon" aria-label="Refresh activity" onClick={refresh} disabled={refreshing}>
          <RotateCcw className={cn('h-4 w-4', refreshing && 'animate-spin')} />
        </Button>
      </div>

      <div className="flex gap-2 overflow-x-auto pb-1 -mx-1 px-1">
        {filters.map(([value, label]) => (
          <button
            key={label}
            type="button"
            onClick={() => {
              if (value === filter) return
              windowSize.current = activityPage
              setFilter(value)
            }}
            className={cn(
              'shrink-0 rounded-full border px-3.5 py-1.5 text-sm font-medium transition',
              value === filter ? 'border-primary bg-primary text-primary-foreground' : 'border-border bg-card text-foreground hover:bg-accent'
            )}
            aria-pressed={value === filter}
          >
            {label}
          </button>
        ))}
      </div>

      {data?.legacy && !notSetUp && (
        <div className="flex items-start gap-2 rounded-xl bg-muted px-4 py-2.5 text-sm text-muted-foreground">
          <Info className="mt-0.5 h-4 w-4 shrink-0" />
          <span>{legacyNotice}</span>
        </div>
      )}

      {data === null && error === null ? (
        <div className="space-y-2">
          {Array.from({ length: 6 }).map((_, i) => (
            <Skeleton key={i} className="h-20 w-full rounded-2xl" />
          ))}
        </div>
      ) : data === null ? (
        <PageState isError error={errorMessage(error, 'Could not load payment activity')} onRetry={refresh} />
      ) : notSetUp ? (
        <PageState
          isEmpty
          emptyTitle="Activity log not set up yet"
          emptyDescription={legacyNotice}
          emptyAction={{ label: 'Show all activity', onClick: () => setFilter(null), icon: <History className="h-4 w-4" /> }}
        />
      ) : items.length === 0 ? (
        <PageState
          isEmpty
          emptyTitle={filter !== null ? 'Nothing here yet' : 'No payment activity yet'}
          emptyDescription="Payments recorded, approved or changed by staff show up here."
          emptyAction={{ label: 'Refresh', onClick: refresh, icon: <RotateCcw className="h-4 w-4" /> }}
        />
      ) : (
        <>
          <div className="space-y-2">
            {items.map((e) => (
              <ActivityRow key={e.id} entry={e} />
            ))}
          </div>
          <div ref={sentinel} className="flex justify-center py-4">
            {data.more ? (
              <Button type="button" variant="ghost" onClick={() => void loadMore()} disabled={loadingMore}>
                <ChevronDown className="h-4 w-4" />
                {loadingMore ? 'Loading…' : 'Load more'}
              </Button>
            ) : (
              <p className="text-sm text-muted-foreground">No older activity</p>
            )}
          </div>
        </>
      )}
    </div>
  )
}

const look: Record<AuditAction, { icon: LucideIcon; tint: string; bg: string }> = {
  recorded: { icon: CirclePlus, tint: 'text-blue-600 dark:text-blue-400', bg: 'bg-blue-500/10' },
  approved: { icon: CircleCheck, tint: 'text-emerald-600 dark:text-emerald-400', bg: 'bg-emerald-500/10' },
  rejected: { icon: CircleX, tint: 'text-rose-600 dark:text-rose-400', bg: 'bg-rose-500/10' },
  edited: { icon: PenLine, tint: 'text-amber-600 dark:text-amber-400', bg: 'bg-amber-500/10' },
  deleted: { icon: Trash2, tint: 'text-red-600 dark:text-red-400', bg: 'bg-red-500/10' },
  status_changed: { icon: RefreshCw, tint: 'text-indigo-600 dark:text-indigo-400', bg: 'bg-indigo-500/10' },
}

const roleVariant = (role: string): 'info' | 'success' | 'warning' | 'neutral' =>
  role === 'admin' ? 'info' : role === 'tutor' ? 'success' : role === 'parent' ? 'warning' : 'neutral'

const verbOf = (e: ActivityEntry): string =>
  e.action === 'status_changed' ? `marked a payment ${formatPaymentStatusLabel(e.newStatus)}` : `${e.action} a payment`

/** One audit entry; edits and status changes expand to a before → after table. */
function ActivityRow({ entry: e }: { entry: ActivityEntry }) {
  const [open, setOpen] = useState(false)
  const { icon: Icon, tint, bg } = look[e.action]
  const hasDiff = entryHasDiff(e)
  const amount =
    e.amount === null ? null : e.oldAmount !== null && e.oldAmount !== e.amount ? `${formatRupees(e.oldAmount)} → ${formatRupees(e.amount)}` : formatRupees(e.amount)
  const monthYear = monthYearLabel(e.month, e.year)
  const meta = [paymentMethodLabel(e.method), monthYear, e.at ? formatRelativeTime(e.at) : null].filter(Boolean).join(' · ')
  const role = e.actorRole

  const body = (
    <div className="flex items-start gap-3">
      <div className={cn('flex h-9 w-9 shrink-0 items-center justify-center rounded-full', bg)}>
        <Icon className={cn('h-[18px] w-[18px]', tint)} />
      </div>
      <div className="min-w-0 flex-1">
        <div className="flex items-center gap-2">
          <p className="truncate text-sm font-bold">{e.actorName}</p>
          {role && <StatusBadge status={role.charAt(0).toUpperCase() + role.slice(1)} variant={roleVariant(role)} />}
        </div>
        <p className="text-sm text-foreground/90">
          {verbOf(e)}
          {e.studentName ? ` for ${e.studentName}` : ''}
        </p>
        <p className="text-xs text-muted-foreground">
          {amount && <span className={cn('mr-2 font-bold tabular-nums', tint)}>{amount}</span>}
          {meta}
        </p>
      </div>
      {hasDiff && (
        <ChevronDown aria-label={open ? 'Hide changes' : 'Show changes'} className={cn('h-[18px] w-[18px] shrink-0 text-muted-foreground transition-transform', open && 'rotate-180')} />
      )}
    </div>
  )

  return (
    <div className="rounded-2xl border border-border/50 bg-card p-4">
      {hasDiff ? (
        <button type="button" className="w-full text-left" onClick={() => setOpen((v) => !v)} aria-expanded={open}>
          {body}
        </button>
      ) : (
        body
      )}
      {open && <Diff entry={e} />}
    </div>
  )
}

function Diff({ entry: e }: { entry: ActivityEntry }) {
  const status = (s: string | null) => (s === null ? '—' : formatPaymentStatusLabel(s))
  const rows: Array<[string, string, string]> = []
  if (e.amount !== null) rows.push(['Amount', formatRupees(e.oldAmount ?? e.amount), formatRupees(e.amount)])
  if (e.oldStatus !== null || e.newStatus !== null) rows.push(['Status', status(e.oldStatus ?? e.newStatus), status(e.newStatus)])
  return (
    <div className="mt-3 rounded-xl bg-muted p-3 text-xs tabular-nums">
      <div className="grid grid-cols-3 gap-1 text-muted-foreground">
        <span />
        <span>Before</span>
        <span>After</span>
      </div>
      {rows.map(([label, before, after]) => (
        <div key={label} className="grid grid-cols-3 gap-1">
          <span className="text-muted-foreground">{label}</span>
          <span>{before}</span>
          <span className={cn(before !== after && 'font-bold')}>{after}</span>
        </div>
      ))}
      <p className="mt-1 text-muted-foreground">Only the amount and status are kept from before a change.</p>
    </div>
  )
}
