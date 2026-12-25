'use client'

import React from 'react'
import Link from 'next/link'
import { usePathname } from 'next/navigation'
import { 
  Loader2,
  SendHorizontal,
  LayoutDashboard,
  Users,
  UserCog,
  Calendar,
  Link2,
  BookOpen,
  CreditCard,
  BarChart3,
  FileSpreadsheet,
  CalendarDays,
  CalendarCheck2,
  ClipboardCheck,
  FileText,
  ListChecks,
  Award,
  MessageSquare,
  ClipboardList,
  GraduationCap,
  FolderOpen,
  Folder,
  Layers,
  Clock,
  X,
  FolderDown,
  FolderUp,
  MessageCircleQuestionMark,
  UsersRound,
  IndianRupee,
  FileChartColumn,
  Megaphone,
  UserRound,
  FileUp,
  Grid3x3,
  Wallet,
  Gauge,
  History,
  Search,
  ShieldCheck
} from 'lucide-react'
import { cn } from '@/lib/utils'
import { Profile } from '@/types/database'
import { Logo } from '@/components/ui/logo'
import { Button } from '@/components/ui/button'
import { SignOutButton } from '@/components/ui/SignOutButton'
import { HeaderNotificationBell } from '@/components/ui/HeaderNotificationBell'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { UserProfileDialog } from '@/components/profile/UserProfileDialog'
import { ThemeToggle } from '@/components/ui/ThemeToggle'
import { toast } from 'sonner'
import { m } from '@/lib/motion'
import { useVibration } from '@/hooks/use-vibration'
import { useAdminScope } from '@/hooks/use-admin-scope'
import { adminCanOpen } from '@/lib/admin-scope'

// Icon map for serializability (shared with BottomNav)
export const IconMap = {
  LayoutDashboard,
  Users,
  UserCog,
  Calendar,
  Link2,
  BookOpen,
  CreditCard,
  BarChart3,
  FileSpreadsheet,
  CalendarDays,
  CalendarCheck2,
  ClipboardCheck,
  FileText,
  ListChecks,
  Award,
  MessageSquare,
  ClipboardList,
  GraduationCap,
  FolderOpen,
  Folder,
  Layers,
  Clock,
  FolderDown,
  FolderUp,
  MessageCircleQuestionMark,
  UsersRound,
  IndianRupee,
  FileChartColumn,
  Megaphone,
  UserRound,
  FileUp,
  Grid3x3,
  Wallet,
  Gauge,
  History,
  Search,
  ShieldCheck
}

export interface NavItem {
  href: string
  label: string
  icon: keyof typeof IconMap
  /** Optional menu group heading (mirrors the mobile app's grouped menu sheet). */
  section?: string
  prefetch?: boolean
}

interface SidebarNavProps {
  user: Profile
  items: NavItem[]
  role?: 'admin' | 'tutor' | 'student' | 'parent'
  onItemClick?: () => void
  extra?: React.ReactNode
  onClose?: () => void
}

