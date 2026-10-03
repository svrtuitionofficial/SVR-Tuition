'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { AlertTriangle, Clock, LibraryBig, ListChecks, Plus, Send, Timer, Trash2, Users, WandSparkles, X } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Input } from '@/components/ui/input'
import { Textarea } from '@/components/ui/textarea'
import { ListSkeleton } from '@/components/ui/skeleton'
import { useConfirm } from '@/components/tutor/confirm/use-confirm'
import { AssignDialog } from '@/components/tutor/quiz/AssignDialog'
import { OfflineGrader } from '@/components/tutor/quiz/OfflineGrader'
import { QuestionBankDialog } from '@/components/tutor/quiz/QuestionBankDialog'
import { QuestionEditor } from '@/components/tutor/quiz/QuestionEditor'
import { QuizDetailDialog } from '@/components/tutor/quiz/QuizDetailDialog'
import { blankQ, errMsg, fromParsed, type BatchLite, type Q } from '@/components/tutor/quiz/types'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { formatDisplayDateIST } from '@/lib/date-utils'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { parseQuizText } from '@/lib/quiz-parse'
import { summarizeQuiz, type PublishedQuiz, type TutorQuizOverviewRow } from '@/lib/quiz-overview'
import { createClient } from '@/lib/supabase/client'
import { cn } from '@/lib/utils'

type Tab = 'create' | 'tests'
type Data = { ready: boolean; warning?: string; batches: BatchLite[]; quizzes: PublishedQuiz[]; rows: TutorQuizOverviewRow[] }
type Draft = { title?: string; description?: string; duration?: string; rawText?: string; questions?: Q[] }

// Scoped per user: on a shared staff device the next tutor must not inherit the previous tutor's draft.
const draftKeyFor = (uid: string) => `svr-quiz-builder-draft-v2:${uid}`
const LEGACY_DRAFT_KEY = 'svr-quiz-builder-draft-v1'
const PLACEHOLDER = 'Paste questions & answers here…'
const PAGE_SIZE = 20
const fmtDate = (s: string) => formatDisplayDateIST(s, { day: 'numeric', month: 'short' })

function readDraft(uid: string): Draft | null {
  try {
    const raw = localStorage.getItem(draftKeyFor(uid)) ?? localStorage.getItem(LEGACY_DRAFT_KEY)
    if (!raw) return null
    const d = JSON.parse(raw) as Draft & { quizTitle?: string; quizDescription?: string }
    // v1 draft (old PWA auto-grader) used quizTitle/quizDescription and correctIndex 0 by default.
    return { ...d, title: d.title ?? d.quizTitle, description: d.description ?? d.quizDescription }
  } catch {
    return null
  }
}

