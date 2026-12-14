import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { AppShell } from '@/components/ui/AppShell'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'
import { SidebarNav, NavItem } from '@/components/ui/SidebarNav'
import { ParentSidebarExtras } from '@/components/parent/ParentSidebarExtras'

const navItems: NavItem[] = [
  { href: '/parent', label: 'Dashboard', icon: 'BarChart3', section: 'ACADEMIC OVERVIEW' },
  { href: '/parent/results', label: 'Results', icon: 'BookOpen', section: 'ACADEMIC OVERVIEW' },
  { href: '/parent/calendar', label: 'Calendar', icon: 'CalendarDays', section: 'SCHEDULE & ATTENDANCE' },
  { href: '/parent/attendance', label: 'Attendance', icon: 'Calendar', section: 'SCHEDULE & ATTENDANCE' },
  { href: '/parent/payments', label: 'Payments', icon: 'CreditCard', section: 'FEES & PAYMENTS' },
  { href: '/parent/insights', label: 'Progress Insights', icon: 'BarChart3', section: 'LEARNING & PROGRESS', prefetch: false },
  { href: '/parent/rewards', label: 'Streaks & Rewards', icon: 'Award', section: 'LEARNING & PROGRESS', prefetch: false },
]

export default async function ParentLayout({
  children,
}: {
  children: React.ReactNode
}) {
  const user = await getCurrentUser()
  
  if (!user || !['admin', 'parent'].includes(user.role)) {
    redirect('/login')
  }

  const sidebar = (
    <SidebarNav 
      user={user} 
      items={navItems} 
      role="parent" 
      extra={<ParentSidebarExtras />}
    />
  )

  return (
    <MotionRouteChrome>
      <AppShell sidebar={sidebar} role="parent" navItems={navItems}>
        {children}
      </AppShell>
    </MotionRouteChrome>
  )
}
