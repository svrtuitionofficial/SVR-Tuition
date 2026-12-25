/**
 * Admin workspace scoping (port of the Flutter `lib/auth/admin_scope.dart`).
 *
 * A sub-admin can be limited to a few workspace areas (`public.admin_scopes.sections`,
 * `supabase/migrations/20261003_admin_scopes.sql`). This is APP-LEVEL scoping only: database RLS still
 * treats the account as an admin, so give limited access only to trusted staff.
 */

export const adminSections = ['people', 'batches', 'academics', 'finance', 'insights'] as const

export type AdminSection = (typeof adminSections)[number]

export const adminSectionLabels: Record<AdminSection, string> = {
  people: 'People',
  batches: 'Batches & timings',
  academics: 'Academics',
  finance: 'Finance',
  insights: 'Insights & exports',
}

const sectionOfArea: Record<string, AdminSection> = {
  attendance: 'academics',
  homework: 'academics',
  'test-papers': 'academics',
  'quiz-builder': 'academics',
  chat: 'academics',
  students: 'people',
  tutors: 'people',
  parents: 'people',
  linking: 'people',
  import: 'people',
  batches: 'batches',
  timings: 'batches',
  'work-done': 'batches',
  capacity: 'batches',
  exams: 'academics',
  'question-papers': 'academics',
  doubts: 'academics',
  'report-cards': 'academics',
  payments: 'finance',
  finance: 'finance',
  analytics: 'insights',
  activity: 'insights',
  'tutor-activity': 'insights',
  sheets: 'insights',
  admissions: 'people',
  'id-cards': 'people',
  'fee-plans': 'finance',
  reconcile: 'finance',
  payroll: 'finance',
  timetable: 'batches',
  syllabus: 'academics',
  'ai-paper': 'academics',
  messaging: 'academics',
  rewards: 'academics',
  ask: 'insights',
  growth: 'insights',
  marketing: 'insights',
}

/** Path part of a route (query string and hash dropped). */
function pathOnly(path: string): string {
  const q = path.search(/[?#]/)
  return q === -1 ? path : path.slice(0, q)
}

/** Section an /admin path belongs to; null = open to every admin (dashboard, search, notifications, profile, ...). */
export function adminSectionOf(path: string): AdminSection | null {
  const parts = pathOnly(path).split('/')
  if (parts.length < 3 || parts[1] !== 'admin') return null
  return sectionOfArea[parts[2]] ?? null
}

/** Whether an admin limited to `scope` (null = full admin) may open `path`. Access management is full-admin only. */
export function adminCanOpen(scope: ReadonlySet<AdminSection> | null | undefined, path: string): boolean {
  if (scope == null) return true
  if (['access', 'health', 'approvals', 'audit', 'security'].includes(pathOnly(path).split('/')[2])) return false
  const section = adminSectionOf(path)
  return section === null || scope.has(section)
}

/** Known section names out of a raw `sections` value (unknown values ignored); null when it is not a list. */
export function parseAdminSections(raw: unknown): Set<AdminSection> | null {
  if (!Array.isArray(raw)) return null
  const out = new Set<AdminSection>()
  for (const s of raw) {
    if (typeof s === 'string' && (adminSections as readonly string[]).includes(s)) out.add(s as AdminSection)
  }
  return out
}

/** Sections in canonical order, for storage. */
export function adminSectionList(scope: ReadonlySet<AdminSection>): AdminSection[] {
  return adminSections.filter((s) => scope.has(s))
}

export function adminScopeCacheKey(uid: string): string {
  return `admin-scope:${uid}`
}
