import { getCurrentUser } from '@/app/auth/actions'
import { redirect } from 'next/navigation'
import { AppShell } from '@/components/ui/AppShell'
import { MotionRouteChrome } from '@/components/ui/MotionRouteChrome'
import { SidebarNav, NavItem } from '@/components/ui/SidebarNav'
import { ParentSidebarExtras } from '@/components/parent/ParentSidebarExtras'
import { 
  BarChart3, 
  CalendarDays, 
  Calendar, 
  BookOpen, 
  CreditCard 
} from 'lucide-react'

const navItems: NavItem[] = [
  { 
    href: '/parent', 
    label: 'Dashboard', 
    icon: 'BarChart3' 
  },
  {
    href: '/parent/calendar',
    label: 'Calendar',
    icon: 'CalendarDays'
  },
  { 
    href: '/parent/attendance', 
    label: 'Attendance', 
    icon: 'Calendar' 
  },
  { 
    href: '/parent/results', 
    label: 'Results', 
    icon: 'BookOpen' 
  },
  { 
    href: '/parent/payments', 
    label: 'Payments', 
    icon: 'CreditCard' 
  },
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
