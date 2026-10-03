import { describe, expect, it } from 'vitest'
import { filterBank, flattenQuizBank, normalizeQuestion, parseBankQuestion, pickRandom } from './quiz-bank'

describe('parseBankQuestion', () => {
  it('drops blank options and remaps the correct index', () => {
    const q = parseBankQuestion({ prompt: ' 2+2? ', options: ['', '3', '4', ' '], correctIndex: 2, points: 0, explanation: ' basic ' })
    expect(q).toEqual({ prompt: '2+2?', options: ['3', '4'], correctIndex: 1, points: 1, explanation: 'basic' })
  })

  it('rejects malformed rows', () => {
    expect(parseBankQuestion(null)).toBeNull()
    expect(parseBankQuestion({ prompt: 'x', options: ['a'], correctIndex: 0 })).toBeNull()
    expect(parseBankQuestion({ prompt: 'x', options: ['a', 'b'], correctIndex: -1 })).toBeNull()
    expect(parseBankQuestion({ prompt: 'x', options: ['a', 'b'], correctIndex: '' })).toBeNull()
    expect(parseBankQuestion({ prompt: 'x', options: ['1', '2', '3', '4', '5', '6', '7'], correctIndex: 0 })).toBeNull()
  })

  it('accepts string correct_index and {text} options', () => {
    expect(parseBankQuestion({ question: 'q', options: [{ text: 'a' }, { label: 'b' }], correct_index: '1' })).toMatchObject({ options: ['a', 'b'], correctIndex: 1 })
  })
})

describe('flattenQuizBank / filterBank', () => {
  const quizzes = [
    { id: 'q2', title: 'Algebra 2', questions: [{ prompt: 'What is 2+2?', options: ['3', '4'], correctIndex: 1 }, { prompt: 'bad', options: [] }], batch: { subject: 'Maths' } },
    { id: 'q1', title: '', questions: JSON.stringify([{ prompt: 'what  is 2+2?', options: ['3', '4'], correctIndex: 1 }, { prompt: 'Capital of India?', options: ['Delhi', 'Mumbai'], correctIndex: 0, points: 2 }]), batch: [{ subject: 'GK' }] },
  ]
  const bank = flattenQuizBank(quizzes)

  it('dedupes on the normalised prompt, newest copy wins, untitled fallback', () => {
    expect(bank.map((b) => b.key)).toEqual(['q2#0', 'q1#1'])
    expect(bank[0].subject).toBe('Maths')
    expect(bank[1].quizTitle).toBe('Untitled test')
    expect(bank[1].subject).toBe('GK')
  })

  it('filters by query, subject, quiz and exclusions', () => {
    expect(filterBank(bank, { query: 'mumbai' }).map((b) => b.key)).toEqual(['q1#1'])
    expect(filterBank(bank, { query: 'algebra' }).map((b) => b.key)).toEqual(['q2#0'])
    expect(filterBank(bank, { subject: 'GK' }).map((b) => b.key)).toEqual(['q1#1'])
    expect(filterBank(bank, { quizId: 'q2' }).map((b) => b.key)).toEqual(['q2#0'])
    expect(filterBank(bank, { exclude: new Set([normalizeQuestion('WHAT IS 2+2?')]) }).map((b) => b.key)).toEqual(['q1#1'])
  })

  it('pickRandom returns n distinct items (all when the pool is smaller)', () => {
    let seed = 1
    const rng = () => ((seed = (seed * 16807) % 2147483647) / 2147483647)
    const picked = pickRandom([1, 2, 3, 4, 5], 3, rng)
    expect(picked.length).toBe(3)
    expect(new Set(picked).size).toBe(3)
    expect(pickRandom([1, 2], 5, rng).sort()).toEqual([1, 2])
  })
})
