'use client'

import React, { useState, useEffect, useCallback, useMemo } from 'react'
import { useRouter, usePathname } from 'next/navigation'
import {
  Bell,
  BellRing,
  X,
  MessageSquare,
  Clock,
  CheckCircle2,
  FileText,
  Award,
  Sparkles,
  ExternalLink,
  CheckCheck,
  ChevronRight,
  ShieldCheck,
  Smartphone,
  Volume2,
  RefreshCw,
  Layers,
  BookOpen
} from 'lucide-react'
import { cn } from '@/lib/utils'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST, getTomorrowIST } from '@/lib/date-utils'
import { m, AnimatePresence } from '@/lib/motion'
import { useVibration } from '@/hooks/use-vibration'
import { Button } from '@/components/ui/button'
import { toast } from 'sonner'
import {
  isPushSupported,
  getPermissionStatus,
  subscribeToPush,
  getCurrentSubscription,
  saveSubscriptionToServer,
} from '@/lib/push-notifications'
import { isUnread, messageItem, rowIdOf, sourceOf, storedItem } from '@/lib/notification-feed'

export interface DrawerNotificationItem {
  id: string
  title: string
  message: string
  created_at: string
  link?: string | null
  kind: 'message' | 'homework-due' | 'test-due' | 'result' | 'announcement' | 'general'
  is_read: boolean
  sender_name?: string | null
}

interface NotificationCenterDrawerProps {
  role?: 'admin' | 'tutor' | 'student' | 'parent'
  className?: string
}

function formatRelativeTime(dateStr: string | null | undefined): string {
  if (!dateStr) return 'Just now'
  const date = new Date(dateStr)
  if (isNaN(date.getTime())) return 'Just now'

  const now = new Date()
  const diffSec = Math.floor((now.getTime() - date.getTime()) / 1000)

  if (diffSec < 60) return 'Just now'
  if (diffSec < 3600) return `${Math.floor(diffSec / 60)}m ago`
  if (diffSec < 86400) return `${Math.floor(diffSec / 3600)}h ago`
  if (diffSec < 172800) return 'Yesterday'
  return date.toLocaleDateString('en-US', { month: 'short', day: 'numeric' })
}

