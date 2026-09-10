'use client'

import Link from 'next/link'
import { usePathname } from 'next/navigation'
import { Profile } from '@/types/database'
import { cn } from '@/lib/utils'
import { 
  LayoutDashboard, 
  CalendarDays,
  ClipboardCheck,
  ClipboardList,
  FileText,
  BookOpen,
  BarChart3,
  MessageSquare,
  CreditCard,
  Menu,
  X,
  Trash2,
} from 'lucide-react'
import { useState } from 'react'
import { Logo } from '@/components/ui/logo'
import { SignOutButton } from '@/components/ui/SignOutButton'
import { DeleteAccountModal } from '@/components/ui/DeleteAccountModal'

interface StudentSidebarProps {
  user: Profile
}

const navItems = [
  { href: '/student', label: 'Dashboard', icon: LayoutDashboard },
  { href: '/student/calendar', label: 'Calendar', icon: CalendarDays },
  { href: '/student/attendance', label: 'Attendance', icon: ClipboardCheck },
  { href: '/student/test-papers', label: 'Test Papers', icon: FileText },
  { href: '/student/exams', label: 'Exam Timetable', icon: ClipboardList },
  { href: '/student/homework', label: 'Homework', icon: BookOpen },
  { href: '/student/results', label: 'Results', icon: BarChart3 },
  { href: '/student/chat', label: 'Messages', icon: MessageSquare },
  { href: '/student/payments', label: 'Payments', icon: CreditCard },
]

export function StudentSidebar({ user }: StudentSidebarProps) {
  const pathname = usePathname()
  const [mobileOpen, setMobileOpen] = useState(false)
  const [showDeleteModal, setShowDeleteModal] = useState(false)

  return (
    <>
      {/* Mobile menu button */}
      <button
        className="lg:hidden fixed left-4 top-4 z-50 rounded-2xl border border-slate-200/80 bg-white/90 p-3 text-slate-700 shadow-lg backdrop-blur-xl transition-all duration-300 ease-out hover:-translate-y-0.5 hover:shadow-xl dark:border-slate-700/80 dark:bg-slate-900/90 dark:text-slate-200"
        onClick={() => setMobileOpen(!mobileOpen)}
        aria-label={mobileOpen ? 'Close navigation menu' : 'Open navigation menu'}
      >
        <span className="block transition-transform duration-300">
          {mobileOpen ? <X size={22} /> : <Menu size={22} />}
        </span>
      </button>

      {/* Sidebar */}
      <aside
        className={cn(
          "fixed inset-y-0 left-0 z-40 w-72 border-r border-slate-200/70 bg-gradient-to-b from-slate-50/95 via-white/90 to-cyan-50/85 backdrop-blur-xl transition-all duration-300 ease-out dark:border-slate-800/70 dark:from-slate-950/95 dark:via-slate-900/90 dark:to-slate-950/95 lg:static",
          mobileOpen ? "translate-x-0 shadow-2xl" : "-translate-x-full lg:translate-x-0"
        )}
      >
        <div className="flex flex-col h-full">
          <div className="border-b border-slate-200/70 p-6 dark:border-slate-800/80">
            <Logo size="md" />
          </div>

          {/* Navigation */}
          <nav className="scrollbar-hide flex-1 space-y-1.5 overflow-y-auto p-4">
            {navItems.map((item, index) => {
              const isActive = pathname === item.href || 
                (item.href !== '/student' && pathname.startsWith(item.href))
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  onClick={() => setMobileOpen(false)}
                  aria-current={isActive ? 'page' : undefined}
                  style={{ animationDelay: `${index * 50}ms` }}
                  className={cn(
                    "group relative flex items-center gap-3 rounded-xl px-4 py-3.5 text-sm font-medium transition-all duration-200 ease-out animate-fade-in",
                    isActive
                      ? "bg-gradient-to-r from-cyan-500/15 to-blue-500/15 text-cyan-800 shadow-sm dark:text-cyan-300"
                      : "text-slate-600 hover:translate-x-1 hover:bg-slate-100/85 hover:text-slate-900 dark:text-slate-300 dark:hover:bg-slate-800/70 dark:hover:text-slate-100"
                  )}
                >
                  {isActive && (
                    <div className="absolute left-0 top-1/2 h-8 w-1 -translate-y-1/2 rounded-r-full bg-gradient-to-b from-cyan-500 to-blue-500" />
                  )}
                  <div className={cn(
                    "rounded-lg p-2 transition-all duration-200",
                    isActive 
                      ? "bg-gradient-to-br from-cyan-500 to-blue-600 text-white shadow-lg shadow-cyan-500/25" 
                      : "bg-slate-100 text-slate-600 group-hover:bg-slate-200 dark:bg-slate-800 dark:text-slate-300 dark:group-hover:bg-slate-700"
                  )}>
                    <item.icon size={18} />
                  </div>
                  {item.label}
                </Link>
              )
            })}
          </nav>

          {/* User section */}
          <div className="border-t border-slate-200/80 p-4 dark:border-slate-800/80">
            <div className="mb-4 rounded-xl border border-slate-200/80 bg-white/70 p-4 dark:border-slate-700 dark:bg-slate-900/70">
              <div className="flex items-center gap-3">
                <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-gradient-to-br from-cyan-500 to-blue-600 shadow-lg shadow-cyan-500/20">
                  <span className="text-sm font-bold text-white">
                    {user.full_name?.charAt(0)?.toUpperCase() || user.email.charAt(0).toUpperCase()}
                  </span>
                </div>
                <div className="flex-1 min-w-0">
                  <p className="truncate text-sm font-semibold text-slate-900 dark:text-slate-100">
                    {user.full_name || 'Student'}
                  </p>
                  <p className="truncate text-xs text-slate-500 dark:text-slate-400">
                    {user.email}
                  </p>
                </div>
              </div>
            </div>
            <SignOutButton className="h-11 w-full justify-start gap-2" label="Sign out" />
            <button
              type="button"
              onClick={() => setShowDeleteModal(true)}
              className="mt-2 flex w-full items-center justify-start gap-2 rounded-lg px-3 py-1.5 text-xs text-muted-foreground hover:text-destructive hover:bg-destructive/10 transition-colors"
            >
              <Trash2 size={14} />
              <span>Delete account</span>
            </button>
          </div>
        </div>
      </aside>

      <DeleteAccountModal
        isOpen={showDeleteModal}
        onClose={() => setShowDeleteModal(false)}
        userEmail={user.email}
      />

      {/* Mobile overlay */}
      {mobileOpen && (
        <div
          className="fixed inset-0 z-30 animate-fade-in bg-black/60 backdrop-blur-sm lg:hidden"
          onClick={() => setMobileOpen(false)}
        />
      )}
    </>
  )
}
