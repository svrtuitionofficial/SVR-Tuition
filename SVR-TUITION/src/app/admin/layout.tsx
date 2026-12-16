import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { AppShell } from '@/components/ui/AppShell'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'
import { SidebarNav, NavItem } from '@/components/ui/SidebarNav'
import { AdminScopeGuard } from '@/components/admin/AdminScopeGuard'
import { AdminMfaWall } from '@/components/admin/AdminMfa'
import { adminNeedsMfa } from '@/lib/admin-mfa'

const navItems: NavItem[] = [
  { href: '/admin/attendance', label: 'Attendance', icon: 'ClipboardCheck', section: 'ACADEMICS', prefetch: false },
  { href: '/admin/homework', label: 'Homework', icon: 'BookOpen', section: 'ACADEMICS', prefetch: false },
  { href: '/admin/test-papers', label: 'Test Papers', icon: 'FileText', section: 'ACADEMICS', prefetch: false },
  { href: '/admin/quiz-builder', label: 'Quiz Builder', icon: 'ListChecks', section: 'ACADEMICS', prefetch: false },
  { href: '/admin/chat', label: 'Messages', icon: 'MessageSquare', section: 'ACADEMICS', prefetch: false },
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
  { href: '/admin/ai-paper', label: 'AI Paper Generator', icon: 'FileText', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/syllabus', label: 'Syllabus Tracker', icon: 'ListChecks', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/ask', label: 'Ask Your Data', icon: 'BarChart3', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/rewards', label: 'Rewards Store', icon: 'Award', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/admissions', label: 'Admissions', icon: 'Users', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/messaging', label: 'Messaging Hub', icon: 'Megaphone', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/approvals', label: 'Approvals', icon: 'ShieldCheck', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/audit', label: 'Audit Log', icon: 'History', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/security', label: 'Security & Backups', icon: 'ShieldCheck', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/health', label: 'System Health', icon: 'Gauge', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/growth', label: 'Growth Analytics', icon: 'BarChart3', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/fee-plans', label: 'Fee Plans', icon: 'CreditCard', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/reconcile', label: 'Bank Reconciliation', icon: 'Link2', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/payroll', label: 'Tutor Payroll', icon: 'Wallet', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/timetable', label: 'Timetable', icon: 'Calendar', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/marketing', label: 'Marketing Kit', icon: 'Megaphone', section: 'WORKSPACES', prefetch: false },
  { href: '/admin/id-cards', label: 'ID Cards & Certificates', icon: 'FileText', section: 'WORKSPACES', prefetch: false },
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
  if (await adminNeedsMfa()) return <AdminMfaWall />

  const sidebar = <SidebarNav user={user} items={navItems} role="admin" />

  return (
    <MotionRouteChrome>
      <AppShell sidebar={sidebar} role="admin" navItems={navItems}>
        <AdminScopeGuard>{children}</AdminScopeGuard>
      </AppShell>
    </MotionRouteChrome>
  )
}
