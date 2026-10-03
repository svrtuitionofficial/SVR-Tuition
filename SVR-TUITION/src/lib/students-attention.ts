/**
 * Pure "needs attention" logic for the tutor My Students page (port of the Flutter app's
 * screens/tutor/students_attention.dart; tested in students-attention.test.ts).
 */

import type { RiskFlag } from '@/lib/churn-risk'

/** Attendance under this rate counts as low. */
export const LOW_ATTENDANCE_PERCENT = 75

export interface AttentionStudent {
  id: string
  fullName: string | null
  email: string
  phone?: string | null
  parentPhone?: string | null
  avatarUrl?: string | null
  batchIds: string[]
  /** Last 30 days across this tutor's batches; null before the first marked class (or attendance unreadable). */
  attendancePct: number | null
  /** This month: 'paid' | 'awaiting' | 'due'; null when payments could not be read. */
  fee: 'paid' | 'awaiting' | 'due' | null
  risk: number
  reasons: string[]
}

export function attentionName(s: Pick<AttentionStudent, 'fullName' | 'email'>): string {
  return s.fullName?.trim() ? s.fullName : s.email || 'Student'
}

/** Leading absences in a newest-first status list: ['absent', 'absent', 'present'] → 2. */
export function absentStreakOf(statusesNewestFirst: Iterable<string | null | undefined>): number {
  let n = 0
  for (const s of statusesNewestFirst) {
    if (s !== 'absent') break
    n++
  }
  return n
}

/**
 * Average % of the latest marks minus the average of the ones before (up to 3 each), in points.
 * Null below 2 marks. `pctsNewestFirst` are per-test percentages, newest first.
 */
export function marksTrendOf(pctsNewestFirst: number[]): number | null {
  const k = Math.min(3, Math.floor(pctsNewestFirst.length / 2))
  if (k === 0) return null
  const avg = (xs: number[]) => xs.reduce((a, b) => a + b, 0) / xs.length
  return Math.round(avg(pctsNewestFirst.slice(0, k)) - avg(pctsNewestFirst.slice(k, k + k)))
}

export interface AssessInput {
  attendancePct?: number | null
  absentStreak?: number
  marksDelta?: number | null
  feeDue?: boolean
  churn?: Partial<Record<RiskFlag, string>>
}

/**
 * Weighted score + chip copy for one student. churn-risk flags (attendance drop, homework streak,
 * last test < 40%, fee overdue > 15 days) are reused verbatim; this adds the streak / 30-day rate / trend
 * / this-month-fee signals it does not compute.
 */
export function assessAttention({ attendancePct = null, absentStreak = 0, marksDelta = null, feeDue = false, churn = {} }: AssessInput): { score: number; reasons: string[] } {
  let score = 0
  const reasons: string[] = []
  const add = (weight: number, reason: string) => {
    score += weight
    reasons.push(reason)
  }

  if (absentStreak >= 2) add(absentStreak >= 3 ? 3 : 1, `${absentStreak} absences in a row`)
  if (churn.attendance) {
    add(3, churn.attendance)
  } else if (attendancePct != null && attendancePct < LOW_ATTENDANCE_PERCENT) {
    add(attendancePct < 50 ? 3 : 1, `Attendance ${attendancePct}%`)
  }
  if (marksDelta != null && marksDelta <= -10) add(marksDelta <= -20 ? 3 : 2, `Marks ↓ ${-marksDelta}%`)
  if (churn.scores) add(2, churn.scores)
  if (churn.homework) add(2, churn.homework)
  if (churn.fees) {
    add(2, churn.fees)
  } else if (feeDue) {
    add(1, 'Fee due')
  }
  return { score, reasons }
}

/** "Needs attention": only students with a signal, highest risk first, then by name. */
export function rankNeedsAttention(all: Iterable<AttentionStudent>): AttentionStudent[] {
  return [...all]
    .filter((s) => s.risk > 0)
    .sort((a, b) => (a.risk !== b.risk ? b.risk - a.risk : attentionName(a).toLowerCase().localeCompare(attentionName(b).toLowerCase())))
}

/** Name / email, or phone digits (3+) against the student's or parent's number; optional batch. */
export function filterAttentionStudents(list: AttentionStudent[], { query = '', batchId = null }: { query?: string; batchId?: string | null } = {}): AttentionStudent[] {
  const q = query.trim().toLowerCase()
  const digits = q.replace(/\D/g, '')
  const phoneHit = (p: string | null | undefined) => digits.length >= 3 && !!p && p.replace(/\D/g, '').includes(digits)
  return list.filter((s) => {
    if (batchId && !s.batchIds.includes(batchId)) return false
    if (!q) return true
    return attentionName(s).toLowerCase().includes(q) || s.email.toLowerCase().includes(q) || phoneHit(s.phone) || phoneHit(s.parentPhone)
  })
}
