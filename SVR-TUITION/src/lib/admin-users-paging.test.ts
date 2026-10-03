import { describe, expect, it } from 'vitest'
import {
  allLoadedSelected,
  appendPage,
  applyActiveOverrides,
  bulkSummary,
  chunked,
  emptyMorePages,
  filterUsersLocal,
  hasMoreAfter,
  mergeUserPages,
  needsActiveChange,
  selectAllLoaded,
  selectionCsv,
  toggleSelected,
  usersPageFromResponse,
  type ManagedUser,
} from './admin-users-paging'

const p = (id: string, opts: { active?: boolean; name?: string; father?: string | null } = {}): ManagedUser => ({
  id,
  email: `${id}@example.com`,
  full_name: opts.name ?? `User ${id}`,
  phone: null,
  is_active: opts.active ?? true,
  father_name: opts.father ?? null,
  created_at: '2024-11-05T00:00:00Z',
})

const page = (from: number, n: number) => Array.from({ length: n }, (_, i) => p(`u${from + i}`))

// Mirrors /home/user/SVR-Flutter-/test/admin_user_paging_test.dart.
describe('admin users paging', () => {
  it('usersPageFromResponse detects the unpaged (older deploy) response', () => {
    const paged = usersPageFromResponse({ data: [p('a')], count: 80 })
    expect([paged.paged, paged.count, paged.rows[0].id]).toEqual([true, 80, 'a'])
    const legacy = usersPageFromResponse({ data: [p('a'), p('b')] })
    expect([legacy.paged, legacy.count]).toEqual([false, 2])
    expect(usersPageFromResponse({}).rows).toEqual([])
  })

  it('mergeUserPages keeps order and drops rows that shifted into the next page', () => {
    const first = page(0, 3)
    expect(mergeUserPages(first, [])).toBe(first)
    expect(mergeUserPages(first, [p('u2'), p('u3')]).map((u) => u.id)).toEqual(['u0', 'u1', 'u2', 'u3'])
  })

  it('hasMore: full last page and fewer than count fetched; never for the unpaged fallback', () => {
    const first = { rows: page(0, 25), count: 60, paged: true }
    let more = emptyMorePages<ManagedUser>()
    expect(hasMoreAfter(first, more)).toBe(true)
    more = appendPage(more, page(25, 25))
    expect([more.pages, more.fetched]).toEqual([1, 25])
    expect(hasMoreAfter(first, more)).toBe(true)
    more = appendPage(more, page(50, 10))
    expect(hasMoreAfter(first, more)).toBe(false)
    expect(hasMoreAfter({ rows: page(0, 25), count: 25, paged: true }, emptyMorePages())).toBe(false)
    expect(hasMoreAfter({ rows: page(0, 7), count: 7, paged: true }, emptyMorePages())).toBe(false)
    expect(hasMoreAfter({ rows: page(0, 300), count: 300, paged: false }, emptyMorePages())).toBe(false)
  })

  it('filterUsersLocal matches name/email/phone and, for students, parent fields', () => {
    const users = [p('a', { name: 'Priya' }), p('b', { name: 'Ravi', father: 'Kumar' })]
    expect(filterUsersLocal(users, '', 'student')).toBe(users)
    expect(filterUsersLocal(users, 'PRI', 'student').map((u) => u.id)).toEqual(['a'])
    expect(filterUsersLocal(users, 'kumar', 'student').map((u) => u.id)).toEqual(['b'])
    expect(filterUsersLocal(users, 'kumar', 'parent')).toEqual([])
    expect(filterUsersLocal(users, 'b@example', 'parent').map((u) => u.id)).toEqual(['b'])
  })

  it('applyActiveOverrides patches only overridden rows', () => {
    const users = [p('a'), p('b', { active: false })]
    expect(applyActiveOverrides(users, {})).toBe(users)
    const out = applyActiveOverrides(users, { a: false, b: false })
    expect(out.map((u) => u.is_active)).toEqual([false, false])
    expect(out[1]).toBe(users[1])
    expect(out[0].email).toBe('a@example.com')
  })

  it('selection helpers', () => {
    const a = p('a')
    const b = p('b')
    let sel = toggleSelected({}, a)
    expect(Object.keys(sel)).toEqual(['a'])
    sel = toggleSelected(sel, a)
    expect(sel).toEqual({})
    sel = selectAllLoaded({ a }, [a, b])
    expect(new Set(Object.keys(sel))).toEqual(new Set(['a', 'b']))
    expect(allLoadedSelected(sel, [a, b])).toBe(true)
    expect(allLoadedSelected({ a }, [a, b])).toBe(false)
    expect(allLoadedSelected({}, [])).toBe(false)
  })

  it('bulk helpers', () => {
    expect(needsActiveChange([p('a'), p('b', { active: false })], true).map((u) => u.id)).toEqual(['b'])
    expect(bulkSummary(12, 0)).toBe('Updated 12')
    expect(bulkSummary(12, 1)).toBe('Updated 12, failed 1')
    expect(chunked([1, 2, 3, 4, 5], 2)).toEqual([[1, 2], [3, 4], [5]])
    expect(chunked([], 200)).toEqual([])
  })

  it('selectionCsv quotes cells and formats the joined date', () => {
    const lines = selectionCsv([p('a', { name: 'Doe, Jane' })]).split('\n')
    expect(lines[0]).toBe('Name,Email,Phone,Active,Joined Date')
    expect(lines[1].startsWith('"Doe, Jane",a@example.com,,Yes,')).toBe(true)
  })
})
