/**
 * Tuition finance maths (port of the Flutter `lib/screens/admin/payments/finance_math.dart`): P&L summary,
 * budgets, cashbook ledger, expected fees per fee month, overdue ageing, the reminder schedule and the CSV
 * export. Pure functions, no React. Amounts are PAISE integers; dates are IST `YYYY-MM-DD` strings.
 */

import { formatDateIST, getISTDateParts } from '@/lib/date-utils'
import { isPaidLikePaymentStatus, isPendingPaymentStatus } from '@/lib/payment-status'

export type JsonRow = Record<string, unknown>

export const monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']

export const expenseCategories = ['salary', 'rent', 'electricity', 'internet', 'stationery', 'printing', 'marketing', 'maintenance', 'software', 'travel', 'refreshments', 'equipment', 'tax', 'misc'] as const

const categoryLabels: Record<string, string> = {
  salary: 'Tutor salary',
  rent: 'Rent',
  electricity: 'Electricity',
  internet: 'Internet & phone',
  stationery: 'Stationery',
  printing: 'Printing & xerox',
  marketing: 'Marketing',
  maintenance: 'Maintenance',
  software: 'Software',
  travel: 'Travel',
  refreshments: 'Refreshments',
  equipment: 'Equipment',
  tax: 'Tax & fees',
  misc: 'Miscellaneous',
  admission_fee: 'Admission fee',
  material_sale: 'Material sale',
  exam_fee: 'Exam fee',
  donation: 'Donation',
  other: 'Other',
  fee: 'Tuition fee',
}

export function categoryLabel(c: string): string {
  return categoryLabels[c] ?? c
}

function paymentMethodLabel(m: string | null | undefined): string {
  switch (m) {
    case 'cash':
      return 'Cash'
    case 'upi':
      return 'UPI'
    case 'gpay':
      return 'GPay'
    case 'offline':
      return 'Offline'
    default:
      return m ? m.charAt(0).toUpperCase() + m.slice(1) : 'Unknown'
  }
}

export function methodLabel(m: string | null | undefined): string {
  switch (m) {
    case 'bank':
      return 'Bank transfer'
    case 'card':
      return 'Card'
    case 'other':
      return 'Other'
    default:
      return paymentMethodLabel(m)
  }
}

/** Cash (and the legacy "offline" fee method) is cash in hand; everything else moved through a bank. */
export function isCashMethod(m: string | null | undefined): boolean {
  return m === 'cash' || m === 'offline'
}

/** `Number.toLocaleString('en-IN')` with the given fraction digits. */
function formatIndianNumber(value: number, minFractionDigits = 0, maxFractionDigits = 3): string {
  return value.toLocaleString('en-IN', { minimumFractionDigits: minFractionDigits, maximumFractionDigits: maxFractionDigits })
}

/** ₹1,250 (whole rupees) or ₹1,250.50 when `decimals`. */
export function formatRupees(paise: number | null | undefined, decimals = false): string {
  const r = (paise ?? 0) / 100
  return `₹${decimals ? formatIndianNumber(r, 2, 2) : formatIndianNumber(r, 0, 0)}`
}

/** ₹1,250 / ₹1,250.50 */
export function rupees(paise: number): string {
  return formatRupees(paise, paise % 100 !== 0)
}

// ---------------------------------------------------------------- dates & periods

export interface DateRange {
  start: string
  end: string
}

export function dateRange(start: string, end: string): DateRange {
  return { start, end }
}

const p2 = (n: number) => String(n).padStart(2, '0')
const ymd = (d: Date) => `${d.getUTCFullYear()}-${p2(d.getUTCMonth() + 1)}-${p2(d.getUTCDate())}`
const day = (s: string) => new Date(Date.UTC(Number(s.slice(0, 4)), Number(s.slice(5, 7)) - 1, Number(s.slice(8, 10))))
/** m is 1-based; overflow rolls over like Date.UTC. */
const utc = (y: number, m: number, d: number) => new Date(Date.UTC(y, m - 1, d))
const DAY_MS = 86_400_000

