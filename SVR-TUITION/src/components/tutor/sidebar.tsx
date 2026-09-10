'use client'

import Link from 'next/link'
import { usePathname } from 'next/navigation'
import { Profile } from '@/types/database'
import { cn } from '@/lib/utils'
import { 
  LayoutDashboard, 
  Calendar,
  CalendarDays,
  ClipboardCheck,
  FileText,
  BookOpen,
  Award,
  MessageSquare,
  ListChecks,
  Menu,
  X,
  Trash2,
} from 'lucide-react'
import { useState } from 'react'
import { Logo } from '@/components/ui/logo'
import { SignOutButton } from '@/components/ui/SignOutButton'
import { DeleteAccountModal } from '@/components/ui/DeleteAccountModal'

interface TutorSidebarProps {
  user: Profile
}

const navItems = [
  { href: '/tutor', label: 'Dashboard', icon: LayoutDashboard },
  { href: '/tutor/calendar', label: 'Calendar', icon: CalendarDays },
  { href: '/tutor/batches', label: 'My Batches', icon: Calendar },
  { href: '/tutor/attendance', label: 'Attendance', icon: ClipboardCheck },
  { href: '/tutor/test-papers', label: 'Test Papers', icon: FileText },
  { href: '/tutor/quiz-builder', label: 'Quiz Builder', icon: ListChecks },
  { href: '/tutor/marks', label: 'Marks Entry', icon: Award },
  { href: '/tutor/homework', label: 'Homework', icon: BookOpen },
  { href: '/tutor/chat', label: 'Messages', icon: MessageSquare },
]

export function TutorSidebar({ user }: TutorSidebarProps) {
  const pathname = usePathname()
  const [mobileOpen, setMobileOpen] = useState(false)
  const [showDeleteModal, setShowDeleteModal] = useState(false)

  return (
    <>
      <button
        className="fixed left-4 top-4 z-50 rounded-2xl border border-white/60 bg-white/85 p-3 text-slate-700 shadow-xl shadow-slate-300/35 backdrop-blur-xl transition-all duration-300 hover:-translate-y-0.5 hover:shadow-2xl active:scale-95 dark:border-slate-700 dark:bg-slate-900/90 dark:text-slate-200 dark:shadow-slate-900/50 lg:hidden"
        onClick={() => setMobileOpen(!mobileOpen)}
        aria-label={mobileOpen ? 'Close navigation menu' : 'Open navigation menu'}
      >
        <span className="block transition-transform duration-300">
          {mobileOpen ? <X size={22} /> : <Menu size={22} />}
        </span>
      </button>

      <aside
        className={cn(
          'fixed inset-y-0 left-0 z-40 w-72 border-r border-slate-200/70 bg-gradient-to-b from-white via-slate-50 to-cyan-50/70 backdrop-blur-xl transition-all duration-300 ease-out dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950 lg:static',
          mobileOpen ? "translate-x-0 shadow-2xl" : "-translate-x-full lg:translate-x-0"
        )}
      >
        <div className="flex flex-col h-full">
          <div className="border-b border-slate-200/70 p-6 dark:border-slate-800">
            <Logo size="md" />
          </div>

          <nav className="flex-1 space-y-1.5 overflow-y-auto p-4 scrollbar-hide">
            {navItems.map((item, index) => {
              const isActive = pathname === item.href || 
                (item.href !== '/tutor' && pathname.startsWith(item.href))
              return (
                <Link
                  key={item.href}
                  href={item.href}
                  onClick={() => setMobileOpen(false)}
                  aria-current={isActive ? 'page' : undefined}
                  style={{ animationDelay: `${index * 50}ms` }}
                  className={cn(
                    'group relative flex items-center gap-3 rounded-2xl px-4 py-3 text-sm font-medium transition-all duration-300 ease-out animate-fade-in',
                    isActive
                      ? 'bg-gradient-to-r from-sky-500 to-cyan-500 text-white shadow-lg shadow-sky-500/25 dark:from-cyan-500 dark:to-sky-500'
                      : 'text-slate-600 hover:bg-white/80 hover:text-slate-900 hover:shadow-md dark:text-slate-300 dark:hover:bg-slate-800/90 dark:hover:text-slate-100'
                  )}
                >
                  {isActive && (
                    <div className="absolute -left-1 top-1/2 h-9 w-1.5 -translate-y-1/2 rounded-r-full bg-cyan-300 dark:bg-cyan-400" />
                  )}
                  <div className={cn(
                    'rounded-xl p-2 transition-all duration-300',
                    isActive 
                      ? 'bg-white/20 text-white shadow-inner dark:bg-slate-900/10 dark:text-slate-900' 
                      : 'bg-slate-200/80 text-slate-600 group-hover:bg-slate-300/80 dark:bg-slate-800 dark:text-slate-300 dark:group-hover:bg-slate-700'
                  )}>
                    <item.icon size={18} />
                  </div>
                  {item.label}
                </Link>
              )
            })}
          </nav>

          <div className="border-t border-slate-200/70 p-4 dark:border-slate-800">
            <div className="mb-4 rounded-2xl border border-slate-200/80 bg-white/80 p-4 dark:border-slate-700 dark:bg-slate-900/80">
              <div className="flex items-center gap-3">
                <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-gradient-to-br from-slate-800 to-slate-600 dark:from-slate-100 dark:to-slate-300">
                  <span className="text-sm font-bold text-white dark:text-slate-900">
                    {user.full_name?.charAt(0)?.toUpperCase() || user.email.charAt(0).toUpperCase()}
                  </span>
                </div>
                <div className="flex-1 min-w-0">
                  <p className="truncate text-sm font-semibold text-slate-900 dark:text-slate-100">
                    {user.full_name || 'Tutor'}
                  </p>
                  <p className="truncate text-xs text-slate-500 dark:text-slate-400">
                    {user.email}
                  </p>
                </div>
              </div>
            </div>
            <SignOutButton
              className="h-11 w-full justify-start gap-2 border-slate-300 text-slate-700 hover:bg-white dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800"
              label="Sign out"
            />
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

      {mobileOpen && (
        <div
          className="fixed inset-0 z-30 bg-slate-950/60 backdrop-blur-sm lg:hidden"
          onClick={() => setMobileOpen(false)}
        />
      )}
    </>
  )
}
