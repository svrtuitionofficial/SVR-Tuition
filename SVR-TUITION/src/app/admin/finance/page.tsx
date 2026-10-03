'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useRouter } from 'next/navigation'
import { createClient } from '@/lib/supabase/client'
import { Button } from '@/components/ui/button'
import { Skeleton } from '@/components/ui/skeleton'
import { cn } from '@/lib/utils'
import { getTodayIST } from '@/lib/date-utils'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { useAdminScope } from '@/hooks/use-admin-scope'
import { adminCanOpen } from '@/lib/admin-scope'
import {
  ageOverdue,
  budgetLines,
  categoryLabel,
  entryFromRow,
  expenseColumns,
  feeFromPayment,
  feeMonths,
  financeCsv,
  inRange,
  incomeColumns,
  istUtcBounds,
  lastSixMonths,
  mergedLedger,
  monthNames,
  monthsTouching,
  rangeLabel,
  resolvePeriod,
  rupees,
  summarizeFinance,
  txnOf,
  type AgeBucket,
  type BudgetLine,
  type DateRange,
  type FeeIncome,
  type FeeMonth,
  type FinanceEntry,
  type FinanceSummary,
  type FinanceTxn,
  type JsonRow,
  type PeriodKind,
} from '@/lib/finance-math'
import { FinancePeriodBar } from '@/components/admin/finance/FinancePeriodBar'
import { FinanceTxnRow } from '@/components/admin/finance/FinanceTxnRow'
import { AgeingBuckets } from '@/components/admin/finance/AgeingBuckets'
import { CollectionChart } from '@/components/admin/finance/CollectionChart'
import { BudgetsDialog } from '@/components/admin/finance/BudgetsDialog'
import { StatGrid, StatTile } from '@/components/admin/finance/StatTile'
import { CirclePlus, Download, Gauge, GraduationCap, Hourglass, PiggyBank, RefreshCw, Target, TrendingDown, TrendingUp } from 'lucide-react'
import { toast } from 'sonner'

const setupNotice = 'Expenses, other income and budgets start working once the finance migration (20260929_finance.sql) is applied. Fee income already comes from payments.'

const MISSING_CODES = new Set(['42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204'])
const isMissingSchema = (e: unknown): boolean => !!e && typeof e === 'object' && 'code' in e && MISSING_CODES.has(String((e as { code: unknown }).code))

function errorText(e: unknown, fallback: string): string {
  if (e && typeof e === 'object' && 'message' in e && typeof (e as { message: unknown }).message === 'string') return (e as { message: string }).message
  return fallback
}

const rows = (v: unknown): JsonRow[] => (Array.isArray(v) ? (v as JsonRow[]) : [])

/** PostgREST returns at most 1000 rows per request: page through so a large centre is never truncated. */
async function fetchAllRows(build: (from: number, to: number) => PromiseLike<{ data: unknown; error: { message: string; code?: string } | null }>): Promise<JsonRow[]> {
  const PAGE = 1000
  const out: JsonRow[] = []
  for (let from = 0; from < 50_000; from += PAGE) {
    const { data, error } = await build(from, from + PAGE - 1)
    if (error) throw error
    const page = rows(data)
    out.push(...page)
    if (page.length < PAGE) break
  }
  return out
}

interface RawFinance {
  fees: JsonRow[]
  pending: JsonRow[]
  window: JsonRow[]
  students: JsonRow[]
  names: Record<string, string>
  expenses: JsonRow[] | null
  income: JsonRow[] | null
  budgets: Record<string, number> | null
}

/**
 * Raw rows for one period (JSON-safe so they can be disk-cached). Every query selects only the columns the cockpit
 * reads and pages with range(); the finance tables come back null while their migration is not applied.
 */
