/**
 * Who a message reaches. Audience → student targets (scope-checked for tutors) → personalised recipients
 * (the students, their linked parents, or WhatsApp-only parents known by phone on the student profile).
 */
import { fetchAllByKey } from '@/lib/cron'
import { sanitizeUUID } from '@/lib/sanitize'
import type { Recipient } from './deliver'
import { displayDate, istParts, monthLabel, rupees, usedPlaceholders, type SendTo, type TemplateVars } from './template'

type Db = any

export type Audience = { all?: boolean; batchIds?: string[]; studentIds?: string[] }
/** One student to message, with the batch the message is about and per-item values (absent date, due amount…). */
export type StudentTarget = { studentId: string; batchId: string | null; vars?: TemplateVars }

const chunks = <T,>(list: T[], size: number): T[][] => Array.from({ length: Math.ceil(list.length / size) }, (_, i) => list.slice(i * size, i * size + size))
const uuids = (raw: unknown, max: number): string[] => (Array.isArray(raw) ? [...new Set(raw.map((v) => (typeof v === 'string' ? sanitizeUUID(v) : null)).filter((v): v is string => !!v))].slice(0, max) : [])

/** Untrusted JSON → audience (deduped ids, capped). */
export function parseAudience(raw: unknown): Audience {
  const a = (raw && typeof raw === 'object' ? raw : {}) as Record<string, unknown>
  return { all: a.all === true, batchIds: uuids(a.batchIds, 100), studentIds: uuids(a.studentIds, 2000) }
}

export async function tutorBatchIds(db: Db, tutorId: string): Promise<string[]> {
  const { data } = await db.from('batch_tutors').select('batch_id').eq('tutor_id', tutorId)
  return ((data ?? []) as Array<{ batch_id: string }>).map((r) => r.batch_id)
}

async function activeEnrollments(db: Db, batchIds: string[]): Promise<Array<{ id: string; student_id: string; batch_id: string }>> {
  if (!batchIds.length) return []
  return fetchAllByKey<{ id: string; student_id: string; batch_id: string }>((after, size) => {
    let q = db.from('enrollments').select('id, student_id, batch_id').in('batch_id', batchIds).eq('is_active', true)
    if (after) q = q.gt('id', after)
    return q.order('id', { ascending: true }).limit(size)
  }, 'id')
}

/**
 * Students an audience covers. Tutors: only their own batches and the students enrolled in them; "all" is admin only.
 * Returns an error string when the caller asked for something outside their scope.
 */
export async function resolveTargets(db: Db, audience: Audience, scope: { role: string | null; userId: string | null }): Promise<StudentTarget[] | { error: string }> {
  const isAdmin = scope.role === 'admin'
  if (!isAdmin && scope.role !== 'tutor') return { error: 'Only admins and tutors can send messages' }
  const batchIds = audience.batchIds ?? []
  const studentIds = audience.studentIds ?? []
  if (!audience.all && !batchIds.length && !studentIds.length) return { error: 'Choose who should receive this message' }

  let own: Set<string> | null = null
  if (!isAdmin) {
    if (audience.all) return { error: 'Only admins can message everyone' }
    own = new Set(await tutorBatchIds(db, scope.userId ?? ''))
    if (batchIds.some((b) => !own!.has(b))) return { error: 'You can only message your own batches' }
  }

  const out = new Map<string, StudentTarget>()
  if (audience.all) {
    const rows = await fetchAllByKey<{ id: string }>((after, size) => {
      let q = db.from('profiles').select('id').eq('role', 'student').eq('is_active', true)
      if (after) q = q.gt('id', after)
      return q.order('id', { ascending: true }).limit(size)
    }, 'id')
    for (const r of rows) out.set(r.id, { studentId: r.id, batchId: null })
  }
  for (const e of await activeEnrollments(db, batchIds)) if (!out.has(e.student_id)) out.set(e.student_id, { studentId: e.student_id, batchId: e.batch_id })

  const singles = studentIds.filter((s) => !out.has(s))
  if (singles.length) {
    if (own) {
      const allowed = new Map((await activeEnrollments(db, [...own])).map((e) => [e.student_id, e.batch_id]))
      if (singles.some((s) => !allowed.has(s))) return { error: 'Some students are not in your batches' }
      for (const s of singles) out.set(s, { studentId: s, batchId: allowed.get(s) ?? null })
    } else {
      for (const s of singles) out.set(s, { studentId: s, batchId: null })
    }
  }
  return [...out.values()]
}

