'use client'

/**
 * Batch FAQ — port of `lib/components/doubts/batch_faq.dart` (Flutter).
 * Curated rows of `doubt_faqs` (migration 20261003_doubt_faqs.sql): question + answer only, never the asker.
 * The table may not be deployed yet: every read maps a missing-schema error to "no FAQs" so the feature hides.
 */

import React, { useCallback, useEffect, useMemo, useState } from 'react'
import { ChevronDown, ChevronUp, Lightbulb, Pin, PinOff, Search, SquarePen } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Textarea } from '@/components/ui/textarea'
import { Label } from '@/components/ui/label'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { cn } from '@/lib/utils'
import { FAQ_COLS, errorMessage, faqTopic, isMissingSchema, matchFaqs, type BatchFaq } from '@/lib/doubts'

// ---------------------------------------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------------------------------------

export interface BatchFaqState {
  data: BatchFaq[] | null
  loading: boolean
  error: string | null
  refetch: () => Promise<void>
  setData: (fn: (prev: BatchFaq[]) => BatchFaq[]) => void
}

/** Every FAQ the viewer may read (RLS scopes to their batches). Missing table → empty, so callers just hide. */
export function useBatchFaqs(uid: string | null): BatchFaqState {
  const [data, setDataState] = useState<BatchFaq[] | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)

  const refetch = useCallback(async () => {
    if (!uid) return
    const cacheKey = `doubt-faqs:v1:${uid}`
    try {
      const cached = await readOfflineCache<BatchFaq[]>(cacheKey)
      if (cached) setDataState(cached)
    } catch { /* cache unavailable */ }
    if (typeof navigator !== 'undefined' && !navigator.onLine) {
      setLoading(false)
      return
    }
    try {
      const { data: rows, error: e } = await createClient().from('doubt_faqs').select(FAQ_COLS).order('created_at', { ascending: false }).limit(50)
      if (e) {
        if (isMissingSchema(e)) {
          setDataState([])
          setError(null)
          return
        }
        throw e
      }
      const list = (rows || []) as BatchFaq[]
      setDataState(list)
      setError(null)
      writeOfflineCache(cacheKey, list).catch(() => {})
    } catch (e) {
      setError(errorMessage(e, 'Could not load batch FAQ'))
    } finally {
      setLoading(false)
    }
  }, [uid])

  useEffect(() => {
    setLoading(true)
    refetch()
  }, [refetch])

  const setData = useCallback((fn: (prev: BatchFaq[]) => BatchFaq[]) => setDataState((prev) => fn(prev ?? [])), [])
  return { data, loading, error, refetch, setData }
}

/** The FAQ pinned from one doubt. `available: false` when the table is not deployed. */
export async function fetchDoubtFaq(doubtId: string): Promise<{ available: boolean; faq: BatchFaq | null }> {
  const { data, error } = await createClient().from('doubt_faqs').select(FAQ_COLS).eq('doubt_id', doubtId).limit(1).maybeSingle()
  if (error) {
    if (isMissingSchema(error)) return { available: false, faq: null }
    throw error
  }
  return { available: true, faq: (data as BatchFaq | null) ?? null }
}

/** Debounced FAQ matches for the student's draft question (empty until typing pauses). */
export function useFaqMatches(query: string, faqs: BatchFaq[]): BatchFaq[] {
  const [debounced, setDebounced] = useState(query)
  useEffect(() => {
    const t = setTimeout(() => setDebounced(query), 350)
    return () => clearTimeout(t)
  }, [query])
  return useMemo(() => (faqs.length === 0 ? [] : matchFaqs(debounced, faqs)), [debounced, faqs])
}

// ---------------------------------------------------------------------------------------------------------
// Unpin (confirm, optimistic remove, rollback)
// ---------------------------------------------------------------------------------------------------------

interface UnpinFaqDialogProps {
  faq: BatchFaq | null
  onOpenChange: (open: boolean) => void
  onRemove: (faq: BatchFaq) => void
  onRestore: (faq: BatchFaq) => void
}