async function fetchFinance(range: DateRange, today: string): Promise<RawFinance> {
  const supabase = createClient()
  const [from, to] = istUtcBounds(range)
  const years = [...new Set([...monthsTouching(range), ...lastSixMonths(today)].map((m) => m[0]))]
  const optional = async <T,>(f: () => Promise<T>): Promise<T | null> => {
    try {
      return await f()
    } catch (e) {
      if (isMissingSchema(e)) return null
      throw e
    }
  }

  const [fees, pending, window, students, expenses, income, budgetRows] = await Promise.all([
    // Cash basis: paid fees dated by paid_at, else created_at, inside the period.
    fetchAllRows((a, b) =>
      supabase
        .from('payments')
        .select('id, student_id, amount, status, payment_method, paid_at, created_at')
        .eq('status', 'paid')
        .or(`and(paid_at.gte."${from}",paid_at.lt."${to}"),and(paid_at.is.null,created_at.gte."${from}",created_at.lt."${to}")`)
        .order('id')
        .range(a, b)
    ),
    fetchAllRows((a, b) => supabase.from('payments').select('id, student_id, amount, status, month, year, due_date, created_at').eq('status', 'pending').order('id').range(a, b)),
    // Fee-month basis for expected vs collected (period months + the 6-month chart).
    fetchAllRows((a, b) =>
      supabase
        .from('payments')
        .select('student_id, amount, month, year, waived_at, created_at')
        .eq('status', 'paid')
        .gte('year', Math.min(...years))
        .lte('year', Math.max(...years))
        .order('id')
        .range(a, b)
    ),
    fetchAllRows((a, b) => supabase.from('profiles').select('id, full_name, email, created_at').eq('role', 'student').eq('is_active', true).order('id').range(a, b)),
    optional(() => fetchAllRows((a, b) => supabase.from('expenses').select(expenseColumns).gte('expense_date', range.start).lte('expense_date', range.end).order('id').range(a, b))),
    optional(() => fetchAllRows((a, b) => supabase.from('other_income').select(incomeColumns).gte('income_date', range.start).lte('income_date', range.end).order('id').range(a, b))),
    optional(async () => {
      const { data, error } = await supabase.from('expense_budgets').select('category, monthly_limit')
      if (error) throw error
      return rows(data)
    }),
  ])

  const nameOf = (p: JsonRow) => (String(p.full_name ?? '').trim() !== '' ? String(p.full_name).trim() : String(p.email ?? 'Student'))
  const names: Record<string, string> = Object.fromEntries(students.map((s) => [String(s.id), nameOf(s)]))
  // Fee payers who are no longer active: look their names up 200 ids at a time.
  const missing = [...new Set(fees.map((f) => String(f.student_id)))].filter((id) => id !== '' && !(id in names))
  for (let i = 0; i < missing.length; i += 200) {
    const { data } = await supabase.from('profiles').select('id, full_name, email').in('id', missing.slice(i, i + 200))
    for (const p of rows(data)) names[String(p.id)] = nameOf(p)
  }
  return {
    fees,
    pending,
    window,
    students: students.map((s) => ({ id: s.id, created_at: s.created_at })),
    names,
    expenses,
    income,
    budgets: budgetRows == null ? null : Object.fromEntries(budgetRows.map((b) => [String(b.category), Math.trunc(Number(b.monthly_limit) || 0)])),
  }
}

interface Parsed {
  fees: FeeIncome[]
  entries: FinanceEntry[]
  names: Record<string, string>
  budgets: Record<string, number>
  setupNeeded: boolean
}

function parse(raw: RawFinance): Parsed {
  return {
    fees: raw.fees.map(feeFromPayment).filter((f): f is FeeIncome => f != null),
    entries: [...rows(raw.expenses).map((r) => entryFromRow('expense', r)), ...rows(raw.income).map((r) => entryFromRow('income', r))],
    names: raw.names ?? {},
    budgets: raw.budgets ?? {},
    setupNeeded: raw.expenses == null || raw.income == null || raw.budgets == null,
  }
}

interface View {
  s: FinanceSummary
  budgetLines: BudgetLine[]
  budgets: Record<string, number>
  top: FinanceTxn[]
  recent: FinanceTxn[]
  ledgerCount: number
  pendingAmount: number
  pendingCount: number
  expected: number
  collectedForMonths: number
  feeMonthCount: number
  ageing: AgeBucket[]
  chart: FeeMonth[]
  setupNeeded: boolean
  total: number
  net: number
}

