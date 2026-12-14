import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { AppShell } from '@/components/ui/AppShell'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'
import { SidebarNav, NavItem } from '@/components/ui/SidebarNav'

const navItems: NavItem[] = [
  { href: '/tutor', label: 'Dashboard', icon: 'LayoutDashboard', section: 'CORE' },
  { href: '/tutor/chat', label: 'Messages', icon: 'MessageSquare', section: 'CORE' },
  { href: '/tutor/broadcasts', label: 'Broadcasts', icon: 'Megaphone', section: 'CORE' },
  { href: '/tutor/doubts', label: 'Doubt Desk', icon: 'MessageCircleQuestionMark', section: 'CORE' },
  { href: '/tutor/timings', label: 'Tuition Timings', icon: 'Clock', section: 'CLASSES & TIMINGS' },
  { href: '/tutor/batches', label: 'My Batches', icon: 'Calendar', section: 'CLASSES & TIMINGS' },
  { href: '/tutor/students', label: 'My Students', icon: 'UsersRound', section: 'CLASSES & TIMINGS' },
  { href: '/tutor/calendar', label: 'Calendar', icon: 'CalendarDays', section: 'CLASSES & TIMINGS' },
  { href: '/tutor/attendance', label: 'Attendance', icon: 'ClipboardCheck', section: 'CLASSES & TIMINGS' },
  { href: '/tutor/fees', label: 'Fee Collection', icon: 'IndianRupee', section: 'CLASSES & TIMINGS' },
  { href: '/tutor/materials', label: 'Class Materials', icon: 'FolderUp', section: 'CLASSES & TIMINGS' },
  { href: '/tutor/test-papers', label: 'Test Papers', icon: 'FileText', section: 'EVALUATIONS' },
  { href: '/tutor/quiz-builder', label: 'Quiz Builder', icon: 'ListChecks', section: 'EVALUATIONS' },
  { href: '/tutor/marks', label: 'Marks Entry', icon: 'Award', section: 'EVALUATIONS' },
  { href: '/tutor/homework', label: 'Homework', icon: 'BookOpen', section: 'EVALUATIONS' },
  { href: '/tutor/report-cards', label: 'Report Cards', icon: 'FileChartColumn', section: 'EVALUATIONS' },
  { href: '/tutor/live', label: 'Live Classes', icon: 'CalendarDays', section: 'TEACHING TOOLS', prefetch: false },
  { href: '/tutor/mock-tests', label: 'Mock Tests', icon: 'ListChecks', section: 'TEACHING TOOLS', prefetch: false },
  { href: '/tutor/ai-paper', label: 'AI Paper Generator', icon: 'FileText', section: 'TEACHING TOOLS', prefetch: false },
  { href: '/tutor/ai-grading', label: 'AI Grading', icon: 'Award', section: 'TEACHING TOOLS', prefetch: false },
  { href: '/tutor/syllabus', label: 'Syllabus Tracker', icon: 'ListChecks', section: 'TEACHING TOOLS', prefetch: false },
  { href: '/tutor/topic-mastery', label: 'Topic Mastery', icon: 'Grid3x3', section: 'TEACHING TOOLS', prefetch: false },
  { href: '/tutor/messaging', label: 'Messaging Hub', icon: 'Megaphone', section: 'TEACHING TOOLS', prefetch: false },
  { href: '/tutor/payslips', label: 'My Payslips', icon: 'Wallet', section: 'TEACHING TOOLS', prefetch: false },
]

export default async function TutorLayout({
  children,
}: {
  children: React.ReactNode
}) {
  const user = await getCurrentUser()
  
  if (!user || !['admin', 'tutor'].includes(user.role)) {
    redirect('/login')
  }

  const sidebar = <SidebarNav user={user} items={navItems} role="tutor" />

  return (
    <MotionRouteChrome>
      <AppShell sidebar={sidebar} role="tutor" navItems={navItems}>
        {children}
      </AppShell>
    </MotionRouteChrome>
  )
}