type StudentProfile = {
  id: string
  full_name: string | null
  phone: string | null
  email: string | null
  is_active: boolean | null
  role: string | null
  father_name: string | null
  father_phone: string | null
  mother_name: string | null
  mother_phone: string | null
  notification_prefs?: unknown
}

/** profiles by id, 200 per query; retried without notification_prefs when that column is not migrated. */
async function profilesById(db: Db, ids: string[], columns: string): Promise<Map<string, StudentProfile>> {
  const out = new Map<string, StudentProfile>()
  for (const part of chunks([...new Set(ids)], 200)) {
    let { data, error } = await db.from('profiles').select(`${columns}, notification_prefs`).in('id', part)
    if (error) ({ data, error } = await db.from('profiles').select(columns).in('id', part))
    if (error) throw new Error(error.message)
    for (const p of (data ?? []) as StudentProfile[]) out.set(p.id, p)
  }
  return out
}

const clean = (s: string | null | undefined) => (s ?? '').trim()

/**
 * Personalised recipients for [targets]. Placeholder lookups (batch names, fee due, tutor) only run when the
 * texts use them. Without {student} in the texts, a parent of two children gets the message once.
 */
export async function buildRecipients(
  db: Db,
  targets: StudentTarget[],
  sendTo: SendTo,
  opts: { texts: string[]; senderName?: string | null; senderRole?: string | null; now?: Date }
): Promise<Recipient[]> {
  if (!targets.length) return []
  const now = opts.now ?? new Date()
  const used = usedPlaceholders(...opts.texts)
  const ist = istParts(now)
  const students = await profilesById(db, targets.map((t) => t.studentId), 'id, full_name, phone, email, is_active, role, father_name, father_phone, mother_name, mother_phone')
  const live = targets.filter((t) => {
    const p = students.get(t.studentId)
    return p && p.is_active !== false && p.role === 'student'
  })
  if (!live.length) return []
  const ids = [...new Set(live.map((t) => t.studentId))]

  // {batch}: the target's batch, else the student's first active batch.
  const batchOf = new Map<string, string>()
  const batchName = new Map<string, string>()
  if (used.has('batch') || used.has('tutor')) {
    const withBatch = new Set(live.filter((t) => t.batchId).map((t) => t.studentId))
    const missing = ids.filter((id) => !withBatch.has(id))
    for (const part of chunks(missing, 200)) {
      const { data } = await db.from('enrollments').select('student_id, batch_id').in('student_id', part).eq('is_active', true)
      for (const e of (data ?? []) as Array<{ student_id: string; batch_id: string }>) if (!batchOf.has(e.student_id)) batchOf.set(e.student_id, e.batch_id)
    }
    const allBatches = [...new Set([...live.map((t) => t.batchId).filter((b): b is string => !!b), ...batchOf.values()])]
    for (const part of chunks(allBatches, 200)) {
      const { data } = await db.from('batches').select('id, name').in('id', part)
      for (const b of (data ?? []) as Array<{ id: string; name: string }>) batchName.set(b.id, b.name)
    }
  }

  // {tutor}: the sending tutor, else the batch's first tutor.
  const tutorOfBatch = new Map<string, string>()
  if (used.has('tutor') && opts.senderRole !== 'tutor' && batchName.size) {
    for (const part of chunks([...batchName.keys()], 200)) {
      const { data } = await db.from('batch_tutors').select('batch_id, is_primary, tutor:tutor_id(full_name)').in('batch_id', part)
      const rows = ((data ?? []) as Array<{ batch_id: string; is_primary: boolean | null; tutor: { full_name: string | null } | null }>).sort((a, b) => Number(!!b.is_primary) - Number(!!a.is_primary))
      for (const r of rows) if (!tutorOfBatch.has(r.batch_id) && clean(r.tutor?.full_name)) tutorOfBatch.set(r.batch_id, clean(r.tutor?.full_name))
    }
  }

  // {amount}: unpaid fee rows of the current month (paise).
  const due = new Map<string, number>()
  if (used.has('amount')) {
    for (const part of chunks(ids, 200)) {
      const { data } = await db.from('payments').select('student_id, amount, status').in('student_id', part).eq('year', ist.year).eq('month', ist.month)
      for (const p of (data ?? []) as Array<{ student_id: string; amount: number; status: string | null }>) {
        if (['paid', 'confirmed', 'refunded'].includes(String(p.status ?? '').toLowerCase())) continue
        due.set(p.student_id, (due.get(p.student_id) ?? 0) + (Number(p.amount) || 0))
      }
    }
  }

  // Parents with an account (notifications allowed), else the parent phone saved on the student (WhatsApp only).
  const parentsOf = new Map<string, string[]>()
  let parents = new Map<string, StudentProfile>()
  if (sendTo !== 'students') {
    for (const part of chunks(ids, 200)) {
      const { data } = await db.from('parent_student').select('parent_id, student_id').in('student_id', part).eq('can_receive_notifications', true)
      for (const l of (data ?? []) as Array<{ parent_id: string; student_id: string }>) parentsOf.set(l.student_id, [...(parentsOf.get(l.student_id) ?? []), l.parent_id])
    }
    parents = await profilesById(db, [...parentsOf.values()].flat(), 'id, full_name, phone, email, is_active, role, father_name, father_phone, mother_name, mother_phone')
  }

  const base: TemplateVars = { date: displayDate(ist.date), month: monthLabel(ist.year, ist.month), tutor: opts.senderRole === 'tutor' ? clean(opts.senderName) : undefined }
  const out: Recipient[] = []
  for (const t of live) {
    const s = students.get(t.studentId)!
    const batchId = t.batchId ?? batchOf.get(t.studentId) ?? null
    const vars: TemplateVars = {
      ...base,
      student: clean(s.full_name),
      batch: batchId ? batchName.get(batchId) : undefined,
      tutor: base.tutor || (batchId ? tutorOfBatch.get(batchId) : undefined),
      amount: due.get(t.studentId) ? rupees(due.get(t.studentId)!) : undefined,
      ...Object.fromEntries(Object.entries(t.vars ?? {}).filter(([, v]) => v)),
    }
    if (sendTo !== 'parents') {
      out.push({ userId: s.id, studentId: s.id, role: 'student', name: clean(s.full_name) || 'Student', phone: clean(s.phone) || null, email: s.email, prefs: s.notification_prefs, vars: { ...vars, parent: clean(s.full_name) } })
    }
    if (sendTo !== 'students') {
      const accounts = (parentsOf.get(t.studentId) ?? []).map((id) => parents.get(id)).filter((p): p is StudentProfile => !!p && p.is_active !== false)
      for (const p of accounts) {
        out.push({ userId: p.id, studentId: s.id, role: 'parent', name: clean(p.full_name) || 'Parent', phone: clean(p.phone) || clean(s.father_phone) || clean(s.mother_phone) || null, email: p.email, prefs: p.notification_prefs, vars: { ...vars, parent: clean(p.full_name) } })
      }
      if (!accounts.length) {
        const phone = clean(s.father_phone) || clean(s.mother_phone)
        const name = clean(s.father_phone) ? clean(s.father_name) : clean(s.mother_name)
        if (phone) out.push({ userId: null, studentId: s.id, role: 'parent', name: name || 'Parent', phone, email: null, prefs: null, vars: { ...vars, parent: name } })
      }
    }
  }
  if (used.has('student')) return out
  // Same text for everyone: one copy per person.
  const seen = new Set<string>()
  return out.filter((r) => {
    const key = r.userId || r.phone || ''
    if (seen.has(key)) return false
    seen.add(key)
    return true
  })
}