/** Every aggregation for the screen in one pass. */
function buildView(raw: RawFinance, r: DateRange, today: string): View {
  const p = parse(raw)
  const s = summarizeFinance(p.fees, p.entries, r)
  const ledger = mergedLedger(p.fees, p.entries, r, p.names)
  const periodMonths = monthsTouching(r)
  const period = feeMonths(periodMonths, raw.students, raw.window)
  const total = s.feeIncome + s.otherIncome
  return {
    s,
    budgetLines: budgetLines(s.byCategory, p.budgets, r),
    budgets: p.budgets,
    top: p.entries
      .filter((e) => e.kind === 'expense' && inRange(r, e.date))
      .sort((a, b) => b.amount - a.amount)
      .slice(0, 5)
      .map(txnOf),
    recent: ledger.slice(0, 10),
    ledgerCount: ledger.length,
    pendingAmount: raw.pending.reduce((sum, x) => sum + (Math.trunc(Number(x.amount)) || 0), 0),
    pendingCount: raw.pending.length,
    expected: period.reduce((sum, m) => sum + m.expected, 0),
    collectedForMonths: period.reduce((sum, m) => sum + m.collected, 0),
    feeMonthCount: periodMonths.length,
    ageing: ageOverdue(raw.pending, today),
    chart: feeMonths(lastSixMonths(today), raw.students, raw.window),
    setupNeeded: p.setupNeeded,
    total,
    net: total - s.expenses,
  }
}

function downloadText(text: string, filename: string, type = 'text/csv;charset=utf-8;') {
  const url = URL.createObjectURL(new Blob([text], { type }))
  const a = document.createElement('a')
  a.href = url
  a.download = filename
  a.style.visibility = 'hidden'
  document.body.appendChild(a)
  a.click()
  document.body.removeChild(a)
  URL.revokeObjectURL(url)
}

const fmtPct = (v: number) => `${v.toFixed(Math.abs(v) < 10 ? 1 : 0)}%`

