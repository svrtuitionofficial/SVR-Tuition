'use client'

import React from 'react'
import Link from 'next/link'
import { usePathname } from 'next/navigation'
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
  CalendarDays,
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
  Clock
} from 'lucide-react'
import { cn } from '@/lib/utils'
import { NavItem } from '@/components/ui/SidebarNav'
import { m } from '@/lib/motion'
import { useVibration } from '@/hooks/use-vibration'

const IconMap = {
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
  Clock
}

interface BottomNavProps {
  items: NavItem[]
  role?: 'admin' | 'tutor' | 'student' | 'parent'
}

type RoleKey = NonNullable<BottomNavProps['role']>

interface MobileTabRule {
  mobileLabel: string
  labelMatches?: string[]
  hrefMatches?: string[]
  includeRoleRoot?: boolean
}

const ROLE_MOBILE_TAB_RULES: Record<RoleKey, MobileTabRule[]> = {
  admin: [
    { mobileLabel: 'Home', labelMatches: ['dashboard'], includeRoleRoot: true },
    { mobileLabel: 'Students', labelMatches: ['students'], hrefMatches: ['students'] },
    { mobileLabel: 'Tutors', labelMatches: ['tutors'], hrefMatches: ['tutors'] },
    { mobileLabel: 'Batches', labelMatches: ['batches'], hrefMatches: ['batches'] },
    { mobileLabel: 'Pay', labelMatches: ['payments'], hrefMatches: ['payments'] },
  ],
  tutor: [
    { mobileLabel: 'Dashboard', labelMatches: ['dashboard'], includeRoleRoot: true },
    { mobileLabel: 'Papers', labelMatches: ['papers', 'test papers', 'question papers'], hrefMatches: ['papers', 'test-papers', 'question-papers'] },
    { mobileLabel: 'Homework', labelMatches: ['homework'], hrefMatches: ['homework'] },
    { mobileLabel: 'Results', labelMatches: ['marks', 'results'], hrefMatches: ['marks', 'results'] },
    { mobileLabel: 'Messages', labelMatches: ['messages', 'chat'], hrefMatches: ['chat', 'messages'] },
  ],
  student: [
    { mobileLabel: 'Dashboard', labelMatches: ['dashboard'], includeRoleRoot: true },
    { mobileLabel: 'Papers', labelMatches: ['academic papers', 'papers hub', 'papers', 'test papers', 'question papers'], hrefMatches: ['papers', 'test-papers', 'question-papers'] },
    { mobileLabel: 'Homework', labelMatches: ['homework'], hrefMatches: ['homework'] },
    { mobileLabel: 'Results', labelMatches: ['results', 'marks'], hrefMatches: ['results', 'marks'] },
    { mobileLabel: 'Messages', labelMatches: ['messages', 'chat'], hrefMatches: ['chat', 'messages'] },
  ],
  parent: [
    { mobileLabel: 'Dashboard', labelMatches: ['dashboard'], includeRoleRoot: true },
    { mobileLabel: 'Calendar', labelMatches: ['calendar'], hrefMatches: ['calendar'] },
    { mobileLabel: 'Attendance', labelMatches: ['attendance'], hrefMatches: ['attendance'] },
    { mobileLabel: 'Results', labelMatches: ['results'], hrefMatches: ['results'] },
    { mobileLabel: 'Payments', labelMatches: ['payments'], hrefMatches: ['payments'] },
  ],
}

const normalizeText = (value: string) => value.toLowerCase().replace(/[-_]/g, ' ').trim()

