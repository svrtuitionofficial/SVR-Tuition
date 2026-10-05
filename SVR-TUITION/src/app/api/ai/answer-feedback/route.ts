import { NextRequest, NextResponse } from 'next/server'
import { cleanText } from '@/lib/sanitize'
import { askAiJson, num } from '@/lib/ai/json'
import { aiDeadline, aiFailed, aiViewer, dailyLimit, decodeImage, json, logUsage, providersOr503, readBody } from '@/lib/ai/kit'
import { ANSWER_CHECKS_PER_DAY, ANSWER_FEEDBACK_SYSTEM, buildAnswerTurns, checkAnswerFeedback } from '@/lib/ai/answer-feedback'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

/**
 * POST /api/ai/answer-feedback (student)
 * { subject?, chapter?, question?, questionImage?, answerImages: base64[] (1-2), maxMarks? }
 * -> { id, result: AnswerFeedback, remaining, limit }. Only subject, chapter, the question and the photos reach the
 * model (no name, no ids). The check is saved to ai_answer_feedback for the student's history.
 */
export async function POST(request: NextRequest) {
  const started = Date.now()
  const viewer = await aiViewer(['student'])
  if (viewer instanceof NextResponse) return viewer
  const providers = providersOr503()
  if (providers instanceof NextResponse) return providers

  const body = await readBody(request)
  if (!body) return json({ error: 'Invalid request body' }, 400)
  const answerRaw = Array.isArray(body.answerImages) ? body.answerImages.slice(0, 2) : []
  const answerImages = answerRaw.map(decodeImage)
  if (!answerImages.length || answerImages.some((i) => !i)) return json({ error: 'Add a clear photo (JPG or PNG, under 2.5 MB) of your written answer' }, 400)
  const questionImage = body.questionImage ? decodeImage(body.questionImage) : null
  if (body.questionImage && !questionImage) return json({ error: 'The question photo could not be read. Retake it as a JPG or PNG.' }, 400)
  const question = cleanText(body.question, 3000, true)
  if (!question && !questionImage) return json({ error: 'Type the question or add a photo of it' }, 400)
  const maxMarks = num(body.maxMarks, 0.5, 100)
  const subject = cleanText(body.subject, 80)
  const chapter = cleanText(body.chapter, 120)

  const limit = await dailyLimit(viewer.admin, viewer.userId, 'answer', ANSWER_CHECKS_PER_DAY)
  if (!limit.ok) return limit.response

  const result = await askAiJson(
    providers,
    ANSWER_FEEDBACK_SYSTEM,
    buildAnswerTurns({ subject, chapter, question, maxMarks, questionImage, answerImages: answerImages.filter((i) => i !== null) }),
    (raw) => checkAnswerFeedback(raw, maxMarks),
    { deadline: aiDeadline(started), maxTokens: 3000 }
  )
  await logUsage(viewer.admin, { userId: viewer.userId, feature: 'answer_feedback', result })
  if ('failure' in result) return aiFailed(result)

  let id: string | null = null
  try {
    const { data } = await viewer.admin
      .from('ai_answer_feedback')
      .insert({ student_id: viewer.userId, subject: subject || null, chapter: chapter || null, question: question || null, max_marks: result.value.maxMarks, result: result.value })
      .select('id')
      .single()
    id = (data as { id?: string } | null)?.id ?? null
  } catch {
    // History is optional until 20261006_ai.sql is applied.
  }
  return json({ id, result: result.value, remaining: limit.remaining, limit: ANSWER_CHECKS_PER_DAY })
}
