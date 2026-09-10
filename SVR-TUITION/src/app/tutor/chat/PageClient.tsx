'use client'

import React, { useEffect, useState, useRef, useCallback, useMemo } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { toast } from 'sonner'
import {
  Send,
  Paperclip,
  Download,
  User,
  Search,
  X,
  Check,
  CheckCheck,
  Clock,
  AlertCircle,
  Sparkles,
  ArrowLeft,
  GraduationCap,
  MessageSquare,
  FileText,
  Image as ImageIcon,
  ExternalLink,
  ShieldCheck,
  RefreshCw,
  Eye,
  SmilePlus,
  Users,
  BookOpen
} from 'lucide-react'
import { uploadFile } from '@/lib/upload-file'
import { sendOrQueueRequest } from '@/lib/offline-queue'
import { m, AnimatePresence } from '@/lib/motion'
import { useVibration } from '@/hooks/use-vibration'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog'
import { UserAvatar } from '@/components/ui/UserAvatar'

interface Profile {
  id: string
  full_name: string | null
  email: string
  role: string
  avatar_url?: string | null
}

interface Message {
  id: string
  sender_id: string
  receiver_id: string
  text: string | null
  attachment_url: string | null
  attachment_name: string | null
  is_read: boolean
  created_at: string
  is_pending?: boolean
  is_failed?: boolean
}

function createTempMessageId(): string {
  const cryptoObj = typeof globalThis !== 'undefined' ? globalThis.crypto : undefined
  if (cryptoObj && typeof cryptoObj.randomUUID === 'function') {
    return cryptoObj.randomUUID()
  }

  return `tmp-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`
}

function getInitials(name: string | null | undefined): string {
  if (!name) return 'ST'
  const parts = name.trim().split(/\s+/)
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase()
  return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase()
}

const AVATAR_GRADIENTS = [
  'from-indigo-600 to-blue-600',
  'from-teal-600 to-emerald-600',
  'from-purple-600 to-pink-600',
  'from-amber-600 to-orange-600',
  'from-rose-600 to-pink-600',
  'from-sky-600 to-cyan-600'
]

function getAvatarGradient(id: string): string {
  let hash = 0
  for (let i = 0; i < id.length; i++) {
    hash = (hash + id.charCodeAt(i)) % AVATAR_GRADIENTS.length
  }
  return AVATAR_GRADIENTS[hash]
}

function isImageAttachment(filename: string | null, url: string | null): boolean {
  if (!filename && !url) return false
  const target = (filename || url || '').toLowerCase()
  return /\.(png|jpe?g|webp|gif|svg)$/i.test(target)
}

function formatMessageDateGroup(dateStr: string): string {
  const messageDate = new Date(dateStr)
  const today = new Date()
  const yesterday = new Date()
  yesterday.setDate(today.getDate() - 1)

  const isToday =
    messageDate.getDate() === today.getDate() &&
    messageDate.getMonth() === today.getMonth() &&
    messageDate.getFullYear() === today.getFullYear()

  if (isToday) return 'Today'

  const isYesterday =
    messageDate.getDate() === yesterday.getDate() &&
    messageDate.getMonth() === yesterday.getMonth() &&
    messageDate.getFullYear() === yesterday.getFullYear()

  if (isYesterday) return 'Yesterday'

  return messageDate.toLocaleDateString('en-US', {
    month: 'short',
    day: 'numeric',
    year: messageDate.getFullYear() !== today.getFullYear() ? 'numeric' : undefined
  })
}

const TUTOR_QUICK_PROMPTS = [
  "👍 Well done, keep up the great effort!",
  "📚 Please review the assigned notes before tomorrow's class.",
  "📝 Checked your homework submission — good work!",
  "⏰ Please submit your pending homework as soon as possible.",
  "❓ Let's discuss this doubt in detail during our next session."
]

