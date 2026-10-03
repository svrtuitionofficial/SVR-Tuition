/**
 * Tutor scorecard: pure aggregation (port of Flutter lib/screens/admin/tutor_activity_screen.dart). Register
 * compliance against the batch schedule, grading turnaround (graded_at − submitted_at), doubt first-response
 * time (doubts.first_response_at − created_at) and batch average marks, folded into one ranked score per tutor.
 */

export type DbRow = Record<string, unknown>

// ---------------------------------------------------------------- pure logic

/** Weekdays (1 = Monday … 7 = Sunday) from batches.schedule {"days": ["monday", "wed", ...]}; empty = no schedule. */
export function scheduleWeekdays(schedule: unknown): Set<number> {
  const names = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']
  const days = schedule && typeof schedule === 'object' && !Array.isArray(schedule) ? (schedule as DbRow).days : null
  if (!Array.isArray(days)) return new Set()
  const out = new Set<number>()
  for (const d of days) {
    if (typeof d !== 'string') continue
    const key = d.trim().toLowerCase()
    if (key.length < 3) continue
    const i = names.indexOf(key.slice(0, 3))
    if (i !== -1) out.add(i + 1)
  }
  return out
}

function ymdToUtc(ymd: string): Date {
  return new Date(Date.UTC(Number(ymd.slice(0, 4)), Number(ymd.slice(5, 7)) - 1, Number(ymd.slice(8, 10))))
}

