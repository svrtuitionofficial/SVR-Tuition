/**
 * Admin global search helpers (port of the pure part of the Flutter `lib/screens/admin/search_screen.dart`):
 * PostgREST `or()` filter builders, amount parsing, recents, and the server-row → hit mapping.
 * Shared with `/api/admin/users` (server-side people search uses the same `profileSearchOr`).
 */

import { adminCanOpen, type AdminSection } from '@/lib/admin-scope'
import { formatRupees, monthNames } from '@/lib/finance-math'
import { formatPaymentStatusLabel } from '@/lib/payment-status'

export const searchMinChars = 2
export const searchGroupLimit = 5
const recentsMax = 8

export type SearchKind = 'students' | 'tutors' | 'parents' | 'batches' | 'payments'

export const searchKinds: SearchKind[] = ['students', 'tutors', 'parents', 'batches', 'payments']

export const searchKindLabels: Record<SearchKind, string> = {
  students: 'Students',
  tutors: 'Tutors',
  parents: 'Parents',
  batches: 'Batches',
  payments: 'Payments',
}

export const searchKindListPath = (k: SearchKind): string => `/admin/${k}`

/**
 * Text safe inside a PostgREST `or=(col.ilike.%term%)` filter: the grammar's reserved characters
 * (`,` `(` `)` `"` `\` `:`) and the wildcards `%` `*` are dropped, whitespace collapsed.
 */