export function inRange(r: DateRange, d: string): boolean {
  return d >= r.start && d <= r.end
}

export function rangeDays(r: DateRange): number {
  return Math.round((day(r.end).getTime() - day(r.start).getTime()) / DAY_MS) + 1
}

export function dayDiff(from: string, to: string): number {
  return Math.round((day(to).getTime() - day(from).getTime()) / DAY_MS)
}

/** Whole calendar months the range covers, or null for a partial range. */
export function wholeMonths(r: DateRange): number | null {
  const s = day(r.start)
  const e = day(r.end)
  if (s.getUTCDate() !== 1 || new Date(e.getTime() + DAY_MS).getUTCDate() !== 1) return null
  return e.getUTCFullYear() * 12 + e.getUTCMonth() - (s.getUTCFullYear() * 12 + s.getUTCMonth()) + 1
}

export function monthRange(y: number, m: number): DateRange {
  return { start: ymd(utc(y, m, 1)), end: ymd(utc(y, m + 1, 0)) }
}

export type PeriodKind = 'thisMonth' | 'lastMonth' | 'thisQuarter' | 'thisFy' | 'custom'

export const periodKinds: PeriodKind[] = ['thisMonth', 'lastMonth', 'thisQuarter', 'thisFy', 'custom']

export const periodLabels: Record<PeriodKind, string> = {
  thisMonth: 'This month',
  lastMonth: 'Last month',
  thisQuarter: 'This quarter',
  thisFy: 'This FY',
  custom: 'Custom',
}

/** The range a period stands for on `today`. Indian financial year: 1 April – 31 March. */
export function resolvePeriod(kind: PeriodKind, today: string, custom?: DateRange | null): DateRange {
  const y = Number(today.slice(0, 4))
  const m = Number(today.slice(5, 7))
  switch (kind) {
    case 'lastMonth':
      return monthRange(y, m - 1)
    case 'thisQuarter': {
      const qs = Math.floor((m - 1) / 3) * 3 + 1
      return { start: ymd(utc(y, qs, 1)), end: ymd(utc(y, qs + 3, 0)) }
    }
    case 'thisFy': {
      const fy = m >= 4 ? y : y - 1
      return { start: `${fy}-04-01`, end: `${fy + 1}-03-31` }
    }
    case 'custom':
      if (custom && custom.start && custom.end) return custom.start <= custom.end ? custom : { start: custom.end, end: custom.start }
      return monthRange(y, m)
    case 'thisMonth':
    default:
      return monthRange(y, m)
  }
}

const shortMonth = (d: Date) => monthNames[d.getUTCMonth()].slice(0, 3)

/** "September 2026" / "Apr 2026 – Mar 2027" / "3 Sep 2026 – 18 Sep 2026". */
export function rangeLabel(r: DateRange): string {
  const n = wholeMonths(r)
  const s = day(r.start)
  const e = day(r.end)
  if (n === 1) return `${monthNames[s.getUTCMonth()]} ${s.getUTCFullYear()}`
  if (n !== null) return `${shortMonth(s)} ${s.getUTCFullYear()} – ${shortMonth(e)} ${e.getUTCFullYear()}`
  return `${s.getUTCDate()} ${shortMonth(s)} ${s.getUTCFullYear()} – ${e.getUTCDate()} ${shortMonth(e)} ${e.getUTCFullYear()}`
}

/** [start, end) UTC ISO timestamps covering every IST day of r, for timestamptz filters. */
export function istUtcBounds(r: DateRange): [string, string] {
  const at = (d: Date) => new Date(d.getTime() - 330 * 60_000).toISOString()
  return [at(day(r.start)), at(new Date(day(r.end).getTime() + DAY_MS))]
}

export type YearMonth = [year: number, month: number]

/** Fee months the range touches, oldest first. */
export function monthsTouching(r: DateRange): YearMonth[] {
  const s = day(r.start)
  const e = day(r.end)
  const out: YearMonth[] = []
  for (let i = s.getUTCFullYear() * 12 + s.getUTCMonth(); i <= e.getUTCFullYear() * 12 + e.getUTCMonth(); i++) out.push([Math.floor(i / 12), (i % 12) + 1])
  return out
}

