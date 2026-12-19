'use client'

import React, { useState, useEffect, useCallback, useMemo } from 'react'
import Link from 'next/link'
import { usePathname } from 'next/navigation'
import { Bell } from 'lucide-react'
import { cn } from '@/lib/utils'
import { createClient } from '@/lib/supabase/client'
import { useVibration } from '@/hooks/use-vibration'
import { syncAppBadge } from '@/lib/pwa-badge'

interface HeaderNotificationBellProps {
  role?: 'admin' | 'tutor' | 'student' | 'parent'
  className?: string
}

export function HeaderNotificationBell({
  role = 'student',
  className,
}: HeaderNotificationBellProps) {
  const pathname = usePathname()
  const supabase = useMemo(() => createClient(), [])
  const { lightClick } = useVibration()
  const [unreadCount, setUnreadCount] = useState<number>(0)

  const fetchUnreadCount = useCallback(async () => {
    try {
      const {
        data: { user },
      } = await supabase.auth.getUser()
      if (!user) return

      // 1. Unread notifications
      const { count: notifCount } = await supabase
        .from('notifications')
        .select('*', { count: 'exact', head: true })
        .eq('user_id', user.id)
        .eq('read', false)

      // 2. Unread messages
      const { count: msgCount } = await supabase
        .from('messages')
        .select('*', { count: 'exact', head: true })
        .eq('receiver_id', user.id)
        .eq('is_read', false)

      const total = (notifCount || 0) + (msgCount || 0)
      setUnreadCount(total)
      void syncAppBadge(total)
    } catch (err) {
      console.error('Error fetching unread count:', err)
    }
  }, [supabase])

  useEffect(() => {
    fetchUnreadCount()

    // Realtime channel for instant unread badge updates
    const channel = supabase
      .channel('header-notification-badge')
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'messages' },
        () => {
          fetchUnreadCount()
        }
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'notifications' },
        () => {
          fetchUnreadCount()
        }
      )
      .subscribe()

    return () => {
      supabase.removeChannel(channel)
    }
  }, [fetchUnreadCount, supabase])

  const targetHref = `/${role}/notifications`
  const isCurrentPage = pathname === targetHref

  return (
    <Link
      href={targetHref}
      onClick={() => lightClick()}
      className={cn(
        'relative p-2.5 rounded-xl transition-all border shadow-sm active:scale-95 backdrop-blur-sm flex items-center justify-center group',
        isCurrentPage
          ? 'bg-indigo-600 text-white border-indigo-500 shadow-indigo-600/20'
          : 'bg-sidebar-accent/60 text-sidebar-foreground/80 hover:bg-sidebar-accent hover:text-sidebar-foreground border-border/40',
        className
      )}
      aria-label={unreadCount > 0 ? `${unreadCount} unread notifications` : 'Notifications'}
      title="Notifications & Alerts"
    >
      <Bell
        size={18}
        className={cn(
          'transition-transform duration-200 group-hover:rotate-12',
          isCurrentPage ? 'text-white' : 'text-foreground'
        )}
      />

      {/* Realtime Unread Counter Badge */}
      {unreadCount > 0 && (
        <span className="absolute -top-1 -right-1 min-w-[18px] h-[18px] px-1 rounded-full bg-gradient-to-r from-indigo-600 to-purple-600 text-white text-[10px] font-extrabold flex items-center justify-center ring-2 ring-background shadow-xs animate-pulse">
          {unreadCount > 9 ? '9+' : unreadCount}
        </span>
      )}
    </Link>
  )
}