export default function AdminFinancePage() {
  const router = useRouter()
  const scope = useAdminScope()
  const canPayments = adminCanOpen(scope, '/admin/payments')
  const today = useMemo(getTodayIST, [])
  const [kind, setKind] = useState<PeriodKind>('thisMonth')
  const [custom, setCustom] = useState<DateRange | null>(null)
  const range = useMemo(() => resolvePeriod(kind, today, custom), [kind, today, custom])
  const rangeKey = `${range.start}_${range.end}`

  const [raw, setRaw] = useState<RawFinance | null>(null)
  const [rawKey, setRawKey] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [refreshing, setRefreshing] = useState(false)
  const [exporting, setExporting] = useState(false)
  const [budgetsOpen, setBudgetsOpen] = useState(false)
  const gen = useRef(0)

  const load = useCallback(
    async (r: DateRange, opts: { silent?: boolean } = {}) => {
      const g = ++gen.current
      const key = `${r.start}_${r.end}`
      const cacheKey = `admin-finance:${key}`
      if (!opts.silent) {
        setError(null)
        const cached = await readOfflineCache<RawFinance>(cacheKey)
        if (g !== gen.current) return
        if (cached) {
          setRaw(cached)
          setRawKey(key)
        }
      } else {
        setRefreshing(true)
      }
      try {
        const next = await fetchFinance(r, today)
        if (g !== gen.current) return
        setRaw(next)
        setRawKey(key)
        setError(null)
        void writeOfflineCache(cacheKey, next, 6 * 60 * 60 * 1000)
      } catch (e) {
        if (g !== gen.current) return
        setError(errorText(e, 'Could not load finance data'))
        if (opts.silent) toast.error('Could not refresh finance data', { description: errorText(e, '') || undefined })
      } finally {
        if (g === gen.current) setRefreshing(false)
      }
    },
    [today]
  )

  useEffect(() => {
    void load(range)
  }, [rangeKey, load])
  useOnlineSync(() => void load(range, { silent: true }))

  // Never paint a previous period's numbers.
  const current = raw != null && rawKey === rangeKey ? raw : null
  const view = useMemo(() => (current ? buildView(current, range, today) : null), [current, range, today])

  function exportCsv() {
    if (!current) return
    setExporting(true)
    try {
      const p = parse(current)
      downloadText(financeCsv(range, p.fees, p.entries, p.names, p.budgets), `svr-finance-${range.start}-to-${range.end}.csv`)
      toast.success('Finance report ready', { description: rangeLabel(range) })
    } catch (e) {
      toast.error('Could not export finance report', { description: errorText(e, '') || undefined })
    } finally {
      setExporting(false)
    }
  }

  async function saveBudgets(changes: Record<string, number | null>): Promise<boolean> {
    const supabase = createClient()
    const set = Object.entries(changes)
      .filter(([, v]) => v != null)
      .map(([category, monthly_limit]) => ({ category, monthly_limit }))
    const cleared = Object.entries(changes)
      .filter(([, v]) => v == null)
      .map(([k]) => k)
    try {
      if (set.length > 0) {
        const { error: e } = await supabase.from('expense_budgets').upsert(set)
        if (e) throw e
      }
      if (cleared.length > 0) {
        const { error: e } = await supabase.from('expense_budgets').delete().in('category', cleared)
        if (e) throw e
      }
      toast.success('Budgets saved')
      await load(range, { silent: true })
      return true
    } catch (e) {
      toast.error('Could not save budgets', { description: isMissingSchema(e) ? 'Apply the finance migration first' : errorText(e, '') || undefined })
      return false
    }
  }

  function openBudgets() {
    if (!view) return
    if (view.setupNeeded) {
      toast.info('Finance setup needed', { description: setupNotice })
      return
    }
    setBudgetsOpen(true)
  }

  function openPayments(bucket?: number) {
    router.push(bucket == null ? '/admin/payments' : `/admin/payments?age=${bucket}`)
  }

  return (
    <div className="mx-auto max-w-[1200px] space-y-4">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h1 className="text-3xl font-bold text-foreground">Finance</h1>
          <p className="mt-1 text-sm text-muted-foreground">Income vs expenses, collections, budgets and the cashbook</p>
        </div>
        <div className="flex shrink-0 items-center gap-1">
          <Button variant="ghost" size="icon" aria-label="Refresh" onClick={() => void load(range, { silent: true })} disabled={refreshing}>
            <RefreshCw className={cn('h-5 w-5', refreshing && 'animate-spin')} />
          </Button>
          <Button variant="ghost" size="icon" aria-label="Export P&L and ledger (CSV)" onClick={exportCsv} disabled={current == null || exporting}>
            <Download className="h-5 w-5" />
          </Button>
        </div>
      </div>

      <FinancePeriodBar
        kind={kind}
        range={range}
        today={today}
        onChange={(k, r) => {
          setKind(k)
          setCustom(r)
        }}
      />

      {view ? (
        <FinanceContent view={view} range={range} canPayments={canPayments} onOpenPayments={openPayments} onOpenBudgets={openBudgets} onShowFy={() => setKind('thisFy')} />
      ) : error != null && current == null ? (
        <div className="rounded-2xl border border-border bg-card p-8 text-center">
          <p className="font-medium text-foreground">{error}</p>
          <Button variant="outline" className="mt-4" onClick={() => void load(range)}>
            Retry
          </Button>
        </div>
      ) : (
        <div className="space-y-4" aria-busy="true" aria-label="Loading finance">
          <StatGrid>
            {Array.from({ length: 4 }, (_, i) => (
              <Skeleton key={i} className="h-24 w-full rounded-2xl" />
            ))}
          </StatGrid>
          {Array.from({ length: 4 }, (_, i) => (
            <Skeleton key={i} className="h-32 w-full rounded-2xl" />
          ))}
        </div>
      )}

      {view && <BudgetsDialog open={budgetsOpen} onOpenChange={setBudgetsOpen} limits={view.budgets} spent={view.s.byCategory} periodLabel={rangeLabel(range)} onSave={saveBudgets} />}
    </div>
  )
}

function Card({ title, subtitle, right, children }: { title: string; subtitle?: string | null; right?: React.ReactNode; children: React.ReactNode }) {
  return (
    <section className="space-y-2 rounded-2xl border border-border bg-card p-4" aria-label={title}>
      <div className="flex items-start justify-between gap-2">
        <div className="min-w-0">
          <h2 className="text-base font-bold text-foreground">{title}</h2>
          {subtitle && <p className="text-xs text-muted-foreground">{subtitle}</p>}
        </div>
        {right}
      </div>
      {children}
    </section>
  )
}

