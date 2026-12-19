'use client'

/**
 * Doubt thread — port of `lib/screens/shared/doubt_thread_screen.dart` (Flutter).
 * Question card + replies + composer; staff can resolve/reopen and pin the answer as a batch FAQ.
 */

import React, { useCallback, useEffect, useRef, useState } from 'react'
import Link from 'next/link'
import { ArrowLeft, CircleCheck, Download, EllipsisVertical, Eye, ImageOff, Paperclip, Pin, PinOff, RotateCcw, Send, SquarePen, X } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Dialog, DialogContent, DialogHeader, DialogTitle } from '@/components/ui/dialog'
import { Textarea } from '@/components/ui/textarea'
import { PageState } from '@/components/ui/PageState'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { uploadFile } from '@/lib/upload-file'
import { compressChatImage } from '@/lib/compress-image'
import { validateFile } from '@/lib/file-validation'
import { cn } from '@/lib/utils'
import { chatRestriction, doubtStatus, errorMessage, formatDateTime, type BatchFaq, type Doubt, type DoubtReply, type DoubtStatus } from '@/lib/doubts'
import { isAudioAttachment, isImageAttachment, resolveChatMediaUrl } from '@/lib/chat-thread'
import { VoiceNoteButton } from '@/components/chat/VoiceNoteButton'
import { FaqEditorDialog, UnpinFaqDialog, fetchDoubtFaq, type FaqEditorConfig } from './BatchFaq'
import { DoubtStatusBadge } from './DoubtStatusBadge'
import { loadDeskProfile, type DeskProfile, type DoubtRole } from './DoubtsDesk'

type Data = { doubt: Doubt; replies: DoubtReply[]; names: Record<string, string> }
type FaqState = { available: boolean; faq: BatchFaq | null }

