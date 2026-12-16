'use client'

import React, { useCallback, useEffect, useMemo, useState } from 'react'
import { useRouter, useSearchParams } from 'next/navigation'
import { MessageSquare, Search, User, Users, X } from 'lucide-react'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { useVibration } from '@/hooks/use-vibration'
import { Input } from '@/components/ui/input'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { cn } from '@/lib/utils'
import { chatRestriction } from '@/lib/chat-thread'
import { usePeerOnline, usePresence, useChatPrivacy } from '@/lib/chat-presence'
import { ConversationView } from '@/components/chat/ConversationView'
import { useConversation } from '@/components/chat/useConversation'
import type { ConversationPeer } from '@/components/chat/MessageBubble'

interface Profile {
  id: string
  full_name: string | null
  email: string
  role: string
  avatar_url?: string | null
  is_suspended?: boolean | null
  is_payment_locked?: boolean | null
  show_read_receipts?: boolean | null
  show_online_status?: boolean | null
}

interface StudentLite {
  id: string
  full_name: string | null
  email: string
  role: string
  avatar_url?: string | null
}

export const TUTOR_QUICK_PROMPTS = [
  '👍 Well done, keep up the great effort!',
  "📚 Please review the assigned notes before tomorrow's class.",
  '📝 Checked your homework submission — good work!',
  '⏰ Please submit your pending homework as soon as possible.',
  "❓ Let's discuss this doubt in detail during our next session.",
]

