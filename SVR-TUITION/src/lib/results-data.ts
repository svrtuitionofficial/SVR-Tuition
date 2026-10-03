/**
 * Student results: pure helpers ported from the Flutter `screens/student/results/results_data.dart`
 * (parseGradeValue, category/subject metadata, section headers, stats maths).
 */

export type ResultCategory = 'tuition' | 'school' | 'test' | 'homework' | 'quiz'
export type ResultSource = 'exam' | 'test' | 'homework'

export interface MarksheetPhoto {
  url: string
  name?: string | null
}

export interface ResultItem {
  id: string
  category: ResultCategory
  source: ResultSource
  title: string
  date: string | null
  batchName?: string | null
  remarks: string | null
  score: number | null
  totalMarks: number | null
  percentage: number | null
  rawGrade: string | null
  marksheetUrl: string | null
  marksheetFileName: string | null
  marksheetPhotos?: MarksheetPhoto[] | null
}

export interface ExamStats {
  totalExams: number
  averageScore: number
  highestScore: number
  lowestScore: number
  passCount: number
  failCount: number
  numericResultCount: number
  recentTrend: number | null
}

export const PASS_MARK = 40

/** Marks rows with this remark are auto-graded online quizzes (shown under the "Quizzes" filter). */
export const QUIZ_REMARK = 'Auto-graded online quiz'

/** "46/60" → 76.67%, "82" → 82/100; anything else null. */
export function parseGradeValue(grade: string | null | undefined): { score: number; total: number; percentage: number } | null {
  const t = (grade ?? '').trim()
  if (!t) return null
  const frac = t.match(/^(\d{1,3})\s*\/\s*(\d{1,3})$/)
  if (frac) {
    const score = Number(frac[1])
    const total = Number(frac[2])
    return total > 0 ? { score, total, percentage: (score / total) * 100 } : null
  }
  if (/^\d+(\.\d+)?$/.test(t)) {
    const n = Number(t)
    return { score: n, total: 100, percentage: n }
  }
  return null
}

/** Exam category from the exam row + the mark's remarks (quiz remark wins). */
export function examResultCategory(examCategory: string | null | undefined, remarks: string | null | undefined): ResultCategory {
  if (remarks === QUIZ_REMARK) return 'quiz'
  return examCategory === 'school' ? 'school' : 'tuition'
}

const r1 = (x: number) => Math.round(x * 10) / 10

/** Summary strip maths: pass rate, trend of the latest 3 vs the rest (or vs the average when fewer). */
export function computeExamStats(results: ResultItem[]): ExamStats {
  const pcts = results.map((r) => r.percentage).filter((v): v is number => typeof v === 'number' && Number.isFinite(v))
  const stats: ExamStats = {
    totalExams: results.length,
    averageScore: 0,
    highestScore: 0,
    lowestScore: 0,
    passCount: 0,
    failCount: 0,
    numericResultCount: 0,
    recentTrend: null,
  }
  if (pcts.length === 0) return stats
  const sum = (xs: number[]) => xs.reduce((a, b) => a + b, 0)
  const avg = sum(pcts) / pcts.length
  const passCount = pcts.filter((p) => p >= PASS_MARK).length
  let recentTrend: number | null = null
  if (pcts.length >= 2) {
    const cut = Math.min(3, pcts.length)
    const recent = pcts.slice(0, cut)
    const older = pcts.slice(cut)
    const ra = sum(recent) / recent.length
    recentTrend = older.length > 0 ? r1(ra - sum(older) / older.length) : r1(pcts[0] - avg)
  }
  return {
    totalExams: results.length,
    averageScore: r1(avg),
    highestScore: r1(Math.max(...pcts)),
    lowestScore: r1(Math.min(...pcts)),
    passCount,
    failCount: pcts.length - passCount,
    numericResultCount: pcts.length,
    recentTrend,
  }
}

