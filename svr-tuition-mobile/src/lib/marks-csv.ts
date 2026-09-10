import { File } from 'expo-file-system'
import * as FileSystemLegacy from 'expo-file-system/legacy'

export type CsvMarkRow = { raw: string; studentId: string | null; studentName: string | null; score: number | null; include: boolean }
type StudentLite = { id: string; full_name: string | null; email: string }

export async function readTextFile(uri: string): Promise<string> {
  try { return await new File(uri).text() } catch {}
  return FileSystemLegacy.readAsStringAsync(uri)
}

const norm = (s: string) => s.trim().toLowerCase().replace(/\s+/g, ' ')

/**
 * Parse "name or email, marks" rows (comma / tab / semicolon separated, optional header).
 * Matches students by exact email, then exact full name, then unique name prefix.
 * ponytail: no fuzzy matching; unmatched rows are shown to the tutor and skipped.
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
    const scoreCell = cells.find((c, i) => i > 0 && /^\d+(\.\d+)?$/.test(c)) ?? cells[1]
    const score = /^\d+(\.\d+)?$/.test(scoreCell) ? Number(scoreCell) : NaN
    // Skip header rows like "Name,Marks"
    if (Number.isNaN(score) && rows.length === 0 && /name|email|mark|score/i.test(line)) continue
    const k = norm(key)
    let student = byEmail.get(k) ?? byName.get(k) ?? null
    if (!student) {
      const prefix = students.filter((s) => s.full_name && norm(s.full_name).startsWith(k))
      if (prefix.length === 1) student = prefix[0]
    }
    const valid = !Number.isNaN(score) && score >= 0 && score <= totalMarks
    rows.push({ raw: key, studentId: student?.id ?? null, studentName: student?.full_name ?? student?.email ?? null, score: valid ? score : null, include: !!student && valid })
  }
  return rows
}

if (typeof __DEV__ !== 'undefined' && __DEV__) {
  const s = [{ id: '1', full_name: 'Asha Rao', email: 'asha@x.com' }, { id: '2', full_name: 'Bala K', email: 'bala@x.com' }]
  const r = parseMarksCsv('Name,Marks\nasha rao,45\nbala@x.com,120\nnobody,10\nAsh,30', s, 100)
  if (!(r.length === 4 && r[0].studentId === '1' && r[0].score === 45 && r[1].score === null && r[2].studentId === null && r[3].studentId === '1')) console.error('[marks-csv] self-check failed', r)
}