function formatYmd(d: Date): string {
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}-${String(d.getUTCDate()).padStart(2, '0')}`
}

/** ISO weekday: 1 = Monday … 7 = Sunday. */
function weekday(ymd: string): number {
  const d = ymdToUtc(ymd).getUTCDay()
  return d === 0 ? 7 : d
}

/** The `days` calendar dates ending at `today` (YYYY-MM-DD), oldest first. */
export function periodDates(today: string, days: number): string[] {
  const end = ymdToUtc(today)
  const out: string[] = []
  for (let i = days - 1; i >= 0; i--) out.push(formatYmd(new Date(end.getTime() - i * 86_400_000)))
  return out
}

/**
 * Class days a register was due. With a schedule: every scheduled weekday in the period before today (today only
 * once marked, the class may be later). Without one (web fallback): days the centre took attendance on a weekday
 * this batch met at least once.
 */
export function dueDays(opts: { weekdays: Set<number>; marked: Set<string>; centreDays: Set<string>; period: string[]; today: string }): Set<string> {
  const { weekdays, marked, centreDays, period, today } = opts
  if (weekdays.size > 0) {
    return new Set(period.filter((d) => weekdays.has(weekday(d)) && (d < today || marked.has(d))))
  }
  const meets = new Set([...marked].map(weekday))
  return new Set([...new Set([...centreDays, ...marked])].filter((d) => meets.has(weekday(d))))
}

export function median(xs: number[]): number | null {
  if (xs.length === 0) return null
  const s = [...xs].sort((a, b) => a - b)
  const m = Math.floor(s.length / 2)
  return s.length % 2 === 1 ? s[m] : (s[m - 1] + s[m]) / 2
}

const clamp01 = (v: number) => Math.min(1, Math.max(0, v))

/** 1 at or below `good`, 0 at or beyond `bad`, linear between. */
function ramp(v: number, good: number, bad: number): number {
  return clamp01((bad - v) / (bad - good))
}

export interface ScoreParts {
  score: number | null
  attendance: number | null
  grading: number | null
  doubts: number | null
  marks: number | null
}

/**
 * Score weights (sum 100). Each part is 0..1; a part with no data is left out and the rest re-weighted, so a tutor
 * with no doubts in the period is scored on registers, grading and marks alone. No parts at all → null score.
 *  * attendance 40 — registers saved ÷ class days due.
 *  * grading 25    — 0.7 × turnaround (median ≤ 24 h → 1, ≥ 7 days → 0) + 0.3 × backlog (0 → 1, ≥ 20 waiting → 0).
 *  * doubts 20     — 0.7 × first reply (median ≤ 4 h → 1, ≥ 48 h → 0) + 0.3 × open (0 → 1, ≥ 10 open → 0).
 *  * marks 15      — batch average marks %.
 */
export const scoreWeights = { attendance: 40, grading: 25, doubts: 20, marks: 15 } as const

export function scoreTutor(
  opts: {
    compliance?: number | null
    gradingHours?: number | null
    toGrade?: number
    responseHours?: number | null
    openDoubts?: number
    marksPct?: number | null
  } = {}
): ScoreParts {
  const { compliance = null, gradingHours = null, toGrade = 0, responseHours = null, openDoubts = 0, marksPct = null } = opts
  const blend = (speed: number | null, backlog: number) => (speed === null ? backlog : 0.7 * speed + 0.3 * backlog)
  const backlog = 1 - Math.min(toGrade, 20) / 20
  const grading = gradingHours === null && toGrade === 0 ? null : blend(gradingHours === null ? null : ramp(gradingHours, 24, 168), backlog)
  const open = 1 - Math.min(openDoubts, 10) / 10
  const doubts = responseHours === null && openDoubts === 0 ? null : blend(responseHours === null ? null : ramp(responseHours, 4, 48), open)
  const marks = marksPct === null ? null : clamp01(marksPct / 100)
  const attendance = compliance === null ? null : clamp01(compliance)
  let sum = 0
  let weight = 0
  const parts: Array<[number | null, number]> = [
    [attendance, scoreWeights.attendance],
    [grading, scoreWeights.grading],
    [doubts, scoreWeights.doubts],
    [marks, scoreWeights.marks],
  ]
  for (const [part, w] of parts) {
    if (part === null) continue
    sum += part * w
    weight += w
  }
  return { score: weight === 0 ? null : Math.round((sum / weight) * 100), attendance, grading, doubts, marks }
}

export type ScoreBand = 'good' | 'fair' | 'low' | 'none'

export function scoreBand(score: number | null): ScoreBand {
  return score === null ? 'none' : score >= 80 ? 'good' : score >= 60 ? 'fair' : 'low'
}

export interface BatchScore {
  id: string
  name: string
  students: number
  due: number
  marked: number
  toGrade: number
  openDoubts: number
  marksPct: number | null
}

export interface TutorScore {
  id: string
  name: string
  email: string
  phone: string | null
  lastActive: string | null
  active: boolean
  batches: BatchScore[]
  students: number
  /** Registers this tutor saved (a batch on a day counts once). */
  sheets: number
  homework: number
  tests: number
  graded: number
  /** null = attendance_checkins / doubt_replies not readable. */
  qrSaves: number | null
  manualSaves: number | null
  doubtsAnswered: number | null
  gradingHours: number | null
  responseHours: number | null
  marksPct: number | null
}

export const tutorDue = (t: TutorScore) => t.batches.reduce((a, b) => a + b.due, 0)
export const tutorMarked = (t: TutorScore) => t.batches.reduce((a, b) => a + b.marked, 0)
export const tutorToGrade = (t: TutorScore) => t.batches.reduce((a, b) => a + b.toGrade, 0)
export const tutorOpenDoubts = (t: TutorScore) => t.batches.reduce((a, b) => a + b.openDoubts, 0)
export const tutorIdleBatches = (t: TutorScore) => t.batches.filter((b) => b.marked === 0 && b.due === 0 && b.students > 0).length

/** Registers saved ÷ class days due; a batch with students and no register at all (no schedule to infer from) reads 0. */
export function tutorCompliance(t: TutorScore): number | null {
  const due = tutorDue(t)
  return due > 0 ? tutorMarked(t) / due : tutorIdleBatches(t) > 0 ? 0 : null
}

export function tutorParts(t: TutorScore): ScoreParts {
  return scoreTutor({
    compliance: tutorCompliance(t),
    gradingHours: t.gradingHours,
    toGrade: tutorToGrade(t),
    responseHours: t.responseHours,
    openDoubts: tutorOpenDoubts(t),
    marksPct: t.marksPct,
  })
}

/** Raw rows of one period. Nullable lists = optional source not available (table not migrated / not readable). */
export interface ScorecardInput {
  tutors: DbRow[]
  batchTutors: DbRow[]
  batches: DbRow[]
  enrollments: DbRow[]
  attendance: DbRow[]
  checkins?: DbRow[] | null
  replies?: DbRow[] | null
  doubts?: DbRow[] | null
  exams?: DbRow[] | null
  /** {kind: 'homework'|'test', by} */
  created?: DbRow[]
  pendingBatchIds?: string[]
  /** {by, at, submitted_at?} */
  graded?: DbRow[]
  today: string
  days: number
}

function hoursBetween(from: unknown, to: unknown): number | null {
  const a = typeof from === 'string' ? Date.parse(from) : NaN
  const b = typeof to === 'string' ? Date.parse(to) : NaN
  if (Number.isNaN(a) || Number.isNaN(b) || b < a) return null
  return Math.floor((b - a) / 60_000) / 60
}

function tally(keys: Iterable<unknown>): Map<string, number> {
  const out = new Map<string, number>()
  for (const k of keys) {
    if (typeof k === 'string') out.set(k, (out.get(k) ?? 0) + 1)
  }
  return out
}

function addTo<K, V>(map: Map<K, Set<V>>, key: K, value: V) {
  const set = map.get(key)
  if (set) set.add(value)
  else map.set(key, new Set([value]))
}

function pushTo<K, V>(map: Map<K, V[]>, key: K, value: V) {
  const list = map.get(key)
  if (list) list.push(value)
  else map.set(key, [value])
}

const avg = (xs: number[]): number | null => (xs.length === 0 ? null : xs.reduce((a, c) => a + c, 0) / xs.length)

/**
 * Pure fold of the period's rows into one ranked record per tutor: active tutors by score (no-data last), then
 * deactivated ones; ties by name.
 */
export function aggregateScorecard(i: ScorecardInput): TutorScore[] {
  const period = periodDates(i.today, i.days)
  const batchName = new Map<string, string>()
  const weekdaysOf = new Map<string, Set<number>>()
  for (const b of i.batches) {
    batchName.set(String(b.id), String(b.name ?? 'Batch'))
    weekdaysOf.set(String(b.id), scheduleWeekdays(b.schedule))
  }
  const studentsOf = new Map<string, Set<string>>()
  for (const e of i.enrollments) {
    if (typeof e.batch_id === 'string' && typeof e.student_id === 'string') addTo(studentsOf, e.batch_id, e.student_id)
  }

  const daysOf = new Map<string, Set<string>>()
  const centreDays = new Set<string>()
  const savedBy = new Map<string, Set<string>>()
  const last = new Map<string, string>()
  const seen = (who: unknown, at: unknown) => {
    if (typeof who === 'string' && typeof at === 'string' && at > (last.get(who) ?? '')) last.set(who, at)
  }

  for (const a of i.attendance) {
    const b = a.batch_id
    const d = a.date
    if (typeof b !== 'string' || typeof d !== 'string' || d > i.today) continue
    centreDays.add(d)
    addTo(daysOf, b, d)
    const by = a.marked_by
    if (typeof by === 'string') {
      addTo(savedBy, by, `${b}|${d}`)
      seen(by, a.created_at)
    }
  }

  const turnaround = new Map<string, number[]>()
  for (const g of i.graded ?? []) {
    seen(g.by, g.at)
    const h = hoursBetween(g.submitted_at, g.at)
    if (h !== null && typeof g.by === 'string') pushTo(turnaround, g.by, h)
  }

  const pending = tally(i.pendingBatchIds ?? [])
  const open = new Map<string, number>()
  const response = new Map<string, number[]>()
  const fromDate = period[0]
  for (const d of i.doubts ?? []) {
    const b = d.batch_id
    if (typeof b !== 'string') continue
    if (d.status === 'open') open.set(b, (open.get(b) ?? 0) + 1)
    const created = d.created_at
    const h = hoursBetween(created, d.first_response_at)
    if (h !== null && typeof created === 'string' && created >= fromDate) pushTo(response, b, h)
  }

  const marksOf = new Map<string, number[]>()
  for (const e of i.exams ?? []) {
    const b = e.batch_id
    const total = e.total_marks
    const list = e.marks
    if (typeof b !== 'string' || typeof total !== 'number' || total <= 0 || !Array.isArray(list)) continue
    for (const m of list) {
      const score = m && typeof m === 'object' ? (m as DbRow).score : null
      if (typeof score === 'number') pushTo(marksOf, b, (score / total) * 100)
    }
  }

  const created = i.created ?? []
  const homework = tally(created.filter((c) => c.kind === 'homework').map((c) => c.by))
  const tests = tally(created.filter((c) => c.kind === 'test').map((c) => c.by))
  const qr = i.checkins == null ? null : tally(i.checkins.filter((c) => c.source === 'save').map((c) => c.tutor_id))
  const manual = i.checkins == null ? null : tally(i.checkins.filter((c) => c.source === 'manual').map((c) => c.tutor_id))
  const answered = new Map<string, Set<string>>()
  for (const r of i.replies ?? []) {
    if (typeof r.sender_id === 'string' && typeof r.doubt_id === 'string') addTo(answered, r.sender_id, r.doubt_id)
  }
  const batchesOf = new Map<string, Set<string>>()
  for (const l of i.batchTutors) {
    const t = l.tutor_id
    const b = l.batch_id
    if (typeof t === 'string' && typeof b === 'string' && batchName.has(b)) addTo(batchesOf, t, b)
  }

  const batchScore = (b: string): BatchScore => {
    const marked = daysOf.get(b) ?? new Set<string>()
    const due = dueDays({ weekdays: weekdaysOf.get(b) ?? new Set(), marked, centreDays, period, today: i.today })
    return {
      id: b,
      name: batchName.get(b) ?? 'Batch',
      students: studentsOf.get(b)?.size ?? 0,
      due: due.size,
      marked: [...due].filter((d) => marked.has(d)).length,
      toGrade: pending.get(b) ?? 0,
      openDoubts: open.get(b) ?? 0,
      marksPct: avg(marksOf.get(b) ?? []),
    }
  }

  const out: TutorScore[] = i.tutors.map((t) => {
    const id = String(t.id)
    const mine = [...(batchesOf.get(id) ?? [])].sort((a, b) =>
      (batchName.get(a) ?? '').toLowerCase().localeCompare((batchName.get(b) ?? '').toLowerCase())
    )
    const students = new Set<string>()
    for (const b of mine) for (const s of studentsOf.get(b) ?? []) students.add(s)
    const name = typeof t.full_name === 'string' ? t.full_name.trim() : ''
    const marks = mine.flatMap((b) => marksOf.get(b) ?? [])
    return {
      id,
      name: name.length > 0 ? name : String(t.email ?? 'Tutor'),
      email: String(t.email ?? ''),
      phone: typeof t.phone === 'string' ? t.phone : null,
      active: t.is_active !== false,
      batches: mine.map(batchScore),
      students: students.size,
      sheets: savedBy.get(id)?.size ?? 0,
      qrSaves: qr === null ? null : qr.get(id) ?? 0,
      manualSaves: manual === null ? null : manual.get(id) ?? 0,
      homework: homework.get(id) ?? 0,
      tests: tests.get(id) ?? 0,
      graded: turnaround.get(id)?.length ?? 0,
      gradingHours: median(turnaround.get(id) ?? []),
      responseHours: median(mine.flatMap((b) => response.get(b) ?? [])),
      marksPct: avg(marks),
      doubtsAnswered: i.replies == null ? null : answered.get(id)?.size ?? 0,
      lastActive: last.get(id) ?? null,
    }
  })
  const rank = (t: TutorScore) => (!t.active ? 2 : tutorParts(t).score === null ? 1 : 0)
  out.sort((a, b) => {
    const r = rank(a) - rank(b)
    if (r !== 0) return r
    const s = (tutorParts(b).score ?? -1) - (tutorParts(a).score ?? -1)
    return s !== 0 ? s : a.name.toLowerCase().localeCompare(b.name.toLowerCase())
  })
  return out
}

// ---------------------------------------------------------------- display helpers

export function formatScorePct(v: number | null): string {
  return v === null ? '—' : `${Math.round(v)}%`
}

export function formatHours(h: number | null): string {
  if (h === null) return '—'
  if (h < 1) return `${Math.round(h * 60)}m`
  if (h < 48) return `${Math.round(h)}h`
  return `${Math.round(h / 24)}d`
}

/** Normalise an Indian mobile number to E.164 digits (no plus). Returns null if unusable. */
export function toWhatsAppNumber(raw: string | null | undefined): string | null {
  const digits = (raw ?? '').replace(/\D/g, '')
  if (digits.length === 10) return `91${digits}`
  if (digits.length === 12 && digits.startsWith('91')) return digits
  if (digits.length === 11 && digits.startsWith('0')) return `91${digits.slice(1)}`
  return digits.length >= 11 ? digits : null
}
