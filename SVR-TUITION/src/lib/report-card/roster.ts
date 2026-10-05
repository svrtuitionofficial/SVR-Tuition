/**
 * Roster for the report-cards workspace: the students in scope, one WhatsApp target per phone, and the month's
 * send history (`report_card_sends`). Works without the table too (`tracking: false`), so the page renders
 * before the migration is applied.
 */
import type { Db } from './data'
import { alreadyEmailed, ReportCardsUnavailableError } from './send'
import { buildWhatsAppQueue, phoneKey, scopeStudents, type ScopeDecision, type WhatsAppItem } from './scope'

export interface RosterResponse {
  month: number
  year: number
  students: Array<{ id: string; name: string }>
  whatsapp: WhatsAppItem[]
  /** Students in scope with an emailed report card for the month. */
  emailed: number
  /** Their ids, so the app can show a per-student "Emailed" state. */
  emailedIds: string[]
  /** False while report_card_sends is missing: nothing is recorded or counted. */
  tracking: boolean
}

const MISSING_TABLE = /42P01|PGRST205|report_card_sends/

/** `studentId|phoneKey` of every WhatsApp hand-off recorded for the month; null when the table is missing. */
async function whatsAppSent(db: Db, month: number, year: number): Promise<Set<string> | null> {
  const { data, error } = await db
    .from('report_card_sends')
    .select('student_id, recipient')
    .eq('channel', 'whatsapp')
    .eq('status', 'sent')
    .eq('month', month)
    .eq('year', year)
  if (error) {
    if (MISSING_TABLE.test(`${error.code ?? ''} ${error.message ?? ''}`)) return null
    throw new Error(error.message || 'Could not read report card history')
  }
  const out = new Set<string>()
  for (const r of (data ?? []) as Array<{ student_id: string; recipient: string | null }>) {
    const key = phoneKey(r.recipient)
    if (key) out.add(`${r.student_id}|${key}`)
  }
  return out
}

export async function loadRoster(db: Db, decision: Extract<ScopeDecision, { ok: true }>, month: number, year: number): Promise<RosterResponse> {
  const students = await scopeStudents(db, decision)
  if (!students.length) return { month, year, students: [], whatsapp: [], emailed: 0, emailedIds: [], tracking: true }
  const ids = new Set(students.map((s) => s.id))

  const [linksRes, sentWa, emailedIds] = await Promise.all([
    db.from('parent_student').select('parent_id, student_id'),
    whatsAppSent(db, month, year),
    alreadyEmailed(db, month, year).catch((e: unknown) => {
      if (e instanceof ReportCardsUnavailableError) return null
      throw e
    }),
  ])
  // Every link, filtered in memory: an `in.(…)` of hundreds of student ids would exceed URL limits.
  const links = ((linksRes.data ?? []) as Array<{ parent_id: string; student_id: string }>).filter((l) => ids.has(l.student_id))
  const parentIds = [...new Set(links.map((l) => l.parent_id))]
  const parents = new Map<string, { name: string; phone: string | null }>()
  if (parentIds.length) {
    const { data } = await db.from('profiles').select('id, full_name, phone, is_active').eq('role', 'parent')
    for (const p of (data ?? []) as Array<{ id: string; full_name: string | null; phone: string | null; is_active: boolean | null }>) {
      if (p.is_active === false || !parentIds.includes(p.id)) continue
      parents.set(p.id, { name: p.full_name?.trim() || 'Parent', phone: p.phone })
    }
  }

  const tracking = sentWa !== null && emailedIds !== null
  const whatsapp = buildWhatsAppQueue(students, links, parents, sentWa ?? new Set())
  const emailedInScope = emailedIds ? students.filter((s) => emailedIds.has(s.id)).map((s) => s.id) : []
  return {
    month,
    year,
    students: [...students].sort((a, b) => a.name.localeCompare(b.name)).map((s) => ({ id: s.id, name: s.name })),
    whatsapp,
    emailed: emailedInScope.length,
    emailedIds: emailedInScope,
    tracking,
  }
}

/** `month` / `year` from a query string or JSON body, as integers (NaN when absent or malformed). */
export function readMonth(src: { month?: unknown; year?: unknown }): { month: number; year: number } {
  const int = (v: unknown) => (typeof v === 'number' ? v : typeof v === 'string' && v.trim() ? Number(v) : Number.NaN)
  return { month: int(src.month), year: int(src.year) }
}
