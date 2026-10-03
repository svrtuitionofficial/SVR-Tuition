'use client'

import React, { useCallback, useEffect, useMemo, useState } from 'react'
import { useRouter, useSearchParams } from 'next/navigation'
import { CheckCheck, ChevronRight, GraduationCap, Lock, MessageSquare, Search, User, X } from 'lucide-react'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { useVibration } from '@/hooks/use-vibration'
import { Input } from '@/components/ui/input'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { cn } from '@/lib/utils'
import { chatRestriction, lastMessagePreview, listTime } from '@/lib/chat-thread'
import { usePeerOnline, usePresence, useChatPrivacy } from '@/lib/chat-presence'
import { ConversationView } from '@/components/chat/ConversationView'
import { useConversation } from '@/components/chat/useConversation'
import type { ConversationPeer } from '@/components/chat/MessageBubble'

interface Profile {
  id: string
  full_name: string | null
  email: string
  role?: string
  avatar_url?: string | null
  is_suspended?: boolean | null
  is_payment_locked?: boolean | null
  show_read_receipts?: boolean | null
  show_online_status?: boolean | null
}

interface LastMessage {
  text: string | null
  attachment_name: string | null
  created_at: string
  is_me: boolean
  is_read: boolean
  deleted: boolean
}

interface TutorRow {
  id: string
  full_name: string | null
  email: string | null
  role: string
  avatar_url?: string | null
  batchName?: string | null
  subject?: string | null
  isPrimary?: boolean
  lastMessage?: LastMessage | null
  unreadCount: number
}

export const STUDENT_QUICK_PROMPTS = [
  "⏰ What is today's tuition timing?",
  '📅 Is there tuition class today?',
  "📚 I have a doubt in today's homework",
  '❓ Could you clarify question #4?',
  '⏰ When is our next test session?',
  '🙏 Thank you so much for your help!',
]

function ms(iso: string): number {
  const t = new Date(iso).getTime()
  return Number.isNaN(t) ? 0 : t
}

async function loadStudentTutors(uid: string): Promise<TutorRow[]> {
  const supabase = createClient()
  let raw: TutorRow[] = []

  try {
    const res = await fetch('/api/student/chat/tutors')
    const payload = await res.json()
    if (Array.isArray(payload?.data) && payload.data.length > 0) {
      raw = payload.data.map((t: any) => ({
        id: String(t.id),
        full_name: t.full_name ?? null,
        email: t.email ?? null,
        role: t.role || 'tutor',
        avatar_url: t.avatar_url ?? null,
        batchName: t.batchName ?? null,
        subject: t.subject ?? null,
        isPrimary: Boolean(t.isPrimary),
        unreadCount: 0,
      }))
    }
  } catch {
    // API fallback below
  }

  if (raw.length === 0) {
    try {
      const { data: enr } = await supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true)
      const batchIds = (enr || []).map((e: { batch_id: string | null }) => e.batch_id).filter((b: string | null): b is string => Boolean(b))
      if (batchIds.length > 0) {
        const { data: bt } = await supabase.from('batch_tutors').select('tutor_id, is_primary, batch:batches(name, subject)').in('batch_id', batchIds)
        if (bt && bt.length > 0) {
          const tutorIds = [...new Set(bt.map((r: any) => r.tutor_id).filter(Boolean))] as string[]
          const { data: profiles } = await supabase.from('profiles').select('id, full_name, email, role, avatar_url').in('id', tutorIds)
          const profileMap = new Map<string, any>((profiles || []).map((p: any) => [p.id, p]))
          const seen = new Set<string>()
          for (const row of bt as any[]) {
            const tutorId = row.tutor_id as string | null
            if (!tutorId || seen.has(tutorId)) continue
            seen.add(tutorId)
            const p = profileMap.get(tutorId)
            const batch = Array.isArray(row.batch) ? row.batch[0] : row.batch
            const batchName = batch?.name || 'Academic'
            const isPrimary = row.is_primary === true
            raw.push({
              id: tutorId,
              full_name: p?.full_name || (isPrimary ? `${batchName} Lead Faculty` : `${batchName} Faculty Tutor`),
              email: p?.email || 'Assigned Faculty',
              role: 'tutor',
              avatar_url: p?.avatar_url ?? null,
              batchName: batch?.name ?? null,
              subject: batch?.subject ?? null,
              isPrimary,
              unreadCount: 0,
            })
          }
        }
      }
    } catch {
      /* ignore */
    }
  }

  if (raw.length > 0) {
    try {
      const tutorIds = new Set(raw.map((t) => t.id))
      // Last-message preview only needs the newest rows; unread badges cap out past 500 messages.
      const { data: msgs } = await supabase
        .from('messages')
        .select('id, sender_id, receiver_id, text, attachment_url, attachment_name, is_read, created_at')
        .or(`sender_id.eq.${uid},receiver_id.eq.${uid}`)
        .order('created_at', { ascending: false })
        .limit(500)
      if (msgs && msgs.length > 0) {
        const last = new Map<string, LastMessage>()
        const unread = new Map<string, number>()
        for (const m of msgs as any[]) {
          const otherId = m.sender_id === uid ? m.receiver_id : m.sender_id
          if (!otherId || !tutorIds.has(otherId)) continue
          if (!last.has(otherId)) {
            last.set(otherId, {
              text: m.text ?? null,
              attachment_name: m.attachment_name ?? null,
              created_at: String(m.created_at ?? ''),
              is_me: m.sender_id === uid,
              is_read: Boolean(m.is_read),
              deleted: m.text == null && m.attachment_url == null,
            })
            unread.set(otherId, 0)
          }
          if (m.sender_id === otherId && m.receiver_id === uid && m.is_read !== true) unread.set(otherId, (unread.get(otherId) ?? 0) + 1)
        }
        raw = raw.map((t) => ({ ...t, lastMessage: last.get(t.id) ?? null, unreadCount: unread.get(t.id) ?? 0 }))
        raw.sort((a, b) => {
          if (b.unreadCount !== a.unreadCount) return b.unreadCount - a.unreadCount
          if (a.lastMessage && b.lastMessage) return ms(b.lastMessage.created_at) - ms(a.lastMessage.created_at)
          if (a.lastMessage) return -1
          if (b.lastMessage) return 1
          return (a.full_name || '').localeCompare(b.full_name || '')
        })
      }
    } catch {
      /* ignore */
    }
  }

  return raw
}