export default function TutorChatPage() {
  const supabase = useMemo(() => createClient(), [])
  const { lightClick, successPattern: hapticSuccess, errorPattern: hapticError } = useVibration()

  const [user, setUser] = useState<Profile | null>(null)
  const [students, setStudents] = useState<Profile[]>([])
  const [selectedStudent, setSelectedStudent] = useState<Profile | null>(null)
  const [messages, setMessages] = useState<Message[]>([])
  const [newMessage, setNewMessage] = useState('')
  const [searchQuery, setSearchQuery] = useState('')
  const [uploading, setUploading] = useState(false)
  const [previewImage, setPreviewImage] = useState<{ url: string; name: string } | null>(null)

  const messagesEndRef = useRef<HTMLDivElement>(null)
  const fileInputRef = useRef<HTMLInputElement>(null)
  const messageInputRef = useRef<HTMLInputElement>(null)

  // Filter students based on search query
  const filteredStudents = useMemo(() => {
    if (searchQuery.trim() === '') return students
    const query = searchQuery.toLowerCase().trim()
    return students.filter(
      (s) =>
        s.full_name?.toLowerCase().includes(query) ||
        s.email.toLowerCase().includes(query)
    )
  }, [searchQuery, students])

  const scrollToBottom = useCallback((smooth = true) => {
    messagesEndRef.current?.scrollIntoView({ behavior: smooth ? 'smooth' : 'auto' })
  }, [])

  const loadUser = useCallback(async () => {
    const {
      data: { user: authUser },
    } = await supabase.auth.getUser()
    if (!authUser) return

    const { data } = await supabase
      .from('profiles')
      .select('id, full_name, email, role')
      .eq('id', authUser.id)
      .single()

    if (data) {
      setUser(data as Profile)
    }
  }, [supabase])

  const loadStudents = useCallback(async () => {
    if (!user) return

    try {
      // 1. Get batches assigned to this tutor
      const { data: batchTutors, error: batchError } = await supabase
        .from('batch_tutors')
        .select('batch_id')
        .eq('tutor_id', user.id)

      if (batchError || !batchTutors || batchTutors.length === 0) {
        setStudents([])
        return
      }

      const batchIds = batchTutors.map((bt: { batch_id: string }) => bt.batch_id)

      // 2. Get enrolled active students
      const { data: enrollments, error: enrollError } = await supabase
        .from('enrollments')
        .select('student_id')
        .in('batch_id', batchIds)
        .eq('is_active', true)

      if (enrollError || !enrollments || enrollments.length === 0) {
        setStudents([])
        return
      }

      const studentIds = [...new Set(enrollments.map((e: { student_id: string }) => e.student_id))]

      // 3. Get student profile details
      const { data: profiles, error: profileError } = await supabase
        .from('profiles')
        .select('id, full_name, email, role')
        .in('id', studentIds)
        .eq('is_active', true)
        .order('full_name')

      if (profileError) {
        throw profileError
      }

      setStudents((profiles as Profile[]) || [])
    } catch (error) {
      console.error('Error loading students:', error)
      setStudents([])
    }
  }, [supabase, user])

  const loadMessages = useCallback(async () => {
    if (!user || !selectedStudent) return

    const { data, error } = await supabase
      .from('messages')
      .select('id, sender_id, receiver_id, text, attachment_url, attachment_name, is_read, created_at')
      .or(
        `and(sender_id.eq.${user.id},receiver_id.eq.${selectedStudent.id}),and(sender_id.eq.${selectedStudent.id},receiver_id.eq.${user.id})`
      )
      .order('created_at', { ascending: false })
      .limit(60)

    if (error) {
      console.error('Error loading messages:', error)
      toast.error('Failed to load messages')
      return
    }

    setMessages(((data as Message[]) || []).reverse())
  }, [supabase, user, selectedStudent])

  const markMessagesAsRead = useCallback(async () => {
    if (!user || !selectedStudent) return

    await supabase
      .from('messages')
      .update({ is_read: true })
      .eq('sender_id', selectedStudent.id)
      .eq('receiver_id', user.id)
      .eq('is_read', false)
  }, [supabase, user, selectedStudent])

  useEffect(() => {
    loadUser()
  }, [loadUser])

  useEffect(() => {
    if (user) {
      loadStudents()
    }
  }, [user, loadStudents])

  useEffect(() => {
    if (selectedStudent && user) {
      loadMessages()
      markMessagesAsRead()

      // Subscribe to realtime message notifications
      const channel = supabase
        .channel(`tutor_messages:${user.id}:${selectedStudent.id}`)
        .on(
          'postgres_changes',
          {
            event: 'INSERT',
            schema: 'public',
            table: 'messages',
            filter: `receiver_id=eq.${user.id}`,
          },
          (payload: { new: Message }) => {
            const newMsg = payload.new as Message
            if (newMsg.sender_id === selectedStudent.id) {
              setMessages((prev) => {
                if (prev.some((m) => m.id === newMsg.id)) return prev
                return [...prev, newMsg]
              })
              markMessagesAsRead()
            }
          }
        )
        .subscribe()

      return () => {
        supabase.removeChannel(channel)
      }
    }
  }, [selectedStudent, user, supabase, loadMessages, markMessagesAsRead])

  useEffect(() => {
    scrollToBottom(true)
  }, [messages, scrollToBottom])

  const sendMessage = useCallback(
    async (e?: React.FormEvent, customText?: string) => {
      if (e) e.preventDefault()
      const messageText = (customText ?? newMessage).trim()
      if (!user || !selectedStudent || !messageText) return

      lightClick()
      setNewMessage('') // Clear immediately for snappy UX

      const tempMessageId = createTempMessageId()
      const tempMessage: Message = {
        id: tempMessageId,
        sender_id: user.id,
        receiver_id: selectedStudent.id,
        text: messageText,
        attachment_url: null,
        attachment_name: null,
        is_read: false,
        created_at: new Date().toISOString(),
        is_pending: false,
      }

      setMessages((prev) => [...prev, tempMessage])

      try {
        const { queued, response } = await sendOrQueueRequest(
          '/api/chat',
          {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
              receiver_id: selectedStudent.id,
              text: messageText,
            }),
          },
          { meta: { kind: 'chat-message', clientId: tempMessageId } }
        )

        if (queued) {
          setMessages((prev) =>
            prev.map((msg) =>
              msg.id === tempMessageId ? { ...msg, is_pending: true } : msg
            )
          )
          toast.message('You are offline. Message queued for sync.')
          return
        }

        if (!response?.ok) {
          const err = await response?.json().catch(() => ({}))
          throw new Error(err?.error || 'Failed to send message')
        }

        hapticSuccess()
      } catch (error: any) {
        hapticError()
        setMessages((prev) => prev.filter((msg) => msg.id !== tempMessageId))
        toast.error(error.message || 'Failed to send message')
        setNewMessage(messageText)
      }
    },
    [user, selectedStudent, newMessage, lightClick, hapticSuccess, hapticError]
  )

  const retryMessage = useCallback(
    async (message: Message) => {
      if (!user || message.sender_id !== user.id) return
      if (!message.text && !message.attachment_url) return

      lightClick()

      try {
        const payload = message.text
          ? { receiver_id: message.receiver_id, text: message.text }
          : {
              receiver_id: message.receiver_id,
              attachment_url: message.attachment_url,
              attachment_name: message.attachment_name,
            }

        const { queued, response } = await sendOrQueueRequest(
          '/api/chat',
          {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(payload),
          },
          { meta: { kind: 'chat-message', clientId: message.id } }
        )

        if (queued) {
          setMessages((prev) =>
            prev.map((msg) =>
              msg.id === message.id
                ? { ...msg, is_pending: true, is_failed: false }
                : msg
            )
          )
          toast.message('You are offline. Message queued for sync.')
          return
        }

        if (!response?.ok) {
          const err = await response?.json().catch(() => ({}))
          throw new Error(err?.error || 'Failed to send message')
        }

        setMessages((prev) =>
          prev.map((msg) =>
            msg.id === message.id
              ? { ...msg, is_pending: false, is_failed: false }
              : msg
          )
        )
        hapticSuccess()
      } catch (error) {
        hapticError()
        toast.error(error instanceof Error ? error.message : 'Failed to send message')
      }
    },
    [user, lightClick, hapticSuccess, hapticError]
  )

  const discardFailedMessage = useCallback(
    (messageId: string) => {
      lightClick()
      setMessages((prev) => prev.filter((msg) => msg.id !== messageId))
    },
    [lightClick]
  )

  const handleFileUpload = useCallback(
    async (e: React.ChangeEvent<HTMLInputElement>) => {
      const file = e.target.files?.[0]
      if (!file || !user || !selectedStudent) return

      setUploading(true)
      lightClick()

      const tempMessageId = createTempMessageId()

      try {
        const { url: publicUrl } = await uploadFile(file, 'chat_attachment', user.id)

        const tempMessage: Message = {
          id: tempMessageId,
          sender_id: user.id,
          receiver_id: selectedStudent.id,
          text: null,
          attachment_url: publicUrl,
          attachment_name: file.name,
          is_read: false,
          created_at: new Date().toISOString(),
          is_pending: false,
        }

        setMessages((prev) => [...prev, tempMessage])

        const { queued, response } = await sendOrQueueRequest(
          '/api/chat',
          {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
              receiver_id: selectedStudent.id,
              attachment_url: publicUrl,
              attachment_name: file.name,
            }),
          },
          { meta: { kind: 'chat-message', clientId: tempMessageId } }
        )

        if (queued) {
          setMessages((prev) =>
            prev.map((msg) =>
              msg.id === tempMessageId ? { ...msg, is_pending: true } : msg
            )
          )
          toast.message('You are offline. Message queued for sync.')
          return
        }

        if (!response?.ok) {
          const err = await response?.json().catch(() => ({}))
          throw new Error(err?.error || 'Failed to send file')
        }

        hapticSuccess()
        toast.success('File sent successfully!')
      } catch {
        hapticError()
        setMessages((prev) => prev.filter((msg) => msg.id !== tempMessageId))
        toast.error('Failed to upload file')
      } finally {
        setUploading(false)
        if (fileInputRef.current) {
          fileInputRef.current.value = ''
        }
      }
    },
    [user, selectedStudent, lightClick, hapticSuccess, hapticError]
  )

  const handleStudentSelect = useCallback(
    (student: Profile) => {
      lightClick()
      setSelectedStudent(student)
    },
    [lightClick]
  )

  const handleBackToList = useCallback(() => {
    lightClick()
    setSelectedStudent(null)
  }, [lightClick])

  // Group messages by date for clean messaging timeline
  const groupedMessages = useMemo(() => {
    const groups: { dateLabel: string; items: Message[] }[] = []
    let currentLabel = ''
    let currentItems: Message[] = []

    messages.forEach((msg) => {
      const label = formatMessageDateGroup(msg.created_at)
      if (label !== currentLabel) {
        if (currentItems.length > 0) {
          groups.push({ dateLabel: currentLabel, items: currentItems })
        }
        currentLabel = label
        currentItems = [msg]
      } else {
        currentItems.push(msg)
      }
    })

    if (currentItems.length > 0) {
      groups.push({ dateLabel: currentLabel, items: currentItems })
    }

    return groups
  }, [messages])

  return (
    <div className="h-full w-full max-w-5xl mx-auto flex flex-col min-h-0 overflow-hidden">
      {/* 1. Header (Desktop only or when on student list) */}
      <div className={`${selectedStudent ? 'hidden lg:block' : 'block'} shrink-0 pb-1.5`}>
        <div className="flex items-center justify-between gap-3 pt-0.5">
          <div className="flex items-center gap-2">
            <div className="w-8 h-8 rounded-xl bg-amber-600/10 text-amber-600 dark:bg-amber-500/20 dark:text-amber-400 flex items-center justify-center font-bold">
              <MessageSquare className="w-4 h-4" />
            </div>
            <h1 className="text-xl font-black tracking-tight text-slate-900 dark:text-white">
              Student Messages & Doubts
            </h1>
          </div>
          <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-emerald-50 dark:bg-emerald-950/60 text-emerald-700 dark:text-emerald-300 border border-emerald-200/60">
            <span className="w-2 h-2 rounded-full bg-emerald-500 animate-pulse" />
            Realtime Active
          </span>
        </div>
      </div>

      {/* 2. Main Chat Container */}
      <div className="flex-1 min-h-0 flex flex-col lg:flex-row gap-2.5 overflow-hidden">
        {/* Left Side: Student Directory */}
        <div
          className={`${
            selectedStudent ? 'hidden lg:flex' : 'flex'
          } w-full lg:w-80 flex-col rounded-3xl border border-slate-200/80 dark:border-slate-800/80 bg-white/95 dark:bg-slate-900/90 backdrop-blur-md shadow-xs overflow-hidden shrink-0`}
        >
          {/* Search Header */}
          <div className="p-4 border-b border-slate-100 dark:border-slate-800/80 space-y-3 bg-slate-50/50 dark:bg-slate-900/50">
            <div className="flex items-center justify-between">
              <div className="flex items-center gap-2">
                <Users className="w-4 h-4 text-amber-600 dark:text-amber-400" />
                <h2 className="font-bold text-sm text-slate-800 dark:text-slate-200">
                  Enrolled Students
                </h2>
              </div>
              <span className="text-[11px] font-semibold px-2 py-0.5 rounded-full bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-400">
                {filteredStudents.length}
              </span>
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
                <button
                  type="button"
                  onClick={() => setSearchQuery('')}
                  className="absolute right-2.5 top-2.5 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200"
                >
                  <X className="w-4 h-4" />
                </button>
              )}
            </div>
          </div>

          {/* Student List */}
          <div className="flex-1 overflow-y-auto p-2 space-y-1.5 divide-y-0">
            {filteredStudents.length === 0 ? (
              <div className="flex flex-col items-center justify-center py-12 px-4 text-center space-y-3">
                <div className="w-12 h-12 rounded-2xl bg-amber-50 dark:bg-amber-950/60 flex items-center justify-center text-amber-600">
                  <User className="w-6 h-6" />
                </div>
                <div>
                  <p className="text-sm font-semibold text-slate-700 dark:text-slate-300">
                    No students found
                  </p>
                  <p className="text-xs text-slate-400 mt-1 max-w-[200px]">
                    {searchQuery ? 'Try a different search keyword' : 'No active students enrolled in your assigned batches.'}
                  </p>
                </div>
              </div>
            ) : (
              filteredStudents.map((student) => {
                const isSelected = selectedStudent?.id === student.id
                const initials = getInitials(student.full_name)
                const avatarGrad = getAvatarGradient(student.id)

                return (
                  <button
                    key={student.id}
                    onClick={() => handleStudentSelect(student)}
                    className={`w-full p-3 rounded-2xl text-left transition-all duration-200 flex items-center gap-3 group relative ${
                      isSelected
                        ? 'bg-amber-600 text-white shadow-md shadow-amber-600/20'
                        : 'hover:bg-slate-100/80 dark:hover:bg-slate-800/60 text-slate-800 dark:text-slate-200'
                    }`}
                  >
                    {/* Avatar with custom image or gender-based animated character */}
                    <UserAvatar
                      avatarUrl={student.avatar_url}
                      name={student.full_name || 'Student'}
                      role="student"
                      size="md"
                      animated={true}
                      showStatus={true}
                      isOnline={true}
                    />

                    <div className="flex-1 min-w-0">
                      <div className="flex items-center justify-between gap-1">
                        <p className="font-semibold text-sm truncate">
                          {student.full_name || 'Student'}
                        </p>
                      </div>
                      <p
                        className={`text-xs truncate font-normal mt-0.5 ${
                          isSelected ? 'text-amber-100' : 'text-slate-500 dark:text-slate-400'
                        }`}
                      >
                        {student.email}
                      </p>
                    </div>

                    {/* Active Chevron Indicator */}
                    {isSelected && (
                      <div className="w-2 h-2 rounded-full bg-white shrink-0 animate-pulse" />
                    )}
                  </button>
                )
              })
            )}
          </div>
        </div>

        {/* Right Side: Conversation Area */}
        <div
          className={`${
            selectedStudent ? 'flex' : 'hidden lg:flex'
          } flex-1 flex-col rounded-[24px] border border-slate-200/80 dark:border-slate-800/80 bg-white/95 dark:bg-slate-900/90 backdrop-blur-md shadow-sm overflow-hidden min-w-0`}
        >
          {selectedStudent ? (
            <>
              {/* Conversation Top Header */}
              <div className="py-3.5 px-4 sm:px-5 border-b border-slate-100 dark:border-slate-800/80 bg-slate-50/70 dark:bg-slate-900/70 flex items-center justify-between gap-3 shrink-0">
                <div className="flex items-center gap-3 min-w-0">
                  {/* Mobile Back Button */}
                  <Button
                    variant="ghost"
                    size="icon"
                    onClick={handleBackToList}
                    className="lg:hidden h-9 w-9 rounded-xl text-slate-600 dark:text-slate-300 hover:bg-slate-200/60 dark:hover:bg-slate-800"
                    title="Back to student list"
                  >
                    <ArrowLeft className="w-5 h-5" />
                  </Button>

                  {/* Student Avatar */}
                  <UserAvatar
                    avatarUrl={selectedStudent.avatar_url}
                    name={selectedStudent.full_name || 'Student'}
                    role="student"
                    size="md"
                    animated={true}
                    showStatus={true}
                    isOnline={true}
                  />

                  {/* Name and email */}
                  <div className="min-w-0">
                    <div className="flex items-center gap-2">
                      <h3 className="font-bold text-sm sm:text-base text-slate-900 dark:text-white truncate">
                        {selectedStudent.full_name || 'Student'}
                      </h3>
                      <span className="hidden sm:inline-flex items-center gap-1 text-[11px] font-medium px-2 py-0.5 rounded-full bg-amber-100 dark:bg-amber-950/70 text-amber-800 dark:text-amber-300">
                        Student
                      </span>
                    </div>
                    <p className="text-xs text-slate-500 dark:text-slate-400 truncate">
                      {selectedStudent.email}
                    </p>
                  </div>
                </div>

                <div className="flex items-center gap-1">
                  <Button
                    variant="ghost"
                    size="icon"
                    onClick={loadMessages}
                    className="h-8 w-8 rounded-xl text-slate-500 hover:text-slate-800 dark:hover:text-slate-200"
                    title="Refresh conversation"
                  >
                    <RefreshCw className="w-4 h-4" />
                  </Button>
                </div>
              </div>

              {/* Message Stream */}
              <div className="flex-1 overflow-y-auto p-3 sm:p-5 space-y-4 bg-slate-50/30 dark:bg-slate-950/20">
                {messages.length === 0 ? (
                  <div className="h-full flex flex-col items-center justify-center py-12 px-4 text-center space-y-3">
                    <div className="w-16 h-16 rounded-3xl bg-amber-50 dark:bg-amber-950/60 flex items-center justify-center text-amber-600 dark:text-amber-400 shadow-inner">
                      <Sparkles className="w-8 h-8" />
                    </div>
                    <div className="space-y-1 max-w-sm">
                      <h4 className="font-bold text-slate-800 dark:text-slate-200 text-base">
                        Start a conversation
                      </h4>
                      <p className="text-xs text-slate-500 dark:text-slate-400 leading-relaxed">
                        Send a message or study resource to {selectedStudent.full_name?.split(' ')[0] || 'the student'}.
                      </p>
                    </div>

                    {/* Quick Start Suggestions */}
                    <div className="pt-3 w-full max-w-xs space-y-1.5">
                      <p className="text-[11px] font-semibold text-slate-400 uppercase tracking-wider">
                        Quick tutor prompts:
                      </p>
                      {TUTOR_QUICK_PROMPTS.slice(0, 3).map((prompt, idx) => (
                        <button
                          key={idx}
                          type="button"
                          onClick={() => sendMessage(undefined, prompt)}
                          className="w-full text-left p-2.5 rounded-xl bg-white dark:bg-slate-800 border border-slate-200/80 dark:border-slate-700/80 text-xs text-slate-700 dark:text-slate-300 hover:border-amber-500 hover:text-amber-600 transition-colors shadow-2xs truncate"
                        >
                          {prompt}
                        </button>
                      ))}
                    </div>
                  </div>
                ) : (
                  groupedMessages.map((group, groupIdx) => (
                    <div key={groupIdx} className="space-y-3">
                      {/* Date Separator Pill */}
                      <div className="flex items-center justify-center my-3">
                        <span className="text-[11px] font-semibold uppercase tracking-wider px-3 py-1 rounded-full bg-slate-200/70 dark:bg-slate-800/80 text-slate-600 dark:text-slate-400 shadow-2xs border border-slate-300/40 dark:border-slate-700/40">
                          {group.dateLabel}
                        </span>
                      </div>

                      {group.items.map((msg) => {
                        const isMe = msg.sender_id === user?.id
                        const isImage = isImageAttachment(msg.attachment_name, msg.attachment_url)

                        return (
                          <div
                            key={msg.id}
                            className={`flex items-end gap-2 ${
                              isMe ? 'justify-end' : 'justify-start'
                            }`}
                          >
                            {!isMe && (
                              <UserAvatar
                                avatarUrl={selectedStudent.avatar_url}
                                name={selectedStudent.full_name || 'Student'}
                                role="student"
                                size="xs"
                                animated={false}
                                className="mb-1"
                              />
                            )}

                            <div
                              className={`max-w-[85%] sm:max-w-[75%] rounded-[20px] p-3 sm:p-3.5 space-y-1.5 transition-all shadow-sm ${
                                isMe
                                  ? 'bg-gradient-to-br from-amber-600 to-amber-700 text-white rounded-br-xs shadow-amber-600/10'
                                  : 'bg-white dark:bg-slate-800 text-slate-900 dark:text-slate-100 rounded-bl-xs border border-slate-200/80 dark:border-slate-700/80'
                              } ${msg.is_pending ? 'opacity-75' : ''}`}
                            >
                              {/* Message Text */}
                              {msg.text && (
                                <p className="text-xs sm:text-sm font-normal leading-relaxed whitespace-pre-wrap break-words">
                                  {msg.text}
                                </p>
                              )}

                              {/* Attachment Card */}
                              {msg.attachment_url && (
                                <div className="pt-1">
                                  {isImage ? (
                                    <div
                                      onClick={() =>
                                        setPreviewImage({
                                          url: msg.attachment_url!,
                                          name: msg.attachment_name || 'Attachment Image',
                                        })
                                      }
                                      className="cursor-pointer group relative rounded-xl overflow-hidden border border-black/10 max-w-[260px] bg-black/5"
                                    >
                                      {/* eslint-disable-next-line @next/next/no-img-element */}
                                      <img
                                        src={msg.attachment_url}
                                        alt={msg.attachment_name || 'Image'}
                                        className="w-full h-auto max-h-48 object-cover group-hover:scale-105 transition-transform duration-200"
                                      />
                                      <div className="absolute inset-0 bg-black/30 opacity-0 group-hover:opacity-100 transition-opacity flex items-center justify-center gap-2 text-white">
                                        <Eye className="w-5 h-5" />
                                        <span className="text-xs font-semibold">View Image</span>
                                      </div>
                                    </div>
                                  ) : (
                                    <a
                                      href={msg.attachment_url}
                                      target="_blank"
                                      rel="noopener noreferrer"
                                      className={`flex items-center gap-2.5 p-2.5 rounded-xl transition-colors ${
                                        isMe
                                          ? 'bg-white/15 hover:bg-white/25 text-white'
                                          : 'bg-slate-100 dark:bg-slate-700/60 hover:bg-slate-200/70 text-slate-800 dark:text-slate-200'
                                      }`}
                                    >
                                      <div
                                        className={`w-8 h-8 rounded-lg flex items-center justify-center shrink-0 ${
                                          isMe
                                            ? 'bg-white/20 text-white'
                                            : 'bg-amber-100 dark:bg-amber-950/80 text-amber-600 dark:text-amber-400'
                                        }`}
                                      >
                                        <FileText className="w-4 h-4" />
                                      </div>
                                      <div className="flex-1 min-w-0">
                                        <p className="text-xs font-semibold truncate">
                                          {msg.attachment_name || 'Attached Document'}
                                        </p>
                                        <p
                                          className={`text-[10px] ${
                                            isMe ? 'text-amber-100' : 'text-slate-400'
                                          }`}
                                        >
                                          Click to download
                                        </p>
                                      </div>
                                      <Download className="w-4 h-4 shrink-0 opacity-80" />
                                    </a>
                                  )}
                                </div>
                              )}

                              {/* Footer Timestamp & Delivery Status */}
                              <div
                                className={`flex items-center justify-end gap-1.5 text-[10px] font-medium pt-0.5 ${
                                  isMe ? 'text-amber-100/90' : 'text-slate-400'
                                }`}
                              >
                                <span>
                                  {new Date(msg.created_at).toLocaleTimeString([], {
                                    hour: '2-digit',
                                    minute: '2-digit',
                                  })}
                                </span>

                                {isMe && (
                                  <span>
                                    {msg.is_pending ? (
                                      <span className="flex items-center gap-1 text-amber-200">
                                        <Clock className="w-3 h-3 animate-spin" />
                                      </span>
                                    ) : msg.is_failed ? (
                                      <span className="flex items-center gap-1 text-rose-200">
                                        <AlertCircle className="w-3 h-3" />
                                      </span>
                                    ) : msg.is_read ? (
                                      <CheckCheck className="w-3.5 h-3.5 text-amber-200" />
                                    ) : (
                                      <Check className="w-3.5 h-3.5 text-amber-200/80" />
                                    )}
                                  </span>
                                )}
                              </div>

                              {/* Failed Send Actions */}
                              {msg.is_failed && isMe && (
                                <div className="mt-2 pt-2 border-t border-white/20 flex items-center justify-between gap-3 text-xs">
                                  <span className="text-rose-100 text-[11px]">Failed to send</span>
                                  <div className="flex items-center gap-2">
                                    <button
                                      type="button"
                                      onClick={() => retryMessage(msg)}
                                      className="font-bold underline text-white hover:text-amber-100"
                                    >
                                      Retry
                                    </button>
                                    <span>•</span>
                                    <button
                                      type="button"
                                      onClick={() => discardFailedMessage(msg.id)}
                                      className="font-normal underline text-white/80 hover:text-white"
                                    >
                                      Discard
                                    </button>
                                  </div>
                                </div>
                              )}
                            </div>
                          </div>
                        )
                      })}
                    </div>
                  ))
                )}
                <div ref={messagesEndRef} />
              </div>

              {/* Quick Suggestion Chips (above composer) */}
              <div className="px-3 sm:px-4 py-1.5 bg-slate-50/50 dark:bg-slate-900/50 border-t border-slate-100 dark:border-slate-800/80 flex items-center gap-1.5 overflow-x-auto no-scrollbar">
                <span className="text-[11px] font-semibold text-slate-400 flex items-center gap-1 shrink-0">
                  <SmilePlus className="w-3.5 h-3.5 text-amber-500" /> Quick:
                </span>
                {TUTOR_QUICK_PROMPTS.map((prompt, idx) => (
                  <button
                    key={idx}
                    type="button"
                    onClick={() => {
                      setNewMessage(prompt)
                      messageInputRef.current?.focus()
                    }}
                    className="shrink-0 px-2.5 py-1 rounded-full text-xs bg-white dark:bg-slate-800 border border-slate-200/70 dark:border-slate-700/70 text-slate-700 dark:text-slate-300 hover:border-amber-400 hover:text-amber-600 transition-colors shadow-2xs whitespace-nowrap"
                  >
                    {prompt}
                  </button>
                ))}
              </div>

              {/* Bottom Message Composer */}
              <div className="p-3 sm:p-4 bg-white dark:bg-slate-900 border-t border-slate-100 dark:border-slate-800/80 shrink-0">
                <form onSubmit={sendMessage} className="flex items-center gap-2">
                  <input
                    type="file"
                    ref={fileInputRef}
                    onChange={handleFileUpload}
                    className="hidden"
                    accept=".pdf,.doc,.docx,.jpg,.jpeg,.png,.webp"
                    title="Attach a file"
                  />

                  {/* Attachment Button */}
                  <Button
                    type="button"
                    variant="outline"
                    size="icon"
                    className="h-10 w-10 sm:h-11 sm:w-11 rounded-2xl shrink-0 border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-800 transition-all"
                    onClick={() => fileInputRef.current?.click()}
                    disabled={uploading}
                    title="Attach document or image"
                  >
                    {uploading ? (
                      <RefreshCw className="w-4 h-4 animate-spin text-amber-600" />
                    ) : (
                      <Paperclip className="w-4 h-4" />
                    )}
                  </Button>

                  {/* Text Input */}
                  <div className="flex-1 relative">
                    <Input
                      ref={messageInputRef}
                      value={newMessage}
                      onChange={(e) => setNewMessage(e.target.value)}
                      placeholder={`Message ${selectedStudent.full_name?.split(' ')[0] || 'Student'}...`}
                      className="h-10 sm:h-11 rounded-2xl bg-slate-100/70 dark:bg-slate-800/80 border-slate-200/80 dark:border-slate-700/80 px-4 text-xs sm:text-sm focus-visible:ring-amber-500"
                    />
                  </div>

                  {/* Send Button */}
                  <Button
                    type="submit"
                    disabled={!newMessage.trim() || uploading}
                    className="h-10 w-10 sm:h-11 sm:w-11 rounded-2xl shrink-0 bg-amber-600 hover:bg-amber-700 text-white shadow-md shadow-amber-600/20 disabled:opacity-40 transition-all"
                  >
                    <Send className="w-4 h-4" />
                  </Button>
                </form>
              </div>
            </>
          ) : (
            /* Empty State when no student is selected on desktop */
            <div className="flex-1 flex flex-col items-center justify-center p-8 text-center space-y-4 bg-slate-50/30 dark:bg-slate-950/20">
              <div className="w-20 h-20 rounded-3xl bg-amber-50 dark:bg-amber-950/60 border border-amber-100 dark:border-amber-900/50 flex items-center justify-center text-amber-600 dark:text-amber-400 shadow-sm">
                <MessageSquare className="w-10 h-10" />
              </div>
              <div className="space-y-1.5 max-w-sm">
                <h3 className="text-lg font-bold text-slate-800 dark:text-slate-200">
                  Select a Student to Start Messaging
                </h3>
                <p className="text-xs sm:text-sm text-slate-500 dark:text-slate-400 leading-relaxed">
                  Select an enrolled student from the directory on the left to discuss academic progress, answer homework queries, or provide guidance.
                </p>
              </div>
            </div>
          )}
        </div>
      </div>

      {/* 3. Image Preview Lightbox Modal */}
      <Dialog open={Boolean(previewImage)} onOpenChange={(open) => !open && setPreviewImage(null)}>
        <DialogContent className="max-w-2xl p-4 bg-white dark:bg-slate-900 rounded-3xl">
          <DialogHeader className="pb-2 flex flex-row items-center justify-between">
            <DialogTitle className="text-sm font-bold truncate">
              {previewImage?.name || 'Image Preview'}
            </DialogTitle>
          </DialogHeader>
          {previewImage && (
            <div className="space-y-3">
              <div className="rounded-2xl overflow-hidden bg-black/5 flex items-center justify-center max-h-[70vh]">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img
                  src={previewImage.url}
                  alt={previewImage.name}
                  className="max-h-[65vh] w-auto object-contain rounded-xl"
                />
              </div>
              <div className="flex justify-end gap-2 pt-2">
                <Button
                  variant="outline"
                  size="sm"
                  asChild
                  className="rounded-xl gap-1.5 text-xs"
                >
                  <a href={previewImage.url} target="_blank" rel="noopener noreferrer" download>
                    <Download className="w-4 h-4" /> Download Original
                  </a>
                </Button>
              </div>
            </div>
          )}
        </DialogContent>
      </Dialog>
    </div>
  )
}