/** The 6 fee months ending with `today`'s month, oldest first. */
export function lastSixMonths(today: string): YearMonth[] {
  const i = Number(today.slice(0, 4)) * 12 + Number(today.slice(5, 7)) - 1
  const out: YearMonth[] = []
  for (let k = i - 5; k <= i; k++) out.push([Math.floor(k / 12), (k % 12) + 1])
  return out
}

// ---------------------------------------------------------------- rows

const str = (v: unknown): string | null => (typeof v === 'string' && v.length > 0 ? v : null)
const int = (v: unknown): number => {
  if (typeof v === 'number') return Math.trunc(v)
  const n = parseInt(String(v), 10)
  return Number.isNaN(n) ? 0 : n
}

export type EntryKind = 'expense' | 'income'

export interface FinanceEntry {
  kind: EntryKind
  id: string
  category: string
  title: string
  amount: number
  date: string
  method: string
  paidTo: string | null
  referenceNo: string | null
  notes: string | null
  createdAt: string | null
}

export function entryFromRow(kind: EntryKind, r: JsonRow): FinanceEntry {
  return {
    kind,
    id: String(r.id ?? ''),
    category: str(r.category) ?? (kind === 'expense' ? 'misc' : 'other'),
    title: str(r.title) ?? '',
    amount: int(r.amount),
    date: formatDateIST(str(r[kind === 'expense' ? 'expense_date' : 'income_date']) ?? str(r.created_at)),
    method: str(r.payment_method) ?? 'cash',
    paidTo: str(r.paid_to),
    referenceNo: str(r.reference_no),
    notes: str(r.notes),
    createdAt: str(r.created_at),
  }
}

export const expenseColumns = 'id, category, title, amount, expense_date, payment_method, paid_to, reference_no, notes, created_at'
export const incomeColumns = 'id, category, title, amount, income_date, payment_method, notes, created_at'

/** A paid tuition fee dated the IST day the money came in (paid_at, else created_at). */
export interface FeeIncome {
  id: string
  studentId: string
  amount: number
  method: string
  date: string
  at: string
}

/** Null for anything that is not money received (pending / failed / refunded, or a ₹0 waiver). */
export function feeFromPayment(p: JsonRow): FeeIncome | null {
  if (!isPaidLikePaymentStatus(p.status as string | null | undefined)) return null
  const amount = int(p.amount)
  const at = str(p.paid_at) ?? str(p.created_at)
  if (amount <= 0 || at == null) return null
  return { id: String(p.id ?? ''), studentId: String(p.student_id ?? ''), amount, method: str(p.payment_method) ?? 'upi', date: formatDateIST(at), at }
}

// ---------------------------------------------------------------- aggregation

export interface FinanceSummary {
  feeIncome: number
  otherIncome: number
  expenses: number
  cashIn: number
  onlineIn: number
  cashOut: number
  onlineOut: number
  feeCount: number
  otherCount: number
  expenseCount: number
  byCategory: Record<string, number>
}

export function summarizeFinance(fees: FeeIncome[], entries: FinanceEntry[], r: DateRange): FinanceSummary {
  const out: FinanceSummary = { feeIncome: 0, otherIncome: 0, expenses: 0, cashIn: 0, onlineIn: 0, cashOut: 0, onlineOut: 0, feeCount: 0, otherCount: 0, expenseCount: 0, byCategory: {} }
  for (const f of fees) {
    if (!inRange(r, f.date)) continue
    out.feeIncome += f.amount
    out.feeCount++
    if (isCashMethod(f.method)) out.cashIn += f.amount
    else out.onlineIn += f.amount
  }
  for (const e of entries) {
    if (!inRange(r, e.date)) continue
    const cash = isCashMethod(e.method)
    if (e.kind === 'expense') {
      out.expenses += e.amount
      out.expenseCount++
      out.byCategory[e.category] = (out.byCategory[e.category] ?? 0) + e.amount
      if (cash) out.cashOut += e.amount
      else out.onlineOut += e.amount
    } else {
      out.otherIncome += e.amount
      out.otherCount++
      if (cash) out.cashIn += e.amount
      else out.onlineIn += e.amount
    }
  }
  return out
}

