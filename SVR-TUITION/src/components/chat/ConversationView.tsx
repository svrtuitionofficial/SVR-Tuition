'use client'

import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import {
  ArrowLeft,
  ChevronRight,
  ChevronsDown,
  Copy,
  CornerUpLeft,
  Download,
  GraduationCap,
  Info,
  Mail,
  Paperclip,
  Pencil,
  RefreshCw,
  Send,
  ShieldCheck,
  Sparkles,
  Trash2,
  X,
} from 'lucide-react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import { useLastSeen } from '@/lib/use-last-seen'
import { cn } from '@/lib/utils'
import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { buildThreadRows, isMessageDeleted, resolveChatMediaUrl, type ChatMessage } from '@/lib/chat-thread'
import { ACCENT, MessageBubble, type ChatAccent, type ConversationPeer } from './MessageBubble'
import { VoiceNoteButton } from './VoiceNoteButton'

export const DEFAULT_QUICK_DOUBTS = [
  "⏰ What is today's tuition timing?",
  '📅 Is there tuition class today?',
  "📚 I have a doubt in today's homework",
  '❓ Could you clarify question #4?',
  '⏰ When is our next test session?',
  '✅ Thank you for your help!',
]

export const CHAT_ATTACHMENT_ACCEPT = '.pdf,.doc,.docx,.jpg,.jpeg,.png,.webp,.webm,.m4a,.ogg,.mp3,.wav,audio/*'

export interface EmptyCopy {
  title: string
  subtitle: string
}

export interface ConversationViewProps {
  myId: string
  myName: string
  peer: ConversationPeer
  messages: ChatMessage[]
  loading: boolean
  quickPrompts: string[]
  accent: ChatAccent
  emptyCopy: EmptyCopy
  onSendText: (text: string, replyToId?: string | null) => Promise<void> | void
  onPickAttachment: (file: File) => Promise<void> | void
  onRetry: (m: ChatMessage) => void
  onDiscard: (m: ChatMessage) => void
  onRefresh: () => void
  /** Upload / send in flight: the send button shows a spinner. */
  sending?: boolean
  onBack?: () => void
  /** true/false = live presence; null = hidden by privacy settings (neutral status line). */
  peerOnline?: boolean | null
  /** Both sides allow read receipts → blue double tick on read. Default true. */
  readReceipts?: boolean
  /** When set (tutor chat), long-pressing any message offers "Delete for everyone". */
  onDeleteForEveryone?: (m: ChatMessage) => void
  /** false when the signed-in account may not send (payment lock / suspension). */
  canSend?: boolean
  restrictionReason?: string | null
  /** Older history paging (infinite scroll towards the top of the thread). */
  hasMore?: boolean
  loadingOlder?: boolean
  onLoadOlder?: () => void
  className?: string
}

type Menu = { msg: ChatMessage; x: number; y: number }

