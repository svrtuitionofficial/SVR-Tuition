'use client'

import React, { useState, useEffect, useCallback, useMemo, useRef } from 'react'
import { useRouter } from 'next/navigation'
import {
  Bell,
  BellOff,
  BellRing,
  Clock,
  MessageSquare,
  FileText,
  Award,
  Sparkles,
  Search,
  X,
  CheckCheck,
  RefreshCw,
  BookOpen,
  ArrowRight,
  ChevronDown,
  Mail,
  MailOpen,
  AlertCircle,
} from 'lucide-react'
import { cn } from '@/lib/utils'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST, getTomorrowIST } from '@/lib/date-utils'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useVibration } from '@/hooks/use-vibration'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { toast } from 'sonner'
import { Dialog, DialogContent, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import {
  MESSAGE_PAGE,
  STORED_PAGE,
  GROUP_LABEL,
  feedStats,
  formatRelativeTime,
  groupFeed,
  homeworkReminderItem,
  isUnread,
  kindCta,
  mergeFeed,
  messageItem,
  patchRead,
  readDismissed,
  rowIdOf,
  sortFeed,
  sourceOf,
  storedItem,
  testReminderItem,
  writeDismissed,
  type AppRole,
  type NotificationItem,
  type NotificationKind,
  type NotificationTab,
} from '@/lib/notification-feed'

export type { NotificationItem } from '@/lib/notification-feed'

interface NotificationPageClientProps {
  role?: AppRole
}

// Sender names outlive a single load: realtime inserts, paging and refetches only query profiles never seen.
const senderNames = new Map<string, string | null>()

async function resolveSenders(supabase: ReturnType<typeof createClient>, ids: Iterable<string>) {
  const missing = Array.from(new Set(Array.from(ids).filter((id) => id && !senderNames.has(id))))
  if (missing.length === 0) return
  const { data } = await supabase.from('profiles').select('id, full_name').in('id', missing)
  for (const id of missing) senderNames.set(id, null)
  for (const p of (data || []) as Array<{ id: string; full_name: string | null }>) senderNames.set(p.id, p.full_name)
}

async function fetchMessages(supabase: ReturnType<typeof createClient>, uid: string, role: AppRole, limit: number, before?: string): Promise<NotificationItem[]> {
  let q = supabase.from('messages').select('id, sender_id, receiver_id, text, attachment_name, is_read, created_at').eq('receiver_id', uid)
  if (before) q = q.lt('created_at', before)
  const { data, error } = await q.order('created_at', { ascending: false }).limit(limit)
  if (error) throw error
  const rows = (data || []) as Array<Record<string, any>>
  await resolveSenders(supabase, rows.map((m) => m.sender_id as string))
  return rows.map((m) => messageItem(m, role, senderNames.get(m.sender_id)))
}

async function fetchStored(supabase: ReturnType<typeof createClient>, uid: string, limit: number, before?: string): Promise<NotificationItem[]> {
  let q = supabase.from('notifications').select('id, title, message, link, read, created_at, sender_name').eq('user_id', uid)
  if (before) q = q.lt('created_at', before)
  const { data, error } = await q.order('created_at', { ascending: false }).limit(limit)
  if (error) throw error
  return ((data || []) as Array<Record<string, any>>).map(storedItem)
}

async function fetchReminders(supabase: ReturnType<typeof createClient>, uid: string, role: AppRole): Promise<NotificationItem[]> {
  if (role !== 'student') return []
  const { data: enrollments } = await supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true)
  const batchIds = (enrollments || []).map((e: { batch_id: string }) => e.batch_id).filter(Boolean)
  if (batchIds.length === 0) return []
  const today = getTodayIST()
  const tomorrow = getTomorrowIST()
  const [{ data: homework }, { data: tests }] = await Promise.all([
    supabase.from('homework').select('id, title, due_date').in('batch_id', batchIds).gte('due_date', today).lte('due_date', tomorrow).limit(5),
    supabase.from('test_papers').select('id, title, test_date').in('batch_id', batchIds).gte('test_date', today).order('test_date', { ascending: true }).limit(3),
  ])
  const now = new Date().toISOString()
  return [
    ...((homework || []) as Array<{ id: string; title: string | null; due_date: string }>).map((h) => homeworkReminderItem(h, today, now)),
    ...((tests || []) as Array<{ id: string; title: string | null; test_date: string }>).map((t) => testReminderItem(t, now)),
  ]
}