export interface BudgetLine {
  category: string
  spent: number
  budget: number | null
}

/** Spend vs budget per category (any with spend or a budget), biggest spend first. Budgets scale to the period. */
export function budgetLines(byCategory: Record<string, number>, limits: Record<string, number>, r: DateRange): BudgetLine[] {
  // Partial ranges use a flat 30-day month (same as the web).
  const factor = wholeMonths(r) ?? rangeDays(r) / 30
  const cats = new Set([...Object.keys(byCategory), ...Object.keys(limits)])
  return [...cats]
    .map((c) => ({ category: c, spent: byCategory[c] ?? 0, budget: limits[c] == null ? null : Math.round(limits[c] * factor) }))
    .sort((a, b) => (b.spent !== a.spent ? b.spent - a.spent : (b.budget ?? 0) - (a.budget ?? 0)))
}

/** One cashbook line: a fee, an other-income row or an expense. */
export interface FinanceTxn {
  id: string
  type: 'fee' | EntryKind
  category: string
  title: string
  amount: number
  date: string
  method: string
  entry?: FinanceEntry
}

export const txnIsIn = (t: FinanceTxn): boolean => t.type !== 'expense'

export function txnOf(e: FinanceEntry): FinanceTxn {
  return { id: `${e.kind}-${e.id}`, type: e.kind, category: e.category, title: e.title, amount: e.amount, date: e.date, method: e.method, entry: e }
}

const cmp = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0)

/** Fees + other income + expenses inside r, newest first. */
export function mergedLedger(fees: FeeIncome[], entries: FinanceEntry[], r: DateRange, names: Record<string, string>): FinanceTxn[] {
  const out: [FinanceTxn, string][] = []
  for (const f of fees) {
    if (inRange(r, f.date)) out.push([{ id: `fee-${f.id}`, type: 'fee', category: 'fee', title: names[f.studentId] ?? 'Student', amount: f.amount, date: f.date, method: f.method }, f.at])
  }
  for (const e of entries) {
    if (inRange(r, e.date)) out.push([txnOf(e), e.createdAt ?? ''])
  }
  out.sort((a, b) => (a[0].date !== b[0].date ? cmp(b[0].date, a[0].date) : cmp(b[1], a[1])))
  return out.map((t) => t[0])
}

// ---------------------------------------------------------------- cockpit extras

export const defaultMonthlyFeePaise = 100000 // computeStudentDues' default when a student has never paid

export interface FeeMonth {
  year: number
  month: number
  expected: number
  collected: number
}

const exempt = (p: JsonRow) => str(p.waived_at) != null || int(p.amount) === 0

/**
 * Expected vs collected per fee month. Expected = every active student who had joined by that month (and was not
 * waived for it) × their monthly fee, where the fee is their latest non-zero paid amount else ₹1,000 — the same rule
 * as `computeStudentDues`. Collected = paid rows for that fee month. `paid` = paid payment rows
 * (student_id, amount, month, year, waived_at, created_at); `students` = active students (id, created_at).
 * The fee comes from the paid rows in the fetched window only; a student whose last payment is older falls back
 * to ₹1,000.
 */
export function feeMonths(months: YearMonth[], students: JsonRow[], paid: JsonRow[]): FeeMonth[] {
  const fee = new Map<string, [string, number]>() // student → (created_at, amount) of the latest paid row
  const waived = new Set<string>()
  const collected = new Map<number, number>()
  for (const p of paid) {
    const sid = String(p.student_id)
    const y = int(p.year)
    const m = int(p.month)
    if (exempt(p)) {
      waived.add(`${sid}|${y}|${m}`)
      continue
    }
    collected.set(y * 12 + m, (collected.get(y * 12 + m) ?? 0) + int(p.amount))
    const at = str(p.created_at) ?? ''
    const cur = fee.get(sid)
    if (!cur || at > cur[0]) fee.set(sid, [at, int(p.amount)])
  }
  const joined = students.map((s) => {
    const created = str(s.created_at)
    const d = created == null ? null : getISTDateParts(created)
    return { id: String(s.id), key: d == null ? 0 : d.year * 12 + d.month }
  })
  return months.map(([y, m]) => ({
    year: y,
    month: m,
    expected: joined.reduce((sum, s) => (s.key <= y * 12 + m && !waived.has(`${s.id}|${y}|${m}`) ? sum + (fee.get(s.id)?.[1] ?? defaultMonthlyFeePaise) : sum), 0),
    collected: collected.get(y * 12 + m) ?? 0,
  }))
}