export function ConversationView({
  myId,
  myName,
  peer,
  messages,
  loading,
  quickPrompts,
  accent,
  emptyCopy,
  onSendText,
  onPickAttachment,
  onRetry,
  onDiscard,
  onRefresh,
  sending = false,
  onBack,
  peerOnline = null,
  readReceipts = true,
  onDeleteForEveryone,
  canSend = true,
  restrictionReason,
  hasMore = false,
  loadingOlder = false,
  onLoadOlder,
  className,
}: ConversationViewProps) {
  const lastSeen = useLastSeen(peerOnline === false ? peer.id : null)
  const [forwardMessage, setForwardMessage] = useState<ChatMessage | null>(null)
  const [forwardTutors, setForwardTutors] = useState<{ id: string; full_name: string | null }[]>([])
  const [forwardTutor, setForwardTutor] = useState('')
  const [forwardBusy, setForwardBusy] = useState(false)
  const [infoMessage, setInfoMessage] = useState<ChatMessage | null>(null)
  const [editMessage, setEditMessage] = useState<ChatMessage | null>(null)
  const [editText, setEditText] = useState('')
  const [editing, setEditing] = useState(false)
  const a = ACCENT[accent]
  const [text, setText] = useState('')
  const [replyTo, setReplyTo] = useState<ChatMessage | null>(null)
  const [menu, setMenu] = useState<Menu | null>(null)
  const [confirmDelete, setConfirmDelete] = useState<ChatMessage | null>(null)
  const [profileOpen, setProfileOpen] = useState(false)
  const [lightbox, setLightbox] = useState<ChatMessage | null>(null)
  const [lightboxFailed, setLightboxFailed] = useState(false)
  useEffect(() => {
    setLightboxFailed(false)
  }, [lightbox?.attachment_url])
  const [awayFromLatest, setAwayFromLatest] = useState(false)
  const listRef = useRef<HTMLDivElement>(null)
  const inputRef = useRef<HTMLTextAreaElement>(null)
  const fileRef = useRef<HTMLInputElement>(null)
  const prevHeight = useRef(0)
  const prevOldestId = useRef<string | null>(null)
  const lastNewestId = useRef<string | null>(null)

  const activePrompts = quickPrompts.length > 0 ? quickPrompts : DEFAULT_QUICK_DOUBTS
  const rows = useMemo(() => buildThreadRows(messages.filter(message => !message.deleted_at)), [messages])
  const byId = useMemo(() => new Map(messages.map((m) => [m.id, m])), [messages])

  // Reset the draft / quote when the peer changes.
  useEffect(() => {
    setText('')
    setReplyTo(null)
    setMenu(null)
    lastNewestId.current = null
  }, [peer.id])

  const jumpToLatest = useCallback((smooth = true) => {
    const el = listRef.current
    if (!el) return
    el.scrollTo({ top: el.scrollHeight, behavior: smooth ? 'smooth' : 'auto' })
  }, [])

  // Follow the conversation only when a new newest message lands (not when older pages load above), and
  // only if the reader is already near the bottom or sent it — never yank someone reading history.
  const newest = messages.length > 0 ? messages[messages.length - 1] : null
  useLayoutEffect(() => {
    const el = listRef.current
    if (!el) return
    const oldest = messages.find((m) => !m.is_pending && !m.is_failed)
    // Older page prepended: keep the viewport anchored on the row the user was reading.
    if (prevOldestId.current && oldest && oldest.id !== prevOldestId.current && prevHeight.current > 0) {
      const delta = el.scrollHeight - prevHeight.current
      if (delta > 0 && el.scrollTop < 300) el.scrollTop += delta
    }
    prevOldestId.current = oldest?.id ?? null
    prevHeight.current = el.scrollHeight
    if (!newest) return
    if (newest.id !== lastNewestId.current) {
      const first = lastNewestId.current === null
      lastNewestId.current = newest.id
      const nearBottom = el.scrollHeight - el.scrollTop - el.clientHeight < 240
      if (first || nearBottom || newest.sender_id === myId) jumpToLatest(!first)
    }
  }, [messages, newest, myId, jumpToLatest])

  const onScroll = useCallback(() => {
    const el = listRef.current
    if (!el) return
    const fromBottom = el.scrollHeight - el.scrollTop - el.clientHeight
    setAwayFromLatest(fromBottom > 600)
    if (el.scrollTop < el.clientHeight && hasMore && !loadingOlder) onLoadOlder?.()
  }, [hasMore, loadingOlder, onLoadOlder])

  // Close the context menu on outside click / escape.
  useEffect(() => {
    if (!menu) return
    const close = () => setMenu(null)
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') close()
    }
    window.addEventListener('click', close)
    window.addEventListener('scroll', close, true)
    window.addEventListener('keydown', onKey)
    return () => {
      window.removeEventListener('click', close)
      window.removeEventListener('scroll', close, true)
      window.removeEventListener('keydown', onKey)
    }
  }, [menu])

  const send = async (value: string) => {
    const t = value.trim()
    if (!t || !canSend) return
    setText('')
    const quote = replyTo
    setReplyTo(null)
    await onSendText(t, quote?.id ?? null)
  }

  const jumpTo = (id: string) => {
    const el = listRef.current?.querySelector(`[data-message-id="${CSS.escape(id)}"]`) as HTMLElement | null
    if (!el) return
    el.scrollIntoView({ behavior: 'smooth', block: 'center' })
    el.classList.add('ring-2', 'ring-indigo-400', 'rounded-2xl')
    setTimeout(() => el.classList.remove('ring-2', 'ring-indigo-400', 'rounded-2xl'), 1200)
  }

  const statusLine =
    peerOnline === true ? 'Online' : peerOnline === false ? lastSeen || 'Offline' : peer.statusLine || 'Ready to help'

  const menuMsg = menu?.msg
  const canForward = Boolean(onDeleteForEveryone && menuMsg?.sender_id === peer.id &&
    menuMsg.text?.trim() && !isMessageDeleted(menuMsg) && !menuMsg.is_pending && !menuMsg.is_failed)

  async function openForward(message: ChatMessage) {
    setMenu(null)
    setForwardMessage(message)
    setForwardTutors([])
    setForwardTutor('')
    setForwardBusy(true)
    try {
      const { data, error } = await createClient().rpc('chat_forward_tutors')
      if (error) throw error
      setForwardTutors(data ?? [])
    } catch {
      toast.error('Could not load tutors.')
    } finally {
      setForwardBusy(false)
    }
  }

  async function sendForward() {
    if (!forwardMessage || !forwardTutor || forwardBusy) return
    setForwardBusy(true)
    try {
      const { data, error } = await createClient().rpc('staff_forward_chat_text', {
        p_message_id: forwardMessage.id, p_tutor_id: forwardTutor,
      })
      if (error || data !== true) throw error
      setForwardMessage(null)
      toast.success('Message text forwarded to tutor notifications.')
    } catch {
      toast.error('Could not forward the message.')
    } finally {
      setForwardBusy(false)
    }
  }

  const canDelete = Boolean(onDeleteForEveryone && menuMsg && !isMessageDeleted(menuMsg) && !menuMsg.is_pending && !menuMsg.is_failed)
  const canReply = Boolean(canSend && menuMsg && !isMessageDeleted(menuMsg) && !menuMsg.is_pending && !menuMsg.is_failed)
  const canCopy = Boolean(menuMsg?.text && !isMessageDeleted(menuMsg!))
  const saveAttachment = menuMsg?.attachment_url && !isMessageDeleted(menuMsg)
    ? resolveChatMediaUrl(menuMsg.attachment_url, { download: true, name: menuMsg.attachment_name })
    : null

  return (
    <div className={cn('flex flex-col h-full min-h-0 bg-white dark:bg-slate-900', className)}>
      {/* 1. Header */}
      <div className="py-2 px-3 sm:px-4 border-b border-slate-100 dark:border-slate-800 bg-white/95 dark:bg-slate-900/95 backdrop-blur-md flex items-center justify-between gap-3 shrink-0 shadow-2xs">
        <div className="flex items-center gap-2 min-w-0 flex-1">
          {onBack && (
            <Button variant="ghost" size="icon" onClick={onBack} className="h-8 w-8 rounded-xl text-slate-600 dark:text-slate-300 -ml-1 shrink-0" aria-label="Back to messages directory" title="Back to list">
              <ArrowLeft className="w-4 h-4" />
            </Button>
          )}
          <button
            type="button"
            onClick={() => setProfileOpen(true)}
            className="flex items-center gap-2.5 min-w-0 text-left group p-1 -m-1 rounded-xl hover:bg-slate-100/70 dark:hover:bg-slate-800/60 transition-all cursor-pointer"
            aria-label={`${peer.name} profile`}
          >
            <UserAvatar avatarUrl={peer.avatarUrl} name={peer.name} role={peer.role} size="md" animated showStatus={peerOnline === true} isOnline={peerOnline === true} />
            <div className="min-w-0">
              <div className="flex items-center gap-1.5">
                <h3 className="font-bold text-xs sm:text-sm text-slate-900 dark:text-white truncate">{peer.name}</h3>
                <span className={cn('hidden sm:inline-flex items-center text-[10px] font-bold px-1.5 py-0.5 rounded-md border', a.soft, a.softBorder, a.text)}>{peer.roleLabel}</span>
              </div>
              <p className={cn('text-[10px] sm:text-[11px] flex items-center gap-1 font-semibold', peerOnline === true ? 'text-emerald-600 dark:text-emerald-400' : 'text-slate-400')}>
                <span className={cn('w-1.5 h-1.5 rounded-full inline-block', peerOnline === true ? 'bg-emerald-500 animate-pulse' : 'bg-slate-400')} />
                {statusLine}
              </p>
            </div>
          </button>
        </div>
        <div className="flex items-center gap-1 shrink-0">
          <Button variant="ghost" size="icon" onClick={() => setProfileOpen(true)} className="h-8 w-8 rounded-xl text-slate-500" aria-label={`${peer.name} info`} title="View Profile">
            <Info className="w-4 h-4" />
          </Button>
          <Button variant="ghost" size="icon" onClick={onRefresh} className="h-8 w-8 rounded-xl text-slate-500" aria-label="Refresh conversation" title="Refresh">
            <RefreshCw className="w-3.5 h-3.5" />
          </Button>
        </div>
      </div>

      {/* 2. Thread */}
      <div className="relative flex-1 min-h-0">
        <div ref={listRef} onScroll={onScroll} className="absolute inset-0 overflow-y-auto p-3 sm:p-4 space-y-1 bg-slate-50/40 dark:bg-slate-950/20">
          {loading && messages.length === 0 ? (
            <div className="h-full flex flex-col items-center justify-center gap-2.5 text-slate-400">
              <RefreshCw className={cn('w-7 h-7 animate-spin', a.text)} />
              <p className="text-xs font-medium">Loading conversation...</p>
            </div>
          ) : messages.length === 0 ? (
            <div className="h-full flex flex-col items-center justify-center py-10 px-4 text-center space-y-2">
              <div className={cn('w-12 h-12 rounded-2xl flex items-center justify-center shadow-inner', a.soft, a.text)}>
                <Sparkles className="w-6 h-6" />
              </div>
              <div className="space-y-0.5 max-w-sm">
                <h4 className="font-black text-slate-800 dark:text-slate-200 text-base">{emptyCopy.title}</h4>
                <p className="text-xs text-slate-400">{emptyCopy.subtitle}</p>
              </div>
              {canSend && (
                <div className="pt-2 w-full max-w-xs space-y-1.5">
                  <p className="text-[9.5px] font-extrabold tracking-[0.08em] text-slate-400 text-left pl-1">SUGGESTED QUESTIONS • TAP TO SEND</p>
                  {activePrompts.slice(0, 4).map((prompt) => (
                    <button
                      key={prompt}
                      type="button"
                      onClick={() => send(prompt)}
                      className="w-full text-left px-3 py-2 rounded-xl bg-white dark:bg-slate-800 border border-slate-200/80 dark:border-slate-700/80 text-xs font-semibold text-slate-700 dark:text-slate-300 hover:border-indigo-500 hover:text-indigo-600 transition-colors shadow-2xs flex items-center justify-between gap-2 cursor-pointer"
                    >
                      <span className="truncate">{prompt}</span>
                      <ChevronRight className="w-3.5 h-3.5 text-slate-400 shrink-0" />
                    </button>
                  ))}
                </div>
              )}
            </div>
          ) : (
            <>
              <div className="flex items-center justify-center py-2">
                {loadingOlder ? (
                  <RefreshCw className={cn('w-4 h-4 animate-spin', a.text)} />
                ) : hasMore ? (
                  <button type="button" onClick={onLoadOlder} className="text-[10px] font-bold uppercase tracking-wider px-2.5 py-1 rounded-full bg-slate-200/70 dark:bg-slate-800 text-slate-500 dark:text-slate-400 cursor-pointer">
                    Load older messages
                  </button>
                ) : (
                  <span className="text-[10px] font-bold uppercase tracking-wider px-2.5 py-1 rounded-full bg-slate-200/70 dark:bg-slate-800 text-slate-500 dark:text-slate-400">Start of conversation</span>
                )}
              </div>
              {rows.map((row) =>
                row.kind === 'day' ? (
                  <div key={row.id} className="flex items-center justify-center my-2">
                    <span className="text-[10px] font-bold uppercase tracking-wider px-2.5 py-0.5 rounded-full bg-slate-200/70 dark:bg-slate-800 text-slate-500 dark:text-slate-400 shadow-2xs">{row.label}</span>
                  </div>
                ) : (
                  <div key={row.id} className="py-0.5">
                    <MessageBubble
                      message={row.msg}
                      mine={row.msg.sender_id === myId}
                      peer={peer}
                      accent={accent}
                      readReceipts={readReceipts}
                      replyTarget={row.msg.reply_to_id ? byId.get(row.msg.reply_to_id) ?? null : undefined}
                      myName={myName}
                      onOpenProfile={() => setProfileOpen(true)}
                      onOpenLightbox={setLightbox}
                      onRetry={onRetry}
                      onDiscard={onDiscard}
                      onContextMenu={(msg, at) => setMenu({ msg, ...at })}
                      onJumpTo={jumpTo}
                    />
                  </div>
                )
              )}
            </>
          )}
        </div>

        {/* Jump to latest */}
        <button
          type="button"
          onClick={() => jumpToLatest()}
          aria-label="Jump to latest message"
          className={cn(
            'absolute right-3.5 bottom-3 w-10 h-10 rounded-full bg-white dark:bg-slate-800 border border-slate-200 dark:border-slate-700 shadow-md flex items-center justify-center text-slate-700 dark:text-slate-200 transition-transform duration-200 cursor-pointer',
            awayFromLatest ? 'scale-100' : 'scale-0 pointer-events-none'
          )}
        >
          <ChevronsDown className="w-4.5 h-4.5" />
        </button>

        {/* Context menu */}
        {menu && (
          <div
            role="menu"
            className="fixed z-50 w-48 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 shadow-xl p-1.5 space-y-0.5"
            style={{ left: Math.min(menu.x, (typeof window !== 'undefined' ? window.innerWidth : 400) - 200), top: Math.min(menu.y, (typeof window !== 'undefined' ? window.innerHeight : 600) - 160) }}
            onClick={(e) => e.stopPropagation()}
          >
            {canReply && (
              <button
                type="button"
                role="menuitem"
                onClick={() => {
                  setReplyTo(menu.msg)
                  setMenu(null)
                  inputRef.current?.focus()
                }}
                className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 rounded-xl cursor-pointer"
              >
                <CornerUpLeft className="w-3.5 h-3.5" /> Reply
              </button>
            )}
            {canCopy && (
              <button
                type="button"
                role="menuitem"
                onClick={async () => {
                  try {
                    await navigator.clipboard.writeText(menu.msg.text || '')
                    toast.success('Message copied')
                  } catch {
                    toast.error('Could not copy message')
                  }
                  setMenu(null)
                }}
                className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 rounded-xl cursor-pointer"
              >
                <Copy className="w-3.5 h-3.5" /> Copy text
              </button>
            )}
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                setInfoMessage(menu.msg)
                setMenu(null)
              }}
              className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 rounded-xl cursor-pointer"
            >
              <Info className="w-3.5 h-3.5" /> Message info
            </button>
            {canCopy && menu.msg.sender_id === myId && !menu.msg.is_pending && !menu.msg.is_failed && (
              <button
                type="button"
                role="menuitem"
                onClick={() => {
                  setEditMessage(menu.msg)
                  setEditText(menu.msg.text || '')
                  setMenu(null)
                }}
                className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 rounded-xl cursor-pointer"
              >
                <Pencil className="w-3.5 h-3.5" /> Edit message
              </button>
            )}
            {saveAttachment && (
              <a className="block px-3 py-2 text-sm hover:bg-muted" href={saveAttachment}
                download={menuMsg?.attachment_name || 'attachment'} onClick={() => setMenu(null)}>
                Save attachment for offline use
              </a>
            )}
            {canForward && menuMsg && (
              <button type="button" className="w-full px-3 py-2 text-left text-sm hover:bg-muted" onClick={() => void openForward(menuMsg)}>
                Forward text to tutor
              </button>
            )}
            {canDelete && (
              <button
                type="button"
                role="menuitem"
                onClick={() => {
                  setConfirmDelete(menu.msg)
                  setMenu(null)
                }}
                className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-rose-600 dark:text-rose-400 hover:bg-rose-50 dark:hover:bg-rose-950/40 rounded-xl cursor-pointer"
              >
                <Trash2 className="w-3.5 h-3.5" /> Delete for everyone
              </button>
            )}
            {!canReply && !canCopy && !canDelete && !canForward && !saveAttachment && <p className="px-3 py-2 text-xs text-slate-400">No actions available</p>}
          </div>
        )}
      </div>

      {/* 3. Quick doubts strip */}
      {canSend && (
        <div className="px-3 py-1.5 bg-slate-50/70 dark:bg-slate-900/60 border-t border-slate-100 dark:border-slate-800 flex items-center gap-1.5 overflow-x-auto no-scrollbar shrink-0">
          <span className="text-[11px] font-extrabold text-slate-700 dark:text-slate-200 flex items-center gap-1 shrink-0">
            <Sparkles className={cn('w-3 h-3', a.text)} /> Quick Doubts:
          </span>
          {activePrompts.map((prompt) => (
            <button
              key={prompt}
              type="button"
              onClick={() => {
                setText(prompt)
                inputRef.current?.focus()
              }}
              className={cn('shrink-0 px-3 py-1 rounded-full text-[11px] font-bold border whitespace-nowrap transition-colors cursor-pointer', a.soft, a.softBorder, a.text)}
            >
              {prompt}
            </button>
          ))}
        </div>
      )}

      {/* 4. Composer */}
      <div className="p-2.5 sm:p-3 bg-white dark:bg-slate-900 border-t border-slate-100 dark:border-slate-800 shrink-0">
        {replyTo && (
          <div className={cn('mb-2 flex items-start gap-2 pl-3 pr-2 py-1.5 rounded-xl border-l-[3px] text-xs bg-slate-50 dark:bg-slate-800/60', 'border-current', a.text)}>
            <CornerUpLeft className="w-3.5 h-3.5 mt-0.5 shrink-0" />
            <div className="min-w-0 flex-1">
              <p className="font-bold text-[10.5px]">Replying to {replyTo.sender_id === myId ? 'yourself' : peer.name}</p>
              <p className="truncate text-slate-600 dark:text-slate-300">{replyTo.text || (replyTo.attachment_name ? `📎 ${replyTo.attachment_name}` : 'Attachment')}</p>
            </div>
            <button type="button" onClick={() => setReplyTo(null)} aria-label="Cancel reply" className="p-1 rounded-lg text-slate-400 hover:text-slate-600 cursor-pointer">
              <X className="w-3.5 h-3.5" />
            </button>
          </div>
        )}
        <form
          onSubmit={(e) => {
            e.preventDefault()
            void send(text)
          }}
          className="flex items-end gap-2"
        >
          <input
            type="file"
            ref={fileRef}
            onChange={(e) => {
              const f = e.target.files?.[0]
              if (f) void onPickAttachment(f)
              e.target.value = ''
            }}
            className="hidden"
            accept={CHAT_ATTACHMENT_ACCEPT}
            title="Attach a file"
          />
          <Button
            type="button"
            variant="outline"
            size="icon"
            className="h-10 w-10 rounded-full shrink-0 border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-300"
            onClick={() => fileRef.current?.click()}
            disabled={!canSend || sending}
            aria-label="Attach photo or document"
            title="Attach document or image"
          >
            {sending ? <RefreshCw className={cn('w-4 h-4 animate-spin', a.text)} /> : <Paperclip className="w-4 h-4" />}
          </Button>
          <VoiceNoteButton
            disabled={!canSend || sending}
            onRecorded={(file) => onPickAttachment(file)}
          />
          <div className="flex-1 min-w-0 rounded-[20px] bg-slate-50 dark:bg-white/5 border border-slate-200/80 dark:border-slate-700/80 px-3.5 py-2 focus-within:ring-1 focus-within:ring-indigo-500">
            <textarea
              ref={inputRef}
              value={text}
              disabled={!canSend}
              onChange={(e) => setText(e.target.value)}
              onKeyDown={(e) => {
                if (e.key === 'Enter' && !e.shiftKey) {
                  e.preventDefault()
                  void send(text)
                }
              }}
              rows={1}
              placeholder={canSend ? `Message ${peer.name.split(' ')[0]}...` : restrictionReason || 'Messaging is unavailable'}
              aria-label="Message"
              className="w-full max-h-[90px] min-h-[22px] resize-none bg-transparent text-[13.5px] text-slate-900 dark:text-white placeholder:text-slate-400 focus:outline-none disabled:cursor-not-allowed"
            />
          </div>
          <Button
            type="submit"
            disabled={!canSend || !text.trim() || sending}
            className={cn('h-10 w-10 rounded-full shrink-0 text-white shadow-sm disabled:opacity-45', a.solid, a.solidHover)}
            aria-label="Send message"
          >
            {sending ? <RefreshCw className="w-4 h-4 animate-spin" /> : <Send className="w-4 h-4" />}
          </Button>
        </form>
      </div>

      {/* Message info */}
      <Dialog open={Boolean(infoMessage)} onOpenChange={(o) => !o && setInfoMessage(null)}>
        <DialogContent className="max-w-sm rounded-3xl p-5">
          <DialogHeader>
            <DialogTitle className="text-base font-bold">Message info</DialogTitle>
            <DialogDescription className="text-xs">Delivery &amp; read timestamps</DialogDescription>
          </DialogHeader>
          <div className="space-y-2 rounded-2xl border border-slate-200/80 dark:border-slate-800 bg-slate-50/70 dark:bg-slate-900/60 p-3.5 text-xs">
            <div className="flex justify-between gap-2">
              <span className="text-muted-foreground">Sent</span>
              <span className="font-semibold text-right">{infoMessage ? new Date(infoMessage.created_at).toLocaleString() : '—'}</span>
            </div>
            <div className="flex justify-between gap-2">
              <span className="text-muted-foreground">Delivered</span>
              <span className="font-semibold text-right">{infoMessage?.delivered_at ? new Date(infoMessage.delivered_at).toLocaleString() : 'Not confirmed'}</span>
            </div>
            <div className="flex justify-between gap-2">
              <span className="text-muted-foreground">Read</span>
              <span className="font-semibold text-right">{readReceipts ? (infoMessage?.is_read ? 'Yes' : 'Not yet') : 'Receipts disabled'}</span>
            </div>
            {infoMessage?.edited_at && (
              <div className="flex justify-between gap-2">
                <span className="text-muted-foreground">Edited</span>
                <span className="font-semibold text-right">{new Date(infoMessage.edited_at).toLocaleString()}</span>
              </div>
            )}
          </div>
          <DialogFooter>
            <Button variant="outline" className="rounded-xl" onClick={() => setInfoMessage(null)}>
              Close
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Edit message */}
      <Dialog open={Boolean(editMessage)} onOpenChange={(o) => { if (!o && !editing) setEditMessage(null) }}>
        <DialogContent className="max-w-md rounded-3xl p-5">
          <DialogHeader>
            <DialogTitle className="text-base font-bold">Edit message</DialogTitle>
            <DialogDescription className="text-xs">Changes are visible to both participants.</DialogDescription>
          </DialogHeader>
          <textarea
            aria-label="Edit message"
            className="w-full min-h-[100px] rounded-2xl border border-slate-200 dark:border-slate-700 bg-background p-3 text-sm focus:outline-none focus:ring-2 focus:ring-indigo-500"
            maxLength={4000}
            value={editText}
            onChange={(e) => setEditText(e.target.value)}
          />
          <DialogFooter className="gap-2 sm:gap-2">
            <Button variant="outline" className="rounded-xl" disabled={editing} onClick={() => setEditMessage(null)}>
              Cancel
            </Button>
            <Button
              className="rounded-xl"
              disabled={editing || !editText.trim()}
              onClick={async () => {
                if (!editMessage) return
                setEditing(true)
                const { error } = await createClient().rpc('edit_chat_message', { p_id: editMessage.id, p_text: editText })
                setEditing(false)
                if (error) {
                  toast.error(error.message)
                } else {
                  toast.success('Message updated')
                  setEditMessage(null)
                  onRefresh()
                }
              }}
            >
              {editing ? 'Saving...' : 'Save changes'}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
      <Dialog open={Boolean(forwardMessage)} onOpenChange={open => { if (!open && !forwardBusy) setForwardMessage(null) }}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Forward student message</DialogTitle>
            <DialogDescription>The tutor receives the student’s name and message text in notifications. Attachments stay in the original chat.</DialogDescription>
          </DialogHeader>
          <select aria-label="Tutor" className="w-full rounded-md border bg-background p-2" value={forwardTutor} disabled={forwardBusy} onChange={event => setForwardTutor(event.target.value)}>
            <option value="">{forwardBusy ? 'Please wait…' : 'Choose a tutor'}</option>
            {forwardTutors.map(tutor => <option key={tutor.id} value={tutor.id}>{tutor.full_name || 'Tutor'}</option>)}
          </select>
          <DialogFooter><Button disabled={forwardBusy || !forwardTutor} onClick={() => void sendForward()}>Forward text</Button></DialogFooter>
        </DialogContent>
      </Dialog>
      {/* Delete for everyone */}
      <Dialog open={Boolean(confirmDelete)} onOpenChange={(o) => !o && setConfirmDelete(null)}>
        <DialogContent className="max-w-sm rounded-3xl p-5">
          <DialogHeader>
            <DialogTitle className="text-base font-bold">Delete for everyone?</DialogTitle>
            <DialogDescription className="text-xs">
              {confirmDelete?.sender_id === myId ? `This message will be removed for you and ${peer.name}.` : `This message from ${peer.name} will be removed for both of you.`}
            </DialogDescription>
          </DialogHeader>
          <DialogFooter className="gap-2 sm:gap-2">
            <Button variant="outline" className="rounded-xl" onClick={() => setConfirmDelete(null)}>
              Cancel
            </Button>
            <Button
              variant="destructive"
              className="rounded-xl"
              onClick={() => {
                if (confirmDelete) onDeleteForEveryone?.(confirmDelete)
                setConfirmDelete(null)
              }}
            >
              Delete
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Peer profile */}
      <Dialog open={profileOpen} onOpenChange={setProfileOpen}>
        <DialogContent className="max-w-sm p-6 rounded-3xl text-center">
          <DialogHeader className="sr-only">
            <DialogTitle>{peer.name}</DialogTitle>
          </DialogHeader>
          <div className="space-y-4 pt-1">
            <div className="flex flex-col items-center">
              <UserAvatar avatarUrl={peer.avatarUrl} name={peer.name} role={peer.role} size="2xl" animated showStatus={peerOnline === true} isOnline={peerOnline === true} />
              <h2 className="text-lg font-black text-slate-900 dark:text-white mt-3">{peer.name}</h2>
              <div className={cn('inline-flex items-center gap-1.5 px-3 py-0.5 rounded-full text-xs font-bold border mt-1', a.soft, a.softBorder, a.text)}>
                <GraduationCap className="w-3.5 h-3.5" />
                <span>{peer.profileChip || peer.roleLabel}</span>
              </div>
            </div>
            <div className="space-y-2 text-left">
              {peer.email && (
                <div className="p-3 rounded-2xl bg-slate-50 dark:bg-slate-800/60 border border-slate-100 dark:border-slate-800 flex items-center gap-2.5">
                  <Mail className="w-4 h-4 text-slate-400 shrink-0" />
                  <div className="min-w-0">
                    <p className="text-[10px] font-semibold text-slate-400">{peer.role === 'tutor' ? 'Faculty Email' : 'Email'}</p>
                    <p className="text-xs font-bold text-slate-700 dark:text-slate-200 truncate">{peer.email}</p>
                  </div>
                </div>
              )}
              <div className="p-3 rounded-2xl bg-slate-50 dark:bg-slate-800/60 border border-slate-100 dark:border-slate-800 flex items-center gap-2.5">
                <ShieldCheck className={cn('w-4 h-4 shrink-0', a.text)} />
                <p className="text-xs font-bold text-slate-700 dark:text-slate-200">
                  {peer.statusLine ? `${peer.roleLabel} Status: Active` : 'Faculty Status: Active • Assigned for Homework & Doubts Guidance'}
                </p>
              </div>
            </div>
            <Button
              onClick={() => {
                setProfileOpen(false)
                inputRef.current?.focus()
              }}
              className={cn('w-full h-10 rounded-xl text-white font-bold text-xs', a.solid, a.solidHover)}
            >
              <Send className="w-3.5 h-3.5" /> Back to Conversation
            </Button>
          </div>
        </DialogContent>
      </Dialog>

      {/* Lightbox */}
      <Dialog open={Boolean(lightbox)} onOpenChange={(o) => !o && setLightbox(null)}>
        <DialogContent className="max-w-2xl p-4 rounded-3xl">
          <DialogHeader className="pb-2">
            <DialogTitle className="text-sm font-bold truncate">{lightbox?.attachment_name || 'Attachment Preview'}</DialogTitle>
          </DialogHeader>
          {lightbox?.attachment_url && (() => {
            const viewUrl = resolveChatMediaUrl(lightbox.attachment_url)
            const dlUrl = resolveChatMediaUrl(lightbox.attachment_url, { download: true, name: lightbox.attachment_name })
            return (
              <div className="space-y-3">
                <div className="rounded-2xl overflow-hidden bg-black/5 flex items-center justify-center max-h-[70vh] min-h-[160px]">
                  {lightboxFailed ? (
                    <p className="px-4 py-8 text-xs text-muted-foreground text-center">
                      Preview unavailable. Use &ldquo;Download Original&rdquo; below to open the file.
                    </p>
                  ) : (
                    // eslint-disable-next-line @next/next/no-img-element
                    <img
                      src={viewUrl}
                      alt={lightbox.attachment_name || 'Image'}
                      onError={() => setLightboxFailed(true)}
                      className="max-h-[65vh] w-auto object-contain rounded-xl"
                    />
                  )}
                </div>
                <div className="flex justify-end">
                  <Button variant="outline" size="sm" asChild className="rounded-xl gap-1.5 text-xs">
                    <a href={dlUrl} target="_blank" rel="noopener noreferrer" download={lightbox.attachment_name || 'image'}>
                      <Download className="w-4 h-4" /> Download Original
                    </a>
                  </Button>
                </div>
              </div>
            )
          })()}
        </DialogContent>
      </Dialog>
    </div>
  )
}
