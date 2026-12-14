import { describe, expect, it } from 'vitest'
import { readMockAnswers } from './mock-answers'

describe('mock answers', () => {
  it('converts older web drafts to the shared answer format and keeps option zero', () => {
    expect(readMockAnswers({ 0: 0, 3: 2 })).toEqual({ 0: { choice: 0 }, 3: { choice: 2 } })
  })

  it('keeps Flutter timing and review flags for answered and unanswered questions', () => {
    const answers = { 0: { choice: 1, time: 4, review: true }, 1: { choice: null, time: 8, review: false } }
    expect(readMockAnswers(answers)).toEqual(answers)
  })

  it('discards invalid entries and treats invalid choices as unanswered', () => {
    expect(readMockAnswers({ invalid: 1, 0: '2', 1: { choice: -1 } })).toEqual({ 1: { choice: null } })
    expect(readMockAnswers([])).toEqual({})
  })
})
