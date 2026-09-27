import type { UserRole } from '../types/database'
import { palette } from '../theme'

/**
 * Sidebar nav items per role (ported from src/app/<role>/layout.tsx) plus the
 * routable-but-not-in-sidebar screens. `screen` is the React Navigation route
 * inside the role stack; `tab` marks the 5 bottom-tab entries (BottomNav rules).
 */
export type RoleNavItem = {
  label: string
  icon: string // lucide icon name
  screen: string
  tab?: string // tab route name when this item lives in the bottom tab bar
  description?: string
}

export const ROLE_NAV: Record<UserRole, RoleNavItem[]> = {
  student: [
    { label: 'Dashboard', icon: 'LayoutDashboard', screen: 'StudentTabs', tab: 'StudentDashboard' },
    { label: 'Academic Papers', icon: 'Layers', screen: 'StudentTabs', tab: 'StudentPapers' },
    { label: 'Attendance', icon: 'ClipboardCheck', screen: 'StudentAttendance' },
    { label: 'Homework', icon: 'BookOpen', screen: 'StudentTabs', tab: 'StudentHomework' },
    { label: 'View Results', icon: 'BarChart3', screen: 'StudentTabs', tab: 'StudentResults' },
    { label: 'Fee Status', icon: 'CreditCard', screen: 'StudentPayments' },
    { label: 'Messages', icon: 'MessageSquare', screen: 'StudentTabs', tab: 'StudentMessages' },
    { label: 'Calendar', icon: 'CalendarDays', screen: 'StudentCalendar' },
    { label: 'Exam Timetable', icon: 'ClipboardList', screen: 'StudentExams' },
    { label: 'Test Papers', icon: 'FileText', screen: 'StudentTestPapers' },
    { label: 'Question Papers', icon: 'FolderOpen', screen: 'StudentQuestionPapers' },
    { label: 'Class Materials', icon: 'FolderDown', screen: 'StudentMaterials' },
    { label: 'Quizzes', icon: 'ListChecks', screen: 'StudentQuizzes' },
    { label: 'Doubt Desk', icon: 'MessageCircleQuestionMark', screen: 'Doubts' },
  ],
  tutor: [
    { label: 'Dashboard', icon: 'LayoutDashboard', screen: 'TutorTabs', tab: 'TutorDashboard' },
    { label: 'Tuition Timings', icon: 'Clock', screen: 'TutorTimings' },
    { label: 'Calendar', icon: 'CalendarDays', screen: 'TutorCalendar' },
    { label: 'My Batches', icon: 'Calendar', screen: 'TutorBatches' },
    { label: 'Attendance', icon: 'ClipboardCheck', screen: 'TutorAttendance' },
    { label: 'Fee Collection', icon: 'IndianRupee', screen: 'TutorFees' },
    { label: 'Class Materials', icon: 'FolderUp', screen: 'TutorMaterials' },
    { label: 'Test Papers', icon: 'FileText', screen: 'TutorTabs', tab: 'TutorTestPapers' },
    { label: 'Quiz Builder', icon: 'ListChecks', screen: 'TutorQuizBuilder' },
    { label: 'Marks Entry', icon: 'Award', screen: 'TutorTabs', tab: 'TutorMarks' },
    { label: 'Homework', icon: 'BookOpen', screen: 'TutorTabs', tab: 'TutorHomework' },
    { label: 'Doubt Desk', icon: 'MessageCircleQuestionMark', screen: 'Doubts' },
    { label: 'Messages', icon: 'MessageSquare', screen: 'TutorTabs', tab: 'TutorMessages' },
  ],
  parent: [
    { label: 'Dashboard', icon: 'BarChart3', screen: 'ParentTabs', tab: 'ParentDashboard', description: "Overview of your child's progress" },
    { label: 'Calendar', icon: 'CalendarDays', screen: 'ParentTabs', tab: 'ParentCalendar', description: 'Classes, exams, homework and fees' },
    { label: 'Attendance', icon: 'Calendar', screen: 'ParentTabs', tab: 'ParentAttendance', description: 'View attendance records' },
    { label: 'Results', icon: 'BookOpen', screen: 'ParentTabs', tab: 'ParentResults', description: 'View exam results & grades' },
    { label: 'Payments', icon: 'CreditCard', screen: 'ParentTabs', tab: 'ParentPayments', description: 'View payment history' },
  ],
  admin: [
    { label: 'Dashboard', icon: 'LayoutDashboard', screen: 'AdminTabs', tab: 'AdminDashboard' },
    { label: 'Tuition Timings', icon: 'Clock', screen: 'AdminTimings' },
    { label: 'Students', icon: 'Users', screen: 'AdminTabs', tab: 'AdminStudents' },
    { label: 'Tutors', icon: 'UserCog', screen: 'AdminTabs', tab: 'AdminTutors' },
    { label: 'Batches', icon: 'Calendar', screen: 'AdminTabs', tab: 'AdminBatches' },
    { label: 'Link Audit', icon: 'Link2', screen: 'AdminLinking' },
    { label: 'Exams', icon: 'BookOpen', screen: 'AdminExams' },
    { label: 'Payments', icon: 'CreditCard', screen: 'AdminTabs', tab: 'AdminPayments' },
    { label: 'Analytics', icon: 'BarChart3', screen: 'AdminAnalytics' },
    { label: 'Question Papers', icon: 'FileText', screen: 'AdminQuestionPapers' },
    { label: 'Export Data', icon: 'FileSpreadsheet', screen: 'AdminSheets' },
    { label: 'Doubt Desk', icon: 'MessageCircleQuestionMark', screen: 'Doubts' },
  ],
}

