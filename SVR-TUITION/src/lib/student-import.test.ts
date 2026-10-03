import { describe, expect, it } from 'vitest'
import {
  importCreateBody,
  importErrorReportCsv,
  importFields,
  importRowReady,
  importTemplateCsv,
  parseCsvLines,
  parseStudentCsv,
  validateImport,
  type ImportBatch,
  type ImportRow,
} from '@/lib/student-import'

function validate(csv: string, opts: { pw?: string; existing?: Set<string>; batches?: Record<string, ImportBatch> } = {}): ImportRow[] {
  return validateImport(parseStudentCsv(csv).records, {
    batchesByName: opts.batches ?? {},
    existingEmails: opts.existing ?? new Set(),
    defaultPassword: opts.pw ?? '',
    today: '2026-10-03',
  })
}

describe('student CSV import', () => {
  it('parseCsvLines handles BOM, CRLF, quotes, escaped quotes and newlines inside quotes', () => {
    const r = parseCsvLines('﻿Name,Address\r\n"Sharma, Priya","12 ""MG"" Road\r\nBengaluru"\r\n\r\nRavi,x\n')
    expect(r.problems).toEqual([])
    expect(r.lines.map((l) => l.cells)).toEqual([
      ['Name', 'Address'],
      ['Sharma, Priya', '12 "MG" Road\r\nBengaluru'],
      ['Ravi', 'x'],
    ])
    expect(r.lines.map((l) => l.line)).toEqual([1, 2, 5])
  })

  it('parseCsvLines picks ; or tab from the header and flags an unclosed quote', () => {
    expect(parseCsvLines('Name;Email\nA;a@b.co').lines.at(-1)?.cells).toEqual(['A', 'a@b.co'])
    expect(parseCsvLines('Name\tEmail\nA\ta@b.co').lines.at(-1)?.cells).toEqual(['A', 'a@b.co'])
    const p = parseCsvLines('Name,Email\n"A,a@b.co\nB,b@b.co').problems
    expect(p).toHaveLength(1)
    expect(p[0]).toContain('Line 2')
  })

  it('header aliases map to API fields; unknown columns and extra cells are problems; no name/email is fatal', () => {
    const p = parseStudentCsv('Student Name,E-mail,Mobile No.,Parent Phone,Batch Name,Notes\nA,a@b.co,98765 43210,9876543211,X,hi,extra')
    expect(p.fatal).toBeNull()
    expect(p.records).toHaveLength(1)
    expect(p.records[0].fields).toEqual({ full_name: 'A', email: 'a@b.co', phone: '98765 43210', father_phone: '9876543211', batch: 'X' })
    expect(p.problems).toHaveLength(2)
    expect(p.problems[0]).toContain('Notes')
    expect(parseStudentCsv('Email\na@b.co').fatal).toContain('name')
    expect(parseStudentCsv('Name\nA').fatal).toContain('email')
    expect(parseStudentCsv('').fatal).not.toBeNull()
    expect(parseStudentCsv('Name,Email\n').fatal).toContain('no student rows')
  })

  it('dry run flags missing/invalid fields, duplicates, existing accounts and passwords', () => {
    const rows = validate(
      'Name,Email,Phone,Password,DOB,Address\n' +
        'A,A@X.com,98765-43210,secret1,15/04/2012,12 MG Road Bengaluru\n' +
        ',bad-email,123,,,\n' +
        'C,a@x.com,,secret1,,\n' +
        'D,taken@x.com,,secret1,2030-01-01,short\n' +
        'E,e@x.com,,abc,2012-02-30,\n',
      { existing: new Set(['taken@x.com']) }
    )
    expect(importRowReady(rows[0])).toBe(true)
    expect(rows[0].fields.email).toBe('a@x.com')
    expect(rows[0].fields.phone).toBe('9876543210')
    expect(rows[0].fields.date_of_birth).toBe('2012-04-15')
    expect(importCreateBody(rows[0], '').password).toBe('secret1')
    expect(rows[1].errors).toEqual(expect.arrayContaining(['Name is missing', 'Invalid email', 'Invalid phone (10-15 digits)']))
    expect(rows[1].errors.some((e) => e.startsWith('No password'))).toBe(true)
    expect(rows[2].errors).toEqual(['Duplicate email (same as line 2)'])
    expect(rows[3].errors).toEqual(
      expect.arrayContaining(['Email already has an account', 'Date of birth is in the future', 'Address must be at least 10 characters'])
    )
    expect(rows[4].errors).toEqual(
      expect.arrayContaining(['Password must be at least 6 characters', 'Date of birth must be YYYY-MM-DD or DD/MM/YYYY'])
    )
  })

  it('default password fills blank cells only', () => {
    const rows = validate('Name,Email,Password\nA,a@x.com,\nB,b@x.com,own123\n', { pw: 'school1' })
    expect(rows.every(importRowReady)).toBe(true)
    expect(importCreateBody(rows[0], 'school1').password).toBe('school1')
    expect(importCreateBody(rows[1], 'school1').password).toBe('own123')
  })

  it('batches match case-insensitively, unknown batches error, seats run out in file order', () => {
    const b: ImportBatch = { id: 'b1', name: 'Class 8 Maths', seatsLeft: 1 }
    const rows = validate('Name,Email,Batch\nA,a@x.com,class 8  maths\nB,b@x.com,CLASS 8 MATHS\nC,c@x.com,Physics\nD,d@x.com,\n', {
      pw: 'secret1',
      batches: { 'class 8 maths': b },
    })
    expect(rows[0].batch?.id).toBe('b1')
    expect(importRowReady(rows[0])).toBe(true)
    expect(rows[1].errors).toEqual(['Batch "Class 8 Maths" is full'])
    expect(rows[2].errors).toEqual(['Unknown batch "Physics"'])
    expect(importRowReady(rows[3]) && rows[3].batch === null).toBe(true)
  })

  it('error report lists error rows and failed imports', () => {
    const rows = validate('Name,Email\n,a@x.com\nB,b@x.com\nC,c@x.com\n', { pw: 'secret1' })
    const csv = importErrorReportCsv(rows, {
      3: { outcome: 'failed', message: 'User already registered' },
      4: { outcome: 'created' },
    })
    const lines = csv.split('\n')
    expect(lines[0]).toBe('Line,Name,Email,Batch,Problem')
    expect(lines).toHaveLength(3)
    expect(lines[1].startsWith('2,,a@x.com')).toBe(true)
    expect(lines[2]).toBe('3,B,b@x.com,,User already registered')
  })

  it('template parses cleanly', () => {
    const p = parseStudentCsv(importTemplateCsv)
    expect(p.problems).toEqual([])
    expect(p.records).toHaveLength(1)
    expect(new Set(Object.keys(p.records[0].fields))).toEqual(new Set(importFields))
  })
})
