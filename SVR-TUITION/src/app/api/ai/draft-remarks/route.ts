import { NextRequest, NextResponse } from 'next/server'
import { isNotFutureMonth, isValidMonth } from '@/lib/report-card/data'
import { cleanText } from '@/lib/sanitize'
import { tutorTeachesBatch } from '@/lib/tutor-scope'
import { askAiJson } from '@/lib/ai/json'
import { aiDeadline, aiFailed, aiViewer, dailyLimit, json, logUsage, providersOr503, readBody } from '@/lib/ai/kit'
import { buildRemarkTurns, checkRemarks, loadBatchStats, MAX_REMARK_BATCH, REMARK_DRAFTS_PER_DAY, REMARKS_SYSTEM } from '@/lib/ai/remarks'
import type { Viewer } from '@/lib/report-card/auth'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

type Scope = { batchId: string; month: number; year: number; subject: string }

async function readScope(viewer: Viewer, raw: { batchId?: unknown; month?: unknown; year?: unknown }): Promise<Scope | NextResponse> {
  const batchId = cleanText(raw.batchId, 64)
  const month = Number(raw.month)
  const year = Number(raw.year)
  if (!batchId) return json({ error: 'Choose a batch' }, 400)
  if (!isValidMonth(month, year) || !isNotFutureMonth(month, year)) return json({ error: 'Choose a valid month' }, 400)
  if (viewer.role !== 'admin' && !(await tutorTeachesBatch(viewer.supabase, viewer.userId, batchId))) return json({ error: 'You do not teach this batch' }, 403)
  const { data: batch } = await viewer.admin.from('batches').select('subject').eq('id', batchId).maybeSingle()
  if (!batch) return json({ error: 'Batch not found' }, 404)
  return { batchId, month, year, subject: cleanText((batch as { subject?: string }).subject, 80) }
}

/**
 * GET /api/ai/draft-remarks?batchId=&month=&year= (tutor of the batch / admin)
 * -> { students: StudentStats[], remarks: { [studentId]: { remark, approved, aiDrafted } } }
 */
export async function GET(request: NextRequest) {
  const viewer = await aiViewer(['tutor', 'admin'])
  if (viewer instanceof NextResponse) return viewer
  const q = request.nextUrl.searchParams
  const scope = await readScope(viewer, { batchId: q.get('batchId'), month: q.get('month'), year: q.get('year') })
  if (scope instanceof NextResponse) return scope
  try {
    const students = await loadBatchStats(viewer.admin, scope.batchId, scope.month, scope.year)
    const remarks: Record<string, { remark: string; approved: boolean; aiDrafted: boolean }> = {}
    if (students.length) {
      const { data, error } = await viewer.admin
        .from('report_card_remarks')
        .select('student_id, remark, approved, ai_drafted')
        .eq('month', scope.month)
        .eq('year', scope.year)
        .in('student_id', students.map((s) => s.studentId))
      if (error && /42P01|PGRST205|report_card_remarks/.test(`${error.code ?? ''} ${error.message ?? ''}`)) {
        return json({ code: 'unavailable', error: 'Run 20261006_ai.sql to save remarks.' }, 404)
      }
      for (const r of (data ?? []) as Array<{ student_id: string; remark: string; approved: boolean; ai_drafted: boolean }>) {
        remarks[r.student_id] = { remark: r.remark, approved: r.approved, aiDrafted: r.ai_drafted }
      }
    }
    return json({ students, remarks })
  } catch (error) {
    console.error('[ai/remarks] stats failed:', error)
    return json({ error: error instanceof Error ? error.message : 'Could not load the batch' }, 500)
  }
}

/**
 * POST /api/ai/draft-remarks { batchId, month, year, studentIds: string[] (1-30) } -> { drafts: [{ studentId, remark }], remaining }
 * Drafts only (the tutor edits and approves each in the app). The model sees anonymous S1..Sn stat lines.
 */
export async function POST(request: NextRequest) {
  const started = Date.now()
  const viewer = await aiViewer(['tutor', 'admin'])
  if (viewer instanceof NextResponse) return viewer
  const providers = providersOr503()
  if (providers instanceof NextResponse) return providers
  const body = await readBody(request)
  if (!body) return json({ error: 'Invalid request body' }, 400)
  const scope = await readScope(viewer, body)
  if (scope instanceof NextResponse) return scope
  const wanted = new Set(Array.isArray(body.studentIds) ? body.studentIds.filter((s): s is string => typeof s === 'string') : [])
  if (!wanted.size) return json({ error: 'Choose the students to draft remarks for' }, 400)
  if (wanted.size > MAX_REMARK_BATCH) return json({ error: `Draft at most ${MAX_REMARK_BATCH} students at a time` }, 400)

  const stats = (await loadBatchStats(viewer.admin, scope.batchId, scope.month, scope.year)).filter((s) => wanted.has(s.studentId))
  if (!stats.length) return json({ error: 'None of these students are in the batch' }, 400)
  const limit = await dailyLimit(viewer.admin, viewer.userId, 'remarks', REMARK_DRAFTS_PER_DAY)
  if (!limit.ok) return limit.response
  const result = await askAiJson(providers, REMARKS_SYSTEM, buildRemarkTurns(stats, scope.subject), (raw) => checkRemarks(raw, stats.length), {
    deadline: aiDeadline(started),
    maxTokens: 1500 + stats.length * 120,
  })
  await logUsage(viewer.admin, { userId: viewer.userId, feature: 'remarks', result })
  if ('failure' in result) return aiFailed(result)
  const drafts = stats.flatMap((s, i) => (result.value.has(i) ? [{ studentId: s.studentId, remark: result.value.get(i)! }] : []))
  return json({ drafts, remaining: limit.remaining })
}