function Kv({ label, value, color, bold }: { label: string; value: number; color?: string; bold?: boolean }) {
  return (
    <div className="flex items-center gap-2">
      <span className={cn('min-w-0 flex-1 text-sm', bold ? 'font-semibold text-foreground' : 'text-muted-foreground')}>{label}</span>
      <span className={cn('text-sm tabular-nums', bold ? 'font-extrabold' : 'font-semibold', color)}>{rupees(value)}</span>
    </div>
  )
}

function FinanceContent({
  view: v,
  range,
  canPayments,
  onOpenPayments,
  onOpenBudgets,
  onShowFy,
}: {
  view: View
  range: DateRange
  canPayments: boolean
  onOpenPayments: (bucket?: number) => void
  onOpenBudgets: () => void
  onShowFy: () => void
}) {
  const s = v.s
  const margin = v.total > 0 ? (v.net * 100) / v.total : null
  const rate = v.expected > 0 ? (v.collectedForMonths * 100) / v.expected : null
  const rateTone = rate == null ? 'text-muted-foreground' : rate >= 90 ? 'text-emerald-600' : rate >= 70 ? 'text-amber-600' : 'text-rose-600'
  const monthsLabel = v.feeMonthCount === 1 ? `${monthNames[Number(range.start.slice(5, 7)) - 1]} fees` : `${v.feeMonthCount} fee months`
  const inTotal = s.cashIn + s.onlineIn
  const cashPct = inTotal > 0 ? Math.round((s.cashIn * 100) / inTotal) : 0

  const stats = (
    <StatGrid>
      <StatTile label="Collected" value={rupees(s.feeIncome)} sub={`${s.feeCount} payment${s.feeCount === 1 ? '' : 's'}`} tone="text-emerald-600" icon={GraduationCap} />
      <StatTile label="Expected" value={rupees(v.expected)} sub={monthsLabel} icon={Target} tone="text-foreground" />
      <StatTile label="Collection rate" value={rate == null ? '—' : fmtPct(rate)} sub={`${rupees(v.collectedForMonths)} of ${rupees(v.expected)}`} tone={rateTone} icon={Gauge} />
      <StatTile label="Outstanding" value={rupees(v.pendingAmount)} sub={`${v.pendingCount} pending payment${v.pendingCount === 1 ? '' : 's'}`} tone="text-amber-600" icon={Hourglass} onClick={canPayments ? () => onOpenPayments() : null} />
      <StatTile label="Expenses" value={rupees(s.expenses)} sub={v.setupNeeded ? 'Not set up' : `${s.expenseCount} entr${s.expenseCount === 1 ? 'y' : 'ies'}`} tone="text-rose-600" icon={TrendingDown} />
      <StatTile
        label={v.net >= 0 ? 'Net profit' : 'Net loss'}
        value={rupees(Math.abs(v.net))}
        sub={margin == null ? null : `Margin ${fmtPct(margin)}`}
        tone={v.net >= 0 ? 'text-emerald-600' : 'text-rose-600'}
        icon={PiggyBank}
      />
      <StatTile label="Other income" value={rupees(s.otherIncome)} sub={`${s.otherCount} entr${s.otherCount === 1 ? 'y' : 'ies'}`} tone="text-indigo-500" icon={CirclePlus} />
      <StatTile label="Total income" value={rupees(v.total)} tone="text-emerald-600" icon={TrendingUp} />
    </StatGrid>
  )

  const ageing = (
    <Card title="Overdue ageing" subtitle={canPayments ? 'Pending fees past their due date · tap a bucket to open them' : 'Pending fees past their due date'}>
      {v.ageing.every((b) => b.count === 0) ? <p className="text-sm text-muted-foreground">No pending fee is past its due date.</p> : <AgeingBuckets buckets={v.ageing} onTap={canPayments ? onOpenPayments : null} />}
    </Card>
  )
  const chart = (
    <Card title="Collected vs expected" subtitle="Last 6 fee months">
      <CollectionChart months={v.chart} />
    </Card>
  )
  const cash =
    inTotal + s.cashOut + s.onlineOut > 0 ? (
      <Card title="Cash vs online">
        {inTotal > 0 && (
          <>
            <div className="flex h-2 overflow-hidden rounded" aria-hidden="true">
              {s.cashIn > 0 && <div className="bg-amber-500" style={{ flex: s.cashIn }} />}
              {s.onlineIn > 0 && <div className="bg-primary" style={{ flex: s.onlineIn }} />}
            </div>
            <p className="text-xs tabular-nums text-muted-foreground">
              {cashPct}% cash · {100 - cashPct}% online
            </p>
          </>
        )}
        <Kv label="Received in cash" value={s.cashIn} />
        <Kv label="Received online (UPI / GPay / bank)" value={s.onlineIn} />
        <Kv label="Paid out in cash" value={s.cashOut} />
        <Kv label="Paid out online" value={s.onlineOut} />
        <Kv label="Net cash in hand" value={s.cashIn - s.cashOut} bold color={s.cashIn - s.cashOut >= 0 ? 'text-emerald-600' : 'text-rose-600'} />
      </Card>
    ) : null
  const budgets = (
    <Card
      title="Expenses by category"
      subtitle={Object.keys(v.budgets).length > 0 ? 'Budget scaled to this period' : null}
      right={
        <Button variant="ghost" size="sm" onClick={onOpenBudgets}>
          Budgets
        </Button>
      }
    >
      {v.budgetLines.length === 0 ? (
        <p className="text-sm text-muted-foreground">No expenses in this period.</p>
      ) : (
        <div className="space-y-2">
          {v.budgetLines.map((l) => {
            const over = l.budget != null && l.spent > l.budget
            const pct = l.budget != null && l.budget > 0 ? Math.min(100, Math.max(0, (l.spent * 100) / l.budget)) : null
            return (
              <div key={l.category} className="space-y-1">
                <div className="flex items-center gap-2">
                  <span className="min-w-0 flex-1 truncate text-sm text-foreground">{categoryLabel(l.category)}</span>
                  <span className={cn('text-sm font-semibold tabular-nums', over && 'text-rose-600')}>
                    {rupees(l.spent)}
                    {l.budget != null ? ` / ${rupees(l.budget)}` : ''}
                  </span>
                </div>
                {pct != null && (
                  <div className="h-1.5 overflow-hidden rounded-full bg-muted" role="progressbar" aria-valuenow={Math.round(pct)} aria-valuemin={0} aria-valuemax={100} aria-label={`${categoryLabel(l.category)} budget used ${Math.round(pct)}%`}>
                    <div className={cn('h-full rounded-full', over ? 'bg-rose-500' : pct > 80 ? 'bg-amber-500' : 'bg-emerald-500')} style={{ width: `${pct}%` }} />
                  </div>
                )}
              </div>
            )
          })}
        </div>
      )}
    </Card>
  )
  const top =
    v.top.length === 0 ? null : (
      <Card title="Top expenses">
        {v.top.map((t) => (
          <FinanceTxnRow key={t.id} txn={t} />
        ))}
      </Card>
    )
  const recent = (
    <Card title="Recent transactions" subtitle={`${v.ledgerCount} in ${rangeLabel(range)}`}>
      {v.recent.length === 0 ? (
        <div className="py-4 text-center">
          <p className="font-semibold text-foreground">Nothing received or spent in this period yet</p>
          <p className="mt-1 text-sm text-muted-foreground">Try a longer period.</p>
          <Button variant="outline" className="mt-3" onClick={onShowFy}>
            Show this FY
          </Button>
        </div>
      ) : (
        v.recent.map((t) => <FinanceTxnRow key={t.id} txn={t} />)
      )}
      {v.ledgerCount > 10 && <p className="text-xs text-muted-foreground">Export (top right) for the full ledger.</p>}
    </Card>
  )

  return (
    <>
      {v.setupNeeded && (
        <div className="rounded-xl border border-border bg-muted p-4" role="note">
          <p className="text-sm font-bold text-foreground">Expenses not set up</p>
          <p className="text-xs text-muted-foreground">{setupNotice}</p>
        </div>
      )}
      {stats}
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2 lg:items-start">
        <div className="space-y-4">
          {ageing}
          {chart}
          {cash}
        </div>
        <div className="space-y-4">
          {budgets}
          {top}
          {recent}
        </div>
      </div>
    </>
  )
}
