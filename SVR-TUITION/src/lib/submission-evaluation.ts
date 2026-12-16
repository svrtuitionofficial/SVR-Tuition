export interface SubmissionEvaluationInput {
  grade: string
  feedback: string
  correctedFileUrl?: string | null
  correctedFileName?: string | null
  gradedBy: string
  gradedAt?: string
  normalizeGrade?: (value: string) => string | null
}

export type SubmissionEvaluationResult =
  | {
      ok: true
      patch: {
        grade: string | null
        feedback: string | null
        corrected_file_url: string | null
        corrected_file_name: string | null
        graded_by: string
        graded_at: string
      }
    }
  | {
      ok: false
      error: string
    }

/**
 * Validate and build an evaluation patch for `homework_submissions` or `test_submissions`.
 * Allows returning feedback text and/or a corrected file even before assigning a grade.
 */
export function buildSubmissionEvaluationUpdate(
  input: SubmissionEvaluationInput
): SubmissionEvaluationResult {
  const rawGrade = input.grade.trim()
  const feedback = input.feedback.trim() || null
  const correctedFileUrl = input.correctedFileUrl?.trim() || null
  const correctedFileName = correctedFileUrl ? input.correctedFileName?.trim() || 'Corrected file' : null

  let normalizedGrade: string | null = rawGrade || null
  if (input.normalizeGrade) {
    const normalized = input.normalizeGrade(rawGrade)
    if (normalized === null) {
      return { ok: false, error: 'Enter grade as 80 or 80/100' }
    }
    normalizedGrade = normalized || null
  }

  if (!normalizedGrade && !feedback && !correctedFileUrl) {
    return { ok: false, error: 'Enter a grade, feedback note, or attach a corrected file' }
  }

  return {
    ok: true,
    patch: {
      grade: normalizedGrade,
      feedback,
      corrected_file_url: correctedFileUrl,
      corrected_file_name: correctedFileName,
      graded_by: input.gradedBy,
      graded_at: input.gradedAt ?? new Date().toISOString(),
    },
  }
}

export function triggerAssignmentPushDispatch(): void {
  if (typeof fetch === 'undefined') return
  void fetch('/api/notifications/dispatch-assignments', {
    method: 'POST',
    keepalive: true,
  }).catch(() => undefined)
}
