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
  RefreshCw,
  Eye,
  SmilePlus,
  Info,
  Mail,
  ShieldCheck
} from 'lucide-react'
import { uploadFile } from '@/lib/upload-file'
import { sendOrQueueRequest } from '@/lib/offline-queue'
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
  role?: string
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

  return messageDate.toLocaleDateString(undefined, {
    month: 'short',
    day: 'numeric',
  })
}

const QUICK_PROMPTS = [
  '👋 Hi Sir, I have a doubt in today\'s homework',
  '📚 Could you please clarify question #4?',
  '⏰ When is our next test session?',
  '📝 Please review my submitted assignment',
  '✅ Thank you for the explanation!',
]

export default function StudentChatPage() {
  const supabase = useMemo(() => createClient(), [])
  const { lightClick, successPattern, errorPattern } = useVibration()

  const [user, setUser] = useState<Profile | null>(null)
  const [tutors, setTutors] = useState<Profile[]>([])
  const [isTutorProfileOpen, setIsTutorProfileOpen] = useState(false)
  const [selectedTutor, setSelectedTutor] = useState<Profile | null>(null)
  const [messages, setMessages] = useState<Message[]>([])
  const [newMessage, setNewMessage] = useState('')
  const [searchQuery, setSearchQuery] = useState('')
  const [uploading, setUploading] = useState(false)
  const [previewImage, setPreviewImage] = useState<{ url: string; name: string } | null>(null)

  const messagesEndRef = useRef<HTMLDivElement>(null)
  const fileInputRef = useRef<HTMLInputElement>(null)
  const messageInputRef = useRef<HTMLInputElement>(null)

  const filteredTutors = useMemo(() => {
    if (searchQuery.trim() === '') return tutors
    const query = searchQuery.toLowerCase().trim()
    return tutors.filter(
      (t) =>
        t.full_name?.toLowerCase().includes(query) ||
        t.email.toLowerCase().includes(query)
    )
  }, [searchQuery, tutors])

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

    if (data) setUser(data as Profile)
  }, [supabase])

  const loadTutors = useCallback(async () => {
    if (!user) return
    try {
      const res = await fetch('/api/student/chat/tutors')
      const payload = await res.json()
      setTutors(Array.isArray(payload?.data) ? payload.data : [])
    } catch {
      setTutors([])
    }
  }, [user])

  const loadMessages = useCallback(async () => {
    if (!user || !selectedTutor) return
    const { data } = await supabase
      .from('messages')
      .select('id, sender_id, receiver_id, text, attachment_url, attachment_name, is_read, created_at')
      .or(
        `and(sender_id.eq.${user.id},receiver_id.eq.${selectedTutor.id}),and(sender_id.eq.${selectedTutor.id},receiver_id.eq.${user.id})`
      )
      .order('created_at', { ascending: true })

    setMessages((data as Message[]) || [])
  }, [supabase, user, selectedTutor])

  const markMessagesAsRead = useCallback(async () => {
    if (!user || !selectedTutor) return
    await supabase
      .from('messages')
      .update({ is_read: true })
      .eq('sender_id', selectedTutor.id)
      .eq('receiver_id', user.id)
      .eq('is_read', false)
  }, [supabase, user, selectedTutor])

  useEffect(() => {
    loadUser()
  }, [loadUser])

  useEffect(() => {
    if (user) loadTutors()
  }, [user, loadTutors])

  useEffect(() => {
    if (!selectedTutor && tutors.length > 0 && typeof window !== 'undefined' && window.innerWidth >= 1024) {
      setSelectedTutor(tutors[0])
    }
  }, [tutors, selectedTutor])

  useEffect(() => {
    if (selectedTutor && user) {
      loadMessages()
      markMessagesAsRead()
    }
  }, [selectedTutor, user, loadMessages, markMessagesAsRead])

  // Real-time listener
  useEffect(() => {
    if (!user || !selectedTutor) return

    const channel = supabase
      .channel(`chat_${user.id}_${selectedTutor.id}`)
      .on(
        'postgres_changes',
        {
          event: 'INSERT',
          schema: 'public',
          table: 'messages',
          filter: `receiver_id=eq.${user.id}`,
        },
        (payload: { new: Message }) => {
          const newMsg = payload.new
          if (newMsg.sender_id === selectedTutor.id) {
            setMessages((prev) => {
              if (prev.some((m) => m.id === newMsg.id)) return prev
              return [...prev, newMsg]
            })
            markMessagesAsRead()
            scrollToBottom()
          }
        }
      )
      .subscribe()

    return () => {
      supabase.removeChannel(channel)
    }
  }, [supabase, user, selectedTutor, markMessagesAsRead, scrollToBottom])

  useEffect(() => {
    scrollToBottom(false)
  }, [messages, scrollToBottom])

  const handleTutorSelect = (tutor: Profile) => {
    lightClick()
    setSelectedTutor(tutor)
  }

  const handleBackToList = () => {
    lightClick()
    setSelectedTutor(null)
  }

  const sendMessage = async (e?: React.FormEvent, customText?: string) => {
    if (e) e.preventDefault()
    const textToSend = (customText || newMessage).trim()
    if (!textToSend || !user || !selectedTutor) return

    lightClick()
    const tempId = createTempMessageId()
    const pendingMessage: Message = {
      id: tempId,
      sender_id: user.id,
      receiver_id: selectedTutor.id,
      text: textToSend,
      attachment_url: null,
      attachment_name: null,
      is_read: false,
      created_at: new Date().toISOString(),
      is_pending: true,
    }

    setMessages((prev) => [...prev, pendingMessage])
    setNewMessage('')
    scrollToBottom()

    try {
      const { response } = await sendOrQueueRequest('/api/chat', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          receiver_id: selectedTutor.id,
          text: textToSend,
        }),
      })

      if (!response?.ok) throw new Error()
      successPattern()
      setMessages((prev) =>
        prev.map((m) => (m.id === tempId ? { ...m, is_pending: false } : m))
      )
    } catch {
      errorPattern()
      setMessages((prev) =>
        prev.map((m) => (m.id === tempId ? { ...m, is_pending: false, is_failed: true } : m))
      )
    }
  }

  const retryMessage = async (msg: Message) => {
    if (!msg.text || !user || !selectedTutor) return
    setMessages((prev) =>
      prev.map((m) => (m.id === msg.id ? { ...m, is_pending: true, is_failed: false } : m))
    )
    try {
      const { response } = await sendOrQueueRequest('/api/chat', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          receiver_id: selectedTutor.id,
          text: msg.text,
        }),
      })
      if (!response?.ok) throw new Error()
      setMessages((prev) =>
        prev.map((m) => (m.id === msg.id ? { ...m, is_pending: false, is_failed: false } : m))
      )
      successPattern()
    } catch {
      errorPattern()
      setMessages((prev) =>
        prev.map((m) => (m.id === msg.id ? { ...m, is_pending: false, is_failed: true } : m))
      )
    }
  }

  const discardFailedMessage = (msgId: string) => {
    setMessages((prev) => prev.filter((m) => m.id !== msgId))
  }

  const handleFileUpload = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0]
    if (!file || !user || !selectedTutor) return

    if (file.size > 15 * 1024 * 1024) {
      toast.error('File size exceeds 15MB')
      return
    }

    setUploading(true)
    const toastId = toast.loading(`Uploading ${file.name}...`)

    try {
      const { url } = await uploadFile(file, 'chat_attachment', user.id)
      toast.dismiss(toastId)

      const tempId = createTempMessageId()
      const pendingMessage: Message = {
        id: tempId,
        sender_id: user.id,
        receiver_id: selectedTutor.id,
        text: newMessage.trim() || null,
        attachment_url: url,
        attachment_name: file.name,
        is_read: false,
        created_at: new Date().toISOString(),
        is_pending: true,
      }

      setMessages((prev) => [...prev, pendingMessage])
      setNewMessage('')
      scrollToBottom()

      await sendOrQueueRequest('/api/chat', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          receiver_id: selectedTutor.id,
          attachment_url: url,
          attachment_name: file.name,
        }),
      })

      successPattern()
      setMessages((prev) =>
        prev.map((m) => (m.id === tempId ? { ...m, is_pending: false } : m))
      )
    } catch {
      toast.dismiss(toastId)
      errorPattern()
      toast.error('Failed to upload file')
    } finally {
      setUploading(false)
      if (fileInputRef.current) fileInputRef.current.value = ''
    }
  }

  const groupedMessages = useMemo(() => {
    const groups: { dateLabel: string; items: Message[] }[] = []
    messages.forEach((msg) => {
      const label = formatMessageDateGroup(msg.created_at)
      const lastGroup = groups[groups.length - 1]
      if (lastGroup?.dateLabel === label) {
        lastGroup.items.push(msg)
      } else {
        groups.push({ dateLabel: label, items: [msg] })
      }
    })
    return groups
  }, [messages])

  return (
    <div className="h-full w-full max-w-5xl mx-auto flex flex-col min-h-0 overflow-hidden">
      {/* 1. Header (Desktop only or when on tutor list) */}
      <div className={`${selectedTutor ? 'hidden lg:block' : 'block'} shrink-0 pb-1.5`}>
        <div className="flex items-center justify-between gap-3 pt-0.5">
          <div className="flex items-center gap-2">
            <div className="w-8 h-8 rounded-xl bg-indigo-600/10 text-indigo-600 dark:bg-indigo-500/20 dark:text-indigo-400 flex items-center justify-center font-bold">
              <MessageSquare className="w-4 h-4" />
            </div>
            <h1 className="text-xl font-black tracking-tight text-slate-900 dark:text-white">
              Faculty Messages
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
        {/* Left: Tutor Directory */}
        <div
          className={`${
            selectedTutor ? 'hidden lg:flex' : 'flex'
          } w-full lg:w-80 flex-col rounded-3xl border border-slate-200/80 dark:border-slate-800/80 bg-white/95 dark:bg-slate-900/90 backdrop-blur-md shadow-xs overflow-hidden shrink-0`}
        >
          {/* Header & Search */}
          <div className="p-3 border-b border-slate-100 dark:border-slate-800/80 space-y-2 bg-slate-50/50 dark:bg-slate-900/50">
            <div className="flex items-center justify-between">
              <div className="flex items-center gap-2">
                <GraduationCap className="w-4 h-4 text-indigo-600 dark:text-indigo-400" />
                <h2 className="font-bold text-xs uppercase tracking-wider text-slate-700 dark:text-slate-300">
                  Assigned Faculty
                </h2>
              </div>
              <span className="text-[10px] font-black px-2 py-0.2 rounded-full bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-400">
                {filteredTutors.length}
              </span>
            </div>

            <div className="relative">
              <Search className="absolute left-3 top-2.5 h-3.5 w-3.5 text-slate-400" />
              <Input
                placeholder="Search faculty..."
                value={searchQuery}
                onChange={(e) => setSearchQuery(e.target.value)}
                className="pl-8 pr-7 h-8 text-xs bg-white dark:bg-slate-800/80 border-slate-200 dark:border-slate-700/80 rounded-xl focus-visible:ring-indigo-500"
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

          {/* List */}
          <div className="flex-1 overflow-y-auto p-2 space-y-1 no-scrollbar">
            {filteredTutors.length === 0 ? (
              <div className="flex flex-col items-center justify-center py-12 px-4 text-center space-y-2">
                <div className="w-10 h-10 rounded-2xl bg-indigo-50 dark:bg-indigo-950/60 flex items-center justify-center text-indigo-500">
                  <User className="w-5 h-5" />
                </div>
                <p className="text-xs font-bold text-slate-700 dark:text-slate-300">No tutors found</p>
              </div>
            ) : (
              filteredTutors.map((tutor) => {
                const isSelected = selectedTutor?.id === tutor.id
                return (
                  <button
                    key={tutor.id}
                    onClick={() => handleTutorSelect(tutor)}
                    className={`w-full p-2.5 rounded-2xl text-left transition-all flex items-center gap-3 cursor-pointer ${
                      isSelected
                        ? 'bg-indigo-600 text-white shadow-md shadow-indigo-600/20'
                        : 'hover:bg-slate-100/80 dark:hover:bg-slate-800/60 text-slate-800 dark:text-slate-200'
                    }`}
                  >
                    <UserAvatar
                      avatarUrl={tutor.avatar_url}
                      name={tutor.full_name || 'Academic Tutor'}
                      role="tutor"
                      size="md"
                      animated={false}
                      showStatus={true}
                      isOnline={true}
                    />
                    <div className="flex-1 min-w-0">
                      <p className="font-bold text-xs sm:text-sm truncate">
                        {tutor.full_name || 'Academic Tutor'}
                      </p>
                      <p
                        className={`text-[11px] truncate font-medium mt-0.5 ${
                          isSelected ? 'text-indigo-100' : 'text-slate-400'
                        }`}
                      >
                        Faculty • Tap to message
                      </p>
                    </div>
                    {isSelected && (
                      <div className="w-1.5 h-1.5 rounded-full bg-white shrink-0 animate-pulse" />
                    )}
                  </button>
                )
              })
            )}
          </div>
        </div>

        {/* Right: Modern Chat View */}
        <div
          className={`${
            selectedTutor ? 'flex' : 'hidden lg:flex'
          } flex-1 flex-col rounded-3xl border border-slate-200/80 dark:border-slate-800/80 bg-white dark:bg-slate-900 shadow-xs overflow-hidden min-w-0`}
        >
          {selectedTutor ? (
            <>
              {/* Clean Top Header with Clickable Tutor Profile */}
              <div className="py-2 px-3 sm:px-4 border-b border-slate-100 dark:border-slate-800 bg-white/95 dark:bg-slate-900/95 backdrop-blur-md flex items-center justify-between gap-3 shrink-0 shadow-2xs">
                <div className="flex items-center gap-2 min-w-0 flex-1">
                  <Button
                    variant="ghost"
                    size="icon"
                    onClick={handleBackToList}
                    className="lg:hidden h-8 w-8 rounded-xl text-slate-600 dark:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-800 -ml-1 shrink-0"
                    title="Back to list"
                  >
                    <ArrowLeft className="w-4 h-4" />
                  </Button>

                  <button
                    type="button"
                    onClick={() => setIsTutorProfileOpen(true)}
                    className="flex items-center gap-2.5 min-w-0 text-left group p-1 -m-1 rounded-xl hover:bg-slate-100/70 dark:hover:bg-slate-800/60 transition-all cursor-pointer"
                    title="Click to view tutor profile"
                  >
                    <UserAvatar
                      avatarUrl={selectedTutor.avatar_url}
                      name={selectedTutor.full_name || 'Academic Tutor'}
                      role="tutor"
                      size="md"
                      animated={true}
                      showStatus={true}
                      isOnline={true}
                    />

                    <div className="min-w-0">
                      <div className="flex items-center gap-1.5">
                        <h3 className="font-bold text-xs sm:text-sm text-slate-900 dark:text-white truncate group-hover:text-indigo-600 transition-colors">
                          {selectedTutor.full_name || 'Academic Tutor'}
                        </h3>
                        <span className="hidden sm:inline-flex items-center text-[10px] font-bold px-1.5 py-0.2 rounded-full bg-indigo-50 text-indigo-700 dark:bg-indigo-950 dark:text-indigo-300 border border-indigo-200/50">
                          Faculty
                        </span>
                      </div>
                      <p className="text-[10px] sm:text-[11px] text-emerald-600 dark:text-emerald-400 flex items-center gap-1 font-semibold">
                        <span className="w-1.5 h-1.5 rounded-full bg-emerald-500 inline-block animate-pulse" />
                        Online • Ready to help
                      </p>
                    </div>
                  </button>
                </div>

                <div className="flex items-center gap-1 shrink-0">
                  <Button
                    variant="ghost"
                    size="icon"
                    onClick={() => setIsTutorProfileOpen(true)}
                    className="h-8 w-8 rounded-xl text-slate-500 hover:text-indigo-600 dark:hover:text-indigo-400 cursor-pointer"
                    title="View Profile"
                  >
                    <Info className="w-4 h-4" />
                  </Button>
                  <Button
                    variant="ghost"
                    size="icon"
                    onClick={loadMessages}
                    className="h-8 w-8 rounded-xl text-slate-500 hover:text-slate-800 dark:hover:text-slate-200 cursor-pointer"
                    title="Refresh"
                  >
                    <RefreshCw className="w-3.5 h-3.5" />
                  </Button>
                </div>
              </div>

              {/* Message Stream */}
              <div className="flex-1 overflow-y-auto p-3 sm:p-4 space-y-3 bg-slate-50/40 dark:bg-slate-950/20">
                {messages.length === 0 ? (
                  <div className="h-full flex flex-col items-center justify-center py-10 px-4 text-center space-y-2">
                    <div className="w-12 h-12 rounded-2xl bg-indigo-50 dark:bg-indigo-950/60 flex items-center justify-center text-indigo-600 dark:text-indigo-400 shadow-inner">
                      <Sparkles className="w-6 h-6" />
                    </div>
                    <div className="space-y-0.5 max-w-sm">
                      <h4 className="font-bold text-slate-800 dark:text-slate-200 text-sm">
                        Start a conversation
                      </h4>
                      <p className="text-xs text-slate-400">
                        Ask questions about homework, test prep, or class schedules.
                      </p>
                    </div>

                    <div className="pt-2 w-full max-w-xs space-y-1">
                      {QUICK_PROMPTS.slice(0, 3).map((prompt, idx) => (
                        <button
                          key={idx}
                          type="button"
                          onClick={() => sendMessage(undefined, prompt)}
                          className="w-full text-left p-2 rounded-xl bg-white dark:bg-slate-800 border border-slate-200/80 dark:border-slate-700/80 text-xs text-slate-700 dark:text-slate-300 hover:border-indigo-500 hover:text-indigo-600 transition-colors shadow-2xs truncate cursor-pointer"
                        >
                          {prompt}
                        </button>
                      ))}
                    </div>
                  </div>
                ) : (
                  groupedMessages.map((group, groupIdx) => (
                    <div key={groupIdx} className="space-y-2.5">
                      <div className="flex items-center justify-center my-2">
                        <span className="text-[10px] font-bold uppercase tracking-wider px-2.5 py-0.5 rounded-full bg-slate-200/70 dark:bg-slate-800 text-slate-500 dark:text-slate-400 shadow-2xs">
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
                              <button
                                type="button"
                                onClick={() => setIsTutorProfileOpen(true)}
                                className="cursor-pointer shrink-0 transition-transform active:scale-95 mb-0.5"
                                title="View Profile"
                              >
                                <UserAvatar
                                  avatarUrl={selectedTutor.avatar_url}
                                  name={selectedTutor.full_name || 'Academic Tutor'}
                                  role="tutor"
                                  size="sm"
                                  animated={false}
                                />
                              </button>
                            )}

                            <div
                              className={`max-w-[85%] sm:max-w-[75%] rounded-2xl p-3 space-y-1 transition-all shadow-2xs ${
                                isMe
                                  ? 'bg-indigo-600 text-white rounded-br-xs'
                                  : 'bg-white dark:bg-slate-800 text-slate-900 dark:text-slate-100 rounded-bl-xs border border-slate-200/80 dark:border-slate-700/80'
                              } ${msg.is_pending ? 'opacity-75' : ''}`}
                            >
                              {msg.text && (
                                <p className="text-xs sm:text-sm font-normal leading-relaxed whitespace-pre-wrap break-words">
                                  {msg.text}
                                </p>
                              )}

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
                                      className="cursor-pointer group relative rounded-xl overflow-hidden border border-black/10 max-w-[240px] bg-black/5"
                                    >
                                      {/* eslint-disable-next-line @next/next/no-img-element */}
                                      <img
                                        src={msg.attachment_url}
                                        alt={msg.attachment_name || 'Image'}
                                        className="w-full h-auto max-h-48 object-cover group-hover:scale-105 transition-transform"
                                      />
                                      <div className="absolute inset-0 bg-black/30 opacity-0 group-hover:opacity-100 transition-opacity flex items-center justify-center gap-1.5 text-white">
                                        <Eye className="w-4 h-4" />
                                        <span className="text-xs font-semibold">View</span>
                                      </div>
                                    </div>
                                  ) : (
                                    <a
                                      href={msg.attachment_url}
                                      target="_blank"
                                      rel="noopener noreferrer"
                                      className={`flex items-center gap-2 p-2 rounded-xl transition-colors ${
                                        isMe
                                          ? 'bg-white/15 hover:bg-white/25 text-white'
                                          : 'bg-slate-100 dark:bg-slate-700/60 hover:bg-slate-200/70 text-slate-800 dark:text-slate-200'
                                      }`}
                                    >
                                      <div
                                        className={`w-7 h-7 rounded-lg flex items-center justify-center shrink-0 ${
                                          isMe
                                            ? 'bg-white/20 text-white'
                                            : 'bg-indigo-100 dark:bg-indigo-950/80 text-indigo-600 dark:text-indigo-400'
                                        }`}
                                      >
                                        <FileText className="w-3.5 h-3.5" />
                                      </div>
                                      <div className="flex-1 min-w-0">
                                        <p className="text-xs font-semibold truncate">
                                          {msg.attachment_name || 'Document'}
                                        </p>
                                        <p
                                          className={`text-[9px] ${
                                            isMe ? 'text-indigo-100' : 'text-slate-400'
                                          }`}
                                        >
                                          Download
                                        </p>
                                      </div>
                                      <Download className="w-3.5 h-3.5 shrink-0 opacity-80" />
                                    </a>
                                  )}
                                </div>
                              )}

                              <div
                                className={`flex items-center justify-end gap-1 text-[10px] font-medium pt-0.5 ${
                                  isMe ? 'text-indigo-100/90' : 'text-slate-400'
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
                                      <Clock className="w-2.5 h-2.5 animate-spin text-amber-200" />
                                    ) : msg.is_failed ? (
                                      <AlertCircle className="w-2.5 h-2.5 text-rose-200" />
                                    ) : msg.is_read ? (
                                      <CheckCheck className="w-3 h-3 text-sky-200" />
                                    ) : (
                                      <Check className="w-3 h-3 text-indigo-200" />
                                    )}
                                  </span>
                                )}
                              </div>

                              {msg.is_failed && isMe && (
                                <div className="mt-1.5 pt-1.5 border-t border-white/20 flex items-center justify-between gap-2 text-xs">
                                  <span className="text-rose-100 text-[10px]">Failed</span>
                                  <div className="flex items-center gap-2">
                                    <button
                                      type="button"
                                      onClick={() => retryMessage(msg)}
                                      className="font-bold underline text-white hover:text-indigo-100 text-[11px] cursor-pointer"
                                    >
                                      Retry
                                    </button>
                                    <span>•</span>
                                    <button
                                      type="button"
                                      onClick={() => discardFailedMessage(msg.id)}
                                      className="font-normal underline text-white/80 hover:text-white text-[11px] cursor-pointer"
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

              {/* Quick Suggestion Chips */}
              <div className="px-3 py-1.5 bg-slate-50/70 dark:bg-slate-900/60 border-t border-slate-100 dark:border-slate-800 flex items-center gap-1.5 overflow-x-auto no-scrollbar">
                <span className="text-[10px] font-bold text-slate-400 flex items-center gap-1 shrink-0">
                  <SmilePlus className="w-3 h-3 text-indigo-500" /> Quick:
                </span>
                {QUICK_PROMPTS.map((prompt, idx) => (
                  <button
                    key={idx}
                    type="button"
                    onClick={() => {
                      setNewMessage(prompt)
                      messageInputRef.current?.focus()
                    }}
                    className="shrink-0 px-2.5 py-0.5 rounded-full text-[11px] font-medium bg-white dark:bg-slate-800 border border-slate-200/70 dark:border-slate-700/70 text-slate-700 dark:text-slate-300 hover:border-indigo-400 hover:text-indigo-600 transition-colors shadow-2xs whitespace-nowrap cursor-pointer"
                  >
                    {prompt}
                  </button>
                ))}
              </div>

              {/* Bottom Message Composer */}
              <div className="p-2.5 sm:p-3 bg-white dark:bg-slate-900 border-t border-slate-100 dark:border-slate-800 shrink-0">
                <form onSubmit={sendMessage} className="flex items-center gap-2">
                  <input
                    type="file"
                    ref={fileInputRef}
                    onChange={handleFileUpload}
                    className="hidden"
                    accept=".pdf,.doc,.docx,.jpg,.jpeg,.png,.webp"
                    title="Attach a file"
                  />

                  <Button
                    type="button"
                    variant="outline"
                    size="icon"
                    className="h-9 w-9 sm:h-10 sm:w-10 rounded-xl shrink-0 border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-800 transition-all cursor-pointer"
                    onClick={() => fileInputRef.current?.click()}
                    disabled={uploading}
                    title="Attach document or image"
                  >
                    {uploading ? (
                      <RefreshCw className="w-3.5 h-3.5 animate-spin text-indigo-600" />
                    ) : (
                      <Paperclip className="w-3.5 h-3.5" />
                    )}
                  </Button>

                  <div className="flex-1 relative">
                    <Input
                      ref={messageInputRef}
                      value={newMessage}
                      onChange={(e) => setNewMessage(e.target.value)}
                      placeholder={`Message ${selectedTutor.full_name?.split(' ')[0] || 'Tutor'}...`}
                      className="h-9 sm:h-10 rounded-xl bg-slate-100/80 dark:bg-slate-800/80 border-slate-200/70 dark:border-slate-700/70 px-3 text-xs sm:text-sm focus-visible:ring-1 focus-visible:ring-indigo-500"
                    />
                  </div>

                  <Button
                    type="submit"
                    disabled={!newMessage.trim() || uploading}
                    className="h-9 w-9 sm:h-10 sm:w-10 rounded-xl shrink-0 bg-indigo-600 hover:bg-indigo-700 text-white shadow-sm shadow-indigo-600/20 disabled:opacity-40 transition-all cursor-pointer"
                  >
                    <Send className="w-3.5 h-3.5" />
                  </Button>
                </form>
              </div>
            </>
          ) : (
            <div className="flex-1 flex flex-col items-center justify-center p-8 text-center space-y-3 bg-slate-50/30 dark:bg-slate-950/20">
              <div className="w-16 h-16 rounded-3xl bg-indigo-50 dark:bg-indigo-950/60 border border-indigo-100 dark:border-indigo-900/50 flex items-center justify-center text-indigo-600 dark:text-indigo-400 shadow-sm">
                <MessageSquare className="w-8 h-8" />
              </div>
              <div className="space-y-1 max-w-sm">
                <h3 className="text-base font-bold text-slate-800 dark:text-slate-200">
                  Select a Faculty Tutor
                </h3>
                <p className="text-xs text-slate-400 leading-relaxed">
                  Choose an assigned faculty member from the directory to ask doubts, submit homework questions, or view past messages.
                </p>
              </div>
            </div>
          )}
        </div>
      </div>

      {/* 3. Interactive Tutor Profile Modal */}
      <Dialog open={isTutorProfileOpen} onOpenChange={setIsTutorProfileOpen}>
        <DialogContent className="max-w-sm p-6 bg-white dark:bg-slate-900 rounded-3xl border-slate-200 dark:border-slate-800 text-center">
          {selectedTutor && (
            <div className="space-y-4 pt-1">
              <div className="flex flex-col items-center">
                <UserAvatar
                  avatarUrl={selectedTutor.avatar_url}
                  name={selectedTutor.full_name || 'Academic Tutor'}
                  role="tutor"
                  size="2xl"
                  animated={true}
                  showStatus={true}
                  isOnline={true}
                />
                <h2 className="text-lg font-black text-slate-900 dark:text-white mt-3">
                  {selectedTutor.full_name || 'Academic Tutor'}
                </h2>
                <div className="inline-flex items-center gap-1.5 px-3 py-0.5 rounded-full text-xs font-bold bg-indigo-50 dark:bg-indigo-950/70 text-indigo-700 dark:text-indigo-300 border border-indigo-200/60 mt-1">
                  <GraduationCap className="w-3.5 h-3.5" />
                  <span>Senior Faculty Tutor</span>
                </div>
              </div>

              <div className="p-3.5 rounded-2xl bg-slate-50 dark:bg-slate-800/60 border border-slate-100 dark:border-slate-800 text-xs text-left space-y-2.5">
                <div>
                  <span className="text-slate-400 font-bold uppercase text-[10px] block">Email</span>
                  <span className="text-slate-700 dark:text-slate-200 font-medium flex items-center gap-1.5 mt-0.5">
                    <Mail className="w-3.5 h-3.5 text-slate-400" />
                    {selectedTutor.email}
                  </span>
                </div>
                <div>
                  <span className="text-slate-400 font-bold uppercase text-[10px] block">Faculty Status</span>
                  <span className="text-emerald-600 dark:text-emerald-400 font-semibold flex items-center gap-1.5 mt-0.5">
                    <span className="w-2 h-2 rounded-full bg-emerald-500 animate-pulse" />
                    Active • Ready for Doubts & Homework Support
                  </span>
                </div>
              </div>

              <Button
                onClick={() => {
                  setIsTutorProfileOpen(false)
                  messageInputRef.current?.focus()
                }}
                className="w-full h-10 rounded-xl bg-indigo-600 hover:bg-indigo-700 text-white font-bold text-xs shadow-md shadow-indigo-500/20 cursor-pointer"
              >
                Send Message
              </Button>
            </div>
          )}
        </DialogContent>
      </Dialog>

      {/* 4. Image Preview Lightbox Modal */}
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