/** Newest first; undated last. */
export function sortResults(results: ResultItem[]): ResultItem[] {
  const ms = (d: string | null) => {
    if (!d) return 0
    const t = new Date(d).getTime()
    return Number.isNaN(t) ? 0 : t
  }
  return [...results].sort((a, b) => ms(b.date) - ms(a.date))
}

export function groupKeyOf(r: Pick<ResultItem, 'date'>): string {
  return r.date ? r.date.slice(0, 10) : 'unscheduled'
}

export function sortGroupKeys(keys: string[]): string[] {
  return [...keys].sort((a, b) => {
    if (a === 'unscheduled') return 1
    if (b === 'unscheduled') return -1
    return b.localeCompare(a)
  })
}

const MONTH_SHORT = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC']
const DAY_NAMES = ['SUNDAY', 'MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY']

/** "TODAY • JAN 15, 2024" / "YESTERDAY • …" / "MONDAY • …" / "UNSCHEDULED". */
export function groupHeader(key: string, now: Date = new Date()): string {
  if (key === 'unscheduled') return 'UNSCHEDULED'
  const d = /^\d{4}-\d{2}-\d{2}$/.test(key) ? new Date(`${key}T00:00:00`) : new Date(key)
  if (Number.isNaN(d.getTime())) return 'UNSCHEDULED'
  const same = (a: Date, b: Date) => a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate()
  const y = new Date(now)
  y.setDate(now.getDate() - 1)
  const f = `${MONTH_SHORT[d.getMonth()]} ${d.getDate()}, ${d.getFullYear()}`
  if (same(d, now)) return `TODAY • ${f}`
  if (same(d, y)) return `YESTERDAY • ${f}`
  return `${DAY_NAMES[d.getDay()]} • ${f}`
}

export function filterResults(results: ResultItem[], category: ResultCategory | 'all', search: string): ResultItem[] {
  const q = search.trim().toLowerCase()
  return results.filter(
    (r) =>
      (category === 'all' || r.category === category) &&
      (!q || [r.title, r.batchName, r.remarks].some((v) => (v || '').toLowerCase().includes(q)))
  )
}

/** JS number → string: 46 → "46", 46.5 → "46.5". */
export function numStr(v: number | null | undefined): string {
  return v == null ? '' : String(v)
}

export interface CategoryMeta {
  label: string
  long: string
  /** Tailwind classes for the pill (bg / border / text). */
  pill: string
  icon: 'book' | 'school' | 'file' | 'clipboard' | 'list'
}

export const CATEGORY_META: Record<ResultCategory, CategoryMeta> = {
  tuition: { label: 'TUITION', long: 'Tuition Exam', icon: 'book', pill: 'bg-amber-50 dark:bg-amber-950/50 border-amber-200/70 dark:border-amber-900/40 text-amber-700 dark:text-amber-400' },
  school: { label: 'SCHOOL EXAM', long: 'School Exam', icon: 'school', pill: 'bg-emerald-50 dark:bg-emerald-950/50 border-emerald-200/70 dark:border-emerald-900/40 text-emerald-700 dark:text-emerald-400' },
  test: { label: 'TEST PAPER', long: 'Test Paper', icon: 'file', pill: 'bg-violet-50 dark:bg-violet-950/50 border-violet-200/70 dark:border-violet-900/40 text-violet-700 dark:text-violet-400' },
  homework: { label: 'HOMEWORK', long: 'Homework', icon: 'clipboard', pill: 'bg-blue-50 dark:bg-blue-950/50 border-blue-200/70 dark:border-blue-900/40 text-blue-700 dark:text-blue-400' },
  quiz: { label: 'ONLINE QUIZ', long: 'Online Quiz', icon: 'list', pill: 'bg-indigo-50 dark:bg-indigo-950/50 border-indigo-200/70 dark:border-indigo-900/40 text-indigo-700 dark:text-indigo-400' },
}

