import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { AppShell } from '@/components/ui/AppShell'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'
import { SidebarNav, NavItem } from '@/components/ui/SidebarNav'
import { AdminScopeGuard } from '@/components/admin/AdminScopeGuard'

const navItems: NavItem[] = [
  { href: '/admin', label: 'Dashboard', icon: 'LayoutDashboard', section: 'MANAGEMENT' },
  { href: '/admin/search', label: 'Search', icon: 'Search', section: 'MANAGEMENT' },
  { href: '/admin/students', label: 'Students', icon: 'Users', section: 'MANAGEMENT' },
  { href: '/admin/tutors', label: 'Tutors', icon: 'UserCog', section: 'MANAGEMENT' },
  { href: '/admin/parents', label: 'Parents', icon: 'UserRound', section: 'MANAGEMENT' },
  { href: '/admin/batches', label: 'Batches', icon: 'Calendar', section: 'MANAGEMENT' },
  { href: '/admin/capacity', label: 'Batch Capacity', icon: 'Grid3x3', section: 'MANAGEMENT' },
  { href: '/admin/linking', label: 'Link Audit', icon: 'Link2', section: 'MANAGEMENT' },
  { href: '/admin/import', label: 'Import Students', icon: 'FileUp', section: 'MANAGEMENT' },
  { href: '/admin/timings', label: 'Tuition Timings', icon: 'Clock', section: 'ACADEMICS' },
  { href: '/admin/exams', label: 'Exams', icon: 'BookOpen', section: 'ACADEMICS' },
  { href: '/admin/question-papers', label: 'Question Papers', icon: 'FileText', section: 'ACADEMICS' },
  { href: '/admin/report-cards', label: 'Report Cards', icon: 'FileChartColumn', section: 'ACADEMICS' },
  { href: '/admin/doubts', label: 'Doubt Desk', icon: 'MessageCircleQuestionMark', section: 'ACADEMICS' },
  { href: '/admin/payments', label: 'Payments', icon: 'CreditCard', section: 'FINANCE & INSIGHTS' },
  { href: '/admin/finance', label: 'Finance', icon: 'Wallet', section: 'FINANCE & INSIGHTS' },
  { href: '/admin/analytics', label: 'Analytics', icon: 'BarChart3', section: 'FINANCE & INSIGHTS' },
  { href: '/admin/tutor-activity', label: 'Tutor Scorecard', icon: 'Gauge', section: 'FINANCE & INSIGHTS' },
  { href: '/admin/activity', label: 'Activity Log', icon: 'History', section: 'FINANCE & INSIGHTS' },
  { href: '/admin/sheets', label: 'Export Data', icon: 'FileSpreadsheet', section: 'FINANCE & INSIGHTS' },
  { href: '/admin/access', label: 'Admin Access', icon: 'ShieldCheck', section: 'SETTINGS' },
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
        <AdminScopeGuard>{children}</AdminScopeGuard>
      </AppShell>
    </MotionRouteChrome>
  )
}
