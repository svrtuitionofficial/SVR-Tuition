import type { Db } from './data'

export type Scope = 'all' | 'batch' | 'students'
export interface ScopeRequest {
  scope?: unknown
  batchId?: unknown
  studentIds?: unknown
}
export type ScopeDecision =
  | { ok: true; batchIds: string[] | null; studentIds: string[] | null }
  | { ok: false; status: number; error: string }

const MAX_STUDENTS = 1000

/**
 * Who may send report cards for whom. Admin: anyone (batchIds null = every batch). Tutor: only students of
 * the batches in [tutorBatchIds]. Everyone else: no.
 */
export function decideScope(role: string | null | undefined, tutorBatchIds: string[], req: ScopeRequest): ScopeDecision {
  if (role !== 'admin' && role !== 'tutor') return { ok: false, status: 403, error: 'Only tutors and admins can send report cards' }
  const admin = role === 'admin'
  switch (req.scope) {
    case 'all':
      return { ok: true, batchIds: admin ? null : tutorBatchIds, studentIds: null }
    case 'batch': {
      if (typeof req.batchId !== 'string' || !req.batchId) return { ok: false, status: 400, error: 'Choose a batch' }
      if (!admin && !tutorBatchIds.includes(req.batchId)) return { ok: false, status: 403, error: 'You can only send report cards for your batches' }
      return { ok: true, batchIds: [req.batchId], studentIds: null }
    }
    case 'students': {
      const ids = Array.isArray(req.studentIds) ? [...new Set(req.studentIds.filter((s): s is string => typeof s === 'string' && !!s))] : []
      if (!ids.length) return { ok: false, status: 400, error: 'Choose at least one student' }
      if (ids.length > MAX_STUDENTS) return { ok: false, status: 400, error: 'Too many students' }
      return { ok: true, batchIds: admin ? null : tutorBatchIds, studentIds: ids }
    }
    default:
      return { ok: false, status: 400, error: 'scope must be all, batch or students' }
  }
}

export async function tutorBatchIds(db: Db, tutorId: string): Promise<string[]> {
  const { data } = await db.from('batch_tutors').select('batch_id').eq('tutor_id', tutorId)
  return [...new Set(((data ?? []) as Array<{ batch_id: string }>).map((l) => l.batch_id))]
}

export interface ScopeStudent {
  id: string
  name: string
  phone: string | null
  father_name: string | null
  father_phone: string | null
  mother_name: string | null
  mother_phone: string | null
}

/**
 * Active students (active account + active enrollment) inside an allowed scope, sorted by id so a run can
 * resume from a cursor. Phones come along for the WhatsApp queue.
 */
export async function scopeStudents(db: Db, d: Extract<ScopeDecision, { ok: true }>): Promise<ScopeStudent[]> {
  if (d.batchIds && !d.batchIds.length) return []
  let q = db.from('enrollments').select('student_id').eq('is_active', true)
  if (d.batchIds) q = q.in('batch_id', d.batchIds)
  const { data: enrolled, error } = await q
  if (error) throw new Error(error.message || 'Could not load enrollments')
  const ids = new Set(((enrolled ?? []) as Array<{ student_id: string }>).map((e) => e.student_id))
  if (d.studentIds) {
    const wanted = new Set(d.studentIds)
    for (const id of ids) if (!wanted.has(id)) ids.delete(id)
  }
  if (!ids.size) return []
  // Every active student, filtered in memory: an `in.(…)` of hundreds of ids would exceed URL limits.
  const { data: students, error: pErr } = await db
    .from('profiles')
    .select('id, full_name, email, phone, father_name, father_phone, mother_name, mother_phone')
    .eq('role', 'student')
    .eq('is_active', true)
  if (pErr) throw new Error(pErr.message || 'Could not load students')
  return ((students ?? []) as Array<Omit<ScopeStudent, 'name'> & { full_name: string | null; email: string | null }>)
    .filter((s) => ids.has(s.id))
    .map(({ full_name, email, ...s }) => ({ ...s, name: full_name?.trim() || email || 'Student' }))
    .sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
}

/** Report card viewers: admin, the student, a linked parent, a tutor of one of the student's batches. */
export function canViewReportCard(
  role: string | null | undefined,
  viewerId: string,
  studentId: string,
  facts: { parentLinked: boolean; tutorManages: boolean }
): boolean {
  if (role === 'admin' || viewerId === studentId) return true
  if (role === 'parent') return facts.parentLinked
  if (role === 'tutor') return facts.tutorManages
  return false
}

export interface WhatsAppItem {
  studentId: string
  studentName: string
  phone: string
  contactName: string
  relation: 'Parent' | 'Father' | 'Mother' | 'Student'
  sent: boolean
}

/** Last 10 digits of an Indian mobile number; null when it cannot be one. */
export function phoneKey(raw: string | null | undefined): string | null {
  const digits = (raw ?? '').replace(/\D/g, '')
  return digits.length >= 10 ? digits.slice(-10) : null
}

/**
 * One row per (student, distinct phone): linked parent accounts first, then the father / mother numbers on
 * the student profile, then the student. [sent] holds `studentId|phoneKey` already messaged this month.
 */
export function buildWhatsAppQueue(
  students: ScopeStudent[],
  links: Array<{ parent_id: string; student_id: string }>,
  parents: Map<string, { name: string; phone: string | null }>,
  sent: Set<string>
): WhatsAppItem[] {
  const out: WhatsAppItem[] = []
  for (const s of [...students].sort((a, b) => a.name.localeCompare(b.name))) {
    const seen = new Set<string>()
    const add = (phone: string | null, contactName: string | null, relation: WhatsAppItem['relation']) => {
      const key = phoneKey(phone)
      if (!key || seen.has(key)) return
      seen.add(key)
      out.push({ studentId: s.id, studentName: s.name, phone: phone!.trim(), contactName: contactName?.trim() || s.name, relation, sent: sent.has(`${s.id}|${key}`) })
    }
    for (const l of links) {
      if (l.student_id !== s.id) continue
      const p = parents.get(l.parent_id)
      if (p) add(p.phone, p.name, 'Parent')
    }
    add(s.father_phone, s.father_name, 'Father')
    add(s.mother_phone, s.mother_name, 'Mother')
    add(s.phone, s.name, 'Student')
  }
  return out
}
