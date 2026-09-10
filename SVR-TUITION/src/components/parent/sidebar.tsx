'use client'

import { useState, useEffect } from 'react'
import Link from 'next/link'
import { usePathname } from 'next/navigation'
import { createClient } from '@/lib/supabase/client'
import { Profile } from '@/types/database'
import { 
  Users,
  Calendar,
  CalendarDays,
  BookOpen,
  CreditCard,
  BarChart3,
  LogOut,
  ChevronLeft,
  ChevronRight,
  Eye,
  Menu,
  X,
  Trash2,
} from 'lucide-react'
import { cn } from '@/lib/utils'
import { Logo } from '@/components/ui/logo'
import { SignOutButton } from '@/components/ui/SignOutButton'
import { DeleteAccountModal } from '@/components/ui/DeleteAccountModal'

const navItems = [
  { 
    href: '/parent', 
    label: 'Dashboard', 
    icon: BarChart3,
    description: 'Overview of your child\'s progress'
  },
  {
    href: '/parent/calendar',
    label: 'Calendar',
    icon: CalendarDays,
    description: 'Classes, exams, homework and fees'
  },
  { 
    href: '/parent/attendance', 
    label: 'Attendance', 
    icon: Calendar,
    description: 'View attendance records'
  },
  { 
    href: '/parent/results', 
    label: 'Results', 
    icon: BookOpen,
    description: 'View exam results & grades'
  },
  { 
    href: '/parent/payments', 
    label: 'Payments', 
    icon: CreditCard,
    description: 'View payment history'
  },
]

