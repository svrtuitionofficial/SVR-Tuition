import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { AppShell } from '@/components/ui/AppShell'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'
import { SidebarNav, NavItem } from '@/components/ui/SidebarNav'
import {
  LayoutDashboard,
  CalendarDays,
  Calendar,
  ClipboardCheck,
  FileText,
  ListChecks,
  Award,
  BookOpen,
  MessageSquare
} from 'lucide-react'

const navItems: NavItem[] = [
  { href: '/tutor', label: 'Dashboard', icon: 'LayoutDashboard' },
  { href: '/tutor/timings', label: 'Tuition Timings', icon: 'Clock' },
  { href: '/tutor/calendar', label: 'Calendar', icon: 'CalendarDays' },
  { href: '/tutor/batches', label: 'My Batches', icon: 'Calendar' },
  { href: '/tutor/attendance', label: 'Attendance', icon: 'ClipboardCheck' },
  { href: '/tutor/test-papers', label: 'Test Papers', icon: 'FileText' },
  { href: '/tutor/quiz-builder', label: 'Quiz Builder', icon: 'ListChecks' },
  { href: '/tutor/marks', label: 'Marks Entry', icon: 'Award' },
  { href: '/tutor/homework', label: 'Homework', icon: 'BookOpen' },
  { href: '/tutor/chat', label: 'Messages', icon: 'MessageSquare' },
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
