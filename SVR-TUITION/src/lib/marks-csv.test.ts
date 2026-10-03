// Mirrors /home/user/SVR-Flutter-/test/marks_csv_test.dart and test/tutor_marks_paste_test.dart
import { describe, expect, it } from 'vitest'
import { marksInputError, parseMarksCsv, parsePastedMarksColumn, parseTypedMarks } from './marks-csv'

describe('parseMarksCsv', () => {
  it('matches by name, email, unique prefix; rejects out-of-range and unknown', () => {
    const s = [
      { id: '1', full_name: 'Asha Rao', email: 'asha@x.com' },
      { id: '2', full_name: 'Bala K', email: 'bala@x.com' },
    ]
    const r = parseMarksCsv('Name,Marks\nasha rao,45\nbala@x.com,120\nnobody,10\nAsh,30', s, 100)
    expect(r.length).toBe(4)
    expect(r[0].studentId).toBe('1')
    expect(r[0].score).toBe(45)
    expect(r[0].include).toBe(true)
    expect(r[1].score).toBeNull()
    expect(r[1].include).toBe(false)
    expect(r[2].studentId).toBeNull()
    expect(r[3].studentId).toBe('1')
  })

  it('accepts tab / semicolon separators and quoted cells', () => {
    const s = [{ id: '1', full_name: 'Asha Rao', email: 'asha@x.com' }]
    expect(parseMarksCsv('"Asha Rao"\t"45"', s, 50)[0]).toMatchObject({ studentId: '1', score: 45 })
    expect(parseMarksCsv('asha@x.com;12', s, 50)[0]).toMatchObject({ studentId: '1', score: 12 })
  })
})

describe('parsePastedMarksColumn', () => {
  it('keeps blank / AB cells aligned and drops the trailing newline', () => {
    const cells = parsePastedMarksColumn('45\r\n38\n\nAB\na\n46/50\n120\nabc\n', 50)
    expect(cells.map((c) => c.raw)).toEqual(['45', '38', '', 'AB', 'a', '46/50', '120', 'abc'])
    expect(cells.map((c) => c.score)).toEqual([45, 38, null, null, null, 46, null, null])
    expect(cells.map((c) => c.absent)).toEqual([false, false, true, true, true, false, false, false])
  })

  it('tabs, commas and quotes separate cells too', () => {
    expect(parsePastedMarksColumn('"12"\t13,14', 100).map((c) => c.score)).toEqual([12, 13, 14])
    expect(parsePastedMarksColumn('  \n\n', 100)).toEqual([])
  })
})

describe('parseTypedMarks / marksInputError', () => {
  it('parses whole marks and matching fractions only', () => {
    expect(parseTypedMarks('46', 60)).toBe(46)
    expect(parseTypedMarks('46/60', 60)).toBe(46)
    expect(parseTypedMarks('46/50', 60)).toBeNull()
    expect(parseTypedMarks('46.5', 60)).toBeNull()
    expect(parseTypedMarks('', 60)).toBeNull()
    expect(parseTypedMarks('7', 0)).toBe(7)
  })

  it('inline marks error: empty/valid ok, negative and over-max flagged', () => {
    expect(marksInputError('', 50)).toBeNull()
    expect(marksInputError('46', 50)).toBeNull()
    expect(marksInputError('46/50', 50)).toBeNull()
    expect(marksInputError('-3', 50)).toBe("Marks can't be negative")
    expect(marksInputError('51', 50)).toBe('Max marks is 50')
    expect(marksInputError('x', 0)).toBe('Enter marks like 46 or 46/100')
    expect(marksInputError('4.5', 50)).toBe('Whole marks only')
  })
})
