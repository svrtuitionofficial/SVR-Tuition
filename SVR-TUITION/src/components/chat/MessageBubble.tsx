'use client'

import React, { useEffect, useRef, useState } from 'react'
import { AlertCircle, Ban, Check, CheckCheck, Clock, CornerUpLeft, Download, Eye, FileText, ImageOff, Info, RefreshCw, Trash2 } from 'lucide-react'
import { cn } from '@/lib/utils'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { chatTime, isAudioAttachment, isImageAttachment, isMessageDeleted, isMessageDelivered, resolveChatMediaUrl, type ChatMessage } from '@/lib/chat-thread'

export interface ConversationPeer {
  id: string
  name: string
  email?: string | null
  avatarUrl?: string | null
  role: 'tutor' | 'student'
  roleLabel: string
  profileChip?: string
  statusLine?: string
}

export type ChatAccent = 'indigo' | 'amber'

export const ACCENT: Record<
  ChatAccent,
  { mine: string; mineShadow: string; soft: string; softBorder: string; text: string; ring: string; solid: string; solidHover: string; label: string }
> = {
  indigo: {
    mine: 'bg-[#5B4DF0] text-white',
    mineShadow: 'shadow-[#5B4DF0]/25',
    soft: 'bg-indigo-50 dark:bg-indigo-500/15',
    softBorder: 'border-indigo-200/80 dark:border-indigo-500/30',
    text: 'text-indigo-600 dark:text-indigo-400',
    ring: 'focus-visible:ring-indigo-500',
    solid: 'bg-[#5B4DF0]',
    solidHover: 'hover:bg-[#4E3FE3]',
    label: 'text-[#5B4DF0] dark:text-indigo-300',
  },
  amber: {
    mine: 'bg-gradient-to-br from-amber-600 to-amber-700 text-white',
    mineShadow: 'shadow-amber-600/20',
    soft: 'bg-amber-50 dark:bg-amber-500/15',
    softBorder: 'border-amber-200/80 dark:border-amber-500/30',
    text: 'text-amber-600 dark:text-amber-400',
    ring: 'focus-visible:ring-amber-500',
    solid: 'bg-amber-600',
    solidHover: 'hover:bg-amber-700',
    label: 'text-amber-700 dark:text-amber-300',
  },
}

export interface MessageBubbleProps {
  message: ChatMessage
  mine: boolean
  peer: ConversationPeer
  accent: ChatAccent
  /** Both sides allow read receipts → blue double tick on read. */
  readReceipts: boolean
  /** The quoted message when this one is a reply; `undefined` = not loaded. */
  replyTarget?: ChatMessage | null
  myName: string
  onOpenProfile: () => void
  onOpenLightbox: (m: ChatMessage) => void
  onRetry: (m: ChatMessage) => void
  onDiscard: (m: ChatMessage) => void
  /** Long-press / right-click → context menu (reply, copy, delete for everyone). */
  onContextMenu?: (m: ChatMessage, at: { x: number; y: number }) => void
  onJumpTo?: (id: string) => void
}

const LONG_PRESS_MS = 350

