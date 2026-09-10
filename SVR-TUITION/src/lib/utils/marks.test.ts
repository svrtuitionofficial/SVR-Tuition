import { describe, it, expect } from 'vitest'
import { parseScoreExpression } from './marks'

describe('parseScoreExpression', () => {
  it('should parse plain numbers', () => {
    expect(parseScoreExpression('85')).toBe(85)
    expect(parseScoreExpression(' 90 ')).toBe(90)
    expect(parseScoreExpression('0')).toBe(0)
  })

  it('should parse fractions and convert to percentage (out of 100)', () => {
    expect(parseScoreExpression('46/60')).toBe(77) // (46/60)*100 = 76.66...
    expect(parseScoreExpression('30/50')).toBe(60) // (30/50)*100 = 60
    expect(parseScoreExpression('1/2')).toBe(50)
    expect(parseScoreExpression('100/100')).toBe(100)
    expect(parseScoreExpression('120/100')).toBe(120)
  })

  it('should return null for invalid inputs', () => {
    expect(parseScoreExpression('')).toBe(null)
    expect(parseScoreExpression('  ')).toBe(null)
    expect(parseScoreExpression('abc')).toBe(null)
    expect(parseScoreExpression('46/')).toBe(null)
    expect(parseScoreExpression('/60')).toBe(null)
    expect(parseScoreExpression('46/0')).toBe(null)
  })
})