/** Bottom tab labels (BottomNav mobileLabel rules) */
export const ROLE_TABS: Record<UserRole, { route: string; label: string; icon: string }[]> = {
  student: [
    { route: 'StudentDashboard', label: 'Dashboard', icon: 'LayoutDashboard' },
    { route: 'StudentPapers', label: 'Papers', icon: 'Layers' },
    { route: 'StudentHomework', label: 'Homework', icon: 'BookOpen' },
    { route: 'StudentResults', label: 'Results', icon: 'BarChart3' },
    { route: 'StudentMessages', label: 'Messages', icon: 'MessageSquare' },
  ],
  tutor: [
    { route: 'TutorDashboard', label: 'Dashboard', icon: 'LayoutDashboard' },
    { route: 'TutorTestPapers', label: 'Papers', icon: 'FileText' },
    { route: 'TutorHomework', label: 'Homework', icon: 'BookOpen' },
    { route: 'TutorMarks', label: 'Results', icon: 'Award' },
    { route: 'TutorMessages', label: 'Messages', icon: 'MessageSquare' },
  ],
  parent: [
    { route: 'ParentDashboard', label: 'Dashboard', icon: 'BarChart3' },
    { route: 'ParentCalendar', label: 'Calendar', icon: 'CalendarDays' },
    { route: 'ParentAttendance', label: 'Attendance', icon: 'Calendar' },
    { route: 'ParentResults', label: 'Results', icon: 'BookOpen' },
    { route: 'ParentPayments', label: 'Payments', icon: 'CreditCard' },
  ],
  admin: [
    { route: 'AdminDashboard', label: 'Home', icon: 'LayoutDashboard' },
    { route: 'AdminStudents', label: 'Students', icon: 'Users' },
    { route: 'AdminTutors', label: 'Tutors', icon: 'UserCog' },
    { route: 'AdminBatches', label: 'Batches', icon: 'Calendar' },
    { route: 'AdminPayments', label: 'Pay', icon: 'CreditCard' },
  ],
}

