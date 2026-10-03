/**
 * Paging + selection maths behind the admin people lists (port of the pure part of the Flutter
 * `lib/screens/admin/components/user_manager.dart`): page merge + dedupe, hasMore, the unpaged fallback,
 * optimistic overrides, selection maps, bulk summaries and the selection CSV.
 */

export type ManagedRole = 'student' | 'tutor' | 'parent'

export interface ManagedUser {
  id: string
  email: string
  full_name: string | null
  phone: string | null
  is_active: boolean
  created_at?: string | null
  father_name?: string | null
  father_phone?: string | null
  mother_name?: string | null
  mother_phone?: string | null
  address?: string | null
  date_of_birth?: string | null
}

/** Rows per server page (`USERS_PAGE_SIZE`). */
export const usersPageSize = 25

/**
 * One response of GET /api/admin/users. `paged` is false when the server ignored `?page` (a deploy older than
 * server-side paging) and sent every user: the page then filters on device and never pages.
 */
export interface UsersPage<T extends ManagedUser = ManagedUser> {
  rows: T[]
  count: number
  paged: boolean
}

export function usersPageFromResponse<T extends ManagedUser>(res: { data?: unknown; count?: unknown }): UsersPage<T> {
  const rows = (Array.isArray(res.data) ? res.data : []) as T[]
  return typeof res.count === 'number' ? { rows, count: res.count, paged: true } : { rows, count: rows.length, paged: false }
}

/** Pages after the first. */
export interface MorePages<T extends ManagedUser = ManagedUser> {
  rows: T[]
  /** Pages appended so far; the next request is page `pages + 1`. */
  pages: number
  /** Raw rows received (before de-duplication), for `hasMoreUsers`. */
  fetched: number
  lastLength: number
}

export const emptyMorePages = <T extends ManagedUser>(): MorePages<T> => ({ rows: [], pages: 0, fetched: 0, lastLength: 0 })

export function appendPage<T extends ManagedUser>(more: MorePages<T>, page: T[]): MorePages<T> {
  return { rows: [...more.rows, ...page], pages: more.pages + 1, fetched: more.fetched + page.length, lastLength: page.length }
}

/**
 * First page + later pages, de-duplicated by id (first occurrence wins: a row that shifted down a page because
 * someone was added at the top is not shown twice).
 */
export function mergeUserPages<T extends ManagedUser>(first: T[], more: T[]): T[] {
  if (more.length === 0) return first
  const seen = new Set<string>()
  const out: T[] = []
  for (const p of [...first, ...more]) if (!seen.has(p.id)) {
    seen.add(p.id)
    out.push(p)
  }
  return out
}

/** Another page exists when the server pages, the last page came back full and fewer rows than `count` arrived. */
export function hasMoreUsers(args: { paged: boolean; fetched: number; count: number; lastPageLength: number; pageSize?: number }): boolean {
  const { paged, fetched, count, lastPageLength, pageSize = usersPageSize } = args
  return paged && lastPageLength >= pageSize && fetched < count
}

/** `hasMoreUsers` for the first page + `more`. */
export function hasMoreAfter<T extends ManagedUser>(first: UsersPage<T>, more: MorePages<T>): boolean {
  return hasMoreUsers({ paged: first.paged, fetched: first.rows.length + more.fetched, count: first.count, lastPageLength: more.pages === 0 ? first.rows.length : more.lastLength })
}

/** Device-side search for the unpaged fallback: same columns as the server's `profileSearchOr`. */
export function filterUsersLocal<T extends ManagedUser>(users: T[], query: string, role: ManagedRole): T[] {
  const q = query.trim().toLowerCase()
  if (q === '') return users
  const has = (v: string | null | undefined) => v != null && v.toLowerCase().includes(q)
  return users.filter((u) => has(u.full_name) || has(u.email) || has(u.phone) || (role === 'student' && (has(u.father_name) || has(u.father_phone) || has(u.mother_name) || has(u.mother_phone))))
}

export function withActive<T extends ManagedUser>(u: T, active: boolean): T {
  return u.is_active === active ? u : { ...u, is_active: active }
}

/** Optimistic status writes laid over server rows (same array instance when nothing changes). */
export function applyActiveOverrides<T extends ManagedUser>(users: T[], overrides: Record<string, boolean>): T[] {
  if (Object.keys(overrides).length === 0) return users
  return users.map((u) => withActive(u, overrides[u.id] ?? u.is_active))
}

export function toggleSelected<T extends ManagedUser>(selected: Record<string, T>, u: T): Record<string, T> {
  if (u.id in selected) {
    const next = { ...selected }
    delete next[u.id]
    return next
  }
  return { ...selected, [u.id]: u }
}

export function selectAllLoaded<T extends ManagedUser>(selected: Record<string, T>, loaded: T[]): Record<string, T> {
  const next = { ...selected }
  for (const u of loaded) next[u.id] = u
  return next
}

export function allLoadedSelected<T extends ManagedUser>(selected: Record<string, T>, loaded: T[]): boolean {
  return loaded.length > 0 && loaded.every((u) => u.id in selected)
}

export function needsActiveChange<T extends ManagedUser>(users: Iterable<T>, active: boolean): T[] {
  return [...users].filter((u) => u.is_active !== active)
}

export function bulkSummary(ok: number, failed: number): string {
  return failed === 0 ? `Updated ${ok}` : `Updated ${ok}, failed ${failed}`
}

export function chunked<T>(items: T[], size: number): T[][] {
  const out: T[][] = []
  for (let i = 0; i < items.length; i += size) out.push(items.slice(i, i + size))
  return out
}

export function displayName(u: ManagedUser): string {
  return u.full_name && u.full_name.trim() !== '' ? u.full_name : u.email
}

/** `new Date(v).toLocaleDateString('en-IN')`, as in the full CSV export. */
function joined(v: string | null | undefined): string {
  if (!v) return ''
  const d = new Date(v)
  return Number.isNaN(d.getTime()) ? '' : d.toLocaleDateString('en-IN')
}

const cell = (v: string) => (/[",\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v)

export function toCsv(headers: string[], rows: string[][]): string {
  return [headers, ...rows].map((r) => r.map(cell).join(',')).join('\n')
}

/** CSV of a selection: the columns of the full students/tutors export minus the batch join. */
export function selectionCsv(users: ManagedUser[]): string {
  return toCsv(
    ['Name', 'Email', 'Phone', 'Active', 'Joined Date'],
    users.map((u) => [u.full_name ?? '', u.email, u.phone ?? '', u.is_active ? 'Yes' : 'No', joined(u.created_at)])
  )
}