export function BottomNav({ items, role = 'student' }: BottomNavProps) {
  const pathname = usePathname()
  const { lightClick } = useVibration()

  // Role-specific theme colors (matching SidebarNav)
  const roleThemes = {
    admin: 'text-blue-600 dark:text-blue-400 bg-blue-500/10 dark:bg-blue-500/15',
    tutor: 'text-sky-600 dark:text-sky-400 bg-sky-500/10 dark:bg-sky-500/15',
    student: 'text-indigo-600 dark:text-indigo-400 bg-indigo-500/10 dark:bg-indigo-500/15',
    parent: 'text-amber-600 dark:text-amber-400 bg-amber-500/10 dark:bg-amber-500/15',
  }

  const roleGradients = {
    admin: 'from-blue-600 to-indigo-600',
    tutor: 'from-sky-600 to-cyan-600',
    student: 'from-indigo-600 to-purple-600',
    parent: 'from-amber-600 to-orange-600',
  }

  const displayItems = React.useMemo(() => {
    const used = new Set<string>()
    const rolePrefix = `/${role}`
    const roleItems = items.filter((item) => item.href === rolePrefix || item.href.startsWith(`${rolePrefix}/`))
    const tabRules = ROLE_MOBILE_TAB_RULES[role]

    const pick = (
      matcher: (item: NavItem) => boolean,
      mobileLabel?: string
    ) => {
      const found = items.find((item) => !used.has(item.href) && matcher(item))
      if (!found) return null
      used.add(found.href)
      return mobileLabel ? { ...found, label: mobileLabel } : found
    }

    const hasLabel = (item: NavItem, value: string) => normalizeText(item.label).includes(normalizeText(value))
    const hasHrefSegment = (item: NavItem, segment: string) => normalizeText(item.href).includes(normalizeText(segment))
    const isRoleItem = (item: NavItem) => item.href === rolePrefix || item.href.startsWith(`${rolePrefix}/`)

    const matchedTabs = tabRules
      .map((rule) =>
        pick(
          (item) => {
            if (!isRoleItem(item)) return false

            if (rule.includeRoleRoot && item.href === rolePrefix) {
              return true
            }

            const matchesLabel =
              rule.labelMatches?.some((value) => hasLabel(item, value)) ?? false
            const matchesHref =
              rule.hrefMatches?.some((value) => hasHrefSegment(item, value)) ?? false

            return matchesLabel || matchesHref
          },
          rule.mobileLabel
        )
      )
      .filter((item): item is NavItem => item !== null)

    const fallbackTabs = roleItems
      .filter((item) => !used.has(item.href))
      .slice(0, Math.max(0, 5 - matchedTabs.length))

    return [...matchedTabs, ...fallbackTabs].slice(0, 5)
  }, [items, role])

  const isActivePath = (href: string) => {
    if (pathname === href) return true
    if (href === `/${role}`) return pathname === href
    if (href.endsWith('/papers')) {
      return (
        pathname === href ||
        pathname.startsWith(`${href}/`) ||
        pathname.startsWith(`/${role}/test-papers`) ||
        pathname.startsWith(`/${role}/question-papers`)
      )
    }
    return pathname.startsWith(`${href}/`)
  }

  if (displayItems.length === 0) {
    return null
  }

  return (
    <nav className="fixed bottom-0 left-0 right-0 z-40 overflow-hidden border-t border-slate-200/80 dark:border-slate-800/80 bg-white/90 dark:bg-slate-950/90 pb-[env(safe-area-inset-bottom)] shadow-[0_-8px_30px_rgb(0,0,0,0.06)] backdrop-blur-2xl lg:hidden select-none gpu-layer">
      <div className="mx-auto h-16 w-full max-w-md px-2">
        <div className="grid h-full grid-cols-5 items-center gap-1">
        {displayItems.map((item) => {
          const isActive = isActivePath(item.href)
          const Icon = IconMap[item.icon] || LayoutDashboard

          return (
            <Link
              key={item.href}
              href={item.href}
              onClick={() => lightClick()}
              aria-current={isActive ? 'page' : undefined}
              className={cn(
                "relative flex min-w-0 h-13 flex-col items-center justify-center rounded-2xl px-1 transition-all duration-200 active:scale-95",
                isActive 
                  ? "text-indigo-600 dark:text-indigo-400 font-bold bg-indigo-50/80 dark:bg-indigo-950/50" 
                  : "text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white"
              )}
            >
              {isActive && (
                <m.div
                  layoutId="bottom-nav-active"
                  className={cn(
                    "absolute top-0 inset-x-3 h-1 rounded-b-full bg-gradient-to-r",
                    roleGradients[role]
                  )}
                  transition={{ type: 'spring', stiffness: 450, damping: 36 }}
                />
              )}

              <div className={cn(
                "relative rounded-xl p-1 transition-all duration-200",
                isActive ? "scale-110 text-indigo-600 dark:text-indigo-400" : "scale-100"
              )}>
                <Icon size={19} strokeWidth={isActive ? 2.5 : 2} />
              </div>
              
              <span className={cn(
                "mt-0.5 max-w-full truncate px-0.5 text-[10px] font-bold leading-tight",
                isActive ? "text-indigo-600 dark:text-indigo-400" : "text-slate-500 dark:text-slate-400"
              )}>
                {item.label}
              </span>
            </Link>
          )
        })}
        </div>
      </div>
    </nav>
  )
}