/** Overdue ageing buckets: days past due, inclusive. */
export const ageBuckets = [
  { label: '0–30 days', min: 1, max: 30 },
  { label: '31–60 days', min: 31, max: 60 },
  { label: '60+ days', min: 61, max: 1 << 30 },
] as const

/** Due date of a payment row: `due_date`, else the 10th of its fee month (same default as the reminder jobs). */
export function dueDateOf(p: JsonRow): string | null {
  const due = str(p.due_date)
  if (due != null && due.length >= 10) return due.slice(0, 10)
  const y = int(p.year)
  const m = int(p.month)
  return y > 0 && m > 0 ? `${y}-${p2(m)}-10` : null
}

/** Bucket index (into `ageBuckets`) of a pending row on `today`, or null when it is not pending / not yet overdue. */
export function ageBucketOf(p: JsonRow, today: string): number | null {
  if (!isPendingPaymentStatus(p.status as string | null | undefined)) return null
  const due = dueDateOf(p)
  if (due == null) return null
  const days = dayDiff(due, today)
  if (days < 1) return null
  return days <= 30 ? 0 : days <= 60 ? 1 : 2
}

export interface OverdueStudent {
  studentId: string
  amount: number
  payments: number
  maxDays: number
}

export interface AgeBucket {
  label: string
  count: number
  amount: number
  students: OverdueStudent[]
}

/**
 * Pending payments past due, grouped into `ageBuckets`; each student lands in the bucket of their oldest overdue
 * payment (the one dunning escalates on), with every overdue amount of theirs summed there. Biggest debt first.
 */
export function ageOverdue(rows: Iterable<JsonRow>, today: string): AgeBucket[] {
  const perStudent = new Map<string, { amount: number; payments: number; maxDays: number }>()
  const buckets: AgeBucket[] = ageBuckets.map((b) => ({ label: b.label, count: 0, amount: 0, students: [] }))
  for (const p of rows) {
    const b = ageBucketOf(p, today)
    if (b == null) continue
    const amount = int(p.amount)
    buckets[b].count++
    buckets[b].amount += amount
    const sid = String(p.student_id)
    const days = dayDiff(dueDateOf(p)!, today)
    const cur = perStudent.get(sid)
    perStudent.set(sid, { amount: (cur?.amount ?? 0) + amount, payments: (cur?.payments ?? 0) + 1, maxDays: !cur || days > cur.maxDays ? days : cur.maxDays })
  }
  for (const [studentId, v] of perStudent) {
    buckets[v.maxDays <= 30 ? 0 : v.maxDays <= 60 ? 1 : 2].students.push({ studentId, amount: v.amount, payments: v.payments, maxDays: v.maxDays })
  }
  for (const b of buckets) b.students.sort((a, c) => c.amount - a.amount)
  return buckets
}

// ---------------------------------------------------------------- reminder schedule (vercel.json crons)

/**
 * Next automatic runs, as UTC Dates whose fields hold the IST wall-clock time (compare with `Date.UTC(...)`):
 * fee dunning daily 09:00 (engagement cron "30 3 * * *"); reminder emails 08:30 on the 10th (payment-reminders
 * cron "0 3 10-12 * *", the 11th/12th only resume what the 10th left).
 */