export default function StudentChatPage({ initialPeerId }: { initialPeerId?: string } = {}) {
  const supabase = useMemo(() => createClient(), [])
  const router = useRouter()
  const searchParams = useSearchParams()
  const { lightClick } = useVibration()

  const [user, setUser] = useState<Profile | null>(null)
  const [tutors, setTutors] = useState<TutorRow[]>([])
  const [listLoading, setListLoading] = useState(true)
  const [listError, setListError] = useState<string | null>(null)
  const [selectedId, setSelectedId] = useState<string | null>(initialPeerId || searchParams.get('peer'))
  const [searchQuery, setSearchQuery] = useState('')
  const [filter, setFilter] = useState<'all' | 'unread' | string>('all')

  const me = user?.id ?? null
  const restriction = chatRestriction(user)

  const loadUser = useCallback(async () => {
    const {
      data: { user: authUser },
    } = await supabase.auth.getUser()
    if (!authUser) return
    const { data } = await supabase
      .from('profiles')
      .select('id, full_name, email, role, avatar_url, is_suspended, is_payment_locked, show_read_receipts, show_online_status')
      .eq('id', authUser.id)
      .single()
    if (data) setUser(data as Profile)
  }, [supabase])

  const loadTutors = useCallback(async () => {
    if (!me) return
    const cacheKey = `offline:student-chat-tutors:${me}`
    try {
      const cached = await readOfflineCache<TutorRow[]>(cacheKey)
      if (cached && cached.length > 0) {
        setTutors(cached)
        setListLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }
      const list = await loadStudentTutors(me)
      setTutors(list)
      setListError(null)
      await writeOfflineCache(cacheKey, list, 24 * 60 * 60 * 1000)
    } catch (e) {
      setListError(e instanceof Error ? e.message : 'Failed to load tutors')
    } finally {
      setListLoading(false)
    }
  }, [me])

  useEffect(() => {
    void loadUser()
  }, [loadUser])
  useEffect(() => {
    if (me) void loadTutors()
  }, [me, loadTutors])
  useOnlineSync(() => {
    if (me) void loadTutors()
  })

  // Any new message for me refreshes the directory badges (the thread itself is realtime on its own).
  useEffect(() => {
    if (!me) return
    const channel = supabase
      .channel(`student-chat-list:${me}`)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'messages', filter: `receiver_id=eq.${me}` }, () => void loadTutors())
      .subscribe()
    return () => {
      void supabase.removeChannel(channel)
    }
  }, [supabase, me, loadTutors])

  // Desktop: open the first tutor automatically (never on phones, where the list is the first screen).
  useEffect(() => {
    if (!selectedId && tutors.length > 0 && typeof window !== 'undefined' && window.innerWidth >= 1024) setSelectedId(tutors[0].id)
  }, [tutors, selectedId])

  const selectedTutor = useMemo(() => tutors.find((t) => t.id === selectedId) ?? null, [tutors, selectedId])
  // Cold-start deep link (`/student/chat/<id>` from a push): the directory may not list this tutor yet.
  const peer: ConversationPeer | null = useMemo(() => {
    if (!selectedId) return null
    if (selectedTutor) {
      return { id: selectedTutor.id, name: selectedTutor.full_name || 'Academic Tutor', email: selectedTutor.email, avatarUrl: selectedTutor.avatar_url, role: 'tutor', roleLabel: 'Faculty', profileChip: 'Senior Faculty Tutor' }
    }
    return { id: selectedId, name: searchParams.get('name') || 'Academic Tutor', email: searchParams.get('email'), role: 'tutor', roleLabel: 'Faculty', profileChip: 'Senior Faculty Tutor' }
  }, [selectedId, selectedTutor, searchParams])

  const syncUrl = useCallback((id: string | null) => {
    if (typeof window === 'undefined') return
    const url = id ? `/student/chat/${id}` : '/student/chat'
    if (window.location.pathname !== url) window.history.replaceState(window.history.state, '', url)
  }, [])

  const selectTutor = (t: TutorRow) => {
    lightClick()
    setSelectedId(t.id)
    syncUrl(t.id)
  }
  const backToList = () => {
    lightClick()
    setSelectedId(null)
    syncUrl(null)
  }

  // Privacy (WhatsApp rules): blue ticks / online only when both sides allow it.
  const peerPrivacy = useChatPrivacy(selectedId)
  const myReceipts = user?.show_read_receipts ?? true
  const myOnline = user?.show_online_status ?? true
  const online = usePresence(me, myOnline)
  const tutorOnline = usePeerOnline(me, selectedId, myOnline)
  const peerOnline = myOnline && peerPrivacy.onlineStatus ? tutorOnline : null

  const convo = useConversation({ me, profile: user, peerId: selectedId, peerName: peer?.name || 'Tutor', topic: 'chat' })

  // Opening a thread clears its unread badge in the directory.
  useEffect(() => {
    if (!selectedId) return
    setTutors((prev) => (prev.some((t) => t.id === selectedId && t.unreadCount > 0) ? prev.map((t) => (t.id === selectedId ? { ...t, unreadCount: 0 } : t)) : prev))
  }, [selectedId, convo.thread.messages.length])

  const subjects = useMemo(() => Array.from(new Set(tutors.map((t) => t.subject).filter((s): s is string => Boolean(s)))), [tutors])
  const totalUnread = useMemo(() => tutors.reduce((acc, t) => acc + t.unreadCount, 0), [tutors])

  const filteredTutors = useMemo(() => {
    const s = searchQuery.trim().toLowerCase()
    return tutors.filter((t) => {
      if (filter === 'unread' && t.unreadCount <= 0) return false
      if (filter !== 'all' && filter !== 'unread' && (t.subject || '').toLowerCase() !== filter.toLowerCase()) return false
      if (!s) return true
      return [t.full_name, t.email, t.subject, t.batchName, t.lastMessage?.text].some((v) => (v || '').toLowerCase().includes(s))
    })
  }, [tutors, searchQuery, filter])

  const filtering = searchQuery.trim().length > 0 || filter !== 'all'

  return (
    <div className="h-full w-full max-w-5xl mx-auto flex flex-col min-h-0 overflow-hidden">
      {/* 1. Hero (desktop, or when on the directory) */}
      <div className={cn(selectedId ? 'hidden lg:block' : 'block', 'shrink-0 pb-2 space-y-2')}>
        <div className="flex items-center justify-between gap-3 pt-0.5 flex-wrap">
          <div className="flex items-center gap-2">
            <div className="w-8 h-8 rounded-xl bg-[#5B4DF0] text-white flex items-center justify-center shadow-md shadow-[#5B4DF0]/30">
              <MessageSquare className="w-4 h-4" />
            </div>
            <h1 className="text-xl font-black tracking-tight text-slate-900 dark:text-white">Faculty Messages</h1>
          </div>
          <div className="flex items-center gap-1.5 flex-wrap">
            <span className="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-full text-[10px] font-bold bg-emerald-50 dark:bg-emerald-950/60 text-emerald-700 dark:text-emerald-300 border border-emerald-200/60 dark:border-emerald-800/60">
              <span className="w-1.5 h-1.5 rounded-full bg-emerald-500 animate-pulse" />
              Realtime Active
            </span>
            <span className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-[10px] font-bold bg-indigo-50 dark:bg-indigo-950/60 text-indigo-700 dark:text-indigo-300 border border-indigo-200/60 dark:border-indigo-800/60">
              <GraduationCap className="w-3 h-3" />
              {tutors.length} Assigned Mentors
            </span>
            {totalUnread > 0 && (
              <span className="inline-flex items-center px-2.5 py-1 rounded-full text-[10px] font-bold bg-rose-50 dark:bg-rose-950/60 text-rose-700 dark:text-rose-300 border border-rose-200/60 dark:border-rose-800/60">
                ● {totalUnread} Unread
              </span>
            )}
          </div>
        </div>
        {/* Suspended / payment-locked: say so here instead of only failing when a message is sent. */}
        {restriction && (
          <div className="flex items-start gap-2.5 p-3 rounded-2xl bg-amber-50 dark:bg-amber-500/10 border border-amber-200 dark:border-amber-500/35">
            <Lock className="w-4 h-4 text-amber-600 dark:text-amber-400 mt-0.5 shrink-0" />
            <div className="min-w-0">
              <p className="text-xs font-extrabold text-amber-800 dark:text-amber-300">Account restricted</p>
              <p className="text-xs text-amber-800/90 dark:text-amber-300/90">{restriction}</p>
            </div>
          </div>
        )}
      </div>

      {/* 2. Main */}
      <div className="flex-1 min-h-0 flex flex-col lg:flex-row gap-2.5 overflow-hidden">
        {/* Directory */}
        <div className={cn(selectedId ? 'hidden lg:flex' : 'flex', 'w-full lg:w-80 flex-col rounded-3xl border border-slate-200/80 dark:border-slate-800/80 bg-white/95 dark:bg-slate-900/90 backdrop-blur-md shadow-xs overflow-hidden shrink-0')}>
          <div className="p-3 border-b border-slate-100 dark:border-slate-800/80 space-y-2 bg-slate-50/50 dark:bg-slate-900/50">
            <div className="flex items-center gap-1.5 flex-wrap">
              {[
                { v: 'all', label: `All Mentors (${tutors.length})` },
                ...(totalUnread > 0 ? [{ v: 'unread', label: `● Unread (${totalUnread})` }] : []),
                ...subjects.map((s) => ({ v: s, label: s })),
              ].map((p) => {
                const sel = filter.toLowerCase() === p.v.toLowerCase()
                return (
                  <button
                    key={p.v}
                    type="button"
                    onClick={() => setFilter(sel && p.v !== 'all' ? 'all' : p.v)}
                    className={cn('px-2.5 py-1 rounded-full text-[11px] font-bold border transition-colors cursor-pointer', sel ? 'bg-[#5B4DF0] border-[#5B4DF0] text-white' : 'bg-white dark:bg-slate-900 border-slate-200 dark:border-slate-700 text-slate-700 dark:text-slate-200')}
                  >
                    {p.label}
                  </button>
                )
              })}
            </div>
            <div className="relative">
              <Search className="absolute left-3 top-2.5 h-3.5 w-3.5 text-slate-400" />
              <Input
                placeholder="Search mentor by name, subject, or message..."
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                className="pl-8 pr-7 h-9 text-xs bg-white dark:bg-slate-800/80 border-slate-200 dark:border-slate-700/80 rounded-xl focus-visible:ring-indigo-500"
              />
              {searchQuery && (
                <button type="button" onClick={() => setSearchQuery('')} aria-label="Clear search" className="absolute right-2 top-2.5 text-slate-400 hover:text-slate-600 cursor-pointer">
                  <X className="w-3.5 h-3.5" />
                </button>
              )}
            </div>
          </div>

          <div className="flex-1 overflow-y-auto p-2 space-y-1.5 no-scrollbar">
            {listLoading && tutors.length === 0 ? (
              <div className="space-y-2 p-1">
                {[0, 1, 2].map((i) => (
                  <div key={i} className="h-[76px] rounded-2xl bg-slate-100 dark:bg-slate-800/70 animate-pulse" />
                ))}
              </div>
            ) : listError && tutors.length === 0 ? (
              <div className="py-10 px-4 text-center space-y-2">
                <p className="text-xs font-bold text-slate-700 dark:text-slate-300">Could not load your mentors</p>
                <p className="text-[11px] text-slate-400">{listError}</p>
                <button type="button" onClick={() => void loadTutors()} className="text-xs font-bold text-indigo-600 underline cursor-pointer">
                  Try again
                </button>
              </div>
            ) : filteredTutors.length === 0 ? (
              <div className="flex flex-col items-center justify-center py-12 px-4 text-center space-y-2">
                <div className="w-10 h-10 rounded-2xl bg-indigo-50 dark:bg-indigo-950/60 flex items-center justify-center text-indigo-500">
                  <User className="w-5 h-5" />
                </div>
                <p className="text-xs font-bold text-slate-700 dark:text-slate-300">{filtering ? 'No mentors found' : 'No tutor assigned yet'}</p>
                <p className="text-[11px] text-slate-400 max-w-[220px]">
                  {filtering ? 'Try clearing the search query or selecting a different filter tab.' : "You're not enrolled in a batch yet. Your faculty mentors appear here as soon as you are."}
                </p>
              </div>
            ) : (
              filteredTutors.map((t) => {
                const isSelected = selectedId === t.id
                const hasUnread = t.unreadCount > 0
                const last = t.lastMessage
                return (
                  <button
                    key={t.id}
                    type="button"
                    onClick={() => selectTutor(t)}
                    className={cn(
                      'w-full p-2.5 rounded-2xl text-left transition-all flex items-center gap-3 cursor-pointer border',
                      isSelected
                        ? 'bg-[#5B4DF0] border-[#5B4DF0] text-white shadow-md shadow-indigo-600/20'
                        : hasUnread
                          ? 'bg-indigo-50/70 dark:bg-indigo-500/10 border-indigo-200 dark:border-indigo-500/30 text-slate-800 dark:text-slate-200'
                          : 'bg-white dark:bg-white/[0.02] border-slate-200/70 dark:border-slate-800 hover:bg-slate-100/80 dark:hover:bg-slate-800/60 text-slate-800 dark:text-slate-200'
                    )}
                  >
                    <UserAvatar avatarUrl={t.avatar_url} name={t.full_name || 'Academic Tutor'} role="tutor" size="md" animated={false} showStatus={online.has(t.id)} isOnline={online.has(t.id)} />
                    <div className="flex-1 min-w-0">
                      <div className="flex items-center justify-between gap-2">
                        <p className="font-bold text-xs sm:text-sm truncate">{t.full_name || 'Academic Tutor'}</p>
                        {last && <span className={cn('text-[10px] shrink-0', isSelected ? 'text-indigo-100' : hasUnread ? 'font-bold text-[#5B4DF0] dark:text-indigo-300' : 'text-slate-400')}>{listTime(last.created_at)}</span>}
                      </div>
                      <div className="flex items-center gap-1 flex-wrap mt-0.5">
                        <span className={cn('text-[9.5px] font-bold px-1.5 py-0.5 rounded-md', isSelected ? 'bg-white/20 text-white' : 'bg-slate-100 dark:bg-white/10 text-slate-500 dark:text-slate-400')}>{t.isPrimary ? 'Lead Faculty' : 'Faculty Mentor'}</span>
                        {(t.subject || t.batchName) && (
                          <span className={cn('text-[9.5px] font-bold px-1.5 py-0.5 rounded-md truncate max-w-[150px]', isSelected ? 'bg-white/20 text-white' : 'bg-indigo-50 dark:bg-indigo-500/15 text-indigo-700 dark:text-indigo-300')}>
                            {t.subject ? `${t.subject}${t.batchName ? ` • ${t.batchName}` : ''}` : t.batchName}
                          </span>
                        )}
                      </div>
                      <div className="flex items-center gap-1.5 mt-0.5 min-w-0">
                        {last ? (
                          <>
                            {last.is_me && <CheckCheck className={cn('w-3 h-3 shrink-0', last.is_read ? 'text-sky-400' : isSelected ? 'text-indigo-100' : 'text-slate-400')} />}
                            <p className={cn('text-[11px] truncate', isSelected ? 'text-indigo-100' : hasUnread ? 'font-bold text-slate-800 dark:text-slate-100' : 'text-slate-400')}>
                              {last.is_me ? 'You: ' : ''}
                              {lastMessagePreview({ text: last.text, attachment_name: last.attachment_name, attachment_url: last.deleted ? null : 'x' })}
                            </p>
                          </>
                        ) : (
                          <span className={cn('text-[10px] font-bold px-1.5 py-0.5 rounded-full', isSelected ? 'bg-white/20 text-white' : 'bg-indigo-50 dark:bg-indigo-500/10 text-[#5B4DF0] dark:text-indigo-300')}>💬 Tap to ask your doubt</span>
                        )}
                      </div>
                    </div>
                    {hasUnread ? (
                      <span className={cn('min-w-[18px] h-[18px] px-1.5 rounded-full text-[10px] font-black flex items-center justify-center shrink-0', isSelected ? 'bg-white text-[#5B4DF0]' : 'bg-[#5B4DF0] text-white')}>{t.unreadCount}</span>
                    ) : (
                      <ChevronRight className={cn('w-4 h-4 shrink-0', isSelected ? 'text-white' : 'text-slate-400')} />
                    )}
                  </button>
                )
              })
            )}
          </div>
        </div>

        {/* Conversation */}
        <div className={cn(selectedId ? 'flex' : 'hidden lg:flex', 'flex-1 flex-col rounded-3xl border border-slate-200/80 dark:border-slate-800/80 bg-white dark:bg-slate-900 shadow-xs overflow-hidden min-w-0')}>
          {peer && me ? (
            <ConversationView
              myId={me}
              myName={user?.full_name || 'You'}
              peer={peer}
              messages={convo.thread.messages}
              loading={convo.thread.loading}
              hasMore={convo.thread.hasMore}
              loadingOlder={convo.thread.loadingOlder}
              onLoadOlder={convo.thread.loadOlder}
              quickPrompts={STUDENT_QUICK_PROMPTS}
              accent="indigo"
              emptyCopy={{ title: 'Start a conversation', subtitle: 'Ask questions about homework, test prep, or class schedules.' }}
              onSendText={convo.sendText}
              onPickAttachment={convo.pickAttachment}
              onRetry={convo.retry}
              onDiscard={convo.discard}
              onRefresh={() => void convo.thread.reload()}
              sending={convo.sending}
              // Payment lock / suspension: keep the thread readable but make the composer inert.
              canSend={!restriction}
              restrictionReason={restriction}
              peerOnline={peerOnline}
              readReceipts={myReceipts && peerPrivacy.readReceipts}
              onBack={() => {
                if (typeof window !== 'undefined' && window.innerWidth >= 1024) {
                  router.push('/student/chat')
                } else {
                  backToList()
                }
              }}
            />
          ) : (
            <div className="flex-1 flex flex-col items-center justify-center p-8 text-center space-y-3 bg-slate-50/30 dark:bg-slate-950/20">
              <div className="w-16 h-16 rounded-3xl bg-indigo-50 dark:bg-indigo-950/60 border border-indigo-100 dark:border-indigo-900/50 flex items-center justify-center text-indigo-600 dark:text-indigo-400 shadow-sm">
                <MessageSquare className="w-8 h-8" />
              </div>
              <div className="space-y-1 max-w-sm">
                <h3 className="text-base font-bold text-slate-800 dark:text-slate-200">Select a Faculty Tutor</h3>
                <p className="text-xs text-slate-400 leading-relaxed">Choose an assigned faculty member from the directory to ask doubts, submit homework questions, or view past messages.</p>
              </div>
            </div>
          )}
        </div>
      </div>
    </div>
  )
}