export function SidebarNav({ 
  user, 
  items: allItems, 
  role = 'student',
  onItemClick,
  extra,
  onClose
}: SidebarNavProps) {
  const pathname = usePathname()
  const adminScope = useAdminScope()
  // Sub-admins only see the workspaces they were granted (Flutter `adminCanOpen`).
  const items = React.useMemo(
    () => (role === 'admin' ? allItems.filter((item) => adminCanOpen(adminScope, item.href)) : allItems),
    [allItems, role, adminScope]
  )
  const [currentUser, setCurrentUser] = React.useState(user)
  const [isProfileOpen, setIsProfileOpen] = React.useState(false)
  const [isSendingReminders, setIsSendingReminders] = React.useState(false)
  const { lightClick } = useVibration()

  React.useEffect(() => {
    setCurrentUser(user)
  }, [user])

  const triggerManualReminders = async () => {
    lightClick()
    if (isSendingReminders) {
      return
    }

    setIsSendingReminders(true)

    try {
      const response = await fetch('/api/admin/payments/reminders', {
        method: 'POST',
      })

      const data = await response.json().catch(() => ({}))

      if (!response.ok) {
        throw new Error(data?.error || 'Failed to trigger reminders')
      }

      if (data?.skipped) {
        toast.message(data?.reason || 'No reminders were sent.')
        return
      }

      const sentEmails = Number(data?.sentEmails || 0)
      const remindersMarked = Number(data?.remindersMarked || 0)
      const failedEmails = Number(data?.failedEmails || 0)

      if (sentEmails <= 0) {
        const firstFailure = Array.isArray(data?.failures) && data.failures[0]?.reason
          ? ` ${data.failures[0].reason}`
          : ''
        toast.error(`No reminder emails were accepted by the mail server.${firstFailure}`)
        return
      }

      if (failedEmails > 0) {
        toast.message(`Fee reminders partial: ${sentEmails} accepted, ${failedEmails} failed, ${remindersMarked} student(s) covered.`)
        return
      }

      toast.success(`Fee reminders sent: ${sentEmails} email(s), ${remindersMarked} payment record(s) updated.`)
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Failed to trigger reminders'
      toast.error(message)
    } finally {
      setIsSendingReminders(false)
    }
  }

  // Role-specific theme colors
  const roleThemes = {
    admin: 'from-blue-600 to-indigo-600 shadow-blue-500/25',
    tutor: 'from-sky-600 to-cyan-600 shadow-sky-500/25',
    student: 'from-indigo-600 to-purple-600 shadow-indigo-500/25',
    parent: 'from-amber-600 to-orange-600 shadow-amber-500/25',
  }

  const roleText = {
    admin: 'text-blue-600 dark:text-blue-400',
    tutor: 'text-sky-600 dark:text-sky-400',
    student: 'text-indigo-600 dark:text-indigo-400',
    parent: 'text-amber-600 dark:text-amber-400',
  }

  return (
    <aside className="w-72 h-full flex flex-col bg-sidebar/95 lg:backdrop-blur-3xl border-r border-sidebar-border/50 shadow-2xl transition-all duration-300">
      {/* Brand Header with Close Button and Notifications */}
      <div className="p-5 border-b border-sidebar-border/50">
        <div className="flex items-center justify-between">
          <Logo size="md" variant="light" />
          <div className="flex items-center gap-1.5">
            <ThemeToggle className="hidden lg:flex" />
            <HeaderNotificationBell role={role} className="hidden lg:flex" />
            {onClose && (
              <button
                onClick={onClose}
                className="lg:hidden p-2.5 rounded-xl bg-sidebar-accent/60 text-sidebar-foreground/70 hover:bg-red-500/10 hover:text-red-500 transition-all duration-300 border border-sidebar-border/40 hover:border-red-500/20 active:scale-95"
                aria-label="Close sidebar"
              >
                <X size={18} />
              </button>
            )}
          </div>
        </div>
      </div>

      {/* Primary Navigation */}
      <nav className="flex-1 p-4 space-y-1 overflow-y-auto scrollbar-hide">
        {items.map((item, index) => {
          const isActive = pathname === item.href || 
            (item.href !== `/${role}` && pathname.startsWith(item.href))
          
          const Icon = IconMap[item.icon] || LayoutDashboard
          const showSection = !!item.section && (index === 0 || items[index - 1].section !== item.section)
          
          return (
            <React.Fragment key={item.href}>
            {showSection && (
              <p className={cn("px-4 pb-1 text-[11px] font-semibold tracking-wider text-sidebar-foreground/50", index > 0 && "pt-4")}>
                {item.section}
              </p>
            )}
            <Link
              href={item.href}
              prefetch={item.prefetch}
              onClick={() => {
                lightClick()
                onItemClick?.()
                onClose?.()
              }}
              className={cn(
                "group relative flex items-center gap-3 px-4 py-3 rounded-2xl text-sm font-medium transition-all duration-300 ease-out",
                isActive
                  ? cn("text-white bg-gradient-to-br", roleThemes[role])
                  : "text-sidebar-foreground/70 hover:bg-sidebar-accent hover:text-sidebar-foreground hover:translate-x-1"
              )}
            >
              <div className={cn(
                "p-2 rounded-xl transition-all duration-300",
                isActive 
                  ? "bg-white/20 text-white shadow-inner" 
                  : "bg-sidebar-accent group-hover:bg-sidebar-accent/80"
              )}>
                <Icon size={18} />
              </div>
              <span className="flex-1 truncate">{item.label}</span>
              
              {isActive && (
                <m.div 
                  layoutId="active-indicator"
                  className="absolute left-0 top-1/2 -translate-y-1/2 w-1.5 h-8 rounded-r-full bg-white/40"
                  transition={{ type: "spring", stiffness: 300, damping: 30 }}
                />
              )}
            </Link>
            </React.Fragment>
          )
        })}
      </nav>

      {/* Extra Role-Specific Content */}
      {extra && (
        <div className="p-4 border-t border-sidebar-border/30">
          {extra}
        </div>
      )}

      {/* User Session Footer */}
      <div className="p-4 border-t border-sidebar-border/50 space-y-3">
        {/* Profile Summary Card (Clickable to open Profile & Avatar Dialog) */}
        <button
          type="button"
          onClick={() => {
            lightClick()
            onClose?.()
            setIsProfileOpen(true)
          }}
          className="w-full text-left p-3 rounded-2xl bg-sidebar-accent/40 border border-sidebar-border/30 lg:backdrop-blur-sm group hover:bg-sidebar-accent/70 hover:border-indigo-300/50 dark:hover:border-indigo-700/50 transition-all duration-300 cursor-pointer shadow-2xs hover:shadow-md"
          title="Click to view/edit profile & avatar"
        >
          <div className="flex items-center gap-3">
            <UserAvatar
              avatarUrl={currentUser.avatar_url}
              name={currentUser.full_name || currentUser.email}
              role={role}
              size="md"
              animated={true}
              showStatus={true}
              isOnline={true}
              className="shrink-0"
            />
            <div className="flex-1 min-w-0">
              <div className="flex items-center justify-between gap-1">
                <p className="text-sm font-bold text-sidebar-foreground truncate capitalize group-hover:text-indigo-600 dark:group-hover:text-indigo-400 transition-colors">
                  {currentUser.full_name || role}
                </p>
              </div>
              <p className="text-xs text-muted-foreground truncate opacity-80">
                {currentUser.email}
              </p>
            </div>
          </div>
        </button>

        {/* User Profile & Avatar Customizer Dialog */}
        <UserProfileDialog
          user={currentUser}
          isOpen={isProfileOpen}
          onClose={() => setIsProfileOpen(false)}
          onProfileUpdated={(updatedProfile) => {
            setCurrentUser((prev) => ({ ...prev, ...updatedProfile }))
          }}
        />

        {/* Action Buttons */}
        <div className="flex items-center gap-2">
          <ThemeToggle className="h-12 w-12 rounded-2xl shrink-0" />

          {role === 'admin' && (
            <Button
              type="button"
              variant="outline"
              className="h-12 w-12 rounded-2xl border-sidebar-border text-sidebar-foreground/70 hover:text-blue-500 hover:bg-blue-500/10 hover:border-blue-500/20 transition-all duration-300 p-0"
              onClick={triggerManualReminders}
              disabled={isSendingReminders}
              title="Send fee reminders now"
              aria-label="Send fee reminders now"
            >
              {isSendingReminders ? (
                <Loader2 size={16} className="animate-spin" />
              ) : (
                <SendHorizontal size={16} />
              )}
            </Button>
          )}

          <SignOutButton
            className="w-full flex-1 justify-start gap-3 h-12 rounded-2xl border-sidebar-border text-sidebar-foreground/70 hover:text-red-500 hover:bg-red-500/10 hover:border-red-500/20 group transition-all duration-300"
            iconClassName="p-2 rounded-lg bg-sidebar-accent group-hover:bg-red-500/10 transition-colors"
            label="Sign Out"
            onBeforeSignOut={lightClick}
          />
        </div>
      </div>
    </aside>
  )
}
