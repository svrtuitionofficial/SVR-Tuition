'use client'

import React, { useState, useEffect, useCallback, useMemo } from 'react'
import Link from 'next/link'
import { useRouter } from 'next/navigation'
import {
  Bell,
  BellRing,
  CheckCircle2,
  Clock,
  MessageSquare,
  FileText,
  Award,
  Sparkles,
  Search,
  X,
  CheckCheck,
  Smartphone,
  ChevronRight,
  RefreshCw,
  BookOpen,
  ArrowRight,
  SlidersHorizontal,
  ExternalLink,
  ShieldCheck,
  CalendarDays
} from 'lucide-react'
import { cn } from '@/lib/utils'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST, getTomorrowIST } from '@/lib/date-utils'
import { m, AnimatePresence } from '@/lib/motion'
import { useVibration } from '@/hooks/use-vibration'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { toast } from 'sonner'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import {
  isPushSupported,
  getPermissionStatus,
  subscribeToPush,
  saveSubscriptionToServer,
} from '@/lib/push-notifications'

export interface NotificationItem {
  id: string
  title: string
  message: string
  created_at: string
  link?: string | null
  kind: 'message' | 'homework-due' | 'test-due' | 'result' | 'announcement' | 'general'
  is_read: boolean
  sender_name?: string | null
}

interface NotificationPageClientProps {
  role?: 'admin' | 'tutor' | 'student' | 'parent'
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
  return date.toLocaleDateString('en-US', {
    month: 'short',
    day: 'numeric',
    year: date.getFullYear() !== now.getFullYear() ? 'numeric' : undefined,
  })
}