export default function TutorChatPage({ initialPeerId }: { initialPeerId?: string } = {}) {
  const supabase = useMemo(() => createClient(), [])
  const router = useRouter()
  const searchParams = useSearchParams()
  const { lightClick } = useVibration()

  const [user, setUser] = useState<Profile | null>(null)
  const [students, setStudents] = useState<StudentLite[]>([])
  const [listLoading, setListLoading] = useState(true)
  const [listError, setListError] = useState<string | null>(null)
  const [selectedId, setSelectedId] = useState<string | null>(initialPeerId || searchParams.get('peer'))
  const [searchQuery, setSearchQuery] = useState('')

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

  const loadStudents = useCallback(async () => {
    if (!me) return
    const cacheKey = `offline:tutor-chat-students:${me}`
    try {
      const cached = await readOfflineCache<StudentLite[]>(cacheKey)
      if (cached && cached.length > 0) {
        setStudents(cached)
        setListLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }
      // 1. Batches assigned to this tutor
      const { data: profile } = await supabase.from('profiles').select('role').eq('id', me).single()
      const { data: batchTutors, error: batchError } = profile?.role === 'admin' ? await supabase.from('batches').select('batch_id:id').eq('is_active', true) : await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', me)
      if (batchError) throw batchError
      if (!batchTutors || batchTutors.length === 0) {
        setStudents([])
        setListError(null)
        return
      }
      const batchIds = batchTutors.map((bt: { batch_id: string }) => bt.batch_id)
      // 2. Enrolled active students
      const { data: enrollments, error: enrollError } = await supabase.from('enrollments').select('student_id').in('batch_id', batchIds).eq('is_active', true)
      if (enrollError) throw enrollError
      if (!enrollments || enrollments.length === 0) {
        setStudents([])
        setListError(null)
        return
      }
      const studentIds = [...new Set(enrollments.map((e: { student_id: string }) => e.student_id))]
      // 3. Student profiles
      const { data: profiles, error: profileError } = await supabase.from('profiles').select('id, full_name, email, role, avatar_url').in('id', studentIds).eq('is_active', true).order('full_name')
      if (profileError) throw profileError
      const list = (profiles || []) as StudentLite[]
      setStudents(list)
      setListError(null)
      await writeOfflineCache(cacheKey, list, 24 * 60 * 60 * 1000)
    } catch (error) {
      console.error('Error loading students:', error)
      setListError(error instanceof Error ? error.message : 'Failed to load students')
    } finally {
      setListLoading(false)
    }
  }, [supabase, me])

  useEffect(() => {
    void loadUser()
  }, [loadUser])
  useEffect(() => {
    if (me) void loadStudents()
  }, [me, loadStudents])
  useOnlineSync(() => {
    if (me) void loadStudents()
  })

  const selectedStudent = useMemo(() => students.find((s) => s.id === selectedId) ?? null, [students, selectedId])
  const peer: ConversationPeer | null = useMemo(() => {
    if (!selectedId) return null
    if (selectedStudent) {
      return { id: selectedStudent.id, name: selectedStudent.full_name || 'Student', email: selectedStudent.email, avatarUrl: selectedStudent.avatar_url, role: 'student', roleLabel: 'Student', statusLine: selectedStudent.email }
    }
    // Cold-start deep link (push tap): the roster may not list this student yet.
    return { id: selectedId, name: searchParams.get('name') || 'Student', email: searchParams.get('email'), role: 'student', roleLabel: 'Student', statusLine: searchParams.get('email') || undefined }
  }, [selectedId, selectedStudent, searchParams])

  const syncUrl = useCallback((id: string | null) => {
    if (typeof window === 'undefined') return
    const root = window.location.pathname.startsWith('/admin') ? '/admin/chat' : '/tutor/chat'
    const url = id ? `${root}?peer=${id}` : root
    if (`${window.location.pathname}${window.location.search}` !== url) window.history.replaceState(window.history.state, '', url)
  }, [])

  const selectStudent = (s: StudentLite) => {
    lightClick()
    setSelectedId(s.id)
    syncUrl(s.id)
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
  const studentOnline = usePeerOnline(me, selectedId, myOnline)
  const peerOnline = myOnline && peerPrivacy.onlineStatus ? studentOnline : null

  const convo = useConversation({ me, profile: user, peerId: selectedId, peerName: peer?.name || 'Student', topic: 'tutor_messages', attachmentSentToast: 'File sent successfully!' })

  const filteredStudents = useMemo(() => {
    const q = searchQuery.toLowerCase().trim()
    if (!q) return students
    return students.filter((s) => s.full_name?.toLowerCase().includes(q) || s.email.toLowerCase().includes(q))
  }, [searchQuery, students])

  const firstName = peer?.name.split(' ')[0] || 'the student'

  return (
    <div className="h-full w-full max-w-5xl mx-auto flex flex-col min-h-0 overflow-hidden">
      {/* 1. Header (desktop, or when on the roster) */}
      <div className={cn(selectedId ? 'hidden lg:block' : 'block', 'shrink-0 pb-1.5 space-y-2')}>
        <div className="flex items-center justify-between gap-3 pt-0.5">
          <div className="flex items-center gap-2">
            <div className="w-8 h-8 rounded-xl bg-amber-600/10 text-amber-600 dark:bg-amber-500/20 dark:text-amber-400 flex items-center justify-center font-bold">
              <MessageSquare className="w-4 h-4" />
            </div>
            <h1 className="text-xl font-black tracking-tight text-slate-900 dark:text-white">Student Messages &amp; Doubts</h1>
          </div>
        </div>
        {restriction && (
          <div className="p-3 rounded-2xl bg-amber-50 dark:bg-amber-500/10 border border-amber-200 dark:border-amber-500/35 text-xs text-amber-800 dark:text-amber-300">
            <span className="font-extrabold">Account restricted.</span> {restriction}
          </div>
        )}
      </div>

      {/* 2. Main */}
      <div className="flex-1 min-h-0 flex flex-col lg:flex-row gap-2.5 overflow-hidden">
        {/* Roster */}
        <div className={cn(selectedId ? 'hidden lg:flex' : 'flex', 'w-full lg:w-80 flex-col rounded-3xl border border-slate-200/80 dark:border-slate-800/80 bg-white/95 dark:bg-slate-900/90 backdrop-blur-md shadow-xs overflow-hidden shrink-0')}>
          <div className="p-4 border-b border-slate-100 dark:border-slate-800/80 space-y-3 bg-slate-50/50 dark:bg-slate-900/50">
            <div className="flex items-center justify-between">
              <div className="flex items-center gap-2">
                <Users className="w-4 h-4 text-amber-600 dark:text-amber-400" />
                <h2 className="font-bold text-sm text-slate-800 dark:text-slate-200">Enrolled Students</h2>
              </div>
              <span className="text-[11px] font-semibold px-2 py-0.5 rounded-full bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-400">{filteredStudents.length}</span>
            </div>
            <div className="relative">
              <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
              <Input
                placeholder="Search by student name or email..."
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                className="pl-9 pr-8 h-9 text-xs bg-white dark:bg-slate-800/80 border-slate-200 dark:border-slate-700/80 rounded-xl focus-visible:ring-amber-500"
              />
              {searchQuery && (
                <button type="button" onClick={() => setSearchQuery('')} aria-label="Clear search" className="absolute right-2.5 top-2.5 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 cursor-pointer">
                  <X className="w-4 h-4" />
                </button>
              )}
            </div>
          </div>

          <div className="flex-1 overflow-y-auto p-2 space-y-1.5">
            {listLoading && students.length === 0 ? (
              <div className="space-y-2 p-1">
                {[0, 1, 2, 3, 4].map((i) => (
                  <div key={i} className="h-16 rounded-2xl bg-slate-100 dark:bg-slate-800/70 animate-pulse" />
                ))}
              </div>
            ) : listError && students.length === 0 ? (
              <div className="py-10 px-4 text-center space-y-2">
                <p className="text-sm font-semibold text-slate-700 dark:text-slate-300">Could not load students</p>
                <p className="text-xs text-slate-400">{listError}</p>
                <button type="button" onClick={() => void loadStudents()} className="text-xs font-bold text-amber-600 underline cursor-pointer">
                  Try again
                </button>
              </div>
            ) : filteredStudents.length === 0 ? (
              <div className="flex flex-col items-center justify-center py-12 px-4 text-center space-y-3">
                <div className="w-12 h-12 rounded-2xl bg-amber-50 dark:bg-amber-950/60 flex items-center justify-center text-amber-600">
                  <User className="w-6 h-6" />
                </div>
                <div>
                  <p className="text-sm font-semibold text-slate-700 dark:text-slate-300">No students found</p>
                  <p className="text-xs text-slate-400 mt-1 max-w-[200px]">{searchQuery ? 'Try a different search keyword' : 'No active students enrolled in your assigned batches.'}</p>
                </div>
              </div>
            ) : (
              filteredStudents.map((student) => {
                const isSelected = selectedId === student.id
                return (
                  <button
                    key={student.id}
                    type="button"
                    onClick={() => selectStudent(student)}
                    className={cn(
                      'w-full p-3 rounded-2xl text-left transition-all duration-200 flex items-center gap-3 group relative cursor-pointer',
                      isSelected ? 'bg-amber-600 text-white shadow-md shadow-amber-600/20' : 'hover:bg-slate-100/80 dark:hover:bg-slate-800/60 text-slate-800 dark:text-slate-200'
                    )}
                  >
                    <UserAvatar avatarUrl={student.avatar_url} name={student.full_name || 'Student'} role="student" size="md" animated showStatus={online.has(student.id)} isOnline={online.has(student.id)} />
                    <div className="flex-1 min-w-0">
                      <p className="font-semibold text-sm truncate">{student.full_name || 'Student'}</p>
                      <p className={cn('text-xs truncate font-normal mt-0.5', isSelected ? 'text-amber-100' : 'text-slate-500 dark:text-slate-400')}>{student.email}</p>
                    </div>
                    {isSelected && <div className="w-2 h-2 rounded-full bg-white shrink-0 animate-pulse" />}
                  </button>
                )
              })
            )}
          </div>
        </div>

        {/* Conversation */}
        <div className={cn(selectedId ? 'flex' : 'hidden lg:flex', 'flex-1 flex-col rounded-[24px] border border-slate-200/80 dark:border-slate-800/80 bg-white/95 dark:bg-slate-900/90 backdrop-blur-md shadow-sm overflow-hidden min-w-0')}>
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
              quickPrompts={TUTOR_QUICK_PROMPTS}
              accent="amber"
              emptyCopy={{ title: 'Start a conversation', subtitle: `Send a message or study resource to ${firstName}.` }}
              onSendText={convo.sendText}
              onPickAttachment={convo.pickAttachment}
              onRetry={convo.retry}
              onDiscard={convo.discard}
              onDeleteForEveryone={convo.deleteForEveryone}
              onRefresh={() => void convo.thread.reload()}
              sending={convo.sending}
              canSend={!restriction}
              restrictionReason={restriction}
              peerOnline={peerOnline}
              readReceipts={myReceipts && peerPrivacy.readReceipts}
              onBack={() => {
                if (typeof window !== 'undefined' && window.innerWidth >= 1024) {
                  router.push('/tutor/chat')
                } else {
                  backToList()
                }
              }}
            />
          ) : (
            <div className="flex-1 flex flex-col items-center justify-center p-8 text-center space-y-4 bg-slate-50/30 dark:bg-slate-950/20">
              <div className="w-20 h-20 rounded-3xl bg-amber-50 dark:bg-amber-950/60 border border-amber-100 dark:border-amber-900/50 flex items-center justify-center text-amber-600 dark:text-amber-400 shadow-sm">
                <MessageSquare className="w-10 h-10" />
              </div>
              <div className="space-y-1.5 max-w-sm">
                <h3 className="text-lg font-bold text-slate-800 dark:text-slate-200">Select a Student to Start Messaging</h3>
                <p className="text-xs sm:text-sm text-slate-500 dark:text-slate-400 leading-relaxed">Select an enrolled student from the directory on the left to discuss academic progress, answer homework queries, or provide guidance.</p>
              </div>
            </div>
          )}
        </div>
      </div>
    </div>
  )
}