export function nextReminderRuns(now: Date, dunningLastRunDate?: string | null): { dunning: Date; emails: Date } {
  const ist = new Date(now.getTime() + (5 * 60 + 30) * 60_000)
  const todayStr = ymd(ist)
  const y = ist.getUTCFullYear()
  const mo = ist.getUTCMonth() + 1
  const d = ist.getUTCDate()
  const h = ist.getUTCHours()
  const mi = ist.getUTCMinutes()
  const beforeNine = h < 9
  const dunningToday = beforeNine && dunningLastRunDate !== todayStr
  const dunningDay = dunningToday ? utc(y, mo, d) : utc(y, mo, d + 1)
  const emailsThisMonth = d < 10 || (d === 10 && (h < 8 || (h === 8 && mi < 30)))
  const emailDay = emailsThisMonth ? utc(y, mo, 10) : utc(y, mo + 1, 10)
  return { dunning: new Date(dunningDay.getTime() + 9 * 3_600_000), emails: new Date(emailDay.getTime() + (8 * 60 + 30) * 60_000) }
}

// ---------------------------------------------------------------- input & export

/** "1,250.50" / "₹ 800" → paise; null when not a plain rupee amount with at most 2 decimals. */
export function parseRupeesToPaise(text: string): number | null {
  const t = text.replace(/[₹,\s]/g, '')
  if (!/^\d{1,9}(\.\d{1,2})?$/.test(t)) return null
  const [whole, frac] = t.split('.')
  return parseInt(whole, 10) * 100 + (frac ? parseInt(frac.padEnd(2, '0'), 10) : 0)
}

export function paiseToInput(paise: number): string {
  return paise % 100 === 0 ? String(Math.trunc(paise / 100)) : (paise / 100).toFixed(2).replace(/0$/, '')
}

export const maxEntryPaise = 1000000000

const rs = (paise: number) => (paise / 100).toFixed(paise % 100 === 0 ? 0 : 2)
const cell = (v: string) => (/[",\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v)
const csv = (rows: string[][]) => rows.map((r) => r.map(cell).join(',')).join('\n')

/** Profit & loss for r followed by the cashbook (money in / out per line), as one CSV (web `financeCsv`). */
export function financeCsv(r: DateRange, fees: FeeIncome[], entries: FinanceEntry[], names: Record<string, string>, budgets: Record<string, number>): string {
  const sm = summarizeFinance(fees, entries, r)
  const total = sm.feeIncome + sm.otherIncome
  const net = total - sm.expenses
  const pnl = csv([
    ['Profit & Loss', rangeLabel(r), 'Budget'],
    ['Tuition fee income', rs(sm.feeIncome), ''],
    ['Other income', rs(sm.otherIncome), ''],
    ['Total income', rs(total), ''],
    ['Expenses', rs(sm.expenses), ''],
    ['Net profit', rs(net), ''],
    ['Margin %', total > 0 ? ((net * 100) / total).toFixed(1) : '', ''],
    ['Cash received', rs(sm.cashIn), ''],
    ['Online received', rs(sm.onlineIn), ''],
    ['Cash paid out', rs(sm.cashOut), ''],
    ['Online paid out', rs(sm.onlineOut), ''],
    [],
    ['Expenses by category', '', ''],
    ...budgetLines(sm.byCategory, budgets, r).map((l) => [categoryLabel(l.category), rs(l.spent), l.budget == null ? '' : rs(l.budget)]),
  ])
  const ledger = csv([
    ['Date', 'Type', 'Category', 'Description', 'Method', 'In (Rs)', 'Out (Rs)', 'Paid to', 'Reference', 'Notes'],
    ...mergedLedger(fees, entries, r, names)
      .reverse()
      .map((t) => [
        t.date,
        t.type === 'fee' ? 'Fee' : t.type === 'income' ? 'Other income' : 'Expense',
        categoryLabel(t.category),
        t.title,
        methodLabel(t.method),
        txnIsIn(t) ? rs(t.amount) : '',
        txnIsIn(t) ? '' : rs(t.amount),
        t.entry?.paidTo ?? '',
        t.entry?.referenceNo ?? '',
        t.entry?.notes ?? '',
      ]),
  ])
  return `${pnl}\n\n${ledger}`
}
