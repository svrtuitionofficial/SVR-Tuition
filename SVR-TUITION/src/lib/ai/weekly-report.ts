/**
 * Weekly AI business report for admins: the week's numbers (reusing the Ask Your Data functions), an AI summary
 * with 3 recommended actions (aggregates only, no names), delivered as in-app notification + push + email.
 */
import type { TutorTurn } from '@/lib/ai-tutor'
import { selectAll } from '@/lib/select-all'
import { shiftDate, TOOLS, type Db } from './ask-data'
import { isObj, text, textList, type Checked } from './json'

export interface WeekNumbers {
  from: string
  to: string
  admissions: number
  revenuePaise: number
  previousRevenuePaise: number
  attendancePercent: number | null
  lowAttendance: number
  inactive: number
  absentStreak: number
  unpaidThisMonth: number
  pendingApprovals: number
  upcomingExams: number
}

/** The 7 days ending yesterday (IST) and the 7 before them, for comparison. */
export async function gatherWeek(db: Db, today: string): Promise<WeekNumbers> {
  const from = shiftDate(today, -7)
  const prevFrom = shiftDate(today, -14)
  const ctx = { db, today }
  const [admissions, low, inactive, streak, unpaid, pending, exams, pays, att] = await Promise.all([
    TOOLS.new_admissions.run(ctx, { days: 7 }),
    TOOLS.low_attendance.run(ctx, { below: 60, days: 30 }),
    TOOLS.inactive_students.run(ctx, { days: 14 }),
    TOOLS.absent_streak.run(ctx, { days: 3 }),
    TOOLS.unpaid_students.run(ctx, { month: Number(today.slice(5, 7)), year: Number(today.slice(0, 4)) }),
    TOOLS.pending_verifications.run(ctx, {}),
    TOOLS.upcoming_exams.run(ctx, { days: 7 }),
    selectAll<{ amount: number; paid_at: string }>((a, b) =>
      db.from('payments').select('amount, paid_at').eq('status', 'paid').gte('paid_at', `${prevFrom}T00:00:00+05:30`).lt('paid_at', `${today}T00:00:00+05:30`).order('id').range(a, b)
    ),
    selectAll<{ status: string }>((a, b) => db.from('attendance').select('status').gte('date', from).lt('date', today).order('id').range(a, b), 30_000),
  ])
  const split = `${from}T00:00:00+05:30`
  const sum = (xs: typeof pays) => xs.reduce((s, p) => s + (Number(p.amount) || 0), 0)
  const attended = att.filter((a) => a.status === 'present' || a.status === 'late').length
  return {
    from,
    to: shiftDate(today, -1),
    admissions: admissions.rows.length,
    revenuePaise: sum(pays.filter((p) => new Date(p.paid_at) >= new Date(split))),
    previousRevenuePaise: sum(pays.filter((p) => new Date(p.paid_at) < new Date(split))),
    attendancePercent: att.length ? Math.round((attended / att.length) * 100) : null,
    lowAttendance: low.rows.length,
    inactive: inactive.rows.length,
    absentStreak: streak.rows.length,
    unpaidThisMonth: unpaid.rows.length,
    pendingApprovals: pending.rows.length,
    upcomingExams: exams.rows.length,
  }
}

const inr = (paise: number) => `₹${Math.round(paise / 100).toLocaleString('en-IN')}`

/** The numbers as plain lines: the AI prompt and the fallback report. */
export function numbersText(n: WeekNumbers): string {
  return [
    `Week ${n.from} to ${n.to}:`,
    `- New admissions: ${n.admissions}`,
    `- Fees collected: ${inr(n.revenuePaise)} (previous week ${inr(n.previousRevenuePaise)})`,
    `- Attendance: ${n.attendancePercent == null ? 'no classes marked' : `${n.attendancePercent}%`}`,
    `- At-risk students: ${n.lowAttendance} below 60% attendance (30 days), ${n.inactive} not attending for 14+ days, ${n.absentStreak} absent 3+ classes in a row`,
    `- Pending: ${n.unpaidThisMonth} students unpaid this month, ${n.pendingApprovals} payments awaiting approval`,
    `- Exams in the next 7 days: ${n.upcomingExams}`,
  ].join('\n')
}

export const WEEKLY_SYSTEM = `You are a business advisor for a small Indian tuition centre. From the week's numbers, write a concise summary for the owner (3-4 short sentences: what went well, what needs attention) and exactly 3 specific, practical actions for this week. Use only the numbers given; use ₹ for money.
JSON schema: {"summary": string, "actions": string[3]}`

export const weeklyTurns = (n: WeekNumbers): TutorTurn[] => [{ role: 'user', text: numbersText(n) }]

export function checkWeekly(raw: unknown): Checked<{ summary: string; actions: string[] }> {
  if (!isObj(raw)) return { ok: false, error: 'expected {"summary", "actions"}' }
  const summary = text(raw.summary, 900)
  const actions = textList(raw.actions, 3, 240)
  if (!summary || actions.length < 3) return { ok: false, error: 'need a "summary" and exactly 3 "actions"' }
  return { ok: true, value: { summary, actions } }
}

/** Notification / email body. */
export function reportText(n: WeekNumbers, ai: { summary: string; actions: string[] } | null): string {
  const parts = [ai ? ai.summary : 'This week at a glance (AI summary unavailable).', numbersText(n)]
  if (ai) parts.push(`Recommended this week:\n${ai.actions.map((a, i) => `${i + 1}. ${a}`).join('\n')}`)
  return parts.join('\n\n')
}
