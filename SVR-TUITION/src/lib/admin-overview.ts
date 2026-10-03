/**
 * Headline numbers for the admin dashboard / analytics (port of `AdminOverview` in the Flutter
 * `lib/screens/admin/analytics_screen.dart`). JSON keys exactly as `public.admin_overview()`
 * (`supabase/migrations/20261003_admin_overview.sql`) returns them, so a cached copy decodes with the same
 * parser. Fields the pre-RPC fallback cannot fill cheaply are null (their tiles hide).
 */

import type { AdminSection } from '@/lib/admin-scope'
import { adminCanOpen } from '@/lib/admin-scope'

export interface AttendanceCounts {
  total: number
  present: number
  late: number
  absent: number
}

export interface AdminOverview {
  studentsTotal: number
  studentsActive: number
  tutorsTotal: number
  tutorsActive: number
  batchesTotal: number
  batchesActive: number
  /** Paise collected this month (status paid). */
  monthRevenue: number
  enrollments7d: number
  homework7d: number
  parentsTotal: number | null
  pendingCount: number | null
  /** Paise. */
  pendingAmount: number | null
  attendance: AttendanceCounts | null
}

export const emptyOverview: AdminOverview = {
  studentsTotal: 0,
  studentsActive: 0,
  tutorsTotal: 0,
  tutorsActive: 0,
  batchesTotal: 0,
  batchesActive: 0,
  monthRevenue: 0,
  enrollments7d: 0,
  homework7d: 0,
  parentsTotal: null,
  pendingCount: null,
  pendingAmount: null,
  attendance: null,
}

function int(v: unknown): number {
  if (typeof v === 'number') return Math.trunc(v)
  const n = parseInt(String(v ?? ''), 10)
  return Number.isNaN(n) ? 0 : n
}

function intOrNull(v: unknown): number | null {
  return v == null ? null : int(v)
}

/** Parse the RPC (or cached) JSON; numerics may arrive as strings. */
export function parseAdminOverview(j: Record<string, unknown> | null | undefined): AdminOverview {
  const src = j ?? {}
  const a = src.attendance_today
  const att = a && typeof a === 'object' ? (a as Record<string, unknown>) : null
  return {
    studentsTotal: int(src.students_total),
    studentsActive: int(src.students_active),
    tutorsTotal: int(src.tutors_total),
    tutorsActive: int(src.tutors_active),
    batchesTotal: int(src.batches_total),
    batchesActive: int(src.batches_active),
    monthRevenue: int(src.month_revenue),
    enrollments7d: int(src.enrollments_7d),
    homework7d: int(src.homework_7d),
    parentsTotal: intOrNull(src.parents_total),
    pendingCount: intOrNull(src.pending_count),
    pendingAmount: intOrNull(src.pending_amount),
    attendance: att ? { total: int(att.total), present: int(att.present), late: int(att.late), absent: int(att.absent) } : null,
  }
}

/** Encode for the offline cache (same keys as the RPC). */
export function overviewToJson(o: AdminOverview): Record<string, unknown> {
  return {
    students_total: o.studentsTotal,
    students_active: o.studentsActive,
    tutors_total: o.tutorsTotal,
    tutors_active: o.tutorsActive,
    batches_total: o.batchesTotal,
    batches_active: o.batchesActive,
    month_revenue: o.monthRevenue,
    enrollments_7d: o.enrollments7d,
    homework_7d: o.homework7d,
    parents_total: o.parentsTotal,
    pending_count: o.pendingCount,
    pending_amount: o.pendingAmount,
    attendance_today: o.attendance ? { ...o.attendance } : null,
  }
}

/** Patch only the pending numbers (live realtime refresh of the dues tile). */
export function withPending(o: AdminOverview, count: number | null, amount: number | null): AdminOverview {
  return { ...o, pendingCount: count, pendingAmount: amount }
}

/** Present share of today's marks, 0-100. Late is not present (the analytics rate has always counted it so). */
export function attendanceRate(o: AdminOverview): number {
  const a = o.attendance
  return !a || a.total === 0 ? 0 : (a.present / a.total) * 100
}

/** Missing function / not-yet-deployed schema (PostgREST + Postgres codes): fall back to the per-table queries. */
const missingRpcCodes = new Set(['PGRST202', '42883', '42P01', 'PGRST205', '42703', 'PGRST204'])

export function isMissingRpc(e: unknown): boolean {
  const code = e && typeof e === 'object' ? (e as { code?: unknown }).code : undefined
  return typeof code === 'string' && missingRpcCodes.has(code)
}

export interface QuickAction {
  path: string
  label: string
  /** Tailwind colour family for the tile icon. */
  color: string
}

/** Quick actions on the admin dashboard, in Flutter order. */
export const adminQuickActions: QuickAction[] = [
  { path: '/admin/search', label: 'Search', color: 'blue' },
  { path: '/admin/finance', label: 'Finance', color: 'emerald' },
  { path: '/admin/tutor-activity', label: 'Tutor Scorecard', color: 'teal' },
  { path: '/admin/activity', label: 'Activity Log', color: 'slate' },
  { path: '/admin/import', label: 'Import Students', color: 'cyan' },
  { path: '/admin/capacity', label: 'Batch Capacity', color: 'indigo' },
  { path: '/admin/report-cards', label: 'Report Cards', color: 'rose' },
  { path: '/admin/access', label: 'Admin Access', color: 'violet' },
  { path: '/admin/timings', label: 'Tuition Timings', color: 'emerald' },
  { path: '/admin/analytics', label: 'Analytics', color: 'blue' },
  { path: '/admin/sheets', label: 'Exports', color: 'amber' },
  { path: '/admin/linking', label: 'Link Audit', color: 'teal' },
]

/** Quick actions the admin's scope may open (null scope = full admin). */
export function visibleQuickActions(scope: ReadonlySet<AdminSection> | null | undefined): QuickAction[] {
  return adminQuickActions.filter((a) => adminCanOpen(scope, a.path))
}

/** Bento columns for the available width: 1 under 300px, 2 on phones, 4 from 700px. */
export function bentoColumns(width: number): number {
  return width < 300 ? 1 : width >= 700 ? 4 : 2
}

export const adminOverviewCacheKey = 'admin-dashboard-v2'
export const adminRiskCacheKey = 'admin-churn-risk'
