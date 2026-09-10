import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { AppShell } from '@/components/ui/AppShell'
import { OfflineBanner } from '@/components/ui/OfflineBanner'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'
import { SidebarNav, NavItem } from '@/components/ui/SidebarNav'
import {
  LayoutDashboard,
  CalendarDays,
  ClipboardCheck,
  FileText,
  ClipboardList,
  BookOpen,
  BarChart3,
  MessageSquare,
  CreditCard,
  FolderOpen,
  Layers
} from 'lucide-react'

const navItems: NavItem[] = [
  { href: '/student', label: 'Dashboard', icon: 'LayoutDashboard' },
  { href: '/student/papers', label: 'Academic Papers', icon: 'Layers' },
  { href: '/student/attendance', label: 'Attendance', icon: 'ClipboardCheck' },
  { href: '/student/homework', label: 'Homework', icon: 'BookOpen' },
  { href: '/student/results', label: 'View Results', icon: 'BarChart3' },
  { href: '/student/payments', label: 'Fee Status', icon: 'CreditCard' },
  { href: '/student/chat', label: 'Messages', icon: 'MessageSquare' },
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
