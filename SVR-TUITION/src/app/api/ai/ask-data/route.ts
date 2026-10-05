import { NextRequest, NextResponse } from 'next/server'
import { getTodayIST } from '@/lib/date-utils'
import { cleanText } from '@/lib/sanitize'
import { askAiJson, isObj, text } from '@/lib/ai/json'
import { aiDeadline, aiFailed, aiViewer, dailyLimit, json, logUsage, providersOr503, readBody } from '@/lib/ai/kit'
import { ANSWER_SYSTEM, answerTurns, ASK_DATA_PER_DAY, checkToolChoice, pickToolSystem, runTool, type Db } from '@/lib/ai/ask-data'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * POST /api/ai/ask-data { question } (admin) -> { answer, table: { columns, rows }, actions: [{ label, route }], tool, remaining }
 * Two model calls: pick one whitelisted function + params (validated), then word the answer from a server-written
 * aggregate summary. The model never writes SQL and never sees names or other row data.
 */
export async function POST(request: NextRequest) {
  const started = Date.now()
  const viewer = await aiViewer(['admin'])
  if (viewer instanceof NextResponse) return viewer
  const providers = providersOr503()
  if (providers instanceof NextResponse) return providers
  const body = await readBody(request)
  const question = cleanText(body?.question, 300)
  if (question.length < 3) return json({ error: 'Type a question' }, 400)
  const limit = await dailyLimit(viewer.admin, viewer.userId, 'ask', ASK_DATA_PER_DAY)
  if (!limit.ok) return limit.response

  const today = getTodayIST()
  const deadline = aiDeadline(started)
  const choice = await askAiJson(providers, pickToolSystem(today), [{ role: 'user', text: question }], (raw) => checkToolChoice(raw, today), { deadline, maxTokens: 800 })
  await logUsage(viewer.admin, { userId: viewer.userId, feature: 'ask_data', result: choice })
  if ('failure' in choice) return aiFailed(choice)
  if (choice.value.tool === null) {
    return json({ answer: choice.value.reply, table: null, actions: [], tool: null, remaining: limit.remaining })
  }

  let result
  try {
    result = await runTool(choice.value, { db: viewer.admin as unknown as Db, today })
  } catch (error) {
    console.error('[ai/ask-data] tool failed:', choice.value.tool, error)
    return json({ error: 'Could not read that data right now. Please try again.' }, 500)
  }

  // Wording is a nicety: the server summary is a complete answer when the second call fails or time is short.
  let answer = result.summary
  if (deadline - Date.now() > 8_000) {
    const worded = await askAiJson(
      providers,
      ANSWER_SYSTEM,
      answerTurns(question, result.summary, result.rows.length),
      (raw) => (isObj(raw) && text(raw.answer, 600) ? { ok: true, value: text(raw.answer, 600) } : { ok: false, error: 'expected {"answer": string}' }),
      { deadline, maxTokens: 600 }
    )
    if ('value' in worded) answer = worded.value
  }
  return json({
    answer,
    table: result.columns.length ? { columns: result.columns, rows: result.rows } : null,
    actions: result.actions,
    tool: choice.value.tool,
    params: choice.value.params,
    remaining: limit.remaining,
  })
}