export default function DoubtThread({ role, id }: { role: DoubtRole; id: string }) {
  const isStaff = role === 'tutor' || role === 'admin'
  const [profile, setProfile] = useState<DeskProfile | null>(null)
  const [data, setData] = useState<Data | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [faqState, setFaqState] = useState<FaqState | null>(null)
  const [text, setText] = useState('')
  const [file, setFile] = useState<File | null>(null)
  const [sending, setSending] = useState(false)
  const [updating, setUpdating] = useState(false)
  const [menuOpen, setMenuOpen] = useState(false)
  const [editor, setEditor] = useState<FaqEditorConfig | null>(null)
  const [unpinning, setUnpinning] = useState<BatchFaq | null>(null)
  const [lightbox, setLightbox] = useState<{ url: string; name: string | null } | null>(null)
  const [failedImages, setFailedImages] = useState<Record<string, boolean>>({})
  const fileInputRef = useRef<HTMLInputElement>(null)
  const menuRef = useRef<HTMLDivElement>(null)
  const uid = profile?.id ?? null

  useEffect(() => {
    loadDeskProfile().then((p) => {
      setProfile(p)
      if (!p) setLoading(false)
    })
  }, [])

  const fetchData = useCallback(async () => {
    if (!uid) return
    const supabase = createClient()
    const cacheKey = `doubt:${id}`
    try {
      const cached = await readOfflineCache<Data>(cacheKey)
      if (cached) {
        setData(cached)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }
    } catch { /* cache unavailable */ }
    try {
      const [dRes, rRes] = await Promise.all([
        supabase.from('doubts').select('*').eq('id', id).single(),
        supabase.from('doubt_replies').select('*').eq('doubt_id', id).order('created_at', { ascending: true }),
      ])
      if (dRes.error) throw dRes.error
      if (rRes.error) throw rRes.error
      const doubt = dRes.data as Doubt
      const replies = (rRes.data || []) as DoubtReply[]
      // AI rows have no sender; '' is not a valid uuid. Students may not be allowed to read tutor profiles:
      // unknown senders fall back to a role label.
      const ids = [...new Set([doubt.student_id, ...replies.map((r) => r.sender_id ?? '')])].filter((x) => x.length > 0)
      const { data: profs } = await supabase.from('profiles').select('id, full_name').in('id', ids)
      const next: Data = {
        doubt,
        replies,
        names: Object.fromEntries(((profs || []) as { id: string; full_name: string | null }[]).map((p) => [p.id, p.full_name ?? ''])),
      }
      setData(next)
      setError(null)
      writeOfflineCache(cacheKey, next).catch(() => {})
    } catch (e) {
      setError(errorMessage(e, 'Could not load doubt'))
    } finally {
      setLoading(false)
    }
  }, [uid, id])

  useEffect(() => {
    fetchData()
  }, [fetchData])
  useOnlineSync(fetchData)

  // Staff only; `available: false` (table not deployed) or a failed lookup hides every FAQ action.
  useEffect(() => {
    if (!isStaff || !uid) return
    let cancelled = false
    fetchDoubtFaq(id)
      .then((r) => !cancelled && setFaqState(r))
      .catch(() => !cancelled && setFaqState({ available: false, faq: null }))
    return () => {
      cancelled = true
    }
  }, [isStaff, uid, id])

  useEffect(() => {
    if (!menuOpen) return
    const close = (e: MouseEvent) => {
      if (menuRef.current && !menuRef.current.contains(e.target as Node)) setMenuOpen(false)
    }
    window.addEventListener('mousedown', close)
    return () => window.removeEventListener('mousedown', close)
  }, [menuOpen])

  const doubt = data?.doubt ?? null
  const pinned = faqState?.faq ?? null
  const canPin = isStaff && (faqState?.available ?? false)

  const nameOf = (r: { sender_id: string | null; is_ai?: boolean | null } | string): string => {
    const senderId = typeof r === 'string' ? r : r.sender_id ?? ''
    if (typeof r !== 'string' && r.is_ai) return 'AI Tutor'
    if (senderId === uid) return 'You'
    const n = data?.names[senderId]
    if (n && n.length > 0) return n
    return senderId === doubt?.student_id ? 'Student' : 'Tutor'
  }

  const pick = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const f = e.target.files?.[0]
    e.target.value = ''
    if (!f) return
    const prepared = await compressChatImage(f)
    const v = validateFile(prepared, 'chat_attachment')
    if (!v.valid) {
      toast.error(v.error || 'Invalid file')
      return
    }
    setFile(prepared)
  }

  const send = async () => {
    if (!doubt || (text.trim().length === 0 && !file)) return
    const restricted = chatRestriction(profile)
    if (restricted) {
      toast.error(restricted)
      return
    }
    setSending(true)
    try {
      const upload = file ? await uploadFile(file, 'chat_attachment', `doubts/${doubt.student_id}`) : null
      const { data: row, error } = await createClient()
        .from('doubt_replies')
        .insert({
          doubt_id: doubt.id,
          text: text.trim().length === 0 ? null : text.trim(),
          attachment_url: upload?.url ?? null,
          attachment_name: upload?.fileName ?? null,
        })
        .select('*')
        .single()
      if (error) throw error
      const reply = row as DoubtReply
      setData((prev) =>
        prev
          ? {
              ...prev,
              replies: [...prev.replies, reply],
              doubt: isStaff && !prev.doubt.first_response_at ? { ...prev.doubt, first_response_at: reply.created_at } : prev.doubt,
            }
          : prev,
      )
      if (isStaff) {
        const t = text.trim()
        fetch('/api/notifications/send', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            title: 'Your doubt got a reply',
            message: t.length > 0 ? t.slice(0, 200) : 'Your tutor sent an attachment',
            recipients: `student:${doubt.student_id}`,
            type: 'class',
            relatedId: doubt.id,
            link: `/student/doubts/${doubt.id}`,
          }),
        }).catch(() => null)
      }
      setText('')
      setFile(null)
    } catch (e) {
      toast.error(errorMessage(e, 'Could not send reply'))
    } finally {
      setSending(false)
    }
  }

  const setStatus = async (status: DoubtStatus) => {
    if (!doubt || !uid) return
    setUpdating(true)
    const patch =
      status === 'resolved'
        ? { status, resolved_at: new Date().toISOString(), resolved_by: uid }
        : { status, resolved_at: null, resolved_by: null }
    const { error } = await createClient().from('doubts').update(patch).eq('id', doubt.id)
    setUpdating(false)
    if (error) {
      toast.error(errorMessage(error))
      return
    }
    setData((prev) => (prev ? { ...prev, doubt: { ...prev.doubt, ...patch } } : prev))
    toast.success(status === 'resolved' ? 'Marked resolved' : 'Doubt reopened')
  }

  const editFaq = () => {
    if (!doubt || !data) return
    setMenuOpen(false)
    // Prefill with the latest staff explanation so pinning is usually one tap.
    const latest = [...data.replies].reverse().find((r) => r.sender_id !== doubt.student_id && (r.text?.trim().length ?? 0) > 0)
    setEditor({
      batchId: doubt.batch_id,
      doubtId: doubt.id,
      subject: doubt.subject,
      chapter: doubt.chapter,
      question: pinned?.question ?? doubt.question,
      answer: pinned?.answer ?? latest?.text?.trim() ?? '',
      existing: pinned,
      offerResolve: !pinned && doubt.status === 'open',
    })
  }

  const open = (url: string) => {
    try {
      const w = window.open(url, '_blank', 'noopener,noreferrer')
      if (!w) throw new Error('blocked')
    } catch {
      toast.error('Could not open attachment')
    }
  }

  const attachmentButton = (url: string, name: string | null, fallback: string) => {
    const mediaUrl = resolveChatMediaUrl(url)
    const downloadUrl = resolveChatMediaUrl(url, { download: true, name })
    if (isAudioAttachment(name, url)) {
      return (
        <div className="max-w-full min-w-[220px] rounded-xl border border-border/60 bg-background/70 p-2 space-y-1">
          <p className="text-[11px] font-semibold truncate text-foreground">{name ?? 'Voice note'}</p>
          <audio controls preload="none" src={mediaUrl} className="w-full h-8">
            Your browser does not support audio playback.
          </audio>
        </div>
      )
    }
    if (isImageAttachment(name, url)) {
      if (failedImages[mediaUrl]) {
        return (
          <Button type="button" variant="outline" size="sm" onClick={() => open(downloadUrl)} className="max-w-full gap-1.5 rounded-xl">
            <ImageOff className="h-3.5 w-3.5 shrink-0" />
            <span className="truncate">{name ?? fallback}</span>
          </Button>
        )
      }
      return (
        <button
          type="button"
          onClick={() => setLightbox({ url, name })}
          className="group relative block overflow-hidden rounded-xl border border-border/60 bg-muted/40 w-[220px] max-w-full text-left"
          aria-label={name ?? fallback}
        >
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img
            src={mediaUrl}
            alt={name ?? fallback}
            loading="lazy"
            onError={() => setFailedImages((prev) => ({ ...prev, [mediaUrl]: true }))}
            className="h-[150px] w-full object-cover transition-transform group-hover:scale-105"
          />
          <span className="absolute bottom-1.5 right-1.5 inline-flex items-center gap-1 rounded-md bg-black/65 px-1.5 py-0.5 text-[9.5px] font-bold text-white">
            <Eye className="h-3 w-3" /> View Photo
          </span>
        </button>
      )
    }
    return (
      <Button type="button" variant="outline" size="sm" onClick={() => open(mediaUrl)} className="max-w-full gap-1.5 rounded-xl">
        <Paperclip className="h-3.5 w-3.5 shrink-0" />
        <span className="truncate">{name ?? fallback}</span>
      </Button>
    )
  }

  const header = (
    <div className="flex items-center justify-between gap-3">
      <div className="flex min-w-0 items-center gap-2">
        <Button asChild variant="ghost" size="icon-sm" aria-label="Back to Doubt Desk">
          <Link href={`/${role}/doubts`}>
            <ArrowLeft className="h-5 w-5" />
          </Link>
        </Button>
        <h1 className="truncate text-xl font-bold tracking-tight text-foreground">Doubt</h1>
      </div>
      {canPin && doubt && (
        <div ref={menuRef} className="relative">
          <Button
            type="button"
            variant="ghost"
            size="icon-sm"
            onClick={() => setMenuOpen((v) => !v)}
            aria-haspopup="menu"
            aria-expanded={menuOpen}
            aria-label={pinned ? 'Batch FAQ options' : 'Pin as batch FAQ'}
            className={cn(pinned && 'text-amber-600 dark:text-amber-400')}
          >
            {pinned ? <Pin className="h-5 w-5" /> : <EllipsisVertical className="h-5 w-5" />}
          </Button>
          {menuOpen && (
            <div role="menu" className="absolute right-0 z-20 mt-1 w-52 overflow-hidden rounded-xl border border-border bg-card p-1 shadow-xl">
              {!pinned ? (
                <button type="button" role="menuitem" onClick={editFaq} className="flex w-full items-center gap-2 rounded-lg px-3 py-2.5 text-left text-sm text-foreground hover:bg-accent">
                  <Pin className="h-4 w-4" />
                  Pin as batch FAQ
                </button>
              ) : (
                <>
                  <button type="button" role="menuitem" onClick={editFaq} className="flex w-full items-center gap-2 rounded-lg px-3 py-2.5 text-left text-sm text-foreground hover:bg-accent">
                    <SquarePen className="h-4 w-4" />
                    Edit FAQ
                  </button>
                  <button
                    type="button"
                    role="menuitem"
                    onClick={() => {
                      setMenuOpen(false)
                      setUnpinning(pinned)
                    }}
                    className="flex w-full items-center gap-2 rounded-lg px-3 py-2.5 text-left text-sm text-destructive hover:bg-destructive/10"
                  >
                    <PinOff className="h-4 w-4" />
                    Unpin
                  </button>
                </>
              )}
            </div>
          )}
        </div>
      )}
    </div>
  )

  if (loading && !data) {
    return (
      <div className="space-y-4">
        {header}
        <PageState isLoading />
      </div>
    )
  }
  if (error && !data) {
    return (
      <div className="space-y-4">
        {header}
        <PageState isError error={error} onRetry={fetchData} />
      </div>
    )
  }
  if (!doubt || !data) return <div className="space-y-4">{header}</div>

  const st = doubtStatus(doubt)
  const subjectLine = [doubt.subject, doubt.chapter].filter((s) => s && s.length > 0).join(' · ')
  const canSend = !sending && (text.trim().length > 0 || !!file)

  return (
    <div className="mx-auto w-full max-w-3xl space-y-4">
      {header}

      {/* Question */}
      <div className="space-y-2 rounded-2xl border border-border/50 bg-card p-4 shadow-sm">
        <div className="flex items-start justify-between gap-2">
          <div className="flex flex-wrap gap-1.5">
            <DoubtStatusBadge label={st.label} tone={st.tone} />
            {canPin && pinned && <DoubtStatusBadge label="In batch FAQ" tone="info" />}
          </div>
          <span className="shrink-0 text-xs text-muted-foreground">{formatDateTime(doubt.created_at)}</span>
        </div>
        {subjectLine && <p className="text-xs font-bold text-teal-600 dark:text-teal-500">{subjectLine}</p>}
        <p className="whitespace-pre-wrap text-base font-semibold text-foreground">{doubt.question}</p>
        <p className="text-xs text-muted-foreground">Asked by {nameOf(doubt.student_id)}</p>
        {doubt.attachment_url && <div>{attachmentButton(doubt.attachment_url, doubt.attachment_name, 'Open attachment')}</div>}
        <div>
          {doubt.status === 'open' ? (
            <Button type="button" size="sm" onClick={() => setStatus('resolved')} disabled={updating} className="gap-1.5 rounded-xl bg-emerald-600 text-white hover:bg-emerald-600/90">
              <CircleCheck className="h-3.5 w-3.5" />
              {updating ? 'Saving…' : 'Mark as resolved'}
            </Button>
          ) : (
            <Button type="button" size="sm" variant="outline" onClick={() => setStatus('open')} disabled={updating} className="gap-1.5 rounded-xl">
              <RotateCcw className="h-3.5 w-3.5" />
              Reopen
            </Button>
          )}
        </div>
      </div>

      {/* Replies */}
      {data.replies.length === 0 ? (
        <p className="py-4 text-center text-sm text-muted-foreground">
          {isStaff ? 'No replies yet. Explain with text or attach a photo of the worked solution.' : 'Your tutor has been notified. Replies appear here.'}
        </p>
      ) : (
        <div className="space-y-3">
          {data.replies.map((r) => {
            const mine = r.sender_id === uid
            return (
              <div key={r.id} className={cn('flex', mine ? 'justify-end' : 'justify-start')}>
                <div
                  className={cn(
                    'max-w-[88%] space-y-1 rounded-xl border p-4',
                    mine ? 'border-teal-100 bg-teal-50 dark:border-teal-900/60 dark:bg-teal-500/20' : 'border-border/50 bg-card',
                  )}
                >
                  <p className={cn('text-xs font-bold', mine ? 'text-teal-600 dark:text-teal-500' : 'text-foreground')}>{nameOf(r)}</p>
                  {r.text && <p className="whitespace-pre-wrap text-sm text-foreground">{r.text}</p>}
                  {r.attachment_url && <div>{attachmentButton(r.attachment_url, r.attachment_name, 'Attachment')}</div>}
                  <p className="text-xs text-muted-foreground">{formatDateTime(r.created_at)}</p>
                </div>
              </div>
            )
          })}
        </div>
      )}

      {/* Composer */}
      <div className="space-y-2 rounded-2xl border border-border/50 bg-card p-4 shadow-sm">
        <Textarea
          value={text}
          onChange={(e) => setText(e.target.value)}
          placeholder={isStaff ? 'Write the explanation…' : 'Add a follow-up…'}
          rows={2}
          className="min-h-[72px]"
          disabled={sending}
          aria-label={isStaff ? 'Write the explanation' : 'Add a follow-up'}
        />
        <input ref={fileInputRef} type="file" accept=".pdf,.jpg,.jpeg,.png,.webp,.webm,.m4a,.ogg,.mp3,.wav,image/jpeg,image/png,image/webp,application/pdf,audio/*" className="hidden" onChange={pick} />
        {file && (
          <div className="flex items-center gap-2 rounded-lg border border-border p-1.5">
            <p className="min-w-0 flex-1 truncate text-xs text-foreground">{file.name}</p>
            <Button type="button" variant="ghost" size="icon-xs" onClick={() => setFile(null)} aria-label="Remove attachment" disabled={sending}>
              <X className="h-4 w-4" />
            </Button>
          </div>
        )}
        <div className="flex items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <Button type="button" variant="outline" size="sm" onClick={() => fileInputRef.current?.click()} disabled={sending} className="gap-1.5 rounded-xl">
              <Paperclip className="h-3.5 w-3.5" />
              Attach
            </Button>
            <VoiceNoteButton
              compact={false}
              disabled={sending}
              onRecorded={(recorded) => {
                const v = validateFile(recorded, 'chat_attachment')
                if (!v.valid) {
                  toast.error(v.error || 'Voice note could not be attached')
                  return
                }
                setFile(recorded)
              }}
            />
          </div>
          <Button type="button" size="sm" onClick={send} disabled={!canSend} className="gap-1.5 rounded-xl bg-teal-600 text-white hover:bg-teal-600/90 dark:bg-teal-500">
            <Send className="h-3.5 w-3.5" />
            {sending ? 'Sending…' : 'Send'}
          </Button>
        </div>
      </div>

      <Dialog open={Boolean(lightbox)} onOpenChange={(o) => !o && setLightbox(null)}>
        <DialogContent className="max-w-2xl p-4 rounded-3xl">
          <DialogHeader className="pb-2">
            <DialogTitle className="text-sm font-bold truncate">{lightbox?.name || 'Attachment Preview'}</DialogTitle>
          </DialogHeader>
          {lightbox && (
            <div className="space-y-3">
              <div className="rounded-2xl overflow-hidden bg-black/5 flex items-center justify-center max-h-[70vh]">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img
                  src={resolveChatMediaUrl(lightbox.url)}
                  alt={lightbox.name || 'Attachment'}
                  className="max-h-[65vh] w-auto object-contain rounded-xl"
                />
              </div>
              <div className="flex justify-end">
                <Button variant="outline" size="sm" asChild className="rounded-xl gap-1.5 text-xs">
                  <a
                    href={resolveChatMediaUrl(lightbox.url, { download: true, name: lightbox.name })}
                    target="_blank"
                    rel="noopener noreferrer"
                    download={lightbox.name || 'attachment'}
                  >
                    <Download className="h-4 w-4" /> Download Original
                  </a>
                </Button>
              </div>
            </div>
          )}
        </DialogContent>
      </Dialog>

      {canPin && (
        <>
          <FaqEditorDialog
            config={editor}
            onOpenChange={(o) => !o && setEditor(null)}
            onSaved={async ({ faq, resolve }) => {
              setFaqState({ available: true, faq })
              if (resolve) await setStatus('resolved')
            }}
          />
          <UnpinFaqDialog
            faq={unpinning}
            onOpenChange={(o) => !o && setUnpinning(null)}
            onRemove={() => setFaqState({ available: true, faq: null })}
            onRestore={(f) => setFaqState({ available: true, faq: f })}
          />
        </>
      )}
    </div>
  )
}
