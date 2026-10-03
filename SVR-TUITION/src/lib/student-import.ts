/**
 * Student CSV import: pure parsing + dry-run validation (port of Flutter lib/screens/admin/import_screen.dart).
 * Nothing here touches the network; the page feeds it the file text, the matched batches and the set of
 * emails that already have a profile.
 */

/** One data line of the file: `line` is the 1-based line it starts on (quoted cells can span lines). */
export interface CsvLine {
  line: number
  cells: string[]
}

/**
 * RFC 4180 CSV: quoted cells, `""` escapes, newlines inside quotes, CRLF / LF / CR, UTF-8 BOM. The delimiter
 * (`,` `;` or tab — Excel in some locales saves `;`) is picked from the header line. Blank lines are dropped.
 */
export function parseCsvLines(text: string): { lines: CsvLine[]; problems: string[] } {
  const s = text.startsWith('﻿') ? text.slice(1) : text
  const firstLine = s.split(/\r\n|\r|\n/)[0] ?? ''
  const count = (d: string) => firstLine.split(d).length - 1
  const delim = [',', ';', '\t'].reduce((a, b) => (count(b) > count(a) ? b : a))
  const out: CsvLine[] = []
  const problems: string[] = []
  let row: string[] = []
  let cell = ''
  let inQuotes = false
  let line = 1
  let rowStart = 1
  let quoteStart = 1
  const endRow = () => {
    row.push(cell)
    cell = ''
    if (row.some((c) => c.trim().length > 0)) out.push({ line: rowStart, cells: row })
    row = []
  }

  for (let i = 0; i < s.length; i++) {
    const ch = s[i]
    if (inQuotes) {
      if (ch === '"') {
        if (i + 1 < s.length && s[i + 1] === '"') {
          cell += '"'
          i++
        } else {
          inQuotes = false
        }
      } else {
        if (ch === '\n' || (ch === '\r' && (i + 1 >= s.length || s[i + 1] !== '\n'))) line++
        cell += ch
      }
    } else if (ch === '"' && cell.trim().length === 0) {
      cell = ''
      inQuotes = true
      quoteStart = line
    } else if (ch === delim) {
      row.push(cell)
      cell = ''
    } else if (ch === '\r' || ch === '\n') {
      if (ch === '\r' && i + 1 < s.length && s[i + 1] === '\n') i++
      endRow()
      line++
      rowStart = line
    } else {
      cell += ch
    }
  }
  if (inQuotes) problems.push(`Line ${quoteStart} opens a quote that never closes, so the rest of the file was read as one cell`)
  if (cell.length > 0 || row.length > 0) endRow()
  return { lines: out, problems }
}

/** Student fields the create API (`POST /api/admin/users`) accepts, plus `batch` for enrolment. */
export const importFields = [
  'full_name',
  'email',
  'password',
  'phone',
  'father_name',
  'father_phone',
  'mother_name',
  'mother_phone',
  'address',
  'date_of_birth',
  'batch',
] as const

export type ImportField = (typeof importFields)[number]