/** "Unpin FAQ?" confirmation. Removes optimistically, restores on failure. */
export function UnpinFaqDialog({ faq, onOpenChange, onRemove, onRestore }: UnpinFaqDialogProps) {
  const [busy, setBusy] = useState(false)

  const confirm = async () => {
    if (!faq) return
    const target = faq
    setBusy(true)
    onOpenChange(false)
    onRemove(target)
    try {
      const { error } = await createClient().from('doubt_faqs').delete().eq('id', target.id)
      if (error) throw error
      toast.success('Removed from batch FAQ')
    } catch (e) {
      onRestore(target)
      toast.error(errorMessage(e, 'Could not unpin'))
    } finally {
      setBusy(false)
    }
  }

  return (
    <DialogBase open={!!faq} onOpenChange={(o) => !busy && onOpenChange(o)} title="Unpin FAQ?" description="Students in this batch will no longer see this answer." size="sm">
      <DialogFooter>
        <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={busy} className="rounded-xl">
          Cancel
        </Button>
        <Button type="button" variant="destructive" onClick={confirm} disabled={busy} className="rounded-xl">
          Unpin
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}

// ---------------------------------------------------------------------------------------------------------
// Editor (pin = insert, edit = update)
// ---------------------------------------------------------------------------------------------------------

export interface FaqEditorConfig {
  batchId: string
  doubtId?: string | null
  subject?: string | null
  chapter?: string | null
  question: string
  answer: string
  existing?: BatchFaq | null
  offerResolve?: boolean
}

interface FaqEditorDialogProps {
  config: FaqEditorConfig | null
  onOpenChange: (open: boolean) => void
  /** Saved row, plus whether to resolve the source doubt. */
  onSaved: (result: { faq: BatchFaq; resolve: boolean }) => void
}

export function FaqEditorDialog({ config, onOpenChange, onSaved }: FaqEditorDialogProps) {
  const [q, setQ] = useState('')
  const [a, setA] = useState('')
  const [resolve, setResolve] = useState(false)
  const [saving, setSaving] = useState(false)
  const existing = config?.existing ?? null
  const offerResolve = config?.offerResolve ?? false

  useEffect(() => {
    if (config) {
      setQ(config.question)
      setA(config.answer)
      setResolve(config.offerResolve ?? false)
      setSaving(false)
    }
  }, [config])

  const save = async () => {
    if (!config) return
    if (q.trim().length < 5 || a.trim().length === 0) {
      toast.error('Add both the question and the answer')
      return
    }
    setSaving(true)
    try {
      const supabase = createClient()
      const patch = { question: q.trim(), answer: a.trim() }
      const res = existing
        ? await supabase.from('doubt_faqs').update(patch).eq('id', existing.id).select(FAQ_COLS).single()
        : await supabase
            .from('doubt_faqs')
            .insert({ ...patch, batch_id: config.batchId, doubt_id: config.doubtId ?? null, subject: config.subject ?? null, chapter: config.chapter ?? null })
            .select(FAQ_COLS)
            .single()
      if (res.error) throw res.error
      toast.success(existing ? 'FAQ updated' : 'Pinned to batch FAQ')
      onOpenChange(false)
      onSaved({ faq: res.data as BatchFaq, resolve: offerResolve && resolve })
    } catch (e) {
      const code = e && typeof e === 'object' && 'code' in e ? String((e as { code: unknown }).code) : ''
      toast.error(code === '23505' ? 'This doubt is already pinned. Pull to refresh.' : errorMessage(e, 'Could not save FAQ'))
      setSaving(false)
    }
  }

  return (
    <DialogBase open={!!config} onOpenChange={(o) => !saving && onOpenChange(o)} title={existing ? 'Edit FAQ' : 'Pin as batch FAQ'} description="Everyone in this batch can read it" size="lg">
      <div className="space-y-4">
        <div className="space-y-2">
          <Label htmlFor="faq-question" className="after:content-['_*'] after:text-destructive">Question</Label>
          <Textarea id="faq-question" value={q} onChange={(e) => setQ(e.target.value)} rows={2} className="min-h-[72px]" disabled={saving} />
          <p className="text-xs text-muted-foreground">Remove names or personal details: the whole batch sees this.</p>
        </div>
        <div className="space-y-2">
          <Label htmlFor="faq-answer" className="after:content-['_*'] after:text-destructive">Answer</Label>
          <Textarea id="faq-answer" value={a} onChange={(e) => setA(e.target.value)} rows={4} placeholder="The explanation students should read" disabled={saving} />
        </div>
        {offerResolve && (
          <label className="flex min-h-11 cursor-pointer items-center gap-3 text-sm font-medium text-foreground">
            <input type="checkbox" checked={resolve} onChange={(e) => setResolve(e.target.checked)} className="h-4 w-4 rounded border-border accent-primary" disabled={saving} />
            Also mark this doubt resolved
          </label>
        )}
      </div>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={saving} className="rounded-xl">
          Cancel
        </Button>
        <Button type="button" onClick={save} disabled={saving} className="rounded-xl gap-1.5">
          <Pin className="h-4 w-4" />
          {saving ? 'Saving…' : existing ? 'Save' : 'Pin FAQ'}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}

// ---------------------------------------------------------------------------------------------------------
// Tile + collapsible section
// ---------------------------------------------------------------------------------------------------------

interface FaqTileProps {
  faq: BatchFaq
  batchName?: string
  onEdit?: () => void
  onUnpin?: () => void
}

/** One FAQ: question always visible, tap to reveal the answer. Expansion is row-local. */
export function FaqTile({ faq, batchName, onEdit, onUnpin }: FaqTileProps) {
  const [expanded, setExpanded] = useState(false)
  const meta = [faqTopic(faq), batchName ?? ''].filter((s) => s.length > 0).join(' · ')

  return (
    <div className="rounded-xl border border-border bg-background/60">
      <button
        type="button"
        onClick={() => setExpanded((v) => !v)}
        aria-expanded={expanded}
        aria-label={`${expanded ? 'Hide' : 'Show'} answer: ${faq.question}`}
        className="flex w-full items-start gap-3 p-4 text-left"
      >
        <div className="min-w-0 flex-1 space-y-1">
          {meta && <p className="truncate text-xs font-bold text-teal-600 dark:text-teal-500">{meta}</p>}
          <p className={cn('text-sm font-medium text-foreground', !expanded && 'line-clamp-2')}>{faq.question}</p>
        </div>
        {expanded ? <ChevronUp className="mt-0.5 h-4 w-4 shrink-0 text-muted-foreground" /> : <ChevronDown className="mt-0.5 h-4 w-4 shrink-0 text-muted-foreground" />}
      </button>
      {expanded && (
        <div className="space-y-3 px-4 pb-4">
          <p className="whitespace-pre-wrap text-sm leading-relaxed text-foreground">{faq.answer}</p>
          {(onEdit || onUnpin) && (
            <div className="flex gap-2">
              {onEdit && (
                <Button type="button" variant="outline" size="sm" onClick={onEdit} className="flex-1 rounded-xl gap-1.5">
                  <SquarePen className="h-4 w-4" />
                  Edit
                </Button>
              )}
              {onUnpin && (
                <Button type="button" variant="outline" size="sm" onClick={onUnpin} className="flex-1 rounded-xl gap-1.5">
                  <PinOff className="h-4 w-4" />
                  Unpin
                </Button>
              )}
            </div>
          )}
        </div>
      )}
    </div>
  )
}

interface BatchFaqSectionProps {
  state: BatchFaqState
  canManage: boolean
  batchNames?: Record<string, string>
}

/**
 * Collapsible "Batch FAQ" card at the top of the Doubt Desk. Renders nothing until there is at least one FAQ
 * (also covers the migration not being applied). [canManage] adds Edit / Unpin per row (tutor, admin).
 */
export function BatchFaqSection({ state, canManage, batchNames = {} }: BatchFaqSectionProps) {
  const [open, setOpen] = useState(false)
  const [query, setQuery] = useState('')
  const [visibleCount, setVisibleCount] = useState(10)
  const [editing, setEditing] = useState<FaqEditorConfig | null>(null)
  const [unpinning, setUnpinning] = useState<BatchFaq | null>(null)
  const [restoreTo, setRestoreTo] = useState<BatchFaq[]>([])
  const faqs = useMemo(() => state.data ?? [], [state.data])
  const shown = useMemo(() => {
    const t = query.trim().toLowerCase()
    if (!t) return faqs
    return faqs.filter((f) => `${f.question} ${f.answer} ${faqTopic(f)}`.toLowerCase().includes(t))
  }, [faqs, query])
  useEffect(() => setVisibleCount(10), [shown])
  if (faqs.length === 0) return null
  const visible = shown.slice(0, visibleCount)
  const remaining = Math.max(0, shown.length - visibleCount)

  return (
    <div className="rounded-2xl border border-border/50 bg-card p-4 shadow-sm">
      <button
        type="button"
        onClick={() => setOpen((v) => !v)}
        aria-expanded={open}
        aria-label={open ? 'Collapse batch FAQ' : 'Expand batch FAQ'}
        className="flex min-h-11 w-full items-center gap-3 text-left"
      >
        <Lightbulb className="h-5 w-5 shrink-0 text-amber-600 dark:text-amber-400" />
        <div className="min-w-0 flex-1">
          <p className="text-base font-bold text-foreground">Batch FAQ</p>
          <p className="text-xs text-muted-foreground tabular-nums">
            {canManage ? `${faqs.length} pinned · students see these before asking` : `${faqs.length} answered by your tutor · check before asking`}
          </p>
        </div>
        {open ? <ChevronUp className="h-4 w-4 shrink-0 text-muted-foreground" /> : <ChevronDown className="h-4 w-4 shrink-0 text-muted-foreground" />}
      </button>

      {open && (
        <div className="mt-3 space-y-2">
          {faqs.length > 5 && (
            <div className="relative">
              <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
              <Input type="search" placeholder="Search FAQ" value={query} onChange={(e) => setQuery(e.target.value)} className="pl-9" aria-label="Search FAQ" />
            </div>
          )}
          {shown.length === 0 && <p className="text-sm text-muted-foreground">Nothing matches &quot;{query.trim()}&quot;. Ask it as a doubt instead.</p>}
          {visible.map((f) => (
            <FaqTile
              key={f.id}
              faq={f}
              batchName={batchNames[f.batch_id]}
              onEdit={canManage ? () => setEditing({ batchId: f.batch_id, question: f.question, answer: f.answer, existing: f }) : undefined}
              onUnpin={
                canManage
                  ? () => {
                      setRestoreTo(faqs)
                      setUnpinning(f)
                    }
                  : undefined
              }
            />
          ))}
          {remaining > 0 && (
            <Button type="button" variant="ghost" size="sm" onClick={() => setVisibleCount((c) => c + 10)} className="w-full rounded-xl">
              Show {Math.min(10, remaining)} more ({remaining} left)
            </Button>
          )}
        </div>
      )}

      {canManage && (
        <>
          <FaqEditorDialog
            config={editing}
            onOpenChange={(o) => !o && setEditing(null)}
            onSaved={({ faq }) => state.setData((prev) => prev.map((x) => (x.id === faq.id ? faq : x)))}
          />
          <UnpinFaqDialog
            faq={unpinning}
            onOpenChange={(o) => !o && setUnpinning(null)}
            onRemove={(f) => state.setData((prev) => prev.filter((x) => x.id !== f.id))}
            onRestore={() => state.setData(() => restoreTo)}
          />
        </>
      )}
    </div>
  )
}

/** "Already answered?" card. The caller renders it only when [matches] is non-empty. */
export function FaqSuggestions({ matches }: { matches: BatchFaq[] }) {
  return (
    <div className="space-y-2 rounded-xl border border-amber-200 bg-amber-50 p-4 dark:border-border/60 dark:bg-card">
      <div className="flex items-center gap-2">
        <Lightbulb className="h-4 w-4 text-amber-600 dark:text-amber-400" />
        <p className="text-sm font-bold text-foreground">Already answered?</p>
      </div>
      <p className="text-xs text-muted-foreground">Your tutor has explained these for the batch. Tap to read.</p>
      {matches.map((f) => (
        <FaqTile key={f.id} faq={f} />
      ))}
    </div>
  )
}
