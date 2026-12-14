type MockAnswer = { choice: number | null; time?: number; review?: boolean }

export type MockAnswers = Record<string, MockAnswer>

export function readMockAnswers(raw: unknown): MockAnswers {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return {}

  const answers: MockAnswers = {}
  for (const [index, value] of Object.entries(raw)) {
    if (!/^\d+$/.test(index)) continue
    const answer = typeof value === 'number' ? { choice: value } : value
    if (!answer || typeof answer !== 'object') continue
    const { choice, time, review } = answer as Partial<MockAnswer>
    answers[index] = {
      choice: typeof choice === 'number' && Number.isInteger(choice) && choice >= 0 ? choice : null,
      ...(typeof time === 'number' && { time }),
      ...(typeof review === 'boolean' && { review }),
    }
  }
  return answers
}