function headerKey(h: string): string {
  return h
    .toLowerCase()
    .replace(/'/g, '')
    .replace(/[_\-./()#:]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim()
}

/** Normalised header → field. "Parent phone/name" land on the father fields (first guardian on the profile). */
export const importColumnAliases: Record<string, ImportField> = {
  name: 'full_name', 'full name': 'full_name', fullname: 'full_name', 'student name': 'full_name', student: 'full_name',
  email: 'email', 'email address': 'email', 'e mail': 'email', 'email id': 'email', mail: 'email', 'student email': 'email',
  password: 'password', 'initial password': 'password', 'temporary password': 'password',
  phone: 'phone', mobile: 'phone', 'phone number': 'phone', 'phone no': 'phone', 'mobile number': 'phone', 'mobile no': 'phone',
  'student phone': 'phone', 'student mobile': 'phone', contact: 'phone', 'contact number': 'phone', whatsapp: 'phone',
  'parent phone': 'father_phone', 'parent mobile': 'father_phone', 'guardian phone': 'father_phone', 'guardian mobile': 'father_phone',
  'father phone': 'father_phone', 'fathers phone': 'father_phone', 'father mobile': 'father_phone', 'fathers mobile': 'father_phone',
  'mother phone': 'mother_phone', 'mothers phone': 'mother_phone', 'mother mobile': 'mother_phone', 'mothers mobile': 'mother_phone',
  'parent name': 'father_name', 'guardian name': 'father_name', 'father name': 'father_name', 'fathers name': 'father_name',
  'mother name': 'mother_name', 'mothers name': 'mother_name',
  address: 'address',
  dob: 'date_of_birth', 'date of birth': 'date_of_birth', 'birth date': 'date_of_birth', birthdate: 'date_of_birth',
  batch: 'batch', 'batch name': 'batch', class: 'batch',
}

/** Downloadable template: every recognised column, one example row. */
export const importTemplateCsv =
  'Full Name,Email,Password,Phone,Father Name,Father Phone,Mother Name,Mother Phone,Address,Date of Birth,Batch\n' +
  'Priya Sharma,priya.sharma@example.com,welcome123,9876543210,Rakesh Sharma,9876543211,Anita Sharma,9876543212,"12 MG Road, Bengaluru",2012-04-15,Class 8 Maths\n'

export interface ImportRecord {
  line: number
  fields: Partial<Record<ImportField, string>>
}

export interface ParsedImport {
  records: ImportRecord[]
  /** Problems that need the admin's OK before anything is written (unclosed quote, extra cells, unknown columns). */
  problems: string[]
  /** Nothing importable (empty file, no name/email column). */
  fatal: string | null
}

export function parseStudentCsv(text: string): ParsedImport {
  const parsed = parseCsvLines(text)
  if (parsed.lines.length === 0) return { records: [], problems: [], fatal: 'The file is empty' }
  const header = parsed.lines[0].cells
  const problems = [...parsed.problems]
  const columns = new Map<number, ImportField>()
  const mapped = new Set<ImportField>()
  for (let i = 0; i < header.length; i++) {
    const h = header[i].trim()
    if (!h) continue
    const field = importColumnAliases[headerKey(h)]
    if (!field) {
      problems.push(`Column "${h}" is not recognised and will be ignored`)
    } else if (mapped.has(field)) {
      problems.push(`Column "${h}" repeats an earlier column and will be ignored`)
    } else {
      columns.set(i, field)
      mapped.add(field)
    }
  }
  if (!mapped.has('full_name')) {
    return { records: [], problems, fatal: 'No name column found. Add a "Full Name" column (download the template).' }
  }
  if (!mapped.has('email')) {
    return { records: [], problems, fatal: 'No email column found. Add an "Email" column (download the template).' }
  }
  const records: ImportRecord[] = []
  for (const l of parsed.lines.slice(1)) {
    if (l.cells.length > header.length && l.cells.slice(header.length).some((c) => c.trim().length > 0)) {
      problems.push(`Line ${l.line} has ${l.cells.length} cells but the header has ${header.length}; the extra cells are ignored`)
    }
    const fields: Partial<Record<ImportField, string>> = {}
    for (const [idx, field] of columns) {
      if (idx < l.cells.length) fields[field] = l.cells[idx].trim()
    }
    records.push({ line: l.line, fields })
  }
  if (records.length === 0) return { records: [], problems, fatal: 'The file has a header but no student rows' }
  return { records, problems, fatal: null }
}

/** A matched active batch. `seatsLeft` null = unknown (count failed): never blocks. */
export interface ImportBatch {
  id: string
  name: string
  seatsLeft: number | null
}

export interface ImportRow {
  line: number
  /** Normalised values (email lower-cased, phones without spaces/dashes, DOB as YYYY-MM-DD). */
  fields: Record<ImportField, string>
  errors: string[]
  batch: ImportBatch | null
}

export function importRowReady(r: ImportRow): boolean {
  return r.errors.length === 0
}

/** Body for `POST /api/admin/users` — same shape as the Add Student dialog. */
export function importCreateBody(r: ImportRow, defaultPassword: string): Record<string, string> {
  const f = r.fields
  return {
    email: f.email,
    password: f.password.length > 0 ? f.password : defaultPassword,
    full_name: f.full_name,
    phone: f.phone,
    father_name: f.father_name,
    father_phone: f.father_phone,
    mother_name: f.mother_name,
    mother_phone: f.mother_phone,
    address: f.address,
    date_of_birth: f.date_of_birth,
    role: 'student',
  }
}

export const emailRe = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
const phoneRe = /^\+?[0-9]{10,15}$/
const dateRe = /^\d{4}-\d{2}-\d{2}$/
const dmyRe = /^(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{4})$/

function normPhone(v: string): string {
  return v.replace(/[\s\-().]/g, '')
}

/** DD/MM/YYYY (Indian spreadsheets) → YYYY-MM-DD; anything else is returned unchanged for validation. */
export function normalizeDob(v: string): string {
  const m = dmyRe.exec(v)
  if (!m) return v
  return `${m[3]}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}`
}

function validDate(v: string): boolean {
  if (!dateRe.test(v)) return false
  const [y, mo, d] = v.split('-').map(Number)
  const date = new Date(Date.UTC(y, mo - 1, d))
  return date.getUTCFullYear() === y && date.getUTCMonth() === mo - 1 && date.getUTCDate() === d
}

export function normalizeBatchName(v: string): string {
  return v.trim().replace(/\s+/g, ' ')
}

/**
 * The dry run: every row gets its errors; nothing is written. `batchesByName` keys are lower-cased names of
 * ACTIVE batches; `existingEmails` lower-cased emails that already have a profile; `today` is YYYY-MM-DD (IST).
 * Seats are handed out in file order, so the rows past a batch's capacity are the ones flagged.
 */
export function validateImport(
  records: ImportRecord[],
  opts: { batchesByName: Record<string, ImportBatch>; existingEmails: Set<string>; defaultPassword: string; today: string }
): ImportRow[] {
  const { batchesByName, existingEmails, defaultPassword, today } = opts
  const firstLineOfEmail = new Map<string, number>()
  const seatsUsed = new Map<string, number>()
  const out: ImportRow[] = []
  for (const r of records) {
    const raw = (k: ImportField) => (r.fields[k] ?? '').trim()
    const fields = Object.fromEntries(importFields.map((k) => [k, raw(k)])) as Record<ImportField, string>
    fields.email = raw('email').toLowerCase()
    fields.phone = normPhone(raw('phone'))
    fields.father_phone = normPhone(raw('father_phone'))
    fields.mother_phone = normPhone(raw('mother_phone'))
    fields.date_of_birth = normalizeDob(raw('date_of_birth'))
    fields.batch = normalizeBatchName(raw('batch'))

    const errors: string[] = []
    if (!fields.full_name) errors.push('Name is missing')
    const email = fields.email
    if (!email) {
      errors.push('Email is missing')
    } else if (!emailRe.test(email)) {
      errors.push('Invalid email')
    } else if (firstLineOfEmail.has(email)) {
      errors.push(`Duplicate email (same as line ${firstLineOfEmail.get(email)})`)
    } else {
      firstLineOfEmail.set(email, r.line)
      if (existingEmails.has(email)) errors.push('Email already has an account')
    }
    const phoneLabels: Array<[ImportField, string]> = [
      ['phone', 'phone'],
      ['father_phone', "father's phone"],
      ['mother_phone', "mother's phone"],
    ]
    for (const [key, label] of phoneLabels) {
      const v = fields[key]
      if (v && !phoneRe.test(v)) errors.push(`Invalid ${label} (10-15 digits)`)
    }
    const password = fields.password.length > 0 ? fields.password : defaultPassword
    if (!password) {
      errors.push('No password: add a Password column or set a default password')
    } else if (password.length < 6) {
      errors.push('Password must be at least 6 characters')
    }
    const dob = fields.date_of_birth
    if (dob) {
      if (!validDate(dob)) {
        errors.push('Date of birth must be YYYY-MM-DD or DD/MM/YYYY')
      } else if (dob > today) {
        errors.push('Date of birth is in the future')
      }
    }
    const address = fields.address
    if (address && address.length < 10) errors.push('Address must be at least 10 characters')
    let batch: ImportBatch | null = null
    const batchName = fields.batch
    if (batchName) {
      batch = batchesByName[batchName.toLowerCase()] ?? null
      if (!batch) {
        errors.push(`Unknown batch "${batchName}"`)
      } else if (errors.length === 0 && batch.seatsLeft !== null) {
        const used = seatsUsed.get(batch.id) ?? 0
        if (used >= batch.seatsLeft) {
          errors.push(`Batch "${batch.name}" is full`)
        } else {
          seatsUsed.set(batch.id, used + 1)
        }
      }
    }
    out.push({ line: r.line, fields, errors, batch })
  }
  return out
}

// ───────────────────────────── Commit results ─────────────────────────────

export type ImportOutcome = 'running' | 'created' | 'enrolled' | 'enrolFailed' | 'failed' | 'cancelled'

export interface ImportResult {
  outcome: ImportOutcome
  message?: string
}

export function csvCell(value: unknown): string {
  if (value === null || value === undefined) return ''
  const s = String(value)
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s
}

export function toCsv(headers: string[], rows: unknown[][]): string {
  return [headers.map(csvCell).join(','), ...rows.map((r) => r.map(csvCell).join(','))].join('\n')
}

/** Error report: every row that cannot be (or was not) imported, with the reason. */
export function importErrorReportCsv(rows: ImportRow[], results: Record<number, ImportResult | undefined>): string {
  const out: unknown[][] = []
  for (const r of rows) {
    if (!importRowReady(r)) {
      out.push([r.line, r.fields.full_name, r.fields.email, r.fields.batch, r.errors.join('; ')])
    } else {
      const res = results[r.line]
      if (res && res.message) out.push([r.line, r.fields.full_name, r.fields.email, r.fields.batch, res.message])
    }
  }
  return toCsv(['Line', 'Name', 'Email', 'Batch', 'Problem'], out)
}

/**
 * Decode a picked file; Excel "CSV" saved in a Windows code page is not valid UTF-8, so fall back to
 * windows-1252 (a superset of Latin-1).
 */
export function decodeCsvBytes(bytes: ArrayBuffer): string {
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes)
  } catch {
    return new TextDecoder('windows-1252').decode(bytes)
  }
}

/** Run `fn` over `items` with at most `limit` in flight; stops picking up new items once `signal` aborts. */
export async function runPool<T>(items: T[], limit: number, fn: (item: T) => Promise<void>, signal?: AbortSignal): Promise<void> {
  let next = 0
  const worker = async () => {
    while (next < items.length && !signal?.aborted) {
      const item = items[next++]
      await fn(item)
    }
  }
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, worker))
}
