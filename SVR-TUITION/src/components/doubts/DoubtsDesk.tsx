'use client'

/**
 * Doubt Desk queue — port of `lib/screens/shared/doubts_screen.dart` (Flutter).
 * One queue for every role: RLS decides the rows (student = own, tutor = their batches, admin = all).
 */

import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import Link from 'next/link'
import { Camera, ChevronRight, Clock, MessageCircleQuestionMark, Plus, X } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Textarea } from '@/components/ui/textarea'
import { Label } from '@/components/ui/label'
import { SelectField } from '@/components/ui/select-field'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { PageState } from '@/components/ui/PageState'
import { Skeleton } from '@/components/ui/skeleton'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { uploadFile } from '@/lib/upload-file'
import { compressChatImage } from '@/lib/compress-image'
import { validateFile } from '@/lib/file-validation'
import { cn } from '@/lib/utils'
import {
  LIST_PAGE_SIZE,
  SLA_HOURS,
  chatRestriction,
  doubtStats,
  doubtStatus,
  errorMessage,
  formatAvgHours,
  formatRelativeTime,
  type BatchFaq,
  type Doubt,
} from '@/lib/doubts'
import { BatchFaqSection, FaqSuggestions, useBatchFaqs, useFaqMatches } from './BatchFaq'
import { DoubtStatusBadge } from './DoubtStatusBadge'

export type DoubtRole = 'student' | 'tutor' | 'admin' | 'parent'
type Filter = 'open' | 'resolved' | 'all'
type BatchLite = { id: string; name: string; subject: string }
type Data = { doubts: Doubt[]; names: Record<string, string>; batches: Record<string, string>; myBatches: BatchLite[] }

export interface DeskProfile {
  id: string
  role: string
  full_name: string | null
  email: string
  is_suspended?: boolean | null
  is_payment_locked?: boolean | null
}

/** Current user + the profile columns the Doubt Desk needs (chat restriction, name). Falls back to the last known id offline. */
export async function loadDeskProfile(): Promise<DeskProfile | null> {
  const supabase = createClient()
  let userId: string | null = null
  try {
    const { data: { user } } = await supabase.auth.getUser()
    userId = user?.id ?? null
    if (userId && typeof localStorage !== 'undefined') localStorage.setItem('svr:last-user-id', userId)
  } catch { /* offline */ }
  if (!userId && typeof localStorage !== 'undefined') userId = localStorage.getItem('svr:last-user-id')
  if (!userId) return null
  const { data } = await supabase.from('profiles').select('id, role, full_name, email, is_suspended, is_payment_locked').eq('id', userId).maybeSingle()
  return (data as DeskProfile | null) ?? { id: userId, role: '', full_name: null, email: '' }
}

