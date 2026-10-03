// Mirrors the Flutter test/admin_overview_test.dart cases.
import { describe, expect, it } from 'vitest'
import {
  adminQuickActions,
  attendanceRate,
  bentoColumns,
  emptyOverview,
  isMissingRpc,
  overviewToJson,
  parseAdminOverview,
  visibleQuickActions,
  withPending,
} from './admin-overview'

const rpc = {
  today: '2026-10-04',
  students_total: 120,
  students_active: 110,
  tutors_total: 12,
  tutors_active: 10,
  parents_total: 95,
  batches_total: 9,
  batches_active: 8,
  month_revenue: 4500000,
  pending_count: 7,
  pending_amount: '1050000', // numeric may arrive as a string
  attendance_today: { total: 40, present: 30, late: 4, absent: 6 },
  enrollments_7d: 3,
  homework_7d: 55,
}

describe('admin overview', () => {
  it('parses the RPC JSON and round-trips through the cache encoding', () => {
    const o = parseAdminOverview(rpc)
    expect(o.studentsActive).toBe(110)
    expect(o.pendingAmount).toBe(1050000)
    expect(o.attendance).toEqual({ total: 40, present: 30, late: 4, absent: 6 })
    // Late is not present: 30 / 40.
    expect(attendanceRate(o)).toBe(75)
    const again = parseAdminOverview(overviewToJson(o))
    expect(overviewToJson(again)).toEqual(overviewToJson(o))
  })

  it('fallback overview keeps unknown tiles null, and survives the cache', () => {
    const o = { ...emptyOverview, studentsActive: 5, monthRevenue: 100 }
    const back = parseAdminOverview(overviewToJson(o))
    expect(back.pendingCount).toBeNull()
    expect(back.parentsTotal).toBeNull()
    expect(back.attendance).toBeNull()
    expect(attendanceRate(back)).toBe(0)
  })

  it('withPending patches only the pending numbers', () => {
    const o = withPending(parseAdminOverview(rpc), 9, 2000)
    expect([o.pendingCount, o.pendingAmount]).toEqual([9, 2000])
    expect(o.monthRevenue).toBe(4500000)
    expect(o.attendance?.present).toBe(30)
  })

  it('zero attendance marks is a 0% rate, not NaN', () => {
    const o = parseAdminOverview({ ...rpc, attendance_today: { total: 0, present: 0, late: 0, absent: 0 } })
    expect(attendanceRate(o)).toBe(0)
  })

  it('bento columns follow the width', () => {
    expect(bentoColumns(288)).toBe(1)
    expect(bentoColumns(328)).toBe(2)
    expect(bentoColumns(748)).toBe(4)
  })

  it('quick actions respect sub-admin scope', () => {
    expect(visibleQuickActions(null)).toHaveLength(adminQuickActions.length)
    const finance = new Set(['finance' as const])
    const paths = visibleQuickActions(finance).map((a) => a.path)
    expect(paths).toContain('/admin/finance')
    expect(paths).toContain('/admin/search')
    expect(paths).not.toContain('/admin/access')
    expect(paths).not.toContain('/admin/import')
  })

  it('recognises a missing RPC by its PostgREST / Postgres code', () => {
    expect(isMissingRpc({ code: 'PGRST202' })).toBe(true)
    expect(isMissingRpc({ code: '42883' })).toBe(true)
    expect(isMissingRpc({ code: '23505' })).toBe(false)
    expect(isMissingRpc(new Error('network'))).toBe(false)
  })
})