export function ilikeTerm(input: string): string {
  return input
    .replace(/[%*,()"\\:]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
}

/** `_` is ILIKE's single-char wildcard: escape it so "john_doe" matches only the literal underscore. */
const like = (term: string) => term.replace(/_/g, '\\_')

export function ilikeOr(cols: string[], term: string): string {
  return cols.map((c) => `${c}.ilike.%${like(term)}%`).join(',')
}

/** Person by name/email/phone; students also by their parents' names and numbers (kept on the student row). */
export function profileSearchOr(kind: SearchKind | 'student' | 'tutor' | 'parent', term: string): string {
  const student = kind === 'students' || kind === 'student'
  return ilikeOr(['full_name', 'email', 'phone', ...(student ? ['father_name', 'father_phone', 'mother_name', 'mother_phone'] : [])], term)
}

/** Batches by name or subject. */
export function batchSearchOr(term: string): string {
  return ilikeOr(['name', 'subject'], term)
}

/** "1500", "₹1,500", "1500.50" → paise; anything else → null. (Commas are already spaces after `ilikeTerm`.) */
export function amountPaise(term: string): number | null {
  const t = term.replace(/[\s₹]/g, '').replace(/^rs\.?/i, '')
  if (!/^\d{1,7}(\.\d{1,2})?$/.test(t)) return null
  return Math.round(parseFloat(t) * 100)
}

/** Payments by reference / transaction id, plus the exact amount when the term is a number. */
export function paymentRefOr(term: string): string {
  const paise = amountPaise(term)
  return [ilikeOr(['reference_id', 'transaction_id'], term), ...(paise != null ? [`amount.eq.${paise}`] : [])].join(',')
}

/**
 * A term with a digit searches payment refs/amounts, otherwise the payer's name/email — one query per search.
 * Searching both at once needs an RPC (an `or` with an embedded-table filter isn't expressible).
 */
export function paymentTermIsRef(term: string): boolean {
  return /\d/.test(term)
}

/** `term` first, older case-insensitive duplicates dropped, at most `max`. Returns the same array when unchanged. */
export function pushRecent(recents: string[], term: string, max = recentsMax): string[] {
  const t = term.trim()
  if (t.length < searchMinChars) return recents
  const short = t.length > 40 ? t.slice(0, 40) : t
  return [short, ...recents.filter((r) => r.toLowerCase() !== short.toLowerCase())].slice(0, max)
}

export function withQ(path: string, q: string): string {
  return q === '' ? path : `${path}?q=${encodeURIComponent(q)}`
}

/** Groups whose destination the (sub-)admin may open; null scope = full admin. */
export function searchKindsFor(scope: ReadonlySet<AdminSection> | null | undefined): SearchKind[] {
  return searchKinds.filter((k) => adminCanOpen(scope, searchKindListPath(k)))
}

type Row = Record<string, unknown>

const str = (v: unknown): string => (typeof v === 'string' ? v.trim() : '')
const nz = (v: unknown): boolean => str(v).length > 0

/** "email · phone"; when the words matched a parent instead, that parent is shown so the admin sees why. */
export function studentSubtitle(s: Row, term: string): string {
  const t = term.toLowerCase()
  const hit = (k: string) => nz(s[k]) && str(s[k]).toLowerCase().includes(t)
  if (t.length > 0 && !hit('full_name') && !hit('email') && !hit('phone')) {
    for (const p of ['father', 'mother']) {
      if (hit(`${p}_name`) || hit(`${p}_phone`)) {
        return [p === 'father' ? 'Father' : 'Mother', str(s[`${p}_name`]), str(s[`${p}_phone`])].filter((x) => x.length > 0).join(' · ')
      }
    }
  }
  const phone = [s.phone, s.father_phone, s.mother_phone].filter(nz).map(str)[0]
  return [str(s.email), ...(phone ? [phone] : [])].filter((x) => x.length > 0).join(' · ')
}

export interface SearchHit {
  id: string
  title: string
  subtitle: string
  href: string
  email?: string | null
  active: boolean
}

export interface SearchGroup {
  kind: SearchKind
  hits: SearchHit[]
  hasMore: boolean
}

function embed(raw: unknown): Row | null {
  const v = Array.isArray(raw) ? raw[0] : raw
  return v && typeof v === 'object' ? (v as Row) : null
}

/** One row of a server result → the tappable hit. */
export function searchHitFor(kind: SearchKind, r: Row, term: string): SearchHit {
  const id = String(r.id)
  switch (kind) {
    case 'batches':
      return {
        id,
        title: str(r.name) === '' ? 'Batch' : str(r.name),
        subtitle: str(r.subject) === '' ? 'Batch' : str(r.subject),
        href: `/admin/batches/${id}/enrollments`,
        active: r.is_active !== false,
      }
    case 'payments': {
      const s = embed(r.student)
      const name = str(s?.full_name)
      const email = str(s?.email)
      const m = typeof r.month === 'number' ? Math.trunc(r.month) : 0
      const y = typeof r.year === 'number' ? Math.trunc(r.year) : 0
      const ref = [r.reference_id, r.transaction_id].filter(nz).map(str)[0]
      return {
        id,
        title: name !== '' ? name : email !== '' ? email : 'Payment',
        subtitle: [
          formatRupees(typeof r.amount === 'number' ? r.amount : null),
          ...(m >= 1 && m <= 12 && y > 0 ? [`${monthNames[m - 1].slice(0, 3)} ${y}`] : []),
          formatPaymentStatusLabel(r.status as string | null | undefined),
          ...(ref && paymentTermIsRef(term) ? [`Ref ${ref}`] : []),
        ].join(' · '),
        href: withQ(searchKindListPath('payments'), email !== '' ? email : name),
        active: true,
      }
    }
    case 'students':
    case 'tutors':
    case 'parents': {
      const email = str(r.email)
      const name = str(r.full_name)
      return {
        id,
        title: name !== '' ? name : email !== '' ? email : 'Unnamed',
        subtitle: kind === 'students' ? studentSubtitle(r, term) : [email, str(r.phone)].filter((x) => x.length > 0).join(' · '),
        // No per-person detail route: open the list filtered to this one person.
        href: withQ(searchKindListPath(kind), email !== '' ? email : name),
        email,
        active: r.is_active !== false,
      }
    }
  }
}

/**
 * Server rows per kind (null = that query failed) → non-empty groups in `searchKinds` order, each capped at `limit`
 * with `hasMore` when the query returned limit + 1 rows.
 */
export function groupResults(rows: Partial<Record<SearchKind, Row[] | null>>, term: string, limit = searchGroupLimit): SearchGroup[] {
  const out: SearchGroup[] = []
  for (const k of searchKinds) {
    const list = rows[k]
    if (list && list.length > 0) out.push({ kind: k, hits: list.slice(0, limit).map((r) => searchHitFor(k, r, term)), hasMore: list.length > limit })
  }
  return out
}