export default function DoubtsDesk({ role }: { role: DoubtRole }) {
  const isStudent = role === 'student'
  const canManageFaq = role === 'tutor' || role === 'admin'
  const [profile, setProfile] = useState<DeskProfile | null>(null)
  const [data, setData] = useState<Data | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [filter, setFilter] = useState<Filter>(isStudent ? 'all' : 'open')
  const [visibleCount, setVisibleCount] = useState(LIST_PAGE_SIZE)
  const [asking, setAsking] = useState(false)
  const uid = profile?.id ?? null
  const faqState = useBatchFaqs(uid)

  useEffect(() => {
    loadDeskProfile().then((p) => {
      setProfile(p)
      if (!p) setLoading(false)
    })
  }, [])

  const fetchData = useCallback(async () => {
    if (!uid) return
    const supabase = createClient()
    const cacheKey = `doubts:${uid}`
    try {
      const cached = await readOfflineCache<Data>(cacheKey)
      if (cached) {
        setData(cached)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }
    } catch { /* cache unavailable */ }
    try {
      const { data: doubtRows, error: dErr } = await supabase.from('doubts').select('*').order('created_at', { ascending: false }).limit(200)
      if (dErr) throw dErr
      const rows = (doubtRows || []) as Doubt[]
      const studentIds = [...new Set(rows.map((d) => d.student_id))]
      let myBatches: BatchLite[] = []
      if (isStudent) {
        const { data: enr } = await supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true)
        const ids = ((enr || []) as { batch_id: string }[]).map((e) => e.batch_id)
        if (ids.length) {
          const { data: b } = await supabase.from('batches').select('id, name, subject').in('id', ids)
          myBatches = ((b || []) as Partial<BatchLite>[]).map((x) => ({ id: String(x.id ?? ''), name: String(x.name ?? ''), subject: String(x.subject ?? '') }))
        }
      }
      const batchIds = [...new Set([...rows.map((d) => d.batch_id), ...myBatches.map((b) => b.id)])]
      type ProfLite = { id: string; full_name: string | null; email: string | null }
      type BatchName = { id: string; name: string | null }
      const [profRes, batchRes] = await Promise.all([
        !isStudent && studentIds.length ? supabase.from('profiles').select('id, full_name, email').in('id', studentIds) : Promise.resolve({ data: [] as ProfLite[] }),
        batchIds.length ? supabase.from('batches').select('id, name').in('id', batchIds) : Promise.resolve({ data: [] as BatchName[] }),
      ])
      const profs = (profRes.data || []) as ProfLite[]
      const batches = (batchRes.data || []) as BatchName[]
      const next: Data = {
        doubts: rows,
        names: Object.fromEntries(profs.map((p) => [p.id, p.full_name && p.full_name.length > 0 ? p.full_name : p.email ?? ''])),
        batches: Object.fromEntries(batches.map((b) => [b.id, b.name ?? ''])),
        myBatches,
      }
      setData(next)
      setError(null)
      writeOfflineCache(cacheKey, next).catch(() => {})
    } catch (e) {
      setError(errorMessage(e, 'Could not load doubts'))
    } finally {
      setLoading(false)
    }
  }, [uid, isStudent])

  useEffect(() => {
    fetchData()
  }, [fetchData])

  useOnlineSync(() => {
    fetchData()
    faqState.refetch()
  })

  const doubts = useMemo(() => data?.doubts ?? [], [data])
  const shown = useMemo(() => doubts.filter((d) => filter === 'all' || d.status === filter), [doubts, filter])
  useEffect(() => setVisibleCount(LIST_PAGE_SIZE), [shown])
  const stats = useMemo(() => doubtStats(doubts), [doubts])
  const visible = shown.slice(0, visibleCount)
  const remaining = Math.max(0, shown.length - visibleCount)

  const openAsk = () => {
    const first = data?.myBatches[0]
    if (!first) {
      toast.error('You are not enrolled in any batch yet')
      return
    }
    setAsking(true)
  }

  const segments: { value: Filter; label: string; count?: number }[] = [
    { value: 'open', label: 'Open', count: stats.open },
    { value: 'resolved', label: 'Resolved', count: stats.resolved },
    { value: 'all', label: 'All' },
  ]

  return (
    <div className="space-y-4">
      {/* Hero */}
      <section className="rounded-3xl border border-teal-100 bg-teal-50 p-6 dark:border-border/60 dark:bg-card">
        <div className="flex items-start justify-between gap-3">
          <div className="min-w-0">
            <h1 className="text-2xl font-bold tracking-tight text-foreground">Doubt Desk</h1>
            <p className="mt-1 text-sm text-muted-foreground">
              {isStudent ? 'Ask a subject doubt with a photo of the problem. Your tutor replies here.' : `Unanswered doubts older than ${SLA_HOURS}h are highlighted. Resolve to archive.`}
            </p>
          </div>
          {isStudent && (
            <Button type="button" size="sm" onClick={openAsk} className="shrink-0 gap-1.5 rounded-xl bg-teal-600 text-white hover:bg-teal-600/90 dark:bg-teal-500">
              <Plus className="h-4 w-4" />
              Ask
            </Button>
          )}
        </div>
        {!isStudent && data && (
          <div className="mt-4 grid grid-cols-4 gap-2">
            <Stat value={String(stats.open)} label="Open" className="text-teal-600 dark:text-teal-500" />
            <Stat value={String(stats.breached)} label={`Over ${SLA_HOURS}h`} className={stats.breached > 0 ? 'text-rose-600' : undefined} />
            <Stat value={String(stats.resolved)} label="Resolved" />
            <Stat value={formatAvgHours(stats.avgHours)} label="Avg reply" />
          </div>
        )}
      </section>

      {/* Only when FAQs exist: the section renders nothing otherwise. */}
      <BatchFaqSection state={faqState} canManage={canManageFaq} batchNames={data?.batches ?? {}} />

      {/* Filter */}
      <div role="tablist" aria-label="Filter doubts" className="grid grid-cols-3 gap-1 rounded-xl border border-border/60 bg-muted/60 p-1">
        {segments.map((s) => (
          <button
            key={s.value}
            type="button"
            role="tab"
            aria-selected={filter === s.value}
            onClick={() => setFilter(s.value)}
            className={cn(
              'flex min-h-10 items-center justify-center gap-1.5 rounded-lg px-2 text-sm font-semibold transition-colors',
              filter === s.value ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground',
            )}
          >
            {s.label}
            {typeof s.count === 'number' && <span className="rounded-full bg-muted px-1.5 text-xs tabular-nums text-muted-foreground">{s.count}</span>}
          </button>
        ))}
      </div>

      {/* Body */}
      {loading && !data ? (
        <div className="space-y-2 rounded-2xl border border-border/50 bg-card p-4">
          {Array.from({ length: 4 }).map((_, i) => (
            <Skeleton key={i} className="h-20 w-full rounded-xl" />
          ))}
        </div>
      ) : error && !data ? (
        <PageState isError error={error} onRetry={fetchData} />
      ) : shown.length === 0 ? (
        <div className="flex flex-col items-center justify-center rounded-2xl border border-border/50 bg-card px-6 py-12 text-center">
          <MessageCircleQuestionMark className="mb-3 h-7 w-7 text-muted-foreground" />
          <h3 className="text-base font-bold text-foreground">{filter === 'open' ? 'No open doubts' : 'Nothing here yet'}</h3>
          <p className="mt-1 max-w-sm text-sm text-muted-foreground">{isStudent ? 'Stuck on a problem? Tap Ask and attach a photo.' : 'Student doubts from your batches appear here.'}</p>
        </div>
      ) : (
        <div className="space-y-2 rounded-2xl border border-border/50 bg-card p-4 shadow-sm">
          {visible.map((d) => {
            const st = doubtStatus(d)
            const who = !isStudent ? ` · ${data?.names[d.student_id] || 'Student'}` : ''
            const batch = data?.batches[d.batch_id] ? ` · ${data.batches[d.batch_id]}` : ''
            return (
              <Link
                key={d.id}
                href={`/${role}/doubts/${d.id}`}
                className="flex items-center gap-3 rounded-xl border border-border bg-background/60 p-4 transition-colors hover:border-primary/40 hover:bg-accent/40"
              >
                <div className="min-w-0 flex-1 space-y-1">
                  <div className="flex flex-wrap items-center gap-1.5">
                    <DoubtStatusBadge label={st.label} tone={st.tone} />
                    {d.subject && (
                      <span className="truncate text-xs font-bold text-teal-600 dark:text-teal-500">
                        {d.subject}
                        {d.chapter ? ` · ${d.chapter}` : ''}
                      </span>
                    )}
                  </div>
                  <p className="line-clamp-2 text-sm font-medium text-foreground">{d.question}</p>
                  <div className="flex items-center gap-1.5 text-xs text-muted-foreground">
                    <Clock className="h-3 w-3 shrink-0" />
                    <span className="truncate">
                      {formatRelativeTime(d.created_at)}
                      {who}
                      {batch}
                    </span>
                  </div>
                </div>
                <ChevronRight className="h-4 w-4 shrink-0 text-muted-foreground" />
              </Link>
            )
          })}
          {remaining > 0 && (
            <Button type="button" variant="outline" size="sm" onClick={() => setVisibleCount((c) => c + LIST_PAGE_SIZE)} className="w-full rounded-xl">
              Show {Math.min(remaining, LIST_PAGE_SIZE)} more ({remaining} left)
            </Button>
          )}
        </div>
      )}

      {isStudent && profile && data && data.myBatches.length > 0 && (
        <AskDoubtDialog open={asking} onOpenChange={setAsking} profile={profile} myBatches={data.myBatches} faqs={faqState.data ?? []} onSent={fetchData} />
      )}
    </div>
  )
}