export default function TutorQuizBuilderPage() {
  const supabase = useMemo(() => createClient(), [])
  const { confirm, dialog: confirmDialog } = useConfirm()
  const [uid, setUid] = useState<string | null>(null)
  const [tab, setTab] = useState<Tab>('create')

  // ---------- Create ----------
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const [duration, setDuration] = useState('15')
  const [rawText, setRawText] = useState('')
  const [questions, setQuestions] = useState<Q[]>([])
  const [showPaste, setShowPaste] = useState(true)
  const hydrated = useRef(false)
  const draftTimer = useRef<ReturnType<typeof setTimeout> | null>(null)

  useEffect(() => {
    supabase.auth.getUser().then(({ data }: { data: { user: { id: string } | null } }) => {
      if (data.user) setUid(data.user.id)
    })
  }, [supabase])

  useEffect(() => {
    if (!uid) return
    const d = readDraft(uid)
    if (d) {
      setTitle(d.title || '')
      setDescription(d.description || '')
      setDuration(d.duration || '15')
      setRawText(d.rawText || '')
      if (Array.isArray(d.questions) && d.questions.length) {
        setQuestions(d.questions.map((q) => ({ ...q, options: Array.isArray(q.options) ? q.options : ['', '', '', ''], correctIndex: typeof q.correctIndex === 'number' ? q.correctIndex : -1, points: q.points || 1 })))
        setShowPaste(false)
      }
    }
    hydrated.current = true
  }, [uid])

  // Draft autosave, debounced: encoding every question on each keystroke is wasteful on low-end phones.
  useEffect(() => {
    if (!hydrated.current || !uid) return
    if (draftTimer.current) clearTimeout(draftTimer.current)
    draftTimer.current = setTimeout(() => {
      try {
        localStorage.setItem(draftKeyFor(uid), JSON.stringify({ title, description, duration, rawText, questions }))
      } catch {
        // storage full / blocked: the draft just isn't persisted
      }
    }, 400)
    return () => {
      if (draftTimer.current) clearTimeout(draftTimer.current)
    }
  }, [uid, title, description, duration, rawText, questions])

  const maxScore = useMemo(() => questions.reduce((s, q) => s + (q.points || 1), 0), [questions])
  const missingAnswer = useMemo(() => questions.filter((q) => q.correctIndex < 0 || !q.options[q.correctIndex]?.trim()).length, [questions])
  const update = useCallback((id: string, fn: (q: Q) => Q) => setQuestions((prev) => prev.map((q) => (q.id === id ? fn(q) : q))), [])
  const remove = useCallback((id: string) => setQuestions((prev) => prev.filter((x) => x.id !== id)), [])

  async function clearAllQuestions() {
    if (!questions.length) return
    const ok = await confirm(`Delete all ${questions.length} questions?`, { destructive: true, confirmLabel: 'Delete all' })
    if (!ok) return
    setQuestions([])
    setShowPaste(true)
    toast.success('All questions deleted')
  }

  function autoFormat() {
    const { questions: parsed } = parseQuizText(rawText)
    if (!parsed.length) {
      toast.error('No questions found')
      return
    }
    setQuestions((prev) => [...prev, ...parsed.map(fromParsed)])
    setRawText('')
    setShowPaste(false)
    const needKey = parsed.filter((p) => p.correctIndex < 0).length
    toast.success(`${parsed.length} questions formatted${needKey ? ` · ${needKey} missing answers` : ''}`)
  }

  function validate(): boolean {
    if (!title.trim()) {
      toast.error('Enter test title')
      return false
    }
    if (!questions.length) {
      toast.error('Add questions')
      return false
    }
    const minutes = parseInt(duration.trim(), 10)
    if (!(minutes >= 1 && minutes <= 180)) {
      toast.error('Time limit: 1–180 min')
      return false
    }
    for (let i = 0; i < questions.length; i++) {
      const q = questions[i]
      if (!q.prompt.trim()) {
        toast.error(`Q${i + 1}: question empty`)
        return false
      }
      if (q.options.filter((o) => o.trim()).length < 2) {
        toast.error(`Q${i + 1}: needs 2+ options`)
        return false
      }
      if (q.correctIndex < 0 || !q.options[q.correctIndex]?.trim()) {
        toast.error(`Q${i + 1}: select answer`)
        return false
      }
    }
    return true
  }

  // ---------- Data (batches, published tests, attempt overview) ----------
  const [data, setData] = useState<Data | null>(null)
  const [loading, setLoading] = useState(true)
  const [assignBatch, setAssignBatch] = useState('')

  const fetchData = useCallback(async () => {
    if (!uid) return
    const key = `offline:tutor-quizzes-v2:${uid}`
    setLoading(true)
    const cached = await readOfflineCache<Data>(key)
    if (cached) setData(cached)
    try {
      const { data: links, error: lErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
      if (lErr) throw lErr
      const ids = ((links || []) as { batch_id: string }[]).map((l) => l.batch_id)
      let next: Data
      if (!ids.length) {
        next = { ready: true, batches: [], quizzes: [], rows: [] }
      } else {
        const [{ data: batches }, { data: quizzes, error: qErr }] = await Promise.all([
          supabase.from('batches').select('id, name, subject').in('id', ids).eq('is_active', true).order('name'),
          supabase.from('quizzes').select('id, title, batch_id, max_score, created_at, duration_minutes, student_ids, created_by').in('batch_id', ids).order('created_at', { ascending: false }).limit(40),
        ])
        if (qErr) {
          next = { ready: false, warning: 'Online tests need the database update 20260914_quiz_assign_timer.sql. Ask the admin to apply it.', batches: (batches || []) as BatchLite[], quizzes: [], rows: [] }
        } else {
          const qIds = ((quizzes || []) as PublishedQuiz[]).map((q) => q.id)
          const { data: rows, error: rErr } = qIds.length ? await supabase.rpc('tutor_quiz_overview', { p_quiz_ids: qIds }) : { data: [], error: null }
          next = {
            ready: true,
            warning: rErr ? 'Attempt tracking needs the database update 20260914_quiz_assign_timer.sql.' : undefined,
            batches: (batches || []) as BatchLite[],
            quizzes: (quizzes || []) as PublishedQuiz[],
            rows: (rows || []) as TutorQuizOverviewRow[],
          }
        }
      }
      setData(next)
      await writeOfflineCache(key, next, 20 * 60 * 1000)
    } catch (e) {
      if (!cached) toast.error(errMsg(e, 'Could not load your tests'))
    } finally {
      setLoading(false)
    }
  }, [uid, supabase])

  useEffect(() => {
    void fetchData()
  }, [fetchData])
  useOnlineSync(fetchData)

  useEffect(() => {
    if (!assignBatch && data?.batches[0]) setAssignBatch(data.batches[0].id)
  }, [data, assignBatch])

  const batchName = (id: string) => data?.batches.find((b) => b.id === id)?.name || 'Batch'

  // ---------- Assign ----------
  const [assignOpen, setAssignOpen] = useState(false)
  const [bankOpen, setBankOpen] = useState(false)

  async function createTest(batch: BatchLite, ids: string[] | null): Promise<boolean> {
    if (!uid) return false
    const minutes = parseInt(duration.trim(), 10)
    const who = ids ? `${ids.length} student${ids.length === 1 ? '' : 's'}` : batch.name
    if (!(await confirm(`Assign "${title.trim()}" to ${who}?`, { title: 'Assign Test', confirmLabel: 'Assign' }))) return false
    try {
      const payload = questions.map((q) => {
        const kept = q.options.map((o, i) => ({ o: o.trim(), i })).filter((x) => x.o)
        const expl = q.explanation?.trim()
        return { prompt: q.prompt.trim(), options: kept.map((x) => x.o), correctIndex: kept.findIndex((x) => x.i === q.correctIndex), points: q.points || 1, ...(expl ? { explanation: expl } : {}) }
      })
      const { data: created, error } = await supabase
        .from('quizzes')
        .insert({ batch_id: batch.id, title: title.trim(), description: description.trim() || null, questions: payload, duration_minutes: minutes, created_by: uid, student_ids: ids })
        .select('id')
        .single()
      if (error) throw error
      const body = { title: `New test: ${title.trim()}`, message: `${questions.length} Qs · ${minutes} min · ${maxScore} pts`, type: 'test', priority: 'high', relatedId: created.id, link: `/student/quizzes/${created.id}` }
      const send = (recipients: string) =>
        fetch('/api/notifications/send', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ ...body, recipients }) })
      await Promise.allSettled(ids ? ids.map((id) => send(`student:${id}`)) : [send(`batch:${batch.id}`)])
      toast.success('Test assigned')
      setTitle('')
      setDescription('')
      setRawText('')
      setQuestions([])
      setShowPaste(true)
      try {
        localStorage.removeItem(draftKeyFor(uid))
        localStorage.removeItem(LEGACY_DRAFT_KEY)
      } catch {
        // ignore
      }
      setTab('tests')
      await fetchData()
      return true
    } catch (e) {
      toast.error(errMsg(e) || 'Could not create test')
      return false
    }
  }

  // ---------- Tests ----------
  const [detail, setDetail] = useState<PublishedQuiz | null>(null)
  const [visibleCount, setVisibleCount] = useState(PAGE_SIZE)
  const now = useMemo(() => Date.now(), [data])
  const rowsByQuiz = useMemo(() => {
    const m = new Map<string, TutorQuizOverviewRow[]>()
    for (const r of data?.rows || []) {
      const list = m.get(r.quiz_id)
      if (list) list.push(r)
      else m.set(r.quiz_id, [r])
    }
    return m
  }, [data])
  const rowsFor = (q: PublishedQuiz) => rowsByQuiz.get(q.id) || []
  const quizzes = data?.quizzes || []

  async function removeQuiz(q: PublishedQuiz): Promise<boolean> {
    if (!(await confirm(`Delete "${q.title}"?`, { destructive: true, confirmLabel: 'Delete' }))) return false
    // RLS filters rows the caller did not create, so a plain delete reports success while the quiz stays.
    const { data: gone, error } = await supabase.from('quizzes').delete().eq('id', q.id).select('id')
    if (error) {
      toast.error(error.message)
      return false
    }
    if (!gone?.length) {
      toast.error('Only the tutor who created this test can delete it')
      return false
    }
    toast.success('Test deleted')
    await fetchData()
    return true
  }

  const pill = (label: string, tone: 'success' | 'destructive' | 'warning' | 'neutral', icon?: React.ReactNode) => (
    <span
      className={cn(
        'inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-semibold',
        tone === 'success' && 'bg-emerald-100 text-emerald-700 dark:bg-emerald-900/40 dark:text-emerald-300',
        tone === 'destructive' && 'bg-red-100 text-red-700 dark:bg-red-900/40 dark:text-red-300',
        tone === 'warning' && 'bg-amber-100 text-amber-700 dark:bg-amber-900/40 dark:text-amber-300',
        tone === 'neutral' && 'bg-muted text-muted-foreground'
      )}
    >
      {icon}
      {label}
    </span>
  )

  const createDisabled = !questions.length || !data?.ready || !data.batches.length

  return (
    <div className="space-y-6">
      <section className="flex items-center justify-between gap-3 rounded-3xl border border-violet-100 bg-violet-50 p-5 dark:border-border dark:bg-card lg:p-6">
        <div className="min-w-0">
          <h1 className="text-2xl font-semibold tracking-tight lg:text-3xl">Quiz Builder</h1>
          <p className="mt-1 text-sm text-muted-foreground">Create & assign timed tests</p>
        </div>
        <div className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-white dark:bg-violet-500/20">
          <ListChecks className="h-5 w-5 text-violet-600" />
        </div>
      </section>

      <div className="grid grid-cols-2 gap-1 rounded-xl bg-muted p-1" role="tablist" aria-label="Quiz builder">
        {(
          [
            { value: 'create', label: 'Create' },
            { value: 'tests', label: data?.quizzes.length ? `My Tests (${data.quizzes.length})` : 'My Tests' },
          ] as { value: Tab; label: string }[]
        ).map((o) => (
          <button
            key={o.value}
            type="button"
            role="tab"
            aria-selected={tab === o.value}
            onClick={() => setTab(o.value)}
            className={cn('h-10 rounded-lg text-sm font-medium transition-colors', tab === o.value ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground')}
          >
            {o.label}
          </button>
        ))}
      </div>

      {tab === 'create' ? (
        <>
          <Card>
            <CardHeader>
              <CardTitle>Details</CardTitle>
            </CardHeader>
            <CardContent className="space-y-3">
              <Input placeholder="Test title" value={title} onChange={(e) => setTitle(e.target.value)} aria-label="Test title" />
              <div className="grid grid-cols-3 gap-2">
                <Input placeholder="Notes (optional)" value={description} onChange={(e) => setDescription(e.target.value)} className="col-span-2" aria-label="Notes" />
                <div className="relative">
                  <Timer className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
                  <Input placeholder="15" inputMode="numeric" value={duration} onChange={(e) => setDuration(e.target.value)} className="pl-9 pr-10" aria-label="Time limit in minutes" />
                  <span className="pointer-events-none absolute right-3 top-1/2 -translate-y-1/2 text-xs text-muted-foreground">min</span>
                </div>
              </div>
            </CardContent>
          </Card>

          <Card>
            <CardHeader className="flex flex-row items-start justify-between gap-2">
              <div>
                <CardTitle>Questions</CardTitle>
                {questions.length ? <p className="mt-1 text-xs text-muted-foreground">{questions.length} Qs · {maxScore} pts</p> : null}
              </div>
              <div className="flex items-center gap-1.5">
                {questions.length ? (
                  <Button type="button" size="sm" variant="destructive" onClick={clearAllQuestions}>
                    <Trash2 className="h-3.5 w-3.5" />
                    Delete all
                  </Button>
                ) : null}
                <Button type="button" size="sm" variant={showPaste ? 'secondary' : 'outline'} onClick={() => setShowPaste((v) => !v)}>
                  <WandSparkles className="h-3.5 w-3.5" />
                  {showPaste ? 'Hide' : 'Paste'}
                </Button>
              </div>
            </CardHeader>
            <CardContent className="space-y-4">
              {showPaste || !questions.length ? (
                <div className="space-y-2">
                  <Textarea placeholder={PLACEHOLDER} value={rawText} onChange={(e) => setRawText(e.target.value)} className="min-h-[140px]" autoCapitalize="none" autoCorrect="off" />
                  <div className="flex gap-2">
                    <Button type="button" onClick={autoFormat} disabled={!rawText.trim()} className="flex-1 bg-violet-600 text-white hover:bg-violet-600/90">
                      <WandSparkles className="h-4 w-4" />
                      Format
                    </Button>
                    {rawText.trim() ? (
                      <Button type="button" variant="outline" onClick={() => setRawText('')}>
                        <X className="h-4 w-4" />
                        Clear
                      </Button>
                    ) : null}
                  </div>
                </div>
              ) : null}

              {missingAnswer ? (
                <div className="flex items-center gap-2 rounded-lg border border-amber-300 bg-amber-50 p-2 text-sm text-amber-700 dark:bg-amber-500/15 dark:text-amber-300">
                  <AlertTriangle className="h-4 w-4 shrink-0" />
                  <span>{missingAnswer} question{missingAnswer === 1 ? '' : 's'} missing answer</span>
                </div>
              ) : null}

              {questions.map((q, i) => (
                <QuestionEditor key={q.id} index={i} q={q} onUpdate={(fn) => update(q.id, fn)} onRemove={() => remove(q.id)} />
              ))}

              <Button
                type="button"
                variant="outline"
                className="w-full"
                onClick={() => {
                  setQuestions((p) => [...p, blankQ()])
                  setShowPaste(false)
                }}
              >
                <Plus className="h-4 w-4" />
                Add question
              </Button>
              {/* Bank reads the quizzes table: hidden until it exists (same gate as publishing). */}
              {data?.ready ? (
                <Button type="button" variant="outline" className="w-full" onClick={() => setBankOpen(true)}>
                  <LibraryBig className="h-4 w-4" />
                  Add from question bank
                </Button>
              ) : null}
            </CardContent>
          </Card>

          <Button
            type="button"
            size="lg"
            className="w-full bg-violet-600 text-white hover:bg-violet-600/90"
            disabled={createDisabled}
            onClick={() => {
              if (validate()) setAssignOpen(true)
            }}
          >
            <Send className="h-[18px] w-[18px]" />
            Create Test
          </Button>
          {data?.warning ? <p className="text-center text-sm text-amber-600">{data.warning}</p> : null}
          {data && !data.batches.length ? <p className="text-center text-sm text-muted-foreground">No active batches found</p> : null}

          <OfflineGrader title={title} description={description} questions={questions} maxScore={maxScore} validate={validate} />
        </>
      ) : (
        <>
          {data?.warning ? <p className="text-sm text-amber-600">{data.warning}</p> : null}
          {loading && !data ? (
            <ListSkeleton items={3} />
          ) : !quizzes.length ? (
            <div className="flex flex-col items-center rounded-2xl border border-dashed border-border py-12 text-center">
              <ListChecks className="mb-3 h-7 w-7 text-muted-foreground" />
              <p className="font-semibold">No tests yet</p>
              <p className="mt-1 text-sm text-muted-foreground">Created tests will appear here.</p>
            </div>
          ) : (
            <div className="space-y-3">
              {quizzes.slice(0, visibleCount).map((q) => {
                const s = summarizeQuiz(rowsFor(q), q, now)
                return (
                  <button
                    key={q.id}
                    type="button"
                    onClick={() => setDetail(q)}
                    className="w-full space-y-2 rounded-2xl border border-border bg-card p-4 text-left transition-colors hover:bg-muted/40"
                  >
                    <div className="flex items-start justify-between gap-3">
                      <div className="min-w-0 flex-1">
                        <p className="truncate font-semibold">{q.title}</p>
                        <p className="truncate text-xs text-muted-foreground">
                          {batchName(q.batch_id)} · {fmtDate(q.created_at)} · {q.duration_minutes}m · {q.max_score} pts
                        </p>
                      </div>
                      <div className="text-right">
                        <p className="text-lg font-bold leading-tight text-violet-600">
                          {s.done}
                          <span className="text-xs font-normal text-muted-foreground">/{s.total}</span>
                        </p>
                        <p className="text-[11px] text-muted-foreground">done</p>
                      </div>
                    </div>
                    <div className="flex flex-wrap gap-1.5">
                      {s.avg !== null ? pill(`Avg ${s.avg}%`, s.avg >= 40 ? 'success' : 'destructive') : null}
                      {s.inProgress ? pill(`${s.inProgress} active`, 'warning', <Clock className="h-3 w-3" />) : null}
                      {s.timedOut ? pill(`${s.timedOut} time ended`, 'destructive') : null}
                      {s.pending ? pill(`${s.pending} pending`, 'neutral', <Users className="h-3 w-3" />) : pill('Done', 'success')}
                    </div>
                  </button>
                )
              })}
              {quizzes.length > visibleCount ? (
                <Button type="button" variant="outline" className="w-full" onClick={() => setVisibleCount((n) => n + PAGE_SIZE)}>
                  Show {Math.min(PAGE_SIZE, quizzes.length - visibleCount)} more
                </Button>
              ) : null}
            </div>
          )}
        </>
      )}

      <AssignDialog
        open={assignOpen}
        onClose={() => setAssignOpen(false)}
        batches={data?.batches || []}
        initialBatch={assignBatch}
        onBatchChanged={setAssignBatch}
        subtitle={`${title.trim() || 'Untitled'} · ${questions.length} Qs · ${duration} min`}
        onCreate={createTest}
      />
      {uid ? (
        <QuestionBankDialog
          open={bankOpen}
          onClose={() => setBankOpen(false)}
          uid={uid}
          existingPrompts={questions.map((q) => q.prompt)}
          onAdd={(picked) => {
            setQuestions((prev) => [...prev, ...picked.map(fromParsed)])
            setShowPaste(false)
            toast.success(`${picked.length} question${picked.length === 1 ? '' : 's'} added from bank`)
          }}
        />
      ) : null}
      <QuizDetailDialog
        quiz={detail}
        rows={detail ? rowsFor(detail) : []}
        batchName={detail ? batchName(detail.batch_id) : ''}
        canDelete={!!detail && (!detail.created_by || detail.created_by === uid)}
        onClose={() => setDetail(null)}
        onDelete={removeQuiz}
      />
      {confirmDialog}
    </div>
  )
}