export interface SubjectMeta {
  label: string
  icon: 'atom' | 'calculator' | 'book' | 'globe' | 'languages' | 'code' | 'graduation'
  /** Squircle classes (bg / border / icon colour). */
  box: string
  /** Batch tag text colour. */
  tag: string
}

/** Subject icon + colours guessed from the exam title / batch name (Flutter `getSubjectMeta`). */
export function getSubjectMeta(subjectOrTitle: string | null | undefined): SubjectMeta {
  const s = (subjectOrTitle ?? '').toLowerCase().trim()
  const has = (keys: string[]) => keys.some((k) => s.includes(k))
  if (has(['sci', 'phys', 'chem', 'bio'])) {
    return { label: 'Science', icon: 'atom', box: 'bg-emerald-50 dark:bg-emerald-500/15 border-emerald-200 dark:border-emerald-500/30 text-emerald-600 dark:text-emerald-400', tag: 'text-emerald-700 dark:text-emerald-300' }
  }
  if (has(['math', 'alg', 'geom', 'calc', 'arith'])) {
    return { label: 'Maths', icon: 'calculator', box: 'bg-indigo-50 dark:bg-indigo-500/15 border-indigo-200 dark:border-indigo-500/30 text-indigo-600 dark:text-indigo-400', tag: 'text-indigo-700 dark:text-indigo-300' }
  }
  if (has(['eng', 'gramm', 'lit'])) {
    return { label: 'English', icon: 'book', box: 'bg-sky-50 dark:bg-sky-500/15 border-sky-200 dark:border-sky-500/30 text-sky-600 dark:text-sky-400', tag: 'text-sky-700 dark:text-sky-300' }
  }
  if (has(['soc', 'hist', 'geog', 'civ', 'econ'])) {
    return { label: 'Social', icon: 'globe', box: 'bg-amber-50 dark:bg-amber-500/15 border-amber-200 dark:border-amber-500/30 text-amber-600 dark:text-amber-400', tag: 'text-amber-700 dark:text-amber-300' }
  }
  if (has(['tam', 'hin', 'lang', 'fren', 'sans'])) {
    return { label: 'Language', icon: 'languages', box: 'bg-purple-50 dark:bg-purple-500/15 border-purple-200 dark:border-purple-500/30 text-purple-600 dark:text-purple-400', tag: 'text-purple-700 dark:text-purple-300' }
  }
  if (has(['comp', 'code', 'it', 'prog', 'cs'])) {
    return { label: 'Computer', icon: 'code', box: 'bg-blue-50 dark:bg-blue-500/15 border-blue-200 dark:border-blue-500/30 text-blue-600 dark:text-blue-400', tag: 'text-blue-700 dark:text-blue-300' }
  }
  return { label: subjectOrTitle && subjectOrTitle.length > 0 ? subjectOrTitle : 'Academic', icon: 'graduation', box: 'bg-violet-50 dark:bg-indigo-500/15 border-violet-200 dark:border-indigo-500/25 text-[#5B4DF0] dark:text-indigo-300', tag: 'text-indigo-700 dark:text-indigo-200' }
}

/** Plain-text summary for Web Share / WhatsApp. */
export function resultShareText(r: ResultItem, studentName?: string | null): string {
  const who = studentName ? `${studentName}'s` : 'My'
  const score =
    typeof r.score === 'number'
      ? `${numStr(r.score)}${r.totalMarks ? `/${numStr(r.totalMarks)}` : ''}${typeof r.percentage === 'number' ? ` (${r.percentage.toFixed(0)}%)` : ''}`
      : r.rawGrade || 'Marks pending'
  const lines = [`${who} ${CATEGORY_META[r.category].long} result: ${r.title}`, `Score: ${score}`]
  if (r.batchName) lines.push(`Batch: ${r.batchName}`)
  if (r.date) lines.push(`Date: ${r.date.slice(0, 10)}`)
  if (r.remarks) lines.push(`Feedback: ${r.remarks}`)
  lines.push('— SVR Tuition')
  return lines.join('\n')
}
