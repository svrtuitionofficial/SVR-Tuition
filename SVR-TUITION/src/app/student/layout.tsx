import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { AppShell } from '@/components/ui/AppShell'
import { OfflineBanner } from '@/components/ui/OfflineBanner'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'
import { SidebarNav, NavItem } from '@/components/ui/SidebarNav'

const navItems: NavItem[] = [
  { href: '/student', label: 'Dashboard', icon: 'LayoutDashboard', section: 'CORE HUB' },
  { href: '/student/chat', label: 'Messages', icon: 'MessageSquare', section: 'CORE HUB' },
  { href: '/student/attendance', label: 'Attendance', icon: 'ClipboardCheck', section: 'CORE HUB' },
  { href: '/student/papers', label: 'Academic Papers', icon: 'Layers', section: 'ACADEMICS & STUDY' },
  { href: '/student/homework', label: 'Homework', icon: 'BookOpen', section: 'ACADEMICS & STUDY' },
  { href: '/student/quizzes', label: 'Quizzes', icon: 'ListChecks', section: 'ACADEMICS & STUDY' },
  { href: '/student/doubts', label: 'Doubt Desk', icon: 'MessageCircleQuestionMark', section: 'ACADEMICS & STUDY' },
  { href: '/student/test-papers', label: 'Test Papers', icon: 'FileText', section: 'ACADEMICS & STUDY' },
  { href: '/student/question-papers', label: 'Question Papers', icon: 'FolderOpen', section: 'ACADEMICS & STUDY' },
  { href: '/student/materials', label: 'Class Materials', icon: 'FolderDown', section: 'ACADEMICS & STUDY' },
  { href: '/student/results', label: 'View Results', icon: 'BarChart3', section: 'PERFORMANCE & SCHEDULE' },
  { href: '/student/exams', label: 'Exam Timetable', icon: 'ClipboardList', section: 'PERFORMANCE & SCHEDULE' },
  { href: '/student/calendar', label: 'Calendar', icon: 'CalendarDays', section: 'PERFORMANCE & SCHEDULE' },
  { href: '/student/payments', label: 'Fee Status', icon: 'CreditCard', section: 'PERFORMANCE & SCHEDULE' },
]

export default async function StudentLayout({
  children,
}: {
  children: React.ReactNode
}) {
  const user = await getCurrentUser()
  
  if (!user || !['admin', 'student'].includes(user.role)) {
    redirect('/login')
  }

  const sidebar = <SidebarNav user={user} items={navItems} role="student" />

  return (
    <MotionRouteChrome>
      <AppShell sidebar={sidebar} role="student" navItems={navItems}>
        <OfflineBanner />
        {children}
      </AppShell>
    </MotionRouteChrome>
  )
}
