/**
 * Supabase loaders behind `admin-overview.ts` (admin dashboard + analytics). Pure parsing / maths live in
 * `admin-overview.ts`; this file holds the I/O so it stays out of the unit tests.
 */

import type { SupabaseClient } from '@supabase/supabase-js'
import { type AdminOverview, emptyOverview, isMissingRpc, parseAdminOverview } from '@/lib/admin-overview'
import { loadChurnRisk, type StudentRisk } from '@/lib/churn-risk'
import { getISTDateParts, getStartOfMonthIST, getTodayIST } from '@/lib/date-utils'
import { isPaidLikePaymentStatus } from '@/lib/payment-status'
import { idChunks } from '@/lib/select-all'

type Client = SupabaseClient<any, any, any>

// Remembered per tab so a missing RPC costs one failed round trip, not one per refresh; a reload picks up a
// migration applied mid-session.
let overviewMissing = false

/** One round trip for every headline number; null when `admin_overview()` is not deployed yet. */
export async function fetchAdminOverview(supabase: Client): Promise<AdminOverview | null> {
  if (overviewMissing) return null
  const { data, error } = await supabase.rpc('admin_overview')
  if (error) {
    if (!isMissingRpc(error)) throw error
    overviewMissing = true
    return null
  }
  return data && typeof data === 'object' ? parseAdminOverview(data as Record<string, unknown>) : null
}

function istMonthBounds(): { month: number; year: number; monthStart: string; nextMonthStart: string } {
  const { year, month } = getISTDateParts(new Date())
  const monthStart = `${getStartOfMonthIST()}T00:00:00+05:30`
  const nextY = month === 12 ? year + 1 : year
  const nextM = month === 12 ? 1 : month + 1
  return { month, year, monthStart, nextMonthStart: `${nextY}-${String(nextM).padStart(2, '0')}-01T00:00:00+05:30` }
}

async function count(q: PromiseLike<{ count: number | null; error: unknown }>): Promise<number> {
  const { count: n, error } = await q
  if (error) throw error
  return n ?? 0
}

/**
 * Dashboard pre-RPC path (admin_overview not deployed): the original count / revenue queries. Pending dues,
 * parents and today's attendance stay null, so those tiles hide instead of downloading ledgers to sum them.
 */
export async function legacyDashboardOverview(supabase: Client): Promise<AdminOverview> {
  const { month, year, monthStart, nextMonthStart } = istMonthBounds()
  const [studentsActive, tutorsActive, batchesActive, paid] = await Promise.all([
    // "Active admissions": deactivated students are excluded here, exactly as Analytics separates them.
    count(supabase.from('profiles').select('id', { count: 'exact', head: true }).eq('role', 'student').eq('is_active', true)),
    count(supabase.from('profiles').select('id', { count: 'exact', head: true }).eq('role', 'tutor').eq('is_active', true)),
    count(supabase.from('batches').select('id', { count: 'exact', head: true }).eq('is_active', true)),
    // Same month predicate as admin_overview(), pushed to Postgres; the paid-like check below is defensive only.
    supabase
      .from('payments')
      .select('amount, month, year, paid_at, status')
      .eq('status', 'paid')
      .or(`and(month.eq.${month},year.eq.${year}),and(paid_at.gte.${monthStart},paid_at.lt.${nextMonthStart})`),
  ])
  if (paid.error) throw paid.error
  let monthRevenue = 0
  for (const p of (paid.data ?? []) as Record<string, unknown>[]) {
    if (!isPaidLikePaymentStatus(p.status as string)) continue
    const paidAt = typeof p.paid_at === 'string' ? p.paid_at : null
    const inMonth = (p.month === month && p.year === year) || (paidAt != null && paidAt >= monthStart && paidAt < nextMonthStart)
    if (inMonth) monthRevenue += Math.trunc(Number(p.amount ?? 0))
  }
  return { ...emptyOverview, studentsActive, tutorsActive, batchesActive, monthRevenue }
}

/** Analytics pre-RPC path: the original parallel count / ledger queries. */
export async function analyticsOverviewFallback(supabase: Client, weekAgo: string): Promise<AdminOverview> {
  const today = getTodayIST()
  const [studentsTotal, studentsActive, tutorsTotal, tutorsActive, batchesTotal, batchesActive, pending, att, enrollments7d, homework7d] =
    await Promise.all([
      count(supabase.from('profiles').select('id', { count: 'exact', head: true }).eq('role', 'student')),
      count(supabase.from('profiles').select('id', { count: 'exact', head: true }).eq('role', 'student').eq('is_active', true)),
      count(supabase.from('profiles').select('id', { count: 'exact', head: true }).eq('role', 'tutor')),
      count(supabase.from('profiles').select('id', { count: 'exact', head: true }).eq('role', 'tutor').eq('is_active', true)),
      count(supabase.from('batches').select('id', { count: 'exact', head: true })),
      count(supabase.from('batches').select('id', { count: 'exact', head: true }).eq('is_active', true)),
      supabase.from('payments').select('amount').eq('status', 'pending'),
      supabase.from('attendance').select('status').eq('date', today),
      count(supabase.from('enrollments').select('id', { count: 'exact', head: true }).gte('enrolled_at', weekAgo)),
      count(supabase.from('homework_submissions').select('id', { count: 'exact', head: true }).gte('submitted_at', weekAgo)),
    ])
  if (pending.error) throw pending.error
  if (att.error) throw att.error
  const pend = (pending.data ?? []) as { amount: number | null }[]
  const marks = (att.data ?? []) as { status: string }[]
  const status = (s: string) => marks.filter((a) => a.status === s).length
  return {
    studentsTotal,
    studentsActive,
    tutorsTotal,
    tutorsActive,
    batchesTotal,
    batchesActive,
    monthRevenue: 0,
    enrollments7d,
    homework7d,
    parentsTotal: null,
    pendingCount: pend.length,
    pendingAmount: pend.reduce((s, p) => s + Math.trunc(Number(p.amount ?? 0)), 0),
    attendance: { total: marks.length, present: status('present'), late: status('late'), absent: status('absent') },
  }
}

/** Churn-risk scan plus display names (shared by Analytics and the dashboard alert card). */
export interface AdminRisk {
  risks: StudentRisk[]
  names: Record<string, string>
}

/** Risk scan, then every flagged student's name: id chunks of 200 (URL length) fetched in parallel, one round. */
export async function loadAdminRisk(supabase: Client): Promise<AdminRisk> {
  const risks = await loadChurnRisk(supabase)
  const ids = [...new Set(risks.map((r) => r.studentId))]
  const chunks = await Promise.all(idChunks(ids).map((part) => supabase.from('profiles').select('id, full_name, email').in('id', part)))
  const names: Record<string, string> = {}
  for (const res of chunks) {
    if (res.error) throw res.error
    for (const p of (res.data ?? []) as { id: string; full_name: string | null; email: string | null }[]) {
      names[p.id] = p.full_name && p.full_name !== '' ? p.full_name : (p.email ?? '')
    }
  }
  return { risks, names }
}