export function MessageBubble({
  message: m,
  mine,
  peer,
  accent,
  readReceipts,
  replyTarget,
  myName,
  onOpenProfile,
  onOpenLightbox,
  onRetry,
  onDiscard,
  onContextMenu,
  onJumpTo,
}: MessageBubbleProps) {
  const a = ACCENT[accent]
  const isImage = Boolean(m.attachment_url) && isImageAttachment(m.attachment_name, m.attachment_url)
  const isAudio = Boolean(m.attachment_url) && isAudioAttachment(m.attachment_name, m.attachment_url)
  const mediaUrl = resolveChatMediaUrl(m.attachment_url)
  const downloadUrl = resolveChatMediaUrl(m.attachment_url, { download: true, name: m.attachment_name })
  const [imgFailed, setImgFailed] = useState(false)
  useEffect(() => {
    setImgFailed(false)
  }, [mediaUrl])
  const deleted = isMessageDeleted(m)
  const delivered = isMessageDelivered(m)
  const hasText = Boolean(m.text && m.text.trim().length > 0)
  const pressTimer = useRef<ReturnType<typeof setTimeout> | null>(null)
  const pressed = useRef(false)

  const openMenu = (x: number, y: number) => {
    if (!onContextMenu) return
    onContextMenu(m, { x, y })
  }

  const cancelPress = () => {
    if (pressTimer.current) clearTimeout(pressTimer.current)
    pressTimer.current = null
  }

  // WhatsApp ticks: clock = sending · single = sent · double grey = delivered · double blue = read (if allowed)
  const tick = m.is_pending ? (
    <Clock className="w-3 h-3 text-amber-200" aria-label="Sending" />
  ) : m.is_failed ? (
    <AlertCircle className="w-3 h-3 text-rose-200" aria-label="Failed" />
  ) : delivered ? (
    <CheckCheck className={cn('w-3.5 h-3.5', m.is_read && readReceipts ? 'text-sky-300' : 'text-white/75')} aria-label={m.is_read && readReceipts ? 'Read' : 'Delivered'} />
  ) : (
    <Check className="w-3.5 h-3.5 text-white/75" aria-label="Sent" />
  )

  const meta = (
    <span className={cn('inline-flex items-center gap-1 text-[10px] font-medium shrink-0 self-end', mine ? 'text-white/75' : 'text-slate-400')}>
      <span>{m.edited_at ? 'Edited · ' : ''}{chatTime(m.created_at)}</span>
      {mine && !deleted && tick}
    </span>
  )

  const attachment = m.attachment_url ? (
    isImage ? (
      imgFailed ? (
        <a
          href={downloadUrl}
          target="_blank"
          rel="noopener noreferrer"
          className={cn(
            'flex items-center gap-2 p-2.5 rounded-xl min-w-[180px] max-w-[240px] mb-1 border',
            mine ? 'bg-white/15 border-white/25 text-white' : 'bg-slate-50 dark:bg-white/5 border-slate-200/80 dark:border-slate-700/80 text-slate-700 dark:text-slate-200'
          )}
        >
          <ImageOff className="w-4 h-4 shrink-0 opacity-80" />
          <span className="min-w-0">
            <span className="block text-xs font-bold truncate">{m.attachment_name || 'Image unavailable'}</span>
            <span className={cn('block text-[9.5px]', mine ? 'text-white/75' : 'text-slate-400')}>Preview failed · tap to open</span>
          </span>
        </a>
      ) : (
        <button
          type="button"
          onClick={() => onOpenLightbox(m)}
          className="group relative block rounded-xl overflow-hidden border border-black/10 w-[210px] max-w-full bg-black/5 mb-1 text-left"
          aria-label={m.attachment_name || 'Image attachment'}
        >
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img
            src={mediaUrl}
            alt={m.attachment_name || 'Image'}
            loading="lazy"
            onError={() => setImgFailed(true)}
            className="w-full h-[140px] object-cover group-hover:scale-105 transition-transform"
          />
          <span className="absolute bottom-1.5 right-1.5 inline-flex items-center gap-1 px-1.5 py-0.5 rounded-md bg-black/65 text-white text-[9.5px] font-bold">
            <Eye className="w-3 h-3" /> View Photo
          </span>
        </button>
      )
    ) : isAudio ? (
      <div
        className={cn(
          'rounded-xl p-2 mb-1 border min-w-[220px] max-w-[260px] space-y-1',
          mine ? 'bg-white/15 border-white/25 text-white' : 'bg-slate-50 dark:bg-white/5 border-slate-200/80 dark:border-slate-700/80 text-slate-800 dark:text-slate-200'
        )}
      >
        <p className={cn('text-[10.5px] font-bold truncate', mine ? 'text-white/90' : 'text-slate-600 dark:text-slate-300')}>
          {m.attachment_name || 'Voice note'}
        </p>
        <audio controls preload="none" src={mediaUrl} className="w-full h-8">
          Your browser does not support audio playback.
        </audio>
      </div>
    ) : (
      <div
        className={cn(
          'flex items-center gap-2 p-2 rounded-xl min-w-[180px] max-w-[240px] mb-1 border',
          mine ? 'bg-white/15 border-white/25 text-white' : 'bg-slate-50 dark:bg-white/5 border-slate-200/80 dark:border-slate-700/80 text-slate-800 dark:text-slate-200'
        )}
      >
        <a
          href={mediaUrl}
          target="_blank"
          rel="noopener noreferrer"
          className="flex items-center gap-2 flex-1 min-w-0"
          title="Tap to open file"
        >
          <span className={cn('w-8 h-8 rounded-lg flex items-center justify-center shrink-0', mine ? 'bg-white/20 text-white' : cn(a.soft, a.text))}>
            <FileText className="w-4 h-4" />
          </span>
          <span className="min-w-0">
            <span className="block text-xs font-bold line-clamp-2 break-words">{m.attachment_name || 'Attached Document'}</span>
            <span className={cn('block text-[9.5px]', mine ? 'text-white/75' : 'text-slate-400')}>Tap to open file</span>
          </span>
        </a>
        <a
          href={downloadUrl}
          download={m.attachment_name || 'attachment'}
          target="_blank"
          rel="noopener noreferrer"
          aria-label="Download file"
          className={cn('w-7 h-7 rounded-lg flex items-center justify-center shrink-0', mine ? 'bg-white/20 text-white' : 'bg-slate-100 dark:bg-white/10 text-slate-700 dark:text-slate-200')}
        >
          <Download className="w-3.5 h-3.5" />
        </a>
      </div>
    )
  ) : null

  const quote =
    m.reply_to_id && !deleted ? (
      <button
        type="button"
        onClick={() => replyTarget && onJumpTo?.(replyTarget.id)}
        className={cn(
          'w-full text-left mb-1.5 pl-2.5 pr-2 py-1.5 rounded-lg border-l-[3px] text-[11px] leading-snug',
          mine ? 'bg-white/15 border-white/70 text-white/90' : cn('bg-slate-100 dark:bg-white/5', 'border-current', a.text)
        )}
      >
        <span className="flex items-center gap-1 font-bold text-[10px] mb-0.5">
          <CornerUpLeft className="w-3 h-3" />
          {replyTarget ? (replyTarget.sender_id === m.sender_id ? (mine ? 'You' : peer.name) : mine ? peer.name : myName) : 'Reply'}
        </span>
        <span className={cn('block truncate', mine ? 'text-white/85' : 'text-slate-700 dark:text-slate-300')}>
          {replyTarget
            ? isMessageDeleted(replyTarget)
              ? 'This message was deleted'
              : replyTarget.text || (replyTarget.attachment_name ? `📎 ${replyTarget.attachment_name}` : 'Attachment')
            : 'Original message not loaded'}
        </span>
      </button>
    ) : null

  return (
    <div className={cn('flex items-end gap-1.5', mine ? 'justify-end' : 'justify-start')} data-message-id={m.id}>
      {!mine && (
        <button type="button" onClick={onOpenProfile} className="shrink-0 mb-0.5 cursor-pointer transition-transform active:scale-95" aria-label={`${peer.name} profile`}>
          <UserAvatar avatarUrl={peer.avatarUrl} name={peer.name} role={peer.role} size="xs" animated={false} />
        </button>
      )}

      <div
        role="group"
        onContextMenu={(e) => {
          if (!onContextMenu) return
          e.preventDefault()
          openMenu(e.clientX, e.clientY)
        }}
        onPointerDown={(e) => {
          if (!onContextMenu || e.pointerType === 'mouse') return
          pressed.current = false
          cancelPress()
          const { clientX, clientY } = e
          pressTimer.current = setTimeout(() => {
            pressed.current = true
            if (navigator.vibrate) navigator.vibrate(15)
            openMenu(clientX, clientY)
          }, LONG_PRESS_MS)
        }}
        onPointerUp={cancelPress}
        onPointerCancel={cancelPress}
        onPointerMove={cancelPress}
        onClickCapture={(e) => {
          if (pressed.current) {
            e.stopPropagation()
            e.preventDefault()
            pressed.current = false
          }
        }}
        className={cn(
          'max-w-[85%] sm:max-w-[75%] md:max-w-[620px] rounded-2xl px-3 py-2 space-y-1 transition-all shadow-2xs select-text',
          mine ? cn(a.mine, 'rounded-br-xs shadow-md', a.mineShadow) : 'bg-white dark:bg-slate-800 text-slate-900 dark:text-slate-100 rounded-bl-xs border border-slate-200/80 dark:border-slate-700/80',
          m.is_pending && 'opacity-75'
        )}
      >
        {!mine && (
          <p className={cn('text-[9.5px] font-extrabold tracking-wide', a.label)}>
            {peer.name} • {peer.roleLabel}
          </p>
        )}

        {quote}

        {deleted ? (
          <div className="flex flex-wrap items-end justify-between gap-x-2 gap-y-0.5">
            <span className={cn('inline-flex items-center gap-1.5 text-[13px] italic', mine ? 'text-white/75' : 'text-slate-400')}>
              <Ban className="w-3.5 h-3.5" />
              {mine ? 'You deleted this message' : 'This message was deleted'}
            </span>
            {meta}
          </div>
        ) : hasText ? (
          <>
            {attachment}
            <div className="flex flex-wrap items-end justify-between gap-x-2 gap-y-0.5">
              <p className="text-xs sm:text-[13.5px] leading-relaxed whitespace-pre-wrap break-words">{m.text}</p>
              {meta}
            </div>
          </>
        ) : attachment ? (
          <div className="flex flex-wrap items-end justify-between gap-x-2 gap-y-0.5">
            {attachment}
            {meta}
          </div>
        ) : (
          <div className="flex flex-wrap items-end justify-between gap-x-2 gap-y-0.5">
            <span className={cn('inline-flex items-center gap-1 text-xs italic', mine ? 'text-white/70' : 'text-slate-400')}>
              <Info className="w-3 h-3" /> (Empty message)
            </span>
            {meta}
          </div>
        )}

        {m.is_failed && mine && (
          <div className="mt-1 pt-1.5 border-t border-white/25 flex flex-wrap items-center gap-2 text-[10.5px] font-bold">
            <span className="text-rose-100 font-medium">Failed to send</span>
            <button type="button" onClick={() => onRetry(m)} className="inline-flex items-center gap-1 underline cursor-pointer">
              <RefreshCw className="w-3 h-3" /> Retry
            </button>
            <span className="text-white/50">•</span>
            <button type="button" onClick={() => onDiscard(m)} className="inline-flex items-center gap-1 underline text-white/80 cursor-pointer">
              <Trash2 className="w-3 h-3" /> Discard
            </button>
          </div>
        )}
      </div>
    </div>
  )
}