export function NotificationCenterDrawer({
  role = 'student',
  className,
}: NotificationCenterDrawerProps) {
  const router = useRouter()
  const pathname = usePathname()
  const supabase = useMemo(() => createClient(), [])
  const { lightClick, successPattern: hapticSuccess } = useVibration()

  const [isOpen, setIsOpen] = useState(false)
  const [loading, setLoading] = useState(false)
  const [notifications, setNotifications] = useState<DrawerNotificationItem[]>([])
  const [activeTab, setActiveTab] = useState<'all' | 'unread' | 'messages'>('all')
  const [pushStatus, setPushStatus] = useState<'granted' | 'denied' | 'default' | 'unsupported'>('default')
  const [isSubscribingPush, setIsSubscribingPush] = useState(false)
  const [userId, setUserId] = useState<string | null>(null)

  // Check push notification capability
  useEffect(() => {
    if (typeof window === 'undefined') return
    if (!isPushSupported()) {
      setPushStatus('unsupported')
      return
    }
    const perm = getPermissionStatus()
    setPushStatus(perm)
  }, [])

  // Load user & notifications
  const fetchNotifications = useCallback(async () => {
    try {
      const {
        data: { user },
      } = await supabase.auth.getUser()
      if (!user) return

      setUserId(user.id)

      const items: DrawerNotificationItem[] = []

      // 1. Fetch unread and recent chat messages
      const { data: messagesData } = await supabase
        .from('messages')
        .select('id, sender_id, receiver_id, text, attachment_name, is_read, created_at')
        .eq('receiver_id', user.id)
        .order('created_at', { ascending: false })
        .limit(10)

      if (messagesData && messagesData.length > 0) {
        const senderIds = [...new Set(messagesData.map((m: any) => m.sender_id as string))]
        const { data: profiles } = await supabase
          .from('profiles')
          .select('id, full_name')
          .in('id', senderIds)

        const profileMap = new Map<string, string>()
        ;(profiles || []).forEach((p: any) => {
          if (p?.id && p?.full_name) {
            profileMap.set(p.id, p.full_name)
          }
        })

        messagesData.forEach((m: any) => {
          // Per-peer deep link (`/<role>/chat/<senderId>`) + role-based sender fallback, same as the Flutter app.
          items.push(messageItem(m, role, profileMap.get(m.sender_id)))
        })
      }

      // 2. Fetch notifications table items
      const { data: notifData } = await supabase
        .from('notifications')
        .select('id, title, message, link, read, created_at, sender_name')
        .eq('user_id', user.id)
        .order('created_at', { ascending: false })
        .limit(15)

      if (notifData && notifData.length > 0) {
        notifData.forEach((n: any) => {
          items.push(storedItem(n))
        })
      }

      // 3. For students: Check upcoming homework and tests
      if (role === 'student') {
        const todayStr = getTodayIST()
        const tomorrowStr = getTomorrowIST()

        // Enrolled batch IDs
        const { data: enrollments } = await supabase
          .from('enrollments')
          .select('batch_id')
          .eq('student_id', user.id)
          .eq('is_active', true)

        if (enrollments && enrollments.length > 0) {
          const batchIds = enrollments.map((e: any) => e.batch_id)

          // Homework due today or tomorrow
          const { data: homeworkData } = await supabase
            .from('homework')
            .select('id, title, due_date')
            .in('batch_id', batchIds)
            .gte('due_date', todayStr)
            .lte('due_date', tomorrowStr)
            .limit(3)

          if (homeworkData && homeworkData.length > 0) {
            homeworkData.forEach((hw: any) => {
              const isDueToday = hw.due_date === todayStr
              items.push({
                id: `hw-${hw.id}`,
                title: isDueToday ? '⏰ Homework Due Today' : '📅 Homework Due Tomorrow',
                message: `"${hw.title}" is due ${isDueToday ? 'today' : 'tomorrow'}. Submit your solution.`,
                created_at: new Date().toISOString(),
                link: '/student/homework',
                kind: 'homework-due',
                is_read: false,
              })
            })
          }
        }
      }

      // Sort all items by created_at descending
      items.sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime())
      setNotifications(items)
    } catch (err) {
      console.error('Error loading notifications:', err)
    }
  }, [supabase, role])

  // Initial load
  useEffect(() => {
    fetchNotifications()
  }, [fetchNotifications])

  // Realtime: only this user's rows (an unfiltered subscription re-fetched on every message in the centre).
  // Bulk "mark all read" replicates one UPDATE per row, so refetches are coalesced.
  useEffect(() => {
    if (!userId) return
    let flush: ReturnType<typeof setTimeout> | null = null
    const refresh = () => {
      if (flush) clearTimeout(flush)
      flush = setTimeout(() => fetchNotifications(), 300)
    }
    const channel = supabase
      .channel(`user-notifications-drawer-${userId}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'messages', filter: `receiver_id=eq.${userId}` }, refresh)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'notifications', filter: `user_id=eq.${userId}` }, refresh)
      .subscribe()

    return () => {
      if (flush) clearTimeout(flush)
      supabase.removeChannel(channel)
    }
  }, [fetchNotifications, supabase, userId])

  // Unread count calculation
  // Schedule reminders have no stored read state, so they never count as unread (Flutter rule).
  const unreadCount = useMemo(() => {
    return notifications.filter(isUnread).length
  }, [notifications])

  // Filtered list by tab
  const filteredList = useMemo(() => {
    if (activeTab === 'unread') {
      return notifications.filter(isUnread)
    }
    if (activeTab === 'messages') {
      return notifications.filter((n) => n.kind === 'message')
    }
    return notifications
  }, [notifications, activeTab])

  // Mark all as read
  const handleMarkAllRead = async () => {
    lightClick()
    if (!userId) return

    setNotifications((prev) => prev.map((n) => ({ ...n, is_read: true })))

    try {
      await Promise.all([
        supabase
          .from('notifications')
          .update({ read: true })
          .eq('user_id', userId)
          .eq('read', false),
        supabase
          .from('messages')
          .update({ is_read: true })
          .eq('receiver_id', userId)
          .eq('is_read', false),
      ])
      hapticSuccess()
      toast.success('All notifications marked as read')
    } catch (err) {
      console.error('Error marking read:', err)
    }
  }

  // Handle single notification click navigation
  const handleItemClick = (item: DrawerNotificationItem) => {
    lightClick()
    setIsOpen(false)

    // Mark as read locally and in the table that owns the flag (so the header badge drops too).
    setNotifications((prev) =>
      prev.map((n) => (n.id === item.id ? { ...n, is_read: true } : n))
    )
    if (userId && isUnread(item)) {
      const source = sourceOf(item)
      if (source === 'message') {
        void supabase.from('messages').update({ is_read: true }).eq('id', rowIdOf(item)).eq('receiver_id', userId).then(() => undefined, () => undefined)
      } else if (source === 'stored') {
        void supabase.from('notifications').update({ read: true }).eq('id', rowIdOf(item)).eq('user_id', userId).then(() => undefined, () => undefined)
      }
    }

    if (item.link) {
      router.push(item.link)
    } else {
      router.push(`/${role}/chat`)
    }
  }

  // Enable Push Notification toggle
  const handleEnablePush = async () => {
    lightClick()
    setIsSubscribingPush(true)
    try {
      const sub = await subscribeToPush()
      if (sub) {
        await saveSubscriptionToServer(sub)
        setPushStatus('granted')
        hapticSuccess()
        toast.success('Push notifications enabled successfully!')
      } else if (typeof Notification !== 'undefined' && Notification.permission === 'granted') {
        setPushStatus('granted')
        toast.success('Push notifications enabled!')
      } else {
        toast.error('Could not enable push notifications. Please check browser settings.')
      }
    } catch {
      toast.error('Failed to enable push notifications.')
    } finally {
      setIsSubscribingPush(false)
    }
  }

  return (
    <>
      {/* 1. Header Trigger Button with Live Unread Dot / Counter */}
      <button
        type="button"
        onClick={() => {
          lightClick()
          setIsOpen(true)
          fetchNotifications()
        }}
        className={cn(
          'relative p-2.5 rounded-xl bg-sidebar-accent/60 text-sidebar-foreground/80 hover:bg-sidebar-accent transition-all border border-border/40 shadow-sm active:scale-95 backdrop-blur-sm flex items-center justify-center',
          className
        )}
        aria-label="Open notifications center"
        title="Open notifications"
      >
        <Bell size={18} className="transition-transform duration-200 group-hover:rotate-12" />

        {/* Live Unread Badge */}
        {unreadCount > 0 && (
          <span className="absolute -top-1 -right-1 min-w-[18px] h-[18px] px-1 rounded-full bg-gradient-to-r from-indigo-600 to-purple-600 text-white text-[10px] font-extrabold flex items-center justify-center ring-2 ring-background shadow-sm animate-pulse">
            {unreadCount > 9 ? '9+' : unreadCount}
          </span>
        )}
      </button>

      {/* 2. Slide-over Notifications Center Drawer */}
      <AnimatePresence>
        {isOpen && (
          <>
            {/* Backdrop Blur Overlay */}
            <m.div
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              transition={{ duration: 0.2 }}
              onClick={() => setIsOpen(false)}
              className="fixed inset-0 z-[70] bg-black/40 backdrop-blur-xs"
            />

            {/* Slide-in Flyout Container */}
            <m.div
              initial={{ x: '100%' }}
              animate={{ x: 0 }}
              exit={{ x: '100%' }}
              transition={{ type: 'spring', damping: 26, stiffness: 280 }}
              className="fixed right-0 top-0 bottom-0 z-[75] w-full max-w-sm sm:max-w-md bg-white dark:bg-slate-900 border-l border-slate-200 dark:border-slate-800 shadow-2xl flex flex-col pt-[env(safe-area-inset-top)] pb-[env(safe-area-inset-bottom)]"
            >
              {/* Drawer Top Header */}
              <div className="p-4 sm:p-5 border-b border-slate-100 dark:border-slate-800/80 bg-slate-50/70 dark:bg-slate-900/80 flex items-center justify-between gap-3">
                <div className="flex items-center gap-2.5">
                  <div className="w-9 h-9 rounded-2xl bg-indigo-600 text-white flex items-center justify-center shadow-md shadow-indigo-600/20 shrink-0">
                    <BellRing className="w-4.5 h-4.5" />
                  </div>
                  <div>
                    <h2 className="font-bold text-base text-slate-900 dark:text-white leading-tight">
                      Alerts & Messages
                    </h2>
                    <p className="text-xs text-slate-500 dark:text-slate-400">
                      {unreadCount > 0 ? `${unreadCount} unread update${unreadCount === 1 ? '' : 's'}` : 'All caught up'}
                    </p>
                  </div>
                </div>

                <div className="flex items-center gap-1.5">
                  {unreadCount > 0 && (
                    <Button
                      variant="ghost"
                      size="sm"
                      onClick={handleMarkAllRead}
                      className="h-8 text-xs font-semibold text-indigo-600 dark:text-indigo-400 hover:bg-indigo-50 dark:hover:bg-indigo-950/60 rounded-xl px-2.5 gap-1"
                      title="Mark all as read"
                    >
                      <CheckCheck className="w-3.5 h-3.5" />
                      Mark read
                    </Button>
                  )}

                  <Button
                    variant="ghost"
                    size="icon"
                    onClick={() => setIsOpen(false)}
                    className="h-8 w-8 rounded-xl text-slate-500 hover:text-slate-900 dark:hover:text-white hover:bg-slate-200/60 dark:hover:bg-slate-800"
                    title="Close drawer"
                  >
                    <X className="w-4 h-4" />
                  </Button>
                </div>
              </div>

              {/* Push Notification Banner */}
              {pushStatus !== 'granted' && pushStatus !== 'unsupported' && (
                <div className="mx-4 mt-3 p-3 rounded-2xl bg-gradient-to-r from-indigo-50 to-purple-50 dark:from-indigo-950/40 dark:to-purple-950/40 border border-indigo-100 dark:border-indigo-900/50 flex items-center justify-between gap-3">
                  <div className="flex items-center gap-2.5 min-w-0">
                    <Smartphone className="w-4 h-4 text-indigo-600 dark:text-indigo-400 shrink-0" />
                    <p className="text-xs text-slate-700 dark:text-slate-300 font-medium truncate">
                      Enable push alerts for instant notices
                    </p>
                  </div>
                  <Button
                    size="sm"
                    onClick={handleEnablePush}
                    disabled={isSubscribingPush}
                    className="h-7 text-[11px] font-bold rounded-xl bg-indigo-600 hover:bg-indigo-700 text-white shrink-0 px-3 shadow-xs"
                  >
                    {isSubscribingPush ? (
                      <RefreshCw className="w-3 h-3 animate-spin" />
                    ) : (
                      'Enable'
                    )}
                  </Button>
                </div>
              )}

              {/* Filter Tabs */}
              <div className="px-4 pt-3 flex items-center gap-1.5 shrink-0">
                <button
                  type="button"
                  onClick={() => {
                    lightClick()
                    setActiveTab('all')
                  }}
                  className={cn(
                    'px-3 py-1.5 rounded-xl text-xs font-semibold transition-all',
                    activeTab === 'all'
                      ? 'bg-slate-900 text-white dark:bg-white dark:text-slate-900 shadow-xs'
                      : 'bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-400 hover:bg-slate-200/70'
                  )}
                >
                  All ({notifications.length})
                </button>
                <button
                  type="button"
                  onClick={() => {
                    lightClick()
                    setActiveTab('unread')
                  }}
                  className={cn(
                    'px-3 py-1.5 rounded-xl text-xs font-semibold transition-all flex items-center gap-1.5',
                    activeTab === 'unread'
                      ? 'bg-indigo-600 text-white shadow-xs'
                      : 'bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-400 hover:bg-slate-200/70'
                  )}
                >
                  <span>Unread</span>
                  {unreadCount > 0 && (
                    <span className="px-1.5 py-0.2 rounded-full text-[10px] bg-white/20 text-white font-bold">
                      {unreadCount}
                    </span>
                  )}
                </button>
                <button
                  type="button"
                  onClick={() => {
                    lightClick()
                    setActiveTab('messages')
                  }}
                  className={cn(
                    'px-3 py-1.5 rounded-xl text-xs font-semibold transition-all',
                    activeTab === 'messages'
                      ? 'bg-slate-900 text-white dark:bg-white dark:text-slate-900 shadow-xs'
                      : 'bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-400 hover:bg-slate-200/70'
                  )}
                >
                  Messages
                </button>
              </div>

              {/* Notification Stream */}
              <div className="flex-1 overflow-y-auto p-4 space-y-2.5 divide-y-0">
                {filteredList.length === 0 ? (
                  <div className="h-full min-h-[260px] flex flex-col items-center justify-center text-center p-6 space-y-3">
                    <div className="w-14 h-14 rounded-3xl bg-indigo-50 dark:bg-indigo-950/60 flex items-center justify-center text-indigo-600 dark:text-indigo-400 shadow-inner">
                      <Sparkles className="w-7 h-7" />
                    </div>
                    <div className="space-y-1 max-w-[240px]">
                      <p className="font-bold text-slate-800 dark:text-slate-200 text-sm">
                        No notifications right now
                      </p>
                      <p className="text-xs text-slate-500 dark:text-slate-400">
                        {activeTab === 'unread'
                          ? 'You have read all updates!'
                          : 'New homework reminders and tutor messages will appear here.'}
                      </p>
                    </div>
                  </div>
                ) : (
                  filteredList.map((item) => {
                    const isMsg = item.kind === 'message'
                    const isHw = item.kind === 'homework-due'
                    const isTest = item.kind === 'test-due'

                    return (
                      <div
                        key={item.id}
                        onClick={() => handleItemClick(item)}
                        className={cn(
                          'cursor-pointer p-3.5 rounded-2xl border transition-all duration-200 flex items-start gap-3 relative group',
                          item.is_read
                            ? 'bg-white dark:bg-slate-900/60 border-slate-200/70 dark:border-slate-800/70 hover:border-indigo-200 dark:hover:border-slate-700'
                            : 'bg-indigo-50/50 dark:bg-indigo-950/30 border-indigo-200/70 dark:border-indigo-900/60 shadow-xs hover:border-indigo-300'
                        )}
                      >
                        {/* Icon by kind */}
                        <div
                          className={cn(
                            'w-9 h-9 rounded-xl flex items-center justify-center shrink-0 shadow-2xs mt-0.5',
                            isMsg
                              ? 'bg-rose-100 dark:bg-rose-950/80 text-rose-600 dark:text-rose-400'
                              : isHw
                              ? 'bg-amber-100 dark:bg-amber-950/80 text-amber-600 dark:text-amber-400'
                              : isTest
                              ? 'bg-blue-100 dark:bg-blue-950/80 text-blue-600 dark:text-blue-400'
                              : 'bg-indigo-100 dark:bg-indigo-950/80 text-indigo-600 dark:text-indigo-400'
                          )}
                        >
                          {isMsg ? (
                            <MessageSquare className="w-4 h-4" />
                          ) : isHw ? (
                            <Clock className="w-4 h-4" />
                          ) : isTest ? (
                            <FileText className="w-4 h-4" />
                          ) : (
                            <Bell className="w-4 h-4" />
                          )}
                        </div>

                        {/* Content */}
                        <div className="flex-1 min-w-0 space-y-0.5">
                          <div className="flex items-center justify-between gap-1">
                            <p className="font-semibold text-xs text-slate-900 dark:text-white truncate">
                              {item.title}
                            </p>
                            <span className="text-[10px] text-slate-400 shrink-0 font-medium">
                              {formatRelativeTime(item.created_at)}
                            </span>
                          </div>

                          <p className="text-xs text-slate-600 dark:text-slate-300 line-clamp-2 leading-relaxed">
                            {item.message}
                          </p>

                          <div className="pt-1 flex items-center justify-between">
                            <span className="inline-flex items-center gap-1 text-[11px] font-semibold text-indigo-600 dark:text-indigo-400 group-hover:underline">
                              {isMsg ? 'Reply in Chat' : isHw ? 'View Homework' : 'Open Details'}
                              <ChevronRight className="w-3 h-3 group-hover:translate-x-0.5 transition-transform" />
                            </span>

                            {isUnread(item) && (
                              <span className="w-2 h-2 rounded-full bg-indigo-600 shrink-0 animate-pulse" />
                            )}
                          </div>
                        </div>
                      </div>
                    )
                  })
                )}
              </div>

              {/* Bottom Quick Navigation Dock */}
              <div className="p-4 border-t border-slate-100 dark:border-slate-800/80 bg-slate-50/70 dark:bg-slate-900/80 space-y-2 shrink-0">
                <Button
                  onClick={() => {
                    lightClick()
                    setIsOpen(false)
                    router.push(`/${role}/chat`)
                  }}
                  className="w-full h-11 rounded-2xl bg-indigo-600 hover:bg-indigo-700 text-white font-semibold text-xs shadow-md shadow-indigo-600/20 flex items-center justify-center gap-2"
                >
                  <MessageSquare className="w-4 h-4" />
                  Open Direct Messages & Doubts
                </Button>
              </div>
            </m.div>
          </>
        )}
      </AnimatePresence>
    </>
  )
}