function KindIcon({ kind, className }: { kind: NotificationKind; className?: string }) {
  switch (kind) {
    case 'message':
      return <MessageSquare className={className} />
    case 'homework-due':
      return <Clock className={className} />
    case 'test-due':
      return <FileText className={className} />
    case 'result':
      return <Award className={className} />
    default:
      return <Bell className={className} />
  }
}

const KIND_TONE: Record<NotificationKind, string> = {
  message: 'bg-rose-100/90 dark:bg-rose-950/80 text-rose-600 dark:text-rose-400',
  'homework-due': 'bg-amber-100/90 dark:bg-amber-950/80 text-amber-600 dark:text-amber-400',
  'test-due': 'bg-blue-100/90 dark:bg-blue-950/80 text-blue-600 dark:text-blue-400',
  result: 'bg-emerald-100/90 dark:bg-emerald-950/80 text-emerald-600 dark:text-emerald-400',
  announcement: 'bg-indigo-100/90 dark:bg-indigo-950/80 text-indigo-600 dark:text-indigo-400',
  general: 'bg-indigo-100/90 dark:bg-indigo-950/80 text-indigo-600 dark:text-indigo-400',
}

const LONG_PRESS_MS = 400

export function NotificationPageClient({ role = 'student' }: NotificationPageClientProps) {
  const router = useRouter()
  const supabase = useMemo(() => createClient(), [])
  const { lightClick, mediumClick, successPattern: hapticSuccess, errorPattern: hapticError } = useVibration()

  const [userId, setUserId] = useState<string | null>(null)
  const [loaded, setLoaded] = useState<NotificationItem[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [searchInput, setSearchInput] = useState('')
  const [search, setSearch] = useState('')
  const [activeTab, setActiveTab] = useState<NotificationTab>('all')
  const [selectedNotif, setSelectedNotif] = useState<NotificationItem | null>(null)
  const [dismissed, setDismissed] = useState<Set<string>>(new Set())
  const [loadingMore, setLoadingMore] = useState(false)
  // How many rows of each source the feed holds. Refetches ask for the whole window so rows the user
  // already paged to never vanish from under them.
  const windowRef = useRef({ messages: MESSAGE_PAGE, stored: STORED_PAGE })
  const sentinelRef = useRef<HTMLDivElement>(null)
  const pressTimer = useRef<ReturnType<typeof setTimeout> | null>(null)
  const pressed = useRef(false)

  // Keystrokes stay in the field; the list re-filters once typing pauses.
  useEffect(() => {
    const t = setTimeout(() => setSearch(searchInput.trim().toLowerCase()), 200)
    return () => clearTimeout(t)
  }, [searchInput])

  useEffect(() => {
    if (userId) setDismissed(readDismissed(userId))
  }, [userId])

  const saveDismissed = useCallback(
    (next: Set<string>) => {
      setDismissed(next)
      if (userId) writeDismissed(userId, next)
    },
    [userId]
  )

  const fetchAll = useCallback(async () => {
    try {
      const {
        data: { user },
      } = await supabase.auth.getUser()
      if (!user) {
        setLoading(false)
        return
      }
      setUserId(user.id)
      const cacheKey = `offline:notifications:${user.id}`
      if (loaded.length === 0) {
        const cached = await readOfflineCache<NotificationItem[]>(cacheKey)
        if (cached && cached.length > 0) {
          setLoaded(cached)
          setLoading(false)
          if (typeof navigator !== 'undefined' && !navigator.onLine) return
        }
      }
      const parts = await Promise.all([
        fetchMessages(supabase, user.id, role, windowRef.current.messages),
        fetchStored(supabase, user.id, windowRef.current.stored),
        fetchReminders(supabase, user.id, role),
      ])
      const items = sortFeed(parts.flat())
      setLoaded(items)
      setError(null)
      await writeOfflineCache(cacheKey, items, 24 * 60 * 60 * 1000)
    } catch (err) {
      console.error('Error loading notifications:', err)
      setError(err instanceof Error ? err.message : 'Could not load notifications')
    } finally {
      setLoading(false)
    }
  }, [supabase, role, loaded.length])

  useEffect(() => {
    void fetchAll()
  }, [role])

  // Realtime: patch the feed in place from the payloads instead of re-running the full query. Events are
  // coalesced (a bulk "mark all read" replicates one UPDATE per row) and applied in a single render.
  useEffect(() => {
    if (!userId) return
    const pending: Array<{ table: string; eventType: string; new: Record<string, any>; old: Record<string, any> }> = []
    let flush: ReturnType<typeof setTimeout> | null = null

    const apply = async () => {
      const batch = pending.splice(0, pending.length)
      const newSenders = batch.filter((p) => p.table === 'messages' && p.eventType === 'INSERT').map((p) => p.new.sender_id as string)
      try {
        await resolveSenders(supabase, newSenders)
      } catch {
        /* falls back to the role's generic sender name */
      }
      setLoaded((prev) => {
        let list = prev
        const incoming: NotificationItem[] = []
        const removed = new Set<string>()
        for (const p of batch) {
          const isMessage = p.table === 'messages'
          const prefix = isMessage ? 'msg' : 'notif'
          if (p.eventType === 'INSERT') {
            incoming.push(isMessage ? messageItem(p.new, role, senderNames.get(p.new.sender_id)) : storedItem(p.new))
          } else if (p.eventType === 'UPDATE') {
            const id = `${prefix}-${p.new.id}`
            if (!isMessage && list.some((i) => i.id === id)) incoming.push(storedItem(p.new))
            else list = patchRead(list, new Set([id]), p.new.is_read === true || p.new.read === true)
          } else if (p.eventType === 'DELETE') {
            removed.add(`${prefix}-${p.old?.id}`)
          }
        }
        if (removed.size > 0) list = list.filter((i) => !removed.has(i.id))
        return mergeFeed(list, incoming)
      })
    }

    const onChange = (payload: any) => {
      pending.push({ table: payload.table, eventType: payload.eventType, new: payload.new || {}, old: payload.old || {} })
      if (flush) clearTimeout(flush)
      flush = setTimeout(() => void apply(), 250)
    }

    const channel = supabase
      .channel(`notification-page-realtime-${userId}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'messages', filter: `receiver_id=eq.${userId}` }, onChange)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'notifications', filter: `user_id=eq.${userId}` }, onChange)
      .subscribe()

    return () => {
      if (flush) clearTimeout(flush)
      void supabase.removeChannel(channel)
    }
  }, [supabase, userId, role])

  const all = useMemo(() => (dismissed.size === 0 ? loaded : loaded.filter((i) => !dismissed.has(i.id))), [loaded, dismissed])
  const stats = useMemo(() => feedStats(all), [all])
  const groups = useMemo(() => {
    const d = new Date()
    d.setHours(0, 0, 0, 0)
    return groupFeed(all, activeTab, search, d.getTime())
  }, [all, activeTab, search])

  // Paging state is derived from what the last fetch returned: a full window means older rows may exist.
  const msgLoaded = useMemo(() => loaded.filter((i) => sourceOf(i) === 'message'), [loaded])
  const storedLoaded = useMemo(() => loaded.filter((i) => sourceOf(i) === 'stored'), [loaded])
  const msgMore = msgLoaded.length >= windowRef.current.messages
  const storedMore = storedLoaded.length >= windowRef.current.stored

  const loadMore = useCallback(async () => {
    if (loadingMore || loading || !userId || !(msgMore || storedMore)) return
    setLoadingMore(true)
    try {
      const [older1, older2] = await Promise.all([
        msgMore && msgLoaded.length > 0 ? fetchMessages(supabase, userId, role, MESSAGE_PAGE, msgLoaded[msgLoaded.length - 1].created_at) : Promise.resolve([]),
        storedMore && storedLoaded.length > 0 ? fetchStored(supabase, userId, STORED_PAGE, storedLoaded[storedLoaded.length - 1].created_at) : Promise.resolve([]),
      ])
      windowRef.current = {
        messages: msgMore ? windowRef.current.messages + MESSAGE_PAGE : windowRef.current.messages,
        stored: storedMore ? windowRef.current.stored + STORED_PAGE : windowRef.current.stored,
      }
      setLoaded((prev) => mergeFeed(prev, [...older1, ...older2]))
    } catch {
      toast.error('Could not load older notifications')
    } finally {
      setLoadingMore(false)
    }
  }, [loadingMore, loading, userId, msgMore, storedMore, msgLoaded, storedLoaded, supabase, role])

  // Infinite scroll: prefetch the next page when the sentinel scrolls into view.
  useEffect(() => {
    const el = sentinelRef.current
    if (!el || !(msgMore || storedMore)) return
    const io = new IntersectionObserver((entries) => {
      if (entries.some((e) => e.isIntersecting)) void loadMore()
    })
    io.observe(el)
    return () => io.disconnect()
  }, [loadMore, msgMore, storedMore])

  const handleMarkAllRead = async () => {
    lightClick()
    if (!userId) return
    const before = loaded
    setLoaded((prev) => prev.map((n) => (n.is_read ? n : { ...n, is_read: true })))
    try {
      const [a, b] = await Promise.all([
        supabase.from('notifications').update({ read: true }).eq('user_id', userId).eq('read', false),
        supabase.from('messages').update({ is_read: true }).eq('receiver_id', userId).eq('is_read', false),
      ])
      if (a.error || b.error) throw a.error || b.error
      hapticSuccess()
      toast.success('All notifications marked as read')
    } catch (err) {
      hapticError()
      setLoaded(before)
      toast.error('Could not mark notifications as read')
    }
  }

  /** Optimistic single-row read state, rolled back if the write fails. */
  const setRead = useCallback(
    async (item: NotificationItem, read: boolean) => {
      if (!userId || item.is_read === read) return
      const source = sourceOf(item)
      // Un-reading a chat message would revoke the sender's blue tick, so messages only go one way.
      if (source === 'reminder' || (source === 'message' && !read)) return
      setLoaded((prev) => patchRead(prev, new Set([item.id]), read))
      const { error: writeError } =
        source === 'message'
          ? await supabase.from('messages').update({ is_read: true }).eq('id', rowIdOf(item)).eq('receiver_id', userId)
          : await supabase.from('notifications').update({ read }).eq('id', rowIdOf(item)).eq('user_id', userId)
      if (writeError) {
        setLoaded((prev) => patchRead(prev, new Set([item.id]), !read))
        toast.error('Could not update notification')
      }
    },
    [supabase, userId]
  )

  const toggleFor = useCallback(
    (item: NotificationItem): (() => void) | null => {
      const source = sourceOf(item)
      if (source === 'stored') return () => void setRead(item, !item.is_read)
      if (source === 'message' && !item.is_read) return () => void setRead(item, true)
      return null
    },
    [setRead]
  )

  const dismiss = useCallback(
    (item: NotificationItem) => {
      const next = new Set(dismissed)
      next.add(item.id)
      saveDismissed(next)
      // Clearing a row is "done with it": the bell must not keep counting it.
      if (isUnread(item)) void setRead(item, true)
      lightClick()
      toast('Notification dismissed', {
        duration: 4000,
        action: {
          label: 'Undo',
          onClick: () => {
            const restored = new Set(dismissed)
            restored.delete(item.id)
            saveDismissed(restored)
          },
        },
      })
    },
    [dismissed, saveDismissed, setRead, lightClick]
  )

  const open = (item: NotificationItem) => {
    lightClick()
    if (isUnread(item)) void setRead(item, true)
    if (item.link) router.push(item.link)
    else setSelectedNotif(item)
  }

  const cancelPress = () => {
    if (pressTimer.current) clearTimeout(pressTimer.current)
    pressTimer.current = null
  }

  const tabs: Array<{ id: NotificationTab; label: string; count: number; icon?: React.ReactNode }> = [
    { id: 'all', label: 'All', count: all.length },
    { id: 'unread', label: 'Unread', count: stats.unread },
    { id: 'messages', label: 'Messages', count: stats.messages, icon: <MessageSquare className="w-3 h-3" /> },
    { id: 'academic', label: 'Academic', count: stats.academic, icon: <BookOpen className="w-3 h-3" /> },
    { id: 'announcements', label: 'Announcements', count: stats.announcements, icon: <Bell className="w-3 h-3" /> },
  ]

  const selectedToggle = selectedNotif ? toggleFor(selectedNotif) : null

  return (
    <div className="space-y-4 max-w-3xl mx-auto pb-24 px-1 sm:px-2">
      {/* 1. Header */}
      <div className="flex items-center justify-between gap-3 pt-1 pb-1 flex-wrap">
        <div className="flex items-center gap-2.5 min-w-0">
          <div className="w-10 h-10 rounded-2xl bg-indigo-600 text-white flex items-center justify-center shadow-md shadow-indigo-600/20 shrink-0">
            <BellRing className="w-4.5 h-4.5" />
          </div>
          <div className="min-w-0">
            <h1 className="text-xl sm:text-2xl font-black tracking-tight text-slate-900 dark:text-white">Notifications</h1>
            <p className={cn('text-xs font-semibold', stats.unread > 0 ? 'text-indigo-600 dark:text-indigo-400' : 'text-slate-400')}>
              {stats.unread > 0 ? `${stats.unread} unread update${stats.unread === 1 ? '' : 's'}` : 'All caught up'}
            </p>
          </div>
        </div>

        <div className="flex items-center gap-2">
          {stats.unread > 0 && (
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
          <Button variant="ghost" size="icon-sm" onClick={() => void fetchAll()} className="rounded-xl text-slate-500" aria-label="Refresh notifications" title="Refresh">
            <RefreshCw className={cn('w-3.5 h-3.5', loading && 'animate-spin')} />
          </Button>
        </div>
      </div>

      <div className="relative">
        <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
        <Input
          placeholder="Search..."
          value={searchInput}
          onChange={(e) => setSearchInput(e.target.value)}
          className="pl-9 pr-8 h-9 rounded-xl bg-slate-100/80 dark:bg-slate-800/80 border-none text-xs focus-visible:ring-1 focus-visible:ring-indigo-500"
          aria-label="Search notifications"
        />
        {searchInput && (
          <button type="button" onClick={() => setSearchInput('')} aria-label="Clear search" className="absolute right-2.5 top-2.5 text-slate-400 hover:text-slate-600 cursor-pointer">
            <X className="w-4 h-4" />
          </button>
        )}
      </div>

      {/* 2. Segmented tabs */}
      <div className="flex items-center gap-1.5 overflow-x-auto no-scrollbar py-0.5 sticky top-0 z-10 bg-background">
        {tabs.map((t) => (
          <button
            key={t.id}
            type="button"
            onClick={() => {
              lightClick()
              setActiveTab(t.id)
            }}
            className={cn(
              'px-3.5 py-1.5 rounded-xl text-xs font-bold transition-all shrink-0 flex items-center gap-1.5 cursor-pointer',
              activeTab === t.id
                ? t.id === 'unread'
                  ? 'bg-indigo-600 text-white shadow-xs shadow-indigo-600/25'
                  : 'bg-slate-900 text-white dark:bg-white dark:text-slate-900 shadow-xs'
                : 'bg-slate-100/80 dark:bg-slate-800/70 text-slate-600 dark:text-slate-400 hover:bg-slate-200/70'
            )}
          >
            {t.icon}
            <span>{t.label}</span>
            <span className={cn('text-[10px] px-1.5 py-0.5 rounded-full font-black', activeTab === t.id ? 'bg-white/20' : 'bg-slate-200/70 dark:bg-slate-700/70')}>{t.count}</span>
          </button>
        ))}
      </div>

      {/* 3. Feed */}
      <div className="space-y-2.5">
        {loading && loaded.length === 0 ? (
          <div className="space-y-2.5">
            {[0, 1, 2, 3, 4, 5].map((i) => (
              <div key={i} className="h-[76px] rounded-2xl bg-slate-100 dark:bg-slate-800/70 animate-pulse" />
            ))}
          </div>
        ) : error && loaded.length === 0 ? (
          <div className="rounded-3xl border border-rose-200/70 dark:border-rose-900/50 bg-white dark:bg-slate-900 p-8 text-center space-y-2">
            <AlertCircle className="w-6 h-6 text-rose-500 mx-auto" />
            <h3 className="font-bold text-sm text-slate-900 dark:text-white">Could not load notifications</h3>
            <p className="text-xs text-slate-400">{error}</p>
            <Button size="sm" variant="outline" className="rounded-xl" onClick={() => void fetchAll()}>
              Try again
            </Button>
          </div>
        ) : groups.length === 0 ? (
          <div className="rounded-3xl border border-dashed border-slate-200/70 dark:border-slate-800 bg-white dark:bg-slate-900 p-10 text-center space-y-2 shadow-xs">
            <div className="w-14 h-14 rounded-[20px] bg-indigo-50 dark:bg-indigo-950/60 flex items-center justify-center text-indigo-500 mx-auto">
              <Sparkles className="w-6 h-6" />
            </div>
            <h3 className="font-bold text-sm text-slate-900 dark:text-white">All caught up</h3>
            <p className="text-xs text-slate-400 max-w-xs mx-auto">{search ? 'No notifications match your search.' : 'New messages and test alerts will appear here.'}</p>
          </div>
        ) : (
          <>
            {groups.map(({ group, items }) => (
              <section key={group} className="space-y-2">
                <header className="flex items-center gap-2 px-1 pt-3 pb-1">
                  <h2 className="text-[11px] font-extrabold uppercase tracking-wider text-slate-400">{GROUP_LABEL[group]}</h2>
                  <span className="text-[11px] text-slate-400">{items.length}</span>
                </header>
                <div className="rounded-2xl border border-slate-200/70 dark:border-slate-800 overflow-hidden divide-y divide-slate-100 dark:divide-slate-800">
                  {items.map((item) => {
                    const unread = isUnread(item)
                    const toggle = toggleFor(item)
                    return (
                      <div
                        key={item.id}
                        role="button"
                        tabIndex={0}
                        aria-label={`${item.title}. ${item.message}`}
                        onClick={() => {
                          if (pressed.current) {
                            pressed.current = false
                            return
                          }
                          open(item)
                        }}
                        onKeyDown={(e) => {
                          if (e.key === 'Enter' || e.key === ' ') {
                            e.preventDefault()
                            open(item)
                          }
                        }}
                        onContextMenu={(e) => {
                          e.preventDefault()
                          mediumClick()
                          setSelectedNotif(item)
                        }}
                        onPointerDown={(e) => {
                          if (e.pointerType === 'mouse') return
                          cancelPress()
                          pressed.current = false
                          pressTimer.current = setTimeout(() => {
                            pressed.current = true
                            mediumClick()
                            setSelectedNotif(item)
                          }, LONG_PRESS_MS)
                        }}
                        onPointerUp={cancelPress}
                        onPointerCancel={cancelPress}
                        onPointerMove={cancelPress}
                        className={cn(
                          'group p-3.5 sm:p-4 flex items-start gap-3 cursor-pointer transition-colors outline-none focus-visible:ring-2 focus-visible:ring-indigo-500',
                          unread ? 'bg-indigo-50/60 dark:bg-indigo-500/10' : 'bg-white dark:bg-slate-900 hover:bg-slate-50 dark:hover:bg-slate-800/60'
                        )}
                      >
                        <div className={cn('w-10 h-10 rounded-xl flex items-center justify-center shrink-0', KIND_TONE[item.kind])}>
                          <KindIcon kind={item.kind} className="w-4 h-4" />
                        </div>

                        <div className="min-w-0 flex-1 space-y-0.5">
                          <div className="flex items-start justify-between gap-2">
                            <h4 className={cn('text-xs sm:text-sm text-slate-900 dark:text-white truncate', unread ? 'font-extrabold' : 'font-semibold')}>{item.title}</h4>
                            <span className={cn('text-[10px] shrink-0', unread ? 'font-bold text-indigo-600 dark:text-indigo-400' : 'font-medium text-slate-400')}>{formatRelativeTime(item.created_at)}</span>
                          </div>
                          <p className="text-xs text-slate-600 dark:text-slate-300 line-clamp-2 leading-relaxed">{item.message}</p>
                          <div className="pt-1 flex items-center gap-1.5 flex-wrap">
                            <span className={cn('inline-flex items-center gap-0.5 px-2 py-0.5 rounded-full text-[10.5px] font-bold', KIND_TONE[item.kind])}>
                              {kindCta(item.kind)}
                              <ArrowRight className="w-3 h-3" />
                            </span>
                            {item.kind !== 'message' && item.sender_name && <span className="text-[10.5px] text-slate-400 truncate">From {item.sender_name}</span>}
                            <span className="flex-1" />
                            {/* Row actions (web equivalent of the swipe gestures) */}
                            {toggle && (
                              <button
                                type="button"
                                onClick={(e) => {
                                  e.stopPropagation()
                                  toggle()
                                }}
                                aria-label={item.is_read ? 'Mark unread' : 'Mark read'}
                                title={item.is_read ? 'Mark unread' : 'Mark read'}
                                className="p-1.5 rounded-lg text-slate-400 hover:text-indigo-600 hover:bg-indigo-50 dark:hover:bg-indigo-950/60 sm:opacity-0 sm:group-hover:opacity-100 focus-visible:opacity-100 transition-opacity cursor-pointer"
                              >
                                {item.is_read ? <Mail className="w-3.5 h-3.5" /> : <MailOpen className="w-3.5 h-3.5" />}
                              </button>
                            )}
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation()
                                dismiss(item)
                              }}
                              aria-label="Dismiss notification"
                              title="Dismiss"
                              className="p-1.5 rounded-lg text-slate-400 hover:text-slate-700 hover:bg-slate-100 dark:hover:bg-slate-800 sm:opacity-0 sm:group-hover:opacity-100 focus-visible:opacity-100 transition-opacity cursor-pointer"
                            >
                              <BellOff className="w-3.5 h-3.5" />
                            </button>
                            {/* Reminders are excluded from the unread count, so they must not show its dot either. */}
                            {unread && <span className="w-2 h-2 rounded-full bg-indigo-600 shrink-0" aria-hidden="true" />}
                          </div>
                        </div>
                      </div>
                    )
                  })}
                </div>
              </section>
            ))}

            <div ref={sentinelRef} className="flex items-center justify-center pt-4 pb-2">
              {loadingMore ? (
                <RefreshCw className="w-5 h-5 animate-spin text-indigo-600" />
              ) : msgMore || storedMore ? (
                <Button variant="ghost" size="sm" onClick={() => void loadMore()} className="rounded-xl text-xs font-bold text-indigo-600 gap-1 cursor-pointer">
                  <ChevronDown className="w-3.5 h-3.5" /> Load older
                </Button>
              ) : (
                <p className="text-xs text-slate-400">No older notifications</p>
              )}
            </div>
          </>
        )}
      </div>

      {/* 4. Detail dialog (tap when the row has no in-app destination, or long-press / right-click) */}
      <Dialog open={Boolean(selectedNotif)} onOpenChange={(o) => !o && setSelectedNotif(null)}>
        <DialogContent className="max-w-md p-5 bg-white dark:bg-slate-900 rounded-3xl border-slate-200 dark:border-slate-800">
          <DialogHeader className="pb-2 border-b border-slate-100 dark:border-slate-800">
            <DialogTitle className="text-sm font-bold flex items-center gap-2">
              {selectedNotif && <KindIcon kind={selectedNotif.kind} className="w-4 h-4 text-indigo-600" />}
              {selectedNotif?.title || 'Notification'}
            </DialogTitle>
          </DialogHeader>

          {selectedNotif && (
            <div className="space-y-3 pt-2">
              <p className="text-xs sm:text-sm text-slate-700 dark:text-slate-300 leading-relaxed whitespace-pre-wrap">{selectedNotif.message}</p>

              <div className="p-2.5 rounded-xl bg-slate-50 dark:bg-slate-800/60 border border-slate-100 dark:border-slate-800 text-[11px] text-slate-500 space-y-0.5">
                <p>
                  <span className="font-semibold text-slate-700 dark:text-slate-300">Time:</span> {new Date(selectedNotif.created_at).toLocaleString()}
                </p>
                {selectedNotif.sender_name && (
                  <p>
                    <span className="font-semibold text-slate-700 dark:text-slate-300">From:</span> {selectedNotif.sender_name}
                  </p>
                )}
              </div>

              {selectedNotif.link && (
                <Button
                  onClick={() => {
                    const target = selectedNotif
                    setSelectedNotif(null)
                    open(target)
                  }}
                  className="w-full rounded-xl h-9 bg-indigo-600 hover:bg-indigo-700 text-white font-bold text-xs"
                >
                  {kindCta(selectedNotif.kind)}
                </Button>
              )}
              <div className="flex gap-2">
                {selectedToggle && (
                  <Button
                    variant="outline"
                    className="flex-1 rounded-xl h-9 text-xs font-bold gap-1.5"
                    onClick={() => {
                      selectedToggle()
                      setSelectedNotif(null)
                    }}
                  >
                    {selectedNotif.is_read ? <Mail className="w-3.5 h-3.5" /> : <MailOpen className="w-3.5 h-3.5" />}
                    {selectedNotif.is_read ? 'Mark unread' : 'Mark read'}
                  </Button>
                )}
                <Button
                  variant="outline"
                  className="flex-1 rounded-xl h-9 text-xs font-bold gap-1.5"
                  onClick={() => {
                    const target = selectedNotif
                    setSelectedNotif(null)
                    dismiss(target)
                  }}
                >
                  <BellOff className="w-3.5 h-3.5" /> Dismiss
                </Button>
              </div>
              {!selectedNotif.link && (
                <Button variant="ghost" onClick={() => setSelectedNotif(null)} className="w-full rounded-xl h-8 text-xs font-bold">
                  Close
                </Button>
              )}
            </div>
          )}
        </DialogContent>
      </Dialog>

    </div>
  )
}
