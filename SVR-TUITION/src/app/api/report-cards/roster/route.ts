import { NextRequest, NextResponse } from 'next/server'
import { getViewer } from '@/lib/report-card/auth'
import { isNotFutureMonth, isValidMonth } from '@/lib/report-card/data'
import { loadRoster, readMonth } from '@/lib/report-card/roster'
import { decideScope, tutorBatchIds } from '@/lib/report-card/scope'

export const dynamic = 'force-dynamic'

/**
 * GET /api/report-cards/roster?month=&year=&scope=all|batch&batchId=
 * Students in scope for the month, their WhatsApp targets and the month's send counts (tutor / admin only).
 */
export async function GET(request: NextRequest) {
  const viewer = await getViewer()
  if (viewer instanceof NextResponse) return viewer
  if (viewer.role !== 'admin' && viewer.role !== 'tutor') {
    return NextResponse.json({ error: 'Only tutors and admins can view report card rosters' }, { status: 403 })
  }

  const q = request.nextUrl.searchParams
  const { month, year } = readMonth({ month: q.get('month') ?? undefined, year: q.get('year') ?? undefined })
  if (!isValidMonth(month, year)) return NextResponse.json({ error: 'Choose a valid month' }, { status: 400 })
  if (!isNotFutureMonth(month, year)) return NextResponse.json({ error: 'Report cards cannot be made for a future month' }, { status: 400 })

  try {
    const batches = viewer.role === 'tutor' ? await tutorBatchIds(viewer.admin, viewer.userId) : []
    const decision = decideScope(viewer.role, batches, { scope: q.get('scope') ?? 'all', batchId: q.get('batchId') ?? undefined })
    if (!decision.ok) return NextResponse.json({ error: decision.error }, { status: decision.status })
    const roster = await loadRoster(viewer.admin, decision, month, year)
    return NextResponse.json(roster, { headers: { 'Cache-Control': 'private, no-store' } })
  } catch (error) {
    console.error('[report-cards] roster failed:', error)
    return NextResponse.json({ error: error instanceof Error ? error.message : 'Could not load the roster' }, { status: 500 })
  }
}
