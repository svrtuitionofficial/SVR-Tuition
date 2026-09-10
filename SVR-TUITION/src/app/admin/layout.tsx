import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { AppShell } from '@/components/ui/AppShell'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'
import { SidebarNav, NavItem } from '@/components/ui/SidebarNav'
import {
  LayoutDashboard,
  Users,
  UserCog,
  Calendar,
  Link2,
  BookOpen,
  CreditCard,
  BarChart3,
  FileSpreadsheet,
  FileText
} from 'lucide-react'

const navItems: NavItem[] = [
  { href: '/admin', label: 'Dashboard', icon: 'LayoutDashboard' },
  { href: '/admin/timings', label: 'Tuition Timings', icon: 'Clock' },
  { href: '/admin/students', label: 'Students', icon: 'Users' },
  { href: '/admin/tutors', label: 'Tutors', icon: 'UserCog' },
  { href: '/admin/batches', label: 'Batches', icon: 'Calendar' },
  { href: '/admin/linking', label: 'Link Audit', icon: 'Link2' },
  { href: '/admin/exams', label: 'Exams', icon: 'BookOpen' },
  { href: '/admin/payments', label: 'Payments', icon: 'CreditCard' },
  { href: '/admin/analytics', label: 'Analytics', icon: 'BarChart3' },
  { href: '/admin/question-papers', label: 'Question Papers', icon: 'FileText' },
  { href: '/admin/sheets', label: 'Export Data', icon: 'FileSpreadsheet' },
]

export default async function AdminLayout({
  children,
}: {
  children: React.ReactNode
}) {
  const user = await getCurrentUser()
  
  if (!user || user.role !== 'admin') {
    redirect('/login')
  }

  const sidebar = <SidebarNav user={user} items={navItems} role="admin" />

  return (
    <MotionRouteChrome>
      <AppShell sidebar={sidebar} role="admin" navItems={navItems}>
        {children}
      </AppShell>
    </MotionRouteChrome>
  )
}
