import { NextRequest, NextResponse } from 'next/server'
import { askAiJson } from '@/lib/ai/json'
import { aiDeadline, aiFailed, aiViewer, dailyLimit, json, logUsage, providersOr503, readBody } from '@/lib/ai/kit'
import {
  buildOneQuestionTurns,
  buildPaperTurns,
  checkPaper,
  checkQuestion,
  ONE_QUESTION_SYSTEM,
  PAPER_SYSTEM,
  PAPERS_PER_DAY,
  readOneQuestionSpec,
  readPaperSpec,
  specTotal,
} from '@/lib/ai/paper'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * POST /api/ai/generate-paper (tutor / admin)
 * Whole paper: { subject, classLevel, board, chapters[], minutes, mix: [{type, count, marks}], difficulty: {easy, medium, hard}, tamil, notes }
 *   -> { paper, totalMarks, remaining }
 * One question (the editor's "Regenerate"): { mode: 'question', subject, classLevel, board, chapters[], type, marks, difficulty, tamil, avoid[] }
 *   -> { question, remaining }
 * No student data is involved.
 */
export async function POST(request: NextRequest) {
  const started = Date.now()
  const viewer = await aiViewer(['tutor', 'admin'])
  if (viewer instanceof NextResponse) return viewer
  const providers = providersOr503()
  if (providers instanceof NextResponse) return providers
  const body = await readBody(request)
  if (!body) return json({ error: 'Invalid request body' }, 400)

  if (body.mode === 'question') {
    const spec = readOneQuestionSpec(body)
    if (!spec.ok) return json({ error: spec.error }, 400)
    // Single-question regenerations are cheap: their own, larger allowance.
    const limit = await dailyLimit(viewer.admin, viewer.userId, 'paper-q', PAPERS_PER_DAY * 5)
    if (!limit.ok) return limit.response
    const s = spec.value
    const result = await askAiJson(
      providers,
      ONE_QUESTION_SYSTEM,
      buildOneQuestionTurns(s),
      (raw) => {
        const q = checkQuestion(raw, s.type, s.marks, s.tamil)
        return q ? { ok: true, value: q } : { ok: false, error: `need a complete "${s.type}" question with "q" and "answer"${s.type === 'mcq' ? ', 4 "options" and "answerIndex"' : ''}` }
      },
      { deadline: aiDeadline(started), maxTokens: 2000 }
    )
    await logUsage(viewer.admin, { userId: viewer.userId, feature: 'paper_question', result })
    if ('failure' in result) return aiFailed(result)
    return json({ question: result.value, remaining: limit.remaining })
  }

  const spec = readPaperSpec(body)
  if (!spec.ok) return json({ error: spec.error }, 400)
  const limit = await dailyLimit(viewer.admin, viewer.userId, 'paper', PAPERS_PER_DAY)
  if (!limit.ok) return limit.response
  const questions = spec.value.mix.reduce((s, m) => s + m.count, 0)
  const result = await askAiJson(providers, PAPER_SYSTEM, buildPaperTurns(spec.value), (raw) => checkPaper(raw, spec.value), {
    deadline: aiDeadline(started),
    // ~180 tokens a question with its answer and scheme, doubled for a Tamil copy, plus thinking headroom.
    maxTokens: Math.min(16_000, 2_000 + questions * (spec.value.tamil ? 360 : 200)),
    timeoutMs: 45_000,
  })
  await logUsage(viewer.admin, { userId: viewer.userId, feature: 'paper', result })
  if ('failure' in result) return aiFailed(result)
  return json({ paper: result.value, totalMarks: specTotal(spec.value), remaining: limit.remaining })
}