export function NotificationPageClient({ role = 'student' }: NotificationPageClientProps) {
  const router = useRouter()
  const supabase = useMemo(() => createClient(), [])
  const { lightClick, successPattern: hapticSuccess, errorPattern: hapticError } = useVibration()

  const [notifications, setNotifications] = useState<NotificationItem[]>([])
  const [loading, setLoading] = useState(true)
  const [searchQuery, setSearchQuery] = useState('')
  const [activeTab, setActiveTab] = useState<'all' | 'unread' | 'messages' | 'academic' | 'announcements'>('all')
  const [pushStatus, setPushStatus] = useState<'granted' | 'denied' | 'default' | 'unsupported'>('default')
  const [isSubscribingPush, setIsSubscribingPush] = useState(false)
  const [userId, setUserId] = useState<string | null>(null)
  const [selectedNotif, setSelectedNotif] = useState<NotificationItem | null>(null)

  // Check push capability
  useEffect(() => {
    if (typeof window === 'undefined') return
    if (!isPushSupported()) {
      setPushStatus('unsupported')
      return
    }
    setPushStatus(getPermissionStatus())
  }, [])

  // Fetch all notifications, recent messages, and deadlines
  const fetchAllNotifications = useCallback(async () => {
    try {
      const {
        data: { user },
      } = await supabase.auth.getUser()
      if (!user) {
        setLoading(false)
        return
      }

      setUserId(user.id)
      const items: NotificationItem[] = []

      // 1. Fetch unread & recent messages for this user
      const { data: messagesData } = await supabase
        .from('messages')
        .select('id, sender_id, receiver_id, text, attachment_name, is_read, created_at')
        .eq('receiver_id', user.id)
        .order('created_at', { ascending: false })
        .limit(20)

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
          const senderName = profileMap.get(m.sender_id) || (role === 'student' ? 'Tutor' : 'Student')
          items.push({
            id: `msg-${m.id}`,
            title: `Message from ${senderName}`,
            message: m.text || (m.attachment_name ? `Attached file: ${m.attachment_name}` : 'New message received'),
            created_at: m.created_at,
            link: `/${role}/chat`,
            kind: 'message',
            is_read: Boolean(m.is_read),
            sender_name: senderName,
          })
        })
      }

      // 2. Fetch notifications table
      const { data: notifData } = await supabase
        .from('notifications')
        .select('id, title, message, link, read, created_at')
        .eq('user_id', user.id)
        .order('created_at', { ascending: false })
        .limit(30)

      if (notifData && notifData.length > 0) {
        notifData.forEach((n: any) => {
          items.push({
            id: `notif-${n.id}`,
            title: n.title || 'Tuition Update',
            message: n.message || 'You have an update.',
            created_at: n.created_at,
            link: n.link || null,
            kind: 'announcement',
            is_read: Boolean(n.read),
          })
        })
      }

      // 3. For students: add due homework & scheduled tests
      if (role === 'student') {
        const todayStr = getTodayIST()
        const tomorrowStr = getTomorrowIST()

        const { data: enrollments } = await supabase
          .from('enrollments')
          .select('batch_id')
          .eq('student_id', user.id)
          .eq('is_active', true)

        if (enrollments && enrollments.length > 0) {
          const batchIds = enrollments.map((e: any) => e.batch_id)

          // Homework due
          const { data: homeworkData } = await supabase
            .from('homework')
            .select('id, title, due_date')
            .in('batch_id', batchIds)
            .gte('due_date', todayStr)
            .lte('due_date', tomorrowStr)
            .limit(5)

          if (homeworkData && homeworkData.length > 0) {
            homeworkData.forEach((hw: any) => {
              const isDueToday = hw.due_date === todayStr
              items.push({
                id: `hw-${hw.id}`,
                title: isDueToday ? '⏰ Homework Due Today' : '📅 Homework Due Tomorrow',
                message: `"${hw.title}" is due ${isDueToday ? 'today' : 'tomorrow'}. Click to upload submission.`,
                created_at: new Date().toISOString(),
                link: '/student/homework',
                kind: 'homework-due',
                is_read: false,
              })
            })
          }

          // Test papers
          const { data: testPapers } = await supabase
            .from('test_papers')
            .select('id, title, test_date')
            .in('batch_id', batchIds)
            .gte('test_date', todayStr)
            .order('test_date', { ascending: true })
            .limit(3)

          if (testPapers && testPapers.length > 0) {
            testPapers.forEach((tp: any) => {
              items.push({
                id: `test-${tp.id}`,
                title: '📝 Upcoming Test Paper',
                message: `"${tp.title}" is scheduled on ${tp.test_date}. Prepare well!`,
                created_at: new Date().toISOString(),
                link: '/student/test-papers',
                kind: 'test-due',
                is_read: false,
              })
            })
          }
        }
      }

      // Sort by date descending
      items.sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime())
      setNotifications(items)
    } catch (err) {
      console.error('Error loading notifications:', err)
    } finally {
      setLoading(false)
    }
  }, [supabase, role])

  // Initial fetch and Realtime updates
  useEffect(() => {
    fetchAllNotifications()

    const channel = supabase
      .channel('notification-page-realtime')
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'messages' },
        () => {
          fetchAllNotifications()
        }
      )
      .on(
        'postgres_changes',
        { event: '*', schema: 'public', table: 'notifications' },
        () => {
          fetchAllNotifications()
        }
      )
      .subscribe()

    return () => {
      supabase.removeChannel(channel)
    }
  }, [fetchAllNotifications, supabase])

  // Unread count
  const unreadCount = useMemo(() => {
    return notifications.filter((n) => !n.is_read).length
  }, [notifications])

  // Mark all read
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
      hapticError()
      console.error('Error marking all as read:', err)
    }
  }

  // Filter list
  const filteredNotifications = useMemo(() => {
    return notifications.filter((item) => {
      // 1. Search Query
      const q = searchQuery.toLowerCase().trim()
      const matchesSearch =
        !q ||
        item.title.toLowerCase().includes(q) ||
        item.message.toLowerCase().includes(q) ||
        item.sender_name?.toLowerCase().includes(q)

      // 2. Category Tab
      let matchesTab = true
      if (activeTab === 'unread') {
        matchesTab = !item.is_read
      } else if (activeTab === 'messages') {
        matchesTab = item.kind === 'message'
      } else if (activeTab === 'academic') {
        matchesTab = item.kind === 'homework-due' || item.kind === 'test-due' || item.kind === 'result'
      } else if (activeTab === 'announcements') {
        matchesTab = item.kind === 'announcement' || item.kind === 'general'
      }

      return matchesSearch && matchesTab
    })
  }, [notifications, searchQuery, activeTab])

  // Counts for tabs
  const messageCount = useMemo(() => notifications.filter((n) => n.kind === 'message').length, [notifications])
  const academicCount = useMemo(
    () => notifications.filter((n) => n.kind === 'homework-due' || n.kind === 'test-due' || n.kind === 'result').length,
    [notifications]
  )
  const announcementCount = useMemo(
    () => notifications.filter((n) => n.kind === 'announcement' || n.kind === 'general').length,
    [notifications]
  )

  // Item click handler
  const handleItemClick = (item: NotificationItem) => {
    lightClick()
    setNotifications((prev) =>
      prev.map((n) => (n.id === item.id ? { ...n, is_read: true } : n))
    )

    if (item.link) {
      router.push(item.link)
    } else {
      setSelectedNotif(item)
    }
  }

  // Enable Push
  const handleEnablePush = async () => {
    lightClick()
    setIsSubscribingPush(true)
    try {
      const sub = await subscribeToPush()
      if (sub) {
        await saveSubscriptionToServer(sub)
        setPushStatus('granted')
        hapticSuccess()
        toast.success('Push notifications enabled!')
      } else if (typeof Notification !== 'undefined' && Notification.permission === 'granted') {
        setPushStatus('granted')
        toast.success('Push notifications enabled!')
      } else {
        toast.error('Could not enable push notifications. Please check browser permissions.')
      }
    } catch {
      toast.error('Failed to enable push notifications.')
    } finally {
      setIsSubscribingPush(false)
    }
  }

  return (
    <div className="space-y-4 max-w-3xl mx-auto pb-24 px-1 sm:px-2">
      {/* 1. Sleek Minimal Header */}
      <div className="flex items-center justify-between gap-3 pt-1 pb-1">
        <div className="flex items-center gap-2.5">
          <div className="w-9 h-9 rounded-2xl bg-indigo-600/10 text-indigo-600 dark:bg-indigo-500/20 dark:text-indigo-400 flex items-center justify-center font-bold">
            <BellRing className="w-4 h-4" />
          </div>
          <div>
            <div className="flex items-center gap-2">
              <h1 className="text-xl sm:text-2xl font-black tracking-tight text-slate-900 dark:text-white">
                Notifications
              </h1>
              {unreadCount > 0 && (
                <span className="px-2 py-0.5 rounded-full text-xs font-black bg-indigo-600 text-white shadow-xs">
                  {unreadCount}
                </span>
              )}
            </div>
          </div>
        </div>

        {/* Header Right Actions */}
        <div className="flex items-center gap-2">
          {unreadCount > 0 && (
            <Button
              variant="ghost"
              size="sm"
              onClick={handleMarkAllRead}
              className="h-8 px-2.5 rounded-xl text-xs font-bold text-indigo-600 hover:text-indigo-700 hover:bg-indigo-50 dark:text-indigo-400 dark:hover:bg-indigo-950/60 gap-1.5 cursor-pointer"
              title="Mark all as read"
            >
              <CheckCheck className="w-3.5 h-3.5" />
              <span className="hidden sm:inline">Mark all read</span>
            </Button>
          )}

          <div className="relative">
            <Search className="absolute left-3 top-2.5 h-3.5 w-3.5 text-slate-400" />
            <Input
              placeholder="Search..."
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              className="pl-8 pr-7 h-8 w-28 sm:w-44 rounded-xl bg-slate-100/80 dark:bg-slate-800/80 border-none text-xs focus-visible:ring-1 focus-visible:ring-indigo-500"
            />
            {searchQuery && (
              <button
                type="button"
                onClick={() => setSearchQuery('')}
                className="absolute right-2 top-2 text-slate-400 hover:text-slate-600"
              >
                <X className="w-3.5 h-3.5" />
              </button>
            )}
          </div>
        </div>
      </div>

      {/* 2. Compact Segmented Filter Tabs */}
      <div className="flex items-center gap-1.5 overflow-x-auto no-scrollbar py-0.5">
        <button
          type="button"
          onClick={() => {
            lightClick()
            setActiveTab('all')
          }}
          className={cn(
            'px-3.5 py-1.5 rounded-xl text-xs font-bold transition-all shrink-0 cursor-pointer',
            activeTab === 'all'
              ? 'bg-slate-900 text-white dark:bg-white dark:text-slate-900 shadow-xs'
              : 'bg-slate-100/80 dark:bg-slate-800/70 text-slate-600 dark:text-slate-400 hover:bg-slate-200/70'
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
            'px-3.5 py-1.5 rounded-xl text-xs font-bold transition-all shrink-0 flex items-center gap-1 cursor-pointer',
            activeTab === 'unread'
              ? 'bg-indigo-600 text-white shadow-xs shadow-indigo-600/25'
              : 'bg-slate-100/80 dark:bg-slate-800/70 text-slate-600 dark:text-slate-400 hover:bg-slate-200/70'
          )}
        >
          <span>Unread</span>
          {unreadCount > 0 && (
            <span
              className={cn(
                'px-1.5 py-0.2 rounded-full text-[10px] font-black',
                activeTab === 'unread' ? 'bg-white/20 text-white' : 'bg-indigo-600 text-white'
              )}
            >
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
            'px-3.5 py-1.5 rounded-xl text-xs font-bold transition-all shrink-0 flex items-center gap-1.5 cursor-pointer',
            activeTab === 'messages'
              ? 'bg-slate-900 text-white dark:bg-white dark:text-slate-900 shadow-xs'
              : 'bg-slate-100/80 dark:bg-slate-800/70 text-slate-600 dark:text-slate-400 hover:bg-slate-200/70'
          )}
        >
          <MessageSquare className="w-3 h-3" />
          <span>Messages</span>
          {messageCount > 0 && <span className="opacity-70 text-[10px]">({messageCount})</span>}
        </button>

        <button
          type="button"
          onClick={() => {
            lightClick()
            setActiveTab('academic')
          }}
          className={cn(
            'px-3.5 py-1.5 rounded-xl text-xs font-bold transition-all shrink-0 flex items-center gap-1.5 cursor-pointer',
            activeTab === 'academic'
              ? 'bg-slate-900 text-white dark:bg-white dark:text-slate-900 shadow-xs'
              : 'bg-slate-100/80 dark:bg-slate-800/70 text-slate-600 dark:text-slate-400 hover:bg-slate-200/70'
          )}
        >
          <BookOpen className="w-3 h-3" />
          <span>Academic</span>
          {academicCount > 0 && <span className="opacity-70 text-[10px]">({academicCount})</span>}
        </button>

        <button
          type="button"
          onClick={() => {
            lightClick()
            setActiveTab('announcements')
          }}
          className={cn(
            'px-3.5 py-1.5 rounded-xl text-xs font-bold transition-all shrink-0 flex items-center gap-1.5 cursor-pointer',
            activeTab === 'announcements'
              ? 'bg-slate-900 text-white dark:bg-white dark:text-slate-900 shadow-xs'
              : 'bg-slate-100/80 dark:bg-slate-800/70 text-slate-600 dark:text-slate-400 hover:bg-slate-200/70'
          )}
        >
          <Bell className="w-3 h-3" />
          <span>Announcements</span>
          {announcementCount > 0 && <span className="opacity-70 text-[10px]">({announcementCount})</span>}
        </button>
      </div>

      {/* 3. Modern Notification Feed */}
      <div className="space-y-2.5">
        {loading ? (
          <div className="flex flex-col items-center justify-center py-16 space-y-2">
            <RefreshCw className="w-6 h-6 animate-spin text-indigo-600" />
            <p className="text-xs font-semibold text-slate-400">Loading...</p>
          </div>
        ) : filteredNotifications.length === 0 ? (
          <div className="rounded-3xl border border-slate-200/70 dark:border-slate-800 bg-white dark:bg-slate-900 p-10 text-center space-y-2 shadow-xs">
            <div className="w-12 h-12 rounded-2xl bg-indigo-50 dark:bg-indigo-950/60 flex items-center justify-center text-indigo-600 dark:text-indigo-400 mx-auto">
              <Sparkles className="w-6 h-6" />
            </div>
            <h3 className="font-bold text-sm text-slate-900 dark:text-white">
              All caught up
            </h3>
            <p className="text-xs text-slate-400 max-w-xs mx-auto">
              {searchQuery
                ? 'No notifications match your search.'
                : 'New messages and test alerts will appear here.'}
            </p>
          </div>
        ) : (
          filteredNotifications.map((item) => {
            const isMsg = item.kind === 'message'
            const isHw = item.kind === 'homework-due'
            const isTest = item.kind === 'test-due'
            const isResult = item.kind === 'result'

            return (
              <m.div
                key={item.id}
                initial={{ opacity: 0, y: 6 }}
                animate={{ opacity: 1, y: 0 }}
                className={cn(
                  'p-3.5 sm:p-4 rounded-2xl border transition-all duration-200 flex items-center justify-between gap-3 group cursor-pointer shadow-2xs',
                  item.is_read
                    ? 'bg-white dark:bg-slate-900 border-slate-200/70 dark:border-slate-800/80 hover:border-slate-300 dark:hover:border-slate-700'
                    : 'bg-indigo-50/50 dark:bg-indigo-950/20 border-indigo-200 dark:border-indigo-900/60 hover:border-indigo-300'
                )}
                onClick={() => handleItemClick(item)}
              >
                {/* Left side: Icon + Content */}
                <div className="flex items-start gap-3 min-w-0 flex-1">
                  <div
                    className={cn(
                      'w-10 h-10 rounded-2xl flex items-center justify-center shrink-0 shadow-2xs mt-0.5',
                      isMsg
                        ? 'bg-rose-100/90 dark:bg-rose-950/80 text-rose-600 dark:text-rose-400'
                        : isHw
                        ? 'bg-amber-100/90 dark:bg-amber-950/80 text-amber-600 dark:text-amber-400'
                        : isTest
                        ? 'bg-blue-100/90 dark:bg-blue-950/80 text-blue-600 dark:text-blue-400'
                        : isResult
                        ? 'bg-emerald-100/90 dark:bg-emerald-950/80 text-emerald-600 dark:text-emerald-400'
                        : 'bg-indigo-100/90 dark:bg-indigo-950/80 text-indigo-600 dark:text-indigo-400'
                    )}
                  >
                    {isMsg ? (
                      <MessageSquare className="w-4 h-4" />
                    ) : isHw ? (
                      <Clock className="w-4 h-4" />
                    ) : isTest ? (
                      <FileText className="w-4 h-4" />
                    ) : isResult ? (
                      <Award className="w-4 h-4" />
                    ) : (
                      <Bell className="w-4 h-4" />
                    )}
                  </div>

                  <div className="space-y-0.5 min-w-0 flex-1">
                    <div className="flex items-center gap-2">
                      <h4 className="font-bold text-xs sm:text-sm text-slate-900 dark:text-white truncate">
                        {item.title}
                      </h4>
                      {!item.is_read && (
                        <span className="w-2 h-2 rounded-full bg-indigo-600 shrink-0" />
                      )}
                    </div>

                    <p className="text-xs text-slate-600 dark:text-slate-300 line-clamp-1 leading-relaxed">
                      {item.message}
                    </p>

                    <p className="text-[10px] text-slate-400 font-medium">
                      {formatRelativeTime(item.created_at)}
                    </p>
                  </div>
                </div>

                {/* Right side: Action Pill */}
                <div className="shrink-0">
                  <span className="inline-flex items-center gap-1 px-3 py-1.5 rounded-xl text-xs font-bold bg-slate-100/90 dark:bg-slate-800/90 text-slate-700 dark:text-slate-300 group-hover:bg-indigo-600 group-hover:text-white transition-colors">
                    <span>
                      {isMsg
                        ? 'Reply'
                        : isHw
                        ? 'Submit'
                        : isTest
                        ? 'View'
                        : isResult
                        ? 'Results'
                        : 'Open'}
                    </span>
                    <ArrowRight className="w-3 h-3 group-hover:translate-x-0.5 transition-transform" />
                  </span>
                </div>
              </m.div>
            )
          })
        )}
      </div>

      {/* 4. Notification Detail Dialog */}
      <Dialog open={Boolean(selectedNotif)} onOpenChange={(open) => !open && setSelectedNotif(null)}>
        <DialogContent className="max-w-md p-5 bg-white dark:bg-slate-900 rounded-3xl border-slate-200 dark:border-slate-800">
          <DialogHeader className="pb-2 border-b border-slate-100 dark:border-slate-800">
            <DialogTitle className="text-sm font-bold flex items-center gap-2">
              <Bell className="w-4 h-4 text-indigo-600" />
              {selectedNotif?.title || 'Notification'}
            </DialogTitle>
          </DialogHeader>

          {selectedNotif && (
            <div className="space-y-3 pt-2">
              <p className="text-xs sm:text-sm text-slate-700 dark:text-slate-300 leading-relaxed whitespace-pre-wrap">
                {selectedNotif.message}
              </p>

              <div className="p-2.5 rounded-xl bg-slate-50 dark:bg-slate-800/60 border border-slate-100 dark:border-slate-800 text-[11px] text-slate-500 space-y-0.5">
                <p>
                  <span className="font-semibold text-slate-700 dark:text-slate-300">Time:</span>{' '}
                  {new Date(selectedNotif.created_at).toLocaleString()}
                </p>
                {selectedNotif.sender_name && (
                  <p>
                    <span className="font-semibold text-slate-700 dark:text-slate-300">From:</span>{' '}
                    {selectedNotif.sender_name}
                  </p>
                )}
              </div>

              <div className="flex justify-end pt-1">
                <Button
                  onClick={() => setSelectedNotif(null)}
                  className="rounded-xl h-8 px-4 bg-indigo-600 text-white font-bold text-xs"
                >
                  Close
                </Button>
              </div>
            </div>
          )}
        </DialogContent>
      </Dialog>
    </div>
  )
}
