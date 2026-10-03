/**
 * Marks entry parsers — port of the Flutter app's `lib/lib/marks_csv.dart` plus the typed-cell / pasted-column
 * helpers from `lib/screens/tutor/marks_screen.dart`.
 */

export type CsvMarkRow = {
  raw: string
  studentId: string | null
  studentName: string | null
  score: number | null
  include: boolean
}

export type StudentLite = { id: string; full_name: string | null; email: string }

const norm = (s: string) => s.trim().toLowerCase().replace(/\s+/g, ' ')
const NUMBER_RE = /^\d+(\.\d+)?$/
const HEADER_RE = /name|email|mark|score/i

/**
 * Parse "name or email, marks" rows (comma / tab / semicolon separated, optional header).
 * Matches students by exact email, then exact full name, then unique name prefix.
 * No fuzzy matching; unmatched rows are shown to the tutor and skipped.
 */
export function parseMarksCsv(text: string, students: StudentLite[], totalMarks: number): CsvMarkRow[] {
  const byEmail = new Map(students.map((s) => [norm(s.email), s]))
  const byName = new Map(students.filter((s) => s.full_name).map((s) => [norm(s.full_name!), s]))
  const rows: CsvMarkRow[] = []
  for (const line of text.split(/\r?\n/)) {
    if (!line.trim()) continue
    const cells = line.split(/[,\t;]/).map((c) => c.replace(/^"|"$/g, '').trim())
    if (cells.length < 2) continue
    const key = cells[0]
    const scoreCell = cells.find((c, i) => i > 0 && NUMBER_RE.test(c)) ?? cells[1]
    const score = NUMBER_RE.test(scoreCell) ? Number(scoreCell) : null
    // Skip header rows like "Name,Marks"
    if (score === null && rows.length === 0 && HEADER_RE.test(line)) continue
    const k = norm(key)
    let student = byEmail.get(k) ?? byName.get(k) ?? null
    if (!student) {
      const prefix = students.filter((s) => s.full_name && norm(s.full_name).startsWith(k))
      if (prefix.length === 1) student = prefix[0]
    }
    const valid = score !== null && score >= 0 && score <= totalMarks
    rows.push({
      raw: key,
      studentId: student?.id ?? null,
      studentName: student ? student.full_name || student.email : null,
      score: valid ? score : null,
      include: !!student && valid,
    })
  }
  return rows
}

/**
 * Raw marks from a typed cell, matching what the CSV import stores: "46" → 46, "46/60" → 46.
 * The denominator is only a cross-check: it must equal the exam total. Whole marks only (marks.score is INTEGER).
 * Returns null for empty input and for anything outside 0..total (same rule as [parseMarksCsv]).
 */
export function parseTypedMarks(input: string, totalMarks: number): number | null {
  const t = input.trim()
  if (!t) return null
  const total = totalMarks <= 0 ? 100 : totalMarks
  const slash = t.indexOf('/')
  let earned: number | null
  if (slash >= 0) {
    const outOf = Number(t.slice(slash + 1).trim())
    if (!t.slice(slash + 1).trim() || Number.isNaN(outOf) || outOf !== total) return null
    earned = parseIntStrict(t.slice(0, slash).trim())
  } else {
    earned = parseIntStrict(t)
  }
  if (earned === null || earned < 0 || earned > total) return null
  return earned
}

function parseIntStrict(s: string): number | null {
  return /^-?\d+$/.test(s) ? Number(s) : null
}

/** Inline error for a typed marks cell, or null when it is empty or valid (same rule as [parseTypedMarks]). */
export function marksInputError(input: string, totalMarks: number): string | null {
  const t = input.trim()
  if (!t || parseTypedMarks(t, totalMarks) !== null) return null
  const total = totalMarks <= 0 ? 100 : totalMarks
  const head = t.split('/')[0].trim()
  const n = head === '' ? NaN : Number(head)
  if (!Number.isNaN(n) && n < 0) return "Marks can't be negative"
  if (!Number.isNaN(n) && n > total) return `Max marks is ${total}`
  if (!Number.isNaN(n) && !Number.isInteger(n)) return 'Whole marks only'
  return `Enter marks like 46 or 46/${total}`
}

const ABSENT_CELL = /^(a|ab|absent)$/i

/** One pasted spreadsheet cell, in roster order: a valid score, an absent marker (blank / A / AB), or neither (invalid). */
export type PastedMark = { raw: string; score: number | null; absent: boolean }

/**
 * Splits a copied spreadsheet column (newline / tab / comma separated) into cells. Blank cells are kept so the
 * following values stay aligned with the roster; trailing blanks (a copied column ends with a newline) are dropped.
 */
export function parsePastedMarksColumn(text: string, totalMarks: number): PastedMark[] {
  const cells = text.split(/\r\n|[\r\n\t,]/).map((c) => c.replace(/"/g, '').trim())
  while (cells.length && cells[cells.length - 1] === '') cells.pop()
  return cells.map((c) => ({ raw: c, score: parseTypedMarks(c, totalMarks), absent: c === '' || ABSENT_CELL.test(c) }))
}

/** Reads a picked file as text (web counterpart of the Flutter `readTextFile`). */
export function readTextFile(file: Blob): Promise<string> {
  return file.text()
}
