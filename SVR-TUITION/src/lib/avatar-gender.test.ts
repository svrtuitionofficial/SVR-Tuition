import { describe, it, expect } from 'vitest'
import { detectGenderFromName, getDiceBearAvatarUrl, getInlineAnimatedCharacterSvg } from './avatar-gender'

describe('detectGenderFromName', () => {
  it('detects common female Indian names accurately', () => {
    expect(detectGenderFromName('Priya')).toBe('female')
    expect(detectGenderFromName('Anjali S')).toBe('female')
    expect(detectGenderFromName('Kavitha Ramesh')).toBe('female')
    expect(detectGenderFromName('Divya Dharshini')).toBe('female')
    expect(detectGenderFromName('Sneha Priya')).toBe('female')
    expect(detectGenderFromName('Keerthana Devi')).toBe('female')
    expect(detectGenderFromName('Mrs. Shanthi')).toBe('female')
    expect(detectGenderFromName('Ms. Gayathri')).toBe('female')
    expect(detectGenderFromName('Lakshmi Kumari')).toBe('female')
    expect(detectGenderFromName('Pavithra')).toBe('female')
  })

  it('detects common male Indian names accurately', () => {
    expect(detectGenderFromName('Ajith')).toBe('male')
    expect(detectGenderFromName('Vijay Kumar')).toBe('male')
    expect(detectGenderFromName('Arun Karthik')).toBe('male')
    expect(detectGenderFromName('Rahul Dravid')).toBe('male')
    expect(detectGenderFromName('Sanjay')).toBe('male')
    expect(detectGenderFromName('Mr. Balaji')).toBe('male')
    expect(detectGenderFromName('Senthil Nathan')).toBe('male')
    expect(detectGenderFromName('Manoj')).toBe('male')
    expect(detectGenderFromName('Ganesh')).toBe('male')
    expect(detectGenderFromName('Vignesh')).toBe('male')
  })

  it('detects global names correctly', () => {
    expect(detectGenderFromName('Sophia')).toBe('female')
    expect(detectGenderFromName('Emily Watson')).toBe('female')
    expect(detectGenderFromName('David Beckham')).toBe('male')
    expect(detectGenderFromName('John Doe')).toBe('male')
  })

  it('handles null, undefined, or empty inputs with safe fallback', () => {
    expect(detectGenderFromName('')).toBe('male')
    expect(detectGenderFromName(null)).toBe('male')
    expect(detectGenderFromName(undefined)).toBe('male')
  })
})

describe('getDiceBearAvatarUrl', () => {
  it('returns valid SVG URLs for male and female characters', () => {
    const maleUrl = getDiceBearAvatarUrl('Ajith', 'male')
    const femaleUrl = getDiceBearAvatarUrl('Priya', 'female')

    expect(maleUrl).toContain('adventurer')
    expect(femaleUrl).toContain('lorelei')
  })
})

describe('getInlineAnimatedCharacterSvg', () => {
  it('generates animated character SVG with female and male assets', () => {
    const femaleSvg = getInlineAnimatedCharacterSvg('Priya', 'female')
    const maleSvg = getInlineAnimatedCharacterSvg('Ajith', 'male')

    expect(femaleSvg).toContain('<svg')
    expect(femaleSvg).toContain('animation')
    expect(femaleSvg).toContain('Eyelashes')

    expect(maleSvg).toContain('<svg')
    expect(maleSvg).toContain('animation')
    expect(maleSvg).toContain('Male Cool Modern Hair')
  })
})
