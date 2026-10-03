'use client'

import { useEffect, useMemo, useState } from 'react'
import { BookCopy, Check, LibraryBig, Plus, Search, Shuffle, X } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import { Input } from '@/components/ui/input'
import { ListSkeleton } from '@/components/ui/skeleton'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import type { ParsedQuestion } from '@/lib/quiz-parse'
import { filterBank, flattenQuizBank, normalizeQuestion, pickRandom, type BankQuestion } from '@/lib/quiz-bank'
import { cn } from '@/lib/utils'
import { LETTERS, SCHEMA_MISSING_CODES, errMsg } from './types'

type Mode = 'pick' | 'auto'
const AUTO_COUNTS = [5, 10, 15, 20]

interface Props {
  open: boolean
  onClose: () => void
  uid: string
  existingPrompts: string[]
  onAdd: (picked: ParsedQuestion[]) => void
}

const chip = (selected: boolean) =>
  cn(
    'h-8 shrink-0 rounded-full border px-3 text-xs font-medium transition-colors',
    selected ? 'border-violet-600 bg-violet-600 text-white' : 'border-border bg-card text-foreground hover:bg-muted'
  )

/** Question bank sheet (Flutter `QuestionBankSheet`): pick questions from past tests, or auto-generate N at random. */
export function QuestionBankDialog({ open, onClose, uid, existingPrompts, onAdd }: Props) {
  const supabase = useMemo(() => createClient(), [])
  const [mode, setMode] = useState<Mode>('pick')
  const [search, setSearch] = useState('')
  const [query, setQuery] = useState('')
  const [subject, setSubject] = useState<string | null>(null)
  const [quizId, setQuizId] = useState<string | null>(null)
  const [selected, setSelected] = useState<Set<string>>(new Set())
  const [count, setCount] = useState(10)
  const [bank, setBank] = useState<BankQuestion[] | null>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const exclude = useMemo(() => new Set(existingPrompts.map(normalizeQuestion)), [existingPrompts])

  useEffect(() => {
    const t = setTimeout(() => setQuery(search), 200)
    return () => clearTimeout(t)
  }, [search])

  useEffect(() => {
    if (!open) return
    setMode('pick')
    setSearch('')
    setSubject(null)
    setQuizId(null)
    setSelected(new Set())
    let cancelled = false
    const key = `offline:quiz-bank-v1:${uid}`
    ;(async () => {
      setLoading(true)
      setError(null)
      const cached = await readOfflineCache<BankQuestion[]>(key)
      if (cached && !cancelled) setBank(cached)
      try {
        const { data, error: err } = await supabase.from('quizzes').select('id, title, questions, created_at, batch:batches(subject)').order('created_at', { ascending: false }).limit(100)
        if (err) {
          if (SCHEMA_MISSING_CODES.has(String((err as { code?: string }).code))) {
            if (!cancelled) setBank([])
            return
          }
          throw err
        }
        const flat = flattenQuizBank(data || [])
        if (!cancelled) setBank(flat)
        await writeOfflineCache(key, flat, 20 * 60 * 1000)
      } catch (e) {
        if (!cancelled && !cached) setError(errMsg(e, 'Could not load the question bank'))
      } finally {
        if (!cancelled) setLoading(false)
      }
    })()
    return () => {
      cancelled = true
    }
  }, [open, uid, supabase])

  const all = bank || []
  const subjects = useMemo(() => [...new Set(all.map((b) => b.subject).filter(Boolean))].sort(), [all])
  const sources = useMemo(() => {
    const m = new Map<string, string>()
    for (const b of all) if (!subject || b.subject === subject) if (!m.has(b.quizId)) m.set(b.quizId, b.quizTitle)
    return [...m.entries()]
  }, [all, subject])
  const hidden = useMemo(() => all.filter((b) => exclude.has(b.norm)).length, [all, exclude])
  const visible = useMemo(() => filterBank(all, { query, subject, quizId, exclude }), [all, query, subject, quizId, exclude])
  const filtered = !!query || !!subject || !!quizId
  const allVisibleSelected = visible.length > 0 && visible.every((b) => selected.has(b.key))
  const autoN = Math.min(count, visible.length)

  function clearFilters() {
    setSearch('')
    setSubject(null)
    setQuizId(null)
  }

  function finish(picked: BankQuestion[]) {
    if (!picked.length) return
    onAdd(picked.map((b) => b.question))
    onClose()
  }

  function toggle(key: string) {
    setSelected((prev) => {
      const s = new Set(prev)
      if (!s.delete(key)) s.add(key)
      return s
    })
  }

  function body() {
    if (loading && bank === null) return <ListSkeleton items={5} />
    if (error && bank === null) {
      return (
        <div className="py-8 text-center text-sm text-muted-foreground">
          <p>{error}</p>
        </div>
      )
    }
    if (!all.length) {
      return (
        <div className="flex flex-col items-center py-8 text-center">
          <LibraryBig className="mb-3 h-7 w-7 text-muted-foreground" />
          <p className="font-semibold">Your question bank is empty</p>
          <p className="mt-1 max-w-sm text-sm text-muted-foreground">Questions from tests you create land here. Paste or add questions, assign the test, then reuse them anytime.</p>
          <Button type="button" variant="outline" size="sm" className="mt-4" onClick={onClose}>Close</Button>
        </div>
      )
    }
    if (!visible.length) {
      return (
        <div className="flex flex-col items-center py-8 text-center">
          <Search className="mb-3 h-7 w-7 text-muted-foreground" />
          <p className="font-semibold">{filtered ? 'No matching questions' : 'All bank questions are in this test'}</p>
          <p className="mt-1 max-w-sm text-sm text-muted-foreground">{filtered ? 'Try another word or clear the filters.' : 'Every question from your past tests is already in the draft.'}</p>
          {filtered ? <Button type="button" variant="outline" size="sm" className="mt-4" onClick={clearFilters}>Clear filters</Button> : null}
        </div>
      )
    }
    if (mode === 'auto') {
      return (
        <div className="space-y-2">
          <p className="text-sm font-medium">How many questions?</p>
          <div className="flex flex-wrap gap-1.5">
            {AUTO_COUNTS.map((n) => (
              <button key={n} type="button" className={chip(count === n)} onClick={() => setCount(n)} aria-pressed={count === n}>
                {n}
              </button>
            ))}
          </div>
          <p className="text-sm text-muted-foreground tabular-nums">
            {visible.length < count
              ? `Only ${visible.length} matching question${visible.length === 1 ? '' : 's'} — all of them will be added.`
              : `Picks ${count} random questions from the ${visible.length} that match your search and filters.`}
          </p>
        </div>
      )
    }
    return (
      <div className="space-y-1.5">
        {visible.map((b) => {
          const q = b.question
          const on = selected.has(b.key)
          const source = b.subject ? `${b.quizTitle} · ${b.subject}` : b.quizTitle
          return (
            <button
              key={b.key}
              type="button"
              role="checkbox"
              aria-checked={on}
              onClick={() => toggle(b.key)}
              className={cn(
                'flex w-full items-start gap-3 rounded-lg border p-3 text-left transition-colors',
                on ? 'border-violet-500 bg-violet-50 dark:bg-violet-500/15' : 'border-border bg-muted/30 hover:bg-muted/60'
              )}
            >
              <span className={cn('mt-0.5 flex h-[22px] w-[22px] shrink-0 items-center justify-center rounded-md border-2', on ? 'border-violet-600 bg-violet-600 text-white' : 'border-border')}>
                {on ? <Check className="h-3.5 w-3.5" /> : null}
              </span>
              <span className="min-w-0 flex-1">
                <span className="line-clamp-3 text-sm font-medium">{q.prompt}</span>
                <span className="block truncate text-xs text-emerald-600 dark:text-emerald-400">Ans: {LETTERS[q.correctIndex]}. {q.options[q.correctIndex]}</span>
                <span className="block truncate text-xs text-muted-foreground tabular-nums">
                  {q.options.length} options · {q.points} pt{q.points === 1 ? '' : 's'} · {source}
                </span>
              </span>
            </button>
          )
        })}
      </div>
    )
  }

  return (
    <DialogBase open={open} onOpenChange={(o) => { if (!o) onClose() }} title="Question bank" description="Reuse questions from your past tests" size="full">
      <div className="space-y-3">
        <div className="grid grid-cols-2 gap-1 rounded-xl bg-muted p-1" role="tablist" aria-label="Mode">
          {(
            [
              { value: 'pick', label: selected.size ? `Pick (${selected.size})` : 'Pick' },
              { value: 'auto', label: 'Auto-generate' },
            ] as { value: Mode; label: string }[]
          ).map((o) => (
            <button
              key={o.value}
              type="button"
              role="tab"
              aria-selected={mode === o.value}
              onClick={() => setMode(o.value)}
              className={cn('h-9 rounded-lg text-sm font-medium transition-colors', mode === o.value ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground')}
            >
              {o.label}
            </button>
          ))}
        </div>

        {all.length ? (
          <>
            <div className="relative">
              <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
              <Input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Search questions, options, tests" className="pl-9 pr-9" type="search" />
              {search ? (
                <button type="button" aria-label="Clear search" onClick={() => setSearch('')} className="absolute right-2 top-1/2 -translate-y-1/2 rounded-md p-1 text-muted-foreground hover:bg-muted">
                  <X className="h-4 w-4" />
                </button>
              ) : null}
            </div>
            {subjects.length > 1 ? (
              <div className="flex gap-1.5 overflow-x-auto pb-1">
                <button type="button" className={chip(subject === null)} onClick={() => setSubject(null)}>All subjects</button>
                {subjects.map((s) => (
                  <button key={s} type="button" className={chip(subject === s)} onClick={() => { setSubject(subject === s ? null : s); setQuizId(null) }}>
                    {s}
                  </button>
                ))}
              </div>
            ) : null}
            {sources.length > 1 ? (
              <div className="flex gap-1.5 overflow-x-auto pb-1">
                <button type="button" className={cn(chip(quizId === null), 'inline-flex items-center gap-1')} onClick={() => setQuizId(null)}>
                  <BookCopy className="h-3 w-3" /> All tests
                </button>
                {sources.map(([id, title]) => (
                  <button key={id} type="button" className={chip(quizId === id)} onClick={() => setQuizId(quizId === id ? null : id)}>
                    {title}
                  </button>
                ))}
              </div>
            ) : null}
            <div className="flex items-center justify-between gap-2">
              <p className="truncate text-xs text-muted-foreground tabular-nums">
                {visible.length} question{visible.length === 1 ? '' : 's'}
                {hidden > 0 ? ` · ${hidden} already in draft` : ''}
              </p>
              {mode === 'pick' && visible.length ? (
                <Button
                  type="button"
                  variant="ghost"
                  size="sm"
                  onClick={() =>
                    setSelected((prev) => {
                      const s = new Set(prev)
                      for (const b of visible) {
                        if (allVisibleSelected) s.delete(b.key)
                        else s.add(b.key)
                      }
                      return s
                    })
                  }
                >
                  {allVisibleSelected ? 'Clear' : 'Select all'}
                </Button>
              ) : null}
            </div>
          </>
        ) : null}

        <div className="max-h-[45vh] overflow-y-auto pr-1">{body()}</div>

        {all.length && visible.length ? (
          mode === 'pick' ? (
            <Button type="button" disabled={!selected.size} className="w-full bg-violet-600 text-white hover:bg-violet-600/90" onClick={() => finish(all.filter((b) => selected.has(b.key)))}>
              <Plus className="h-4 w-4" />
              {selected.size ? `Add ${selected.size} question${selected.size === 1 ? '' : 's'}` : 'Select questions to add'}
            </Button>
          ) : (
            <Button type="button" disabled={autoN === 0} className="w-full bg-violet-600 text-white hover:bg-violet-600/90" onClick={() => finish(pickRandom(visible, count))}>
              <Shuffle className="h-4 w-4" />
              {autoN === 0 ? 'No questions to pick' : `Add ${autoN} random question${autoN === 1 ? '' : 's'}`}
            </Button>
          )
        ) : null}
      </div>
    </DialogBase>
  )
}
