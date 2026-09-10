'use client'

import Link from 'next/link'
import { usePathname } from 'next/navigation'
import { Profile } from '@/types/database'
import { cn } from '@/lib/utils'
import {
  LayoutDashboard,
  Users,
  Calendar,
  UserCog,
  BookOpen,
  CreditCard,
  BarChart3,
  Link2,
  Menu,
  X,
  FileSpreadsheet
} from 'lucide-react'
import { useState } from 'react'
import { Logo } from '@/components/ui/logo'
import { SignOutButton } from '@/components/ui/SignOutButton'

interface AdminSidebarProps {
  user: Profile
}

const navItems = [
  { href: '/admin', label: 'Dashboard', icon: LayoutDashboard },
  { href: '/admin/students', label: 'Students', icon: Users },
  { href: '/admin/tutors', label: 'Tutors', icon: UserCog },
  { href: '/admin/batches', label: 'Batches', icon: Calendar },
  { href: '/admin/linking', label: 'Link Audit', icon: Link2 },
  { href: '/admin/exams', label: 'Exams', icon: BookOpen },
  { href: '/admin/payments', label: 'Payments', icon: CreditCard },
  { href: '/admin/analytics', label: 'Analytics', icon: BarChart3 },
  { href: '/admin/sheets', label: 'Export Data', icon: FileSpreadsheet },
]

export function AdminSidebar({ user }: AdminSidebarProps) {
  const pathname = usePathname()
  const [mobileOpen, setMobileOpen] = useState(false)

  return (
    <>
      {/* Mobile menu button */}
      <button
        className="lg:hidden fixed top-4 left-4 z-50 p-3 rounded-xl glass border border-white/20 shadow-lg transition-all duration-300 ease-out hover:shadow-xl active:scale-95"
        onClick={() => setMobileOpen(!mobileOpen)}
      >
        <span className="transition-transform duration-300 block text-foreground">
          {mobileOpen ? <X size={22} /> : <Menu size={22} />}
        </span>
      </button>

      {/* Sidebar */}
      <aside
        className={cn(
          "fixed lg:static inset-y-0 left-0 z-40 w-72 bg-sidebar/95 backdrop-blur-xl border-r border-sidebar-border/50 transform transition-all duration-300 ease-out",
          mobileOpen ? "translate-x-0 shadow-2xl" : "-translate-x-full lg:translate-x-0"
        )}
      >
        <div className="flex flex-col h-full">
          <div className="p-6 border-b border-sidebar-border/50">
            <Logo size="md" variant="light" />
          </div>

          {/* Navigation */}
          <nav className="flex-1 p-4 space-y-1.5 overflow-y-auto scrollbar-hide">
            {navItems.map((item, index) => {
              const isActive = pathname === item.href || 
                (item.href !== '/admin' && pathname.startsWith(item.href))
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  onClick={() => setMobileOpen(false)}
                  style={{ animationDelay: `${index * 50}ms` }}
                  className={cn(
                    "relative flex items-center gap-3 px-4 py-3.5 rounded-xl text-sm font-medium transition-all duration-200 ease-out animate-fade-in group",
                    isActive
                      ? "bg-gradient-to-r from-blue-500/10 to-indigo-500/10 text-blue-700 dark:text-blue-400"
                      : "text-sidebar-foreground/70 hover:bg-sidebar-accent hover:text-sidebar-foreground hover:translate-x-1"
                  )}
                >
                  {isActive && (
                    <div className="absolute left-0 top-1/2 -translate-y-1/2 w-1 h-8 rounded-r-full bg-gradient-to-b from-blue-500 to-indigo-500" />
                  )}
                  <div className={cn(
                    "p-2 rounded-lg transition-all duration-200",
                    isActive 
                      ? "bg-gradient-to-br from-blue-500 to-indigo-500 text-white shadow-lg shadow-blue-600/25" 
                      : "bg-sidebar-accent group-hover:bg-sidebar-accent/80"
                  )}>
                    <item.icon size={18} />
                  </div>
                  {item.label}
                </Link>
              )
            })}
          </nav>

          {/* User section */}
          <div className="p-4 border-t border-sidebar-border/50">
            <div className="glass rounded-xl p-4 mb-4">
              <div className="flex items-center gap-3">
                <div className="w-11 h-11 rounded-xl bg-gradient-to-br from-blue-500 to-indigo-500 flex items-center justify-center shadow-lg shadow-blue-500/20">
                  <span className="text-sm font-bold text-white">
                    {user.full_name?.charAt(0)?.toUpperCase() || user.email.charAt(0).toUpperCase()}
                  </span>
                </div>
                <div className="flex-1 min-w-0">
                  <p className="text-sm font-semibold text-sidebar-foreground truncate">
                    {user.full_name || 'Admin'}
                  </p>
                  <p className="text-xs text-muted-foreground truncate">
                    {user.email}
                  </p>
                </div>
              </div>
            </div>
            <SignOutButton className="w-full justify-start gap-2 h-11" label="Sign out" />
          </div>
        </div>
      </aside>

      {/* Mobile overlay */}
      {mobileOpen && (
        <div
          className="fixed inset-0 bg-black/60 z-30 lg:hidden animate-fade-in backdrop-blur-sm"
          onClick={() => setMobileOpen(false)}
        />
      )}
    </>
  )
}
