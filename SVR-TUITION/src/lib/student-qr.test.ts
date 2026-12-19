import { describe, expect, it } from 'vitest'
import { matchStudentIdFromScan, parseStudentQrOrCode } from './student-qr'

const ID_A = '12345678-1111-2222-3333-444455556666'
const ID_B = 'abcdef12-1111-2222-3333-444455556666'
const ID_A_DUP = '12345678-9999-2222-3333-444455556666'

describe('student-qr', () => {
  it('parses QR payloads, UUIDs, and short ID codes', () => {
    expect(parseStudentQrOrCode(`svr:student:${ID_A}`)).toEqual({ studentId: ID_A, codePrefix: null })
    expect(parseStudentQrOrCode(`SVR:STUDENT:${ID_A.toUpperCase()}`)).toEqual({ studentId: ID_A, codePrefix: null })
    expect(parseStudentQrOrCode(`  ${ID_B}  `)).toEqual({ studentId: ID_B, codePrefix: null })
    expect(parseStudentQrOrCode('SVR-12345678')).toEqual({ studentId: null, codePrefix: '12345678' })
    expect(parseStudentQrOrCode('bad')).toBeNull()
    expect(parseStudentQrOrCode('svr:student:bad')).toBeNull()
  })

  it('matches student ids and rejects ambiguous prefixes', () => {
    expect(matchStudentIdFromScan(`svr:student:${ID_A}`, [ID_A, ID_B])).toBe(ID_A)
    expect(matchStudentIdFromScan('SVR-ABCDEF12', [ID_A, ID_B])).toBe(ID_B)
    expect(matchStudentIdFromScan('SVR-12345678', [ID_A, ID_A_DUP])).toBeNull()
    expect(matchStudentIdFromScan(`svr:student:${ID_A}`, [ID_A, ID_A_DUP])).toBe(ID_A)
  })
})