export function ParentSidebar() {
  const pathname = usePathname()
  const [collapsed, setCollapsed] = useState(false)
  const [mobileOpen, setMobileOpen] = useState(false)
  const [showDeleteModal, setShowDeleteModal] = useState(false)
  const [profile, setProfile] = useState<Profile | null>(null)
  const [linkedStudents, setLinkedStudents] = useState<Profile[]>([])
  const [supabase] = useState(() => createClient())

  useEffect(() => {
    async function loadProfile() {
      const { data: { user } } = await supabase.auth.getUser()
      if (user) {
        const { data } = await supabase
          .from('profiles')
          .select('*')
          .eq('id', user.id)
          .single()
        
        if (data) {
          setProfile(data as Profile)
          
          // Load linked students
          const { data: links } = await supabase
            .from('parent_student')
            .select('student_id')
            .eq('parent_id', user.id)
          
          if (links && links.length > 0) {
            const studentIds = links.map((l: { student_id: string }) => l.student_id)
            const { data: students } = await supabase
              .from('profiles')
              .select('*')
              .in('id', studentIds)
            
            if (students) {
              setLinkedStudents(students as Profile[])
            }
          }
        }
      }
    }
    loadProfile()
  }, [supabase])

  useEffect(() => {
    setMobileOpen(false)
  }, [pathname])

  return (
    <>
      <button
        className="lg:hidden fixed top-4 left-4 z-[60] p-3 rounded-xl bg-slate-900/90 border border-slate-700 text-slate-100 shadow-lg"
        onClick={() => setMobileOpen((open) => !open)}
        aria-label={mobileOpen ? 'Close navigation menu' : 'Open navigation menu'}
      >
        {mobileOpen ? <X className="w-5 h-5" /> : <Menu className="w-5 h-5" />}
      </button>

      <aside 
        className={cn(
          "fixed left-0 top-0 h-full bg-gradient-to-b from-slate-900 via-slate-900 to-slate-950 text-white transition-all duration-300 z-50 flex flex-col shadow-2xl border-r border-slate-800/50 transform",
          collapsed ? "w-72 lg:w-20" : "w-72",
          mobileOpen ? "translate-x-0" : "-translate-x-full lg:translate-x-0"
        )}
      >
      {/* Header */}
      <div className="p-4 border-b border-slate-800/50">
        <div className="flex items-center justify-between">
          {!collapsed && (
            <Logo size="md" variant="dark" />
          )}
          <button
            onClick={() => setCollapsed(!collapsed)}
            className="hidden lg:inline-flex p-2 hover:bg-slate-800/50 rounded-lg transition-colors"
            aria-label={collapsed ? 'Expand sidebar' : 'Collapse sidebar'}
          >
            {collapsed ? <ChevronRight className="w-5 h-5" /> : <ChevronLeft className="w-5 h-5" />}
          </button>
        </div>
      </div>

      {/* User Info */}
      {profile && !collapsed && (
        <div className="p-4 border-b border-slate-800/50">
          <div className="flex items-center gap-3 p-3 rounded-xl bg-slate-800/30">
            <div className="w-10 h-10 rounded-full bg-gradient-to-br from-amber-400 to-orange-500 flex items-center justify-center text-white font-semibold shadow-lg">
              {profile.full_name?.[0]?.toUpperCase() || 'P'}
            </div>
            <div className="flex-1 min-w-0">
              <p className="font-medium truncate text-slate-200">{profile.full_name || 'Parent'}</p>
              <p className="text-xs text-slate-400 truncate">{profile.email}</p>
            </div>
          </div>
        </div>
      )}

      {/* Linked Students */}
      {linkedStudents.length > 0 && !collapsed && (
        <div className="p-4 border-b border-slate-800/50">
          <p className="text-xs text-slate-400 uppercase tracking-wider mb-2">Linked Students</p>
          <div className="space-y-2">
            {linkedStudents.map(student => (
              <div key={student.id} className="flex items-center gap-2 p-2 rounded-lg bg-slate-800/20">
                <div className="w-8 h-8 rounded-full bg-gradient-to-br from-blue-400 to-cyan-500 flex items-center justify-center text-white text-sm font-medium">
                  {student.full_name?.[0]?.toUpperCase() || 'S'}
                </div>
                <span className="text-sm text-slate-300 truncate">{student.full_name}</span>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* Navigation */}
      <nav className="flex-1 p-4 overflow-y-auto">
        <ul className="space-y-2">
          {navItems.map((item) => {
            const isActive = pathname === item.href
            return (
              <li key={item.href}>
                <Link
                  href={item.href}
                  onClick={() => setMobileOpen(false)}
                  aria-current={isActive ? 'page' : undefined}
                  className={cn(
                    "flex items-center gap-3 px-4 py-3 rounded-xl transition-all duration-200 group relative overflow-hidden",
                    isActive 
                      ? "bg-gradient-to-r from-amber-500/20 to-orange-500/20 text-white shadow-lg" 
                      : "hover:bg-slate-800/50 text-slate-400 hover:text-white"
                  )}
                >
                  {isActive && (
                    <div className="absolute left-0 top-0 bottom-0 w-1 bg-gradient-to-b from-amber-400 to-orange-500 rounded-r-full" />
                  )}
                  <item.icon className={cn(
                    "w-5 h-5 flex-shrink-0 transition-transform group-hover:scale-110",
                    isActive && "text-amber-400"
                  )} />
                  {!collapsed && (
                    <div className="flex-1 min-w-0">
                      <span className="font-medium">{item.label}</span>
                      {isActive && (
                        <p className="text-xs text-slate-400 truncate">{item.description}</p>
                      )}
                    </div>
                  )}
                </Link>
              </li>
            )
          })}
        </ul>
      </nav>

      {/* Read-only Notice */}
      {!collapsed && (
        <div className="p-4 mx-4 mb-4 rounded-xl bg-amber-500/10 border border-amber-500/20">
          <div className="flex items-start gap-2">
            <Eye className="w-4 h-4 text-amber-400 mt-0.5" />
            <div>
              <p className="text-xs font-medium text-amber-400">View-Only Access</p>
              <p className="text-xs text-slate-400 mt-1">
                You can view your child&apos;s records but cannot make changes.
              </p>
            </div>
          </div>
        </div>
      )}

      {/* Sign Out & Delete Account */}
      <div className="p-4 border-t border-slate-800/50 space-y-2">
        <SignOutButton
          variant="ghost"
          label="Sign Out"
          collapsed={collapsed}
          className={cn(
            "flex items-center gap-3 w-full px-4 py-3 rounded-xl text-slate-400 hover:text-white hover:bg-red-500/10 transition-all duration-200 group",
            collapsed && "justify-center"
          )}
          iconClassName="group-hover:text-red-400 transition-colors"
        />
        {!collapsed && profile && (
          <button
            type="button"
            onClick={() => setShowDeleteModal(true)}
            className="flex w-full items-center justify-start gap-2 rounded-lg px-4 py-1.5 text-xs text-slate-400 hover:text-destructive hover:bg-destructive/10 transition-colors"
          >
            <Trash2 size={14} />
            <span>Delete account</span>
          </button>
        )}
      </div>
      </aside>

      {profile && (
        <DeleteAccountModal
          isOpen={showDeleteModal}
          onClose={() => setShowDeleteModal(false)}
          userEmail={profile.email}
        />
      )}

      {mobileOpen && (
        <button
          className="fixed inset-0 bg-black/60 z-40 lg:hidden"
          onClick={() => setMobileOpen(false)}
          aria-label="Close sidebar overlay"
        />
      )}
    </>
  )
}