/** Role accent colours (SidebarNav / BottomNav gradients). */
export const ROLE_THEME: Record<UserRole, { primary: string; gradient: [string, string]; soft: string }> = {
  admin: { primary: palette.blue[600], gradient: [palette.blue[600], palette.indigo[600]], soft: 'rgba(37,99,235,0.12)' },
  tutor: { primary: '#0284c7', gradient: ['#0284c7', palette.cyan[600]], soft: 'rgba(2,132,199,0.12)' },
  student: { primary: palette.indigo[600], gradient: [palette.indigo[600], palette.purple[600]], soft: 'rgba(79,70,229,0.12)' },
  parent: { primary: palette.amber[600], gradient: [palette.amber[600], palette.orange[600]], soft: 'rgba(217,119,6,0.14)' },
}

export const ROLE_ROOT: Record<UserRole, 'Student' | 'Tutor' | 'Parent' | 'Admin'> = {
  student: 'Student',
  tutor: 'Tutor',
  parent: 'Parent',
  admin: 'Admin',
}

/**
 * Map a web path (as stored in notifications.link or role-permissions) to a role-stack screen.
 * Returns null for unknown paths.
 */
export function screenForWebPath(path: string | null | undefined): { screen: string; params?: Record<string, unknown> } | null {
  if (!path) return null
  const clean = path.split('?')[0].replace(/\/+$/, '')
  // Fee reminder push: '/student/payments?pay=<id>' opens the UPI app for that bill (parents get the same via roleTarget).
  const payId = clean === '/student/payments' || clean === '/parent/payments' ? path.match(/[?&]pay=([0-9a-f-]{36})/i)?.[1] : undefined
  if (payId) return clean === '/parent/payments' ? { screen: 'ParentTabs', params: { screen: 'ParentPayments', params: { payId } } } : { screen: 'StudentPayments', params: { payId } }
  const table: Record<string, { screen: string; params?: Record<string, unknown> }> = {
    '/student': { screen: 'StudentTabs', params: { screen: 'StudentDashboard' } },
    '/student/papers': { screen: 'StudentTabs', params: { screen: 'StudentPapers' } },
    '/student/homework': { screen: 'StudentTabs', params: { screen: 'StudentHomework' } },
    '/student/results': { screen: 'StudentTabs', params: { screen: 'StudentResults' } },
    '/student/chat': { screen: 'StudentTabs', params: { screen: 'StudentMessages' } },
    '/student/attendance': { screen: 'StudentAttendance' },
    '/student/payments': { screen: 'StudentPayments' },
    '/student/calendar': { screen: 'StudentCalendar' },
    '/student/exams': { screen: 'StudentExams' },
    '/student/test-papers': { screen: 'StudentTestPapers' },
    '/student/question-papers': { screen: 'StudentQuestionPapers' },
    '/student/notifications': { screen: 'Notifications' },
    '/student/materials': { screen: 'StudentMaterials' },
    '/student/quizzes': { screen: 'StudentQuizzes' },
    '/student/doubts': { screen: 'Doubts' },
    '/tutor/doubts': { screen: 'Doubts' },
    '/tutor/fees': { screen: 'TutorFees' },
    '/tutor/materials': { screen: 'TutorMaterials' },
    '/admin/doubts': { screen: 'Doubts' },
    '/tutor': { screen: 'TutorTabs', params: { screen: 'TutorDashboard' } },
    '/tutor/test-papers': { screen: 'TutorTabs', params: { screen: 'TutorTestPapers' } },
    '/tutor/homework': { screen: 'TutorTabs', params: { screen: 'TutorHomework' } },
    '/tutor/marks': { screen: 'TutorTabs', params: { screen: 'TutorMarks' } },
    '/tutor/chat': { screen: 'TutorTabs', params: { screen: 'TutorMessages' } },
    '/tutor/timings': { screen: 'TutorTimings' },
    '/tutor/calendar': { screen: 'TutorCalendar' },
    '/tutor/batches': { screen: 'TutorBatches' },
    '/tutor/attendance': { screen: 'TutorAttendance' },
    '/tutor/quiz-builder': { screen: 'TutorQuizBuilder' },
    '/tutor/test-papers/upload': { screen: 'TutorTestPaperUpload' },
    '/tutor/notifications': { screen: 'Notifications' },
    '/parent': { screen: 'ParentTabs', params: { screen: 'ParentDashboard' } },
    '/parent/calendar': { screen: 'ParentTabs', params: { screen: 'ParentCalendar' } },
    '/parent/attendance': { screen: 'ParentTabs', params: { screen: 'ParentAttendance' } },
    '/parent/results': { screen: 'ParentTabs', params: { screen: 'ParentResults' } },
    '/parent/payments': { screen: 'ParentTabs', params: { screen: 'ParentPayments' } },
    '/parent/notifications': { screen: 'Notifications' },
    '/admin': { screen: 'AdminTabs', params: { screen: 'AdminDashboard' } },
    '/admin/students': { screen: 'AdminTabs', params: { screen: 'AdminStudents' } },
    '/admin/tutors': { screen: 'AdminTabs', params: { screen: 'AdminTutors' } },
    '/admin/batches': { screen: 'AdminTabs', params: { screen: 'AdminBatches' } },
    '/admin/payments': { screen: 'AdminTabs', params: { screen: 'AdminPayments' } },
    '/admin/timings': { screen: 'AdminTimings' },
    '/admin/linking': { screen: 'AdminLinking' },
    '/admin/exams': { screen: 'AdminExams' },
    '/admin/analytics': { screen: 'AdminAnalytics' },
    '/admin/question-papers': { screen: 'AdminQuestionPapers' },
    '/admin/sheets': { screen: 'AdminSheets' },
    '/admin/notifications': { screen: 'Notifications' },
  }
  if (table[clean]) return table[clean]
  const hw = clean.match(/^\/student\/homework\/([^/]+)\/view$/)
  if (hw) return { screen: 'StudentHomeworkView', params: { id: hw[1] } }
  const tps = clean.match(/^\/tutor\/test-papers\/([^/]+)\/submissions$/)
  if (tps) return { screen: 'TutorTestPaperSubmissions', params: { id: tps[1] } }
  const hws = clean.match(/^\/tutor\/homework\/([^/]+)\/submissions$/)
  if (hws) return { screen: 'TutorHomeworkSubmissions', params: { id: hws[1] } }
  const enr = clean.match(/^\/admin\/batches\/([^/]+)\/enrollments$/)
  if (enr) return { screen: 'AdminBatchEnrollments', params: { batchId: enr[1] } }
  const quiz = clean.match(/^\/student\/quizzes\/([^/]+)$/)
  if (quiz) return { screen: 'StudentQuizAttempt', params: { id: quiz[1] } }
  const doubt = clean.match(/^\/(?:student|tutor|admin|parent)\/doubts\/([^/]+)$/)
  if (doubt) return { screen: 'DoubtThread', params: { id: doubt[1] } }
  return null
}

const ROLE_PATH = /^\/(student|tutor|parent|admin)(?:[/?]|$)/

/**
 * Resolve a web-style role path (notification `link`, push `url`, svrtuition://student/homework) for the signed-in role.
 * Only the caller's own role tree is reachable; parents get the /parent twin of /student links (backend notifications
 * are written with /student paths for the whole family).
 */
export function roleTarget(path: string | null | undefined, role: UserRole | null | undefined) {
  if (!path || !role) return null
  const p = path.startsWith('/') ? path : `/${path}`
  const m = p.match(ROLE_PATH)
  if (!m) return null
  if (m[1] === role) return screenForWebPath(p)
  if (role === 'parent' && m[1] === 'student') return screenForWebPath(p.replace(/^\/student/, '/parent'))
  return null
}
