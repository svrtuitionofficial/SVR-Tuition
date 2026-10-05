/**
 * Public (no sign-in) marketing pages: the toppers board and certificate verification.
 * Data comes from SECURITY DEFINER RPCs in supabase/migrations/20261006_engagement.sql that only ever return
 * consented, already-anonymised fields (first name + last initial, batch, scores, photo only with photo consent).
 */

// Service-role client, untyped: these RPCs are newer than src/types/database.ts.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Db = any

export interface Topper {
  rank: number
  display_name: string
  batch_name: string | null
  avg_percent: number
  best_percent: number
  tests: number
  photo_url: string | null
}

export interface CertificateRecord {
  number: string
  student_name: string
  type: CertificateType
  title: string
  description: string | null
  issued_on: string
  revoked: boolean
}

export type CertificateType = 'completion' | 'achievement' | 'topper' | 'participation'

const TYPE_LABELS: Record<CertificateType, string> = {
  completion: 'Course Completion',
  achievement: 'Certificate of Achievement',
  topper: 'Topper Award',
  participation: 'Certificate of Participation',
}

export function certificateTypeLabel(type: string): string {
  return TYPE_LABELS[type as CertificateType] ?? 'Certificate'
}

/** `svr-2026-00012 ` → `SVR-2026-00012`; anything that cannot be a certificate number → null. */
export function normalizeCertificateNumber(raw: string | null | undefined): string | null {
  const n = decodeURIComponent(String(raw ?? '')).trim().toUpperCase()
  return /^SVR-\d{4}-\d{5,}$/.test(n) ? n : null
}

/** Groups toppers by batch (best first inside each); students without an active batch go under "Other batches". */
export function groupToppersByBatch(rows: Topper[]): Array<{ batch: string; rows: Topper[] }> {
  const groups = new Map<string, Topper[]>()
  for (const r of rows) {
    const key = r.batch_name?.trim() || 'Other batches'
    groups.set(key, [...(groups.get(key) ?? []), r])
  }
  return [...groups.entries()]
    .map(([batch, list]) => ({ batch, rows: [...list].sort((a, b) => b.avg_percent - a.avg_percent) }))
    .sort((a, b) => (a.batch === 'Other batches' ? 1 : b.batch === 'Other batches' ? -1 : a.batch.localeCompare(b.batch)))
}

/** Initials for a photo-less topper ("Asha R." → "AR"). */
export function initialsOf(name: string): string {
  const parts = name.replace(/\./g, '').trim().split(/\s+/).filter(Boolean)
  return ((parts[0]?.[0] ?? '') + (parts.length > 1 ? parts[parts.length - 1][0] : '')).toUpperCase() || 'S'
}

export function formatPercent(n: number | null | undefined): string {
  if (n == null || !Number.isFinite(Number(n))) return '—'
  const v = Number(n)
  return `${Number.isInteger(v) ? v : v.toFixed(1)}%`
}

/** IST "6 Oct 2026" for a date-only string. */
export function formatIssuedOn(date: string): string {
  const d = new Date(`${date}T00:00:00+05:30`)
  if (Number.isNaN(d.getTime())) return date
  return d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'Asia/Kolkata' })
}

export type LoadResult<T> = { ok: true; data: T } | { ok: false; reason: 'unavailable' | 'setup' }

const isMissing = (e: { code?: string; message?: string } | null) =>
  !!e && (/^(42P01|42883|PGRST202|PGRST205)$/.test(e.code ?? '') || /does not exist|Could not find the function/i.test(e.message ?? ''))

export async function loadToppers(db: Db | null, days = 120): Promise<LoadResult<Topper[]>> {
  if (!db) return { ok: false, reason: 'unavailable' }
  const { data, error } = await db.rpc('public_toppers', { p_days: days })
  if (error) return { ok: false, reason: isMissing(error) ? 'setup' : 'unavailable' }
  return { ok: true, data: ((data ?? []) as Topper[]).map((r) => ({ ...r, avg_percent: Number(r.avg_percent), best_percent: Number(r.best_percent) })) }
}

export async function loadCertificate(db: Db | null, number: string): Promise<LoadResult<CertificateRecord | null>> {
  if (!db) return { ok: false, reason: 'unavailable' }
  const { data, error } = await db.rpc('verify_certificate', { p_number: number })
  if (error) return { ok: false, reason: isMissing(error) ? 'setup' : 'unavailable' }
  return { ok: true, data: (data as CertificateRecord | null) ?? null }
}
