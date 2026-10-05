import { NextRequest, NextResponse } from 'next/server'
import { parseAttachmentRef, toTutorImage, type TutorImage } from '@/lib/ai-tutor'
import { isDriveFileId } from '@/lib/file-token-access'
import { downloadFileBufferFromDrive } from '@/lib/google-drive'
import { cleanText } from '@/lib/sanitize'
import { tutorTeachesBatch } from '@/lib/tutor-scope'
import { askAiJson } from '@/lib/ai/json'
import { aiDeadline, aiFailed, aiViewer, dailyLimit, decodeImage, json, logUsage, providersOr503, readBody } from '@/lib/ai/kit'
import { buildGradingTurns, checkGrading, GRADES_PER_DAY, GRADING_SYSTEM, MAX_SCRIPT_PHOTOS } from '@/lib/ai/grading'

export const dynamic = 'force-dynamic'
export const maxDuration = 60

type Db = { from: (t: string) => any; storage?: { from: (bucket: string) => { download: (path: string) => Promise<{ data: Blob | null; error: unknown }> } } }

/** Bytes behind a stored submission URL (Drive token link, Drive URL or Storage object). */
async function storedBytes(db: Db, url: string): Promise<Uint8Array | null> {
  const ref = parseAttachmentRef(url)
  if (!ref) return null
  if (ref.kind === 'storage') {
    const { data } = (await db.storage?.from(ref.bucket).download(ref.path)) ?? { data: null }
    return data ? new Uint8Array(await data.arrayBuffer()) : null
  }
  let driveId = ref.id
  if (ref.kind === 'file' && !isDriveFileId(ref.id)) {
    // Legacy `files` row (absent on the live project).
    const { data } = await db.from('files').select('drive_file_id').eq('id', ref.id).maybeSingle()
    driveId = (data as { drive_file_id?: string } | null)?.drive_file_id ?? ''
    if (!driveId) return null
  }
  return new Uint8Array(await downloadFileBufferFromDrive(driveId))
}

/** The student's uploaded answer script for a test paper of [batchId], as a photo; or an error message. */
async function submissionImage(db: Db, submissionId: string, studentId: string, batchId: string): Promise<TutorImage | string> {
  const { data: sub } = await db.from('test_submissions').select('student_id, file_url, file_name, test_paper_id').eq('id', submissionId).maybeSingle()
  if (!sub || sub.student_id !== studentId) return 'That submission does not belong to this student'
  const { data: paper } = await db.from('test_papers').select('batch_id').eq('id', sub.test_paper_id).maybeSingle()
  if (!paper || paper.batch_id !== batchId) return 'That submission is for another batch'
  if (/\.pdf$/i.test(sub.file_name ?? '')) return 'The submission is a PDF. Take photos of the script instead.'
  try {
    const bytes = await storedBytes(db, sub.file_url ?? '')
    const image = bytes ? toTutorImage(bytes) : null
    return image ?? 'The submission is not a photo the AI can read (PDF or over 3.7 MB). Take photos of the script instead.'
  } catch (error) {
    console.warn('[ai/grade] could not read submission:', error instanceof Error ? error.message : error)
    return 'Could not open the submitted file. Take photos of the script instead.'
  }
}

/**
 * POST /api/ai/grade-script (tutor of the exam's batch / admin)
 * { examId, studentId, images?: base64[] (1-6), submissionId?, scheme? } -> { result: GradingResult, remaining }
 * Suggestions only: nothing is saved here; the tutor approves through POST /api/tutor/marks. The model sees the
 * exam name, the maximum marks, the scheme and the photos (no student name).
 */
export async function POST(request: NextRequest) {
  const started = Date.now()
  const viewer = await aiViewer(['tutor', 'admin'])
  if (viewer instanceof NextResponse) return viewer
  const providers = providersOr503()
  if (providers instanceof NextResponse) return providers
  const body = await readBody(request)
  if (!body) return json({ error: 'Invalid request body' }, 400)
  const examId = cleanText(body.examId, 64)
  const studentId = cleanText(body.studentId, 64)
  if (!examId || !studentId) return json({ error: 'Choose the exam and the student' }, 400)

  const db = viewer.admin as unknown as Db
  const { data: exam } = await db.from('exams').select('id, batch_id, name, total_marks').eq('id', examId).maybeSingle()
  if (!exam) return json({ error: 'Exam not found' }, 404)
  if (viewer.role !== 'admin' && !(await tutorTeachesBatch(viewer.supabase, viewer.userId, exam.batch_id))) {
    return json({ error: 'You do not teach this batch' }, 403)
  }
  const { data: enrolled } = await db.from('enrollments').select('id').eq('batch_id', exam.batch_id).eq('student_id', studentId).eq('is_active', true).limit(1).maybeSingle()
  if (!enrolled) return json({ error: 'This student is not in the exam batch' }, 400)

  const images: TutorImage[] = []
  for (const raw of Array.isArray(body.images) ? body.images.slice(0, MAX_SCRIPT_PHOTOS) : []) {
    const image = decodeImage(raw)
    if (!image) return json({ error: 'One of the photos could not be read. Use JPG or PNG photos under 2.5 MB.' }, 400)
    images.push(image)
  }
  const submissionId = cleanText(body.submissionId, 64)
  if (submissionId && images.length < MAX_SCRIPT_PHOTOS) {
    const image = await submissionImage(db, submissionId, studentId, exam.batch_id)
    if (typeof image === 'string') return json({ error: image }, 400)
    images.unshift(image)
  }
  if (!images.length) return json({ error: 'Add 1 to 6 photos of the answer script' }, 400)

  const limit = await dailyLimit(viewer.admin, viewer.userId, 'grade', GRADES_PER_DAY)
  if (!limit.ok) return limit.response
  const maxMarks = Number(exam.total_marks) || 100
  const result = await askAiJson(
    providers,
    GRADING_SYSTEM,
    buildGradingTurns({ examName: cleanText(exam.name, 120), maxMarks, scheme: cleanText(body.scheme, 8000, true), images }),
    (raw) => checkGrading(raw, maxMarks),
    { deadline: aiDeadline(started), maxTokens: 4000, timeoutMs: 45_000 }
  )
  await logUsage(viewer.admin, { userId: viewer.userId, feature: 'grade_script', result })
  if ('failure' in result) return aiFailed(result)
  return json({ result: result.value, remaining: limit.remaining })
}