function Stat({ value, label, className }: { value: string; label: string; className?: string }) {
  return (
    <div className="flex min-w-0 flex-col items-center text-center">
      <span className={cn('text-xl font-bold tabular-nums text-foreground', className)}>{value}</span>
      <span className="text-xs text-muted-foreground">{label}</span>
    </div>
  )
}

// ---------------------------------------------------------------------------------------------------------
// "Ask a Doubt" sheet
// ---------------------------------------------------------------------------------------------------------

interface AskDoubtDialogProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  profile: DeskProfile
  myBatches: BatchLite[]
  faqs: BatchFaq[]
  onSent: () => Promise<void> | void
}

function AskDoubtDialog({ open, onOpenChange, profile, myBatches, faqs, onSent }: AskDoubtDialogProps) {
  const first = myBatches[0]
  const [batchId, setBatchId] = useState(first.id)
  const [subject, setSubject] = useState(first.subject)
  const [chapter, setChapter] = useState('')
  const [question, setQuestion] = useState('')
  const [file, setFile] = useState<File | null>(null)
  const [preview, setPreview] = useState<string | null>(null)
  const [saving, setSaving] = useState(false)
  const fileInputRef = useRef<HTMLInputElement>(null)
  const batchFaqs = useMemo(() => faqs.filter((f) => f.batch_id === batchId), [faqs, batchId])
  const faqMatches = useFaqMatches(question, batchFaqs)

  // RN kept the form state on the screen; reset it each time the sheet opens so a sent doubt does not linger.
  useEffect(() => {
    if (open) {
      setBatchId(first.id)
      setSubject(first.subject || '')
      setChapter('')
      setQuestion('')
      setFile(null)
      setSaving(false)
    }
  }, [open, first.id])

  useEffect(() => {
    if (!file || !file.type.startsWith('image/')) {
      setPreview(null)
      return
    }
    const url = URL.createObjectURL(file)
    setPreview(url)
    return () => URL.revokeObjectURL(url)
  }, [file])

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

  const submit = async () => {
    if (!batchId) {
      toast.error('Choose the batch this doubt is for')
      return
    }
    if (question.trim().length < 5) {
      toast.error('Describe your doubt in a few words')
      return
    }
    const restricted = chatRestriction(profile)
    if (restricted) {
      toast.error(restricted)
      return
    }
    setSaving(true)
    try {
      const upload = file ? await uploadFile(file, 'chat_attachment', `doubts/${profile.id}`) : null
      const { error } = await createClient().from('doubts').insert({
        student_id: profile.id,
        batch_id: batchId,
        subject: subject.trim() || null,
        chapter: chapter.trim() || null,
        question: question.trim(),
        attachment_url: upload?.url ?? null,
        attachment_name: upload?.fileName ?? null,
      })
      if (error) throw error
      toast.success('Doubt sent to your tutor')
      onOpenChange(false)
      await onSent()
    } catch (e) {
      toast.error(errorMessage(e, 'Could not send doubt'))
    } finally {
      setSaving(false)
    }
  }

  return (
    // RN `onClose={() => !saving && setAsking(false)}`: the sheet cannot be dismissed mid-upload.
    <DialogBase open={open} onOpenChange={(o) => !saving && onOpenChange(o)} title="Ask a Doubt" description="Your tutor gets notified instantly" size="lg">
      <div className="space-y-4">
        {myBatches.length > 1 && (
          <div className="space-y-2">
            <Label htmlFor="doubt-batch" className="after:content-['_*'] after:text-destructive">Batch</Label>
            <SelectField
              id="doubt-batch"
              value={batchId}
              disabled={saving}
              onChange={(e) => {
                const v = e.target.value
                setBatchId(v)
                const s = myBatches.find((b) => b.id === v)?.subject
                if (s) setSubject(s)
              }}
            >
              {myBatches.map((b) => (
                <option key={b.id} value={b.id}>
                  {b.name} - {b.subject}
                </option>
              ))}
            </SelectField>
          </div>
        )}
        <div className="space-y-2">
          <Label htmlFor="doubt-subject">Subject</Label>
          <Input id="doubt-subject" value={subject} onChange={(e) => setSubject(e.target.value)} placeholder="e.g. Maths" disabled={saving} />
        </div>
        <div className="space-y-2">
          <Label htmlFor="doubt-chapter">Chapter / Topic</Label>
          <Input id="doubt-chapter" value={chapter} onChange={(e) => setChapter(e.target.value)} placeholder="e.g. Quadratic Equations" disabled={saving} />
        </div>
        <div className="space-y-2">
          <Label htmlFor="doubt-question" className="after:content-['_*'] after:text-destructive">Your doubt</Label>
          <Textarea id="doubt-question" value={question} onChange={(e) => setQuestion(e.target.value)} placeholder="What exactly is confusing? Mention the question number." disabled={saving} />
        </div>
        {faqMatches.length > 0 && <FaqSuggestions matches={faqMatches} />}
        <input ref={fileInputRef} type="file" accept=".pdf,.jpg,.jpeg,.png,.webp,image/jpeg,image/png,image/webp,application/pdf" className="hidden" onChange={pick} />
        {file ? (
          <div className="flex items-center gap-3 rounded-xl border border-border p-2">
            {preview && (
              // eslint-disable-next-line @next/next/no-img-element
              <img src={preview} alt="" className="h-14 w-14 shrink-0 rounded-lg object-cover" />
            )}
            <p className="line-clamp-2 min-w-0 flex-1 text-xs text-foreground">{file.name}</p>
            <Button type="button" variant="ghost" size="icon-sm" onClick={() => setFile(null)} aria-label="Remove attachment" disabled={saving}>
              <X className="h-4 w-4" />
            </Button>
          </div>
        ) : (
          <Button type="button" variant="outline" onClick={() => fileInputRef.current?.click()} className="w-full gap-2 rounded-xl" disabled={saving}>
            <Camera className="h-4 w-4" />
            Attach photo of the problem
          </Button>
        )}
      </div>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={saving} className="rounded-xl sm:flex-1">
          Cancel
        </Button>
        <Button type="button" onClick={submit} disabled={saving} className="rounded-xl sm:flex-1">
          {saving ? 'Sending…' : 'Send Doubt'}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}
