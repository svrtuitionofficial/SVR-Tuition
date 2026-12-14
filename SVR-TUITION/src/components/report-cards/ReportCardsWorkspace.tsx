'use client'

/**
 * Monthly report cards for tutors and admins (port of the Flutter `report_cards_screen.dart`).
 * The server builds / emails the PDFs (`/api/report-cards/{roster,send,pdf}`); this workspace picks month +
 * scope, drives the chunked email run and hands WhatsApp messages (with the teacher's one-line note) to wa.me.
 */

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import Link from 'next/link'
import { CheckCircle2, Download, FileText, Mail, MessageCircle, RefreshCw, RotateCcw, Send, Users } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { Input } from '@/components/ui/input'
import { SelectField } from '@/components/ui/select-field'
import { Skeleton } from '@/components/ui/skeleton'
import { createClient } from '@/lib/supabase/client'
import { cn } from '@/lib/utils'
import {
  ApiError,
  emailRunDone,
  emptyEmailRun,
  fmtNum,
  isUnavailableError,
  parseReportCardSummary,
  parseRoster,
  recentReportMonths,
  reportCardWhatsAppMessage,
  reportMonthKey,
  reportMonthLabel,
  runEmailChunks,
  toWhatsAppNumber,
  whatsAppLink,
  type EmailRun,
  type ReportCardSummary,
  type ReportMonth,
  type Roster,
  type RosterStudent,
  type RosterTarget,
} from '@/lib/report-card/shared'

type Role = 'tutor' | 'admin'
type Scope = 'all' | 'batch'

interface BatchOption {
  id: string
  name: string
}

/** JSON call to our own API routes (cookie session). Throws [ApiError] on a non-2xx answer. */
async function api<T>(path: string, init: { method?: string; body?: unknown; signal?: AbortSignal } = {}): Promise<T> {
  const res = await fetch(path, {
    method: init.method ?? (init.body !== undefined ? 'POST' : 'GET'),
    headers: { Accept: 'application/json', ...(init.body !== undefined ? { 'Content-Type': 'application/json' } : {}) },
    body: init.body !== undefined ? JSON.stringify(init.body) : undefined,
    credentials: 'same-origin',
    cache: 'no-store',
    signal: init.signal,
  })
  const text = await res.text()
  const trimmed = text.trim()
  if ((res.headers.get('content-type') ?? '').includes('text/html') || trimmed.startsWith('<!DOCTYPE') || trimmed.startsWith('<html')) {
    throw new ApiError(res.status || 500, 'Received HTML response instead of JSON from API')
  }
  let json: unknown = null
  try {
    json = text ? JSON.parse(text) : null
  } catch {
    json = text
  }
  if (!res.ok) {
    let message = `Request failed (${res.status})`
    if (json && typeof json === 'object') {
      const e = (json as { error?: unknown; message?: unknown }).error ?? (json as { message?: unknown }).message
      if (e != null) message = String(e)
    }
    throw new ApiError(res.status, message, json)
  }
  return json as T
}

const errorMessage = (e: unknown): string => (e instanceof Error ? e.message : typeof e === 'string' ? e : 'Something went wrong')

/** Opens a link in a new tab (or the same one when pop-ups are blocked). */
function openLink(url: string): boolean {
  try {
    const w = window.open(url, '_blank', 'noopener,noreferrer')
    if (!w) window.location.href = url
    return true
  } catch {
    return false
  }
}

/** Stale-while-revalidate memory for rosters / batches, keyed like the Flutter `useAsyncData` cache. */
const memo = new Map<string, unknown>()

const tabular = 'tabular-nums'

export function ReportCardsWorkspace({ role }: { role: Role }) {
  const admin = role === 'admin'
  const supabase = useMemo(() => createClient(), [])
  const [uid, setUid] = useState('')
  const months = useMemo(() => recentReportMonths(new Date()), [])
  const [month, setMonth] = useState<ReportMonth>(months[1])
  const [scope, setScope] = useState<Scope>('all')
  const [pickedBatch, setPickedBatch] = useState<string | null>(null)
  const [running, setRunning] = useState(false)
  const [stopping, setStopping] = useState(false)
  const stoppingRef = useRef(false)
  const [run, setRun] = useState<EmailRun | null>(null)
  const [waiting, setWaiting] = useState<number | null>(null)
  const [confirmOpen, setConfirmOpen] = useState(false)
  const [sheet, setSheet] = useState<RosterStudent | null>(null)
  // WhatsApp hand-offs made here (optimistic): the roster flags them next time it loads.
  const [sentHere, setSentHere] = useState<Set<string>>(() => new Set())
  const summaries = useRef(new Map<string, ReportCardSummary>())

  useEffect(() => {
    let active = true
    supabase.auth.getUser().then(({ data }: { data: { user: { id: string } | null } }) => {
      if (active) setUid(data.user?.id ?? '')
    })
    return () => {
      active = false
    }
  }, [supabase])

  // ---- batches ---------------------------------------------------------------------------------------------
  const batchKey = `report-card-batches:${role}:${uid}`
  const [batches, setBatches] = useState<BatchOption[] | null>(() => (memo.get(batchKey) as BatchOption[] | undefined) ?? null)
  const [batchesError, setBatchesError] = useState<string | null>(null)
  const [batchesLoading, setBatchesLoading] = useState(false)

  const loadBatches = useCallback(async () => {
    if (!admin && !uid) return
    setBatchesLoading(true)
    setBatchesError(null)
    try {
      let rows: Array<{ id: string; name: string | null }> = []
      if (admin) {
        const { data, error } = await supabase.from('batches').select('id, name').eq('is_active', true)
        if (error) throw error
        rows = (data ?? []) as typeof rows
      } else {
        const { data: links, error: linkErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
        if (linkErr) throw linkErr
        const ids = [...new Set(((links ?? []) as Array<{ batch_id: string }>).map((l) => l.batch_id))]
        if (ids.length) {
          const { data, error } = await supabase.from('batches').select('id, name').in('id', ids)
          if (error) throw error
          rows = (data ?? []) as typeof rows
        }
      }
      const list = rows
        .map((r) => ({ id: String(r.id), name: r.name?.trim() ? r.name : 'Batch' }))
        .sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()))
      memo.set(batchKey, list)
      setBatches(list)
    } catch (e) {
      setBatchesError(errorMessage(e))
    } finally {
      setBatchesLoading(false)
    }
  }, [admin, uid, supabase, batchKey])

  useEffect(() => {
    void loadBatches()
  }, [loadBatches])

  const batchList = batches ?? []
  const batchId = scope === 'batch' ? ((batchList.find((b) => b.id === pickedBatch) ?? batchList[0])?.id ?? null) : null
  const scopeReady = scope === 'all' || batchId != null
  const scopeQuery = `month=${month.month}&year=${month.year}&scope=${scope}${batchId ? `&batchId=${encodeURIComponent(batchId)}` : ''}`

  // ---- roster ----------------------------------------------------------------------------------------------
  const rosterKey = `report-card-roster:${uid}:${scopeQuery}`
  const [rosterRaw, setRosterRaw] = useState<Record<string, unknown> | null>(null)
  const [rosterError, setRosterError] = useState<unknown>(null)
  const [rosterLoading, setRosterLoading] = useState(false)
  const rosterReq = useRef(0)

  const loadRoster = useCallback(async () => {
    if (!scopeReady) return
    const id = ++rosterReq.current
    setRosterLoading(true)
    setRosterError(null)
    try {
      const j = await api<Record<string, unknown>>(`/api/report-cards/roster?${scopeQuery}`)
      if (id !== rosterReq.current) return
      memo.set(rosterKey, j)
      setRosterRaw(j)
    } catch (e) {
      if (id !== rosterReq.current) return
      setRosterError(e)
    } finally {
      if (id === rosterReq.current) setRosterLoading(false)
    }
  }, [scopeReady, scopeQuery, rosterKey])

  useEffect(() => {
    setRosterRaw((memo.get(rosterKey) as Record<string, unknown> | undefined) ?? null)
    setRosterError(null)
    setRun(null)
    setSentHere(new Set())
    void loadRoster()
  }, [rosterKey, loadRoster])

  const r: Roster | null = useMemo(() => (rosterRaw ? parseRoster(rosterRaw) : null), [rosterRaw])

  // ---- email run -------------------------------------------------------------------------------------------
  const emailAll = async (d: Roster) => {
    setConfirmOpen(false)
    stoppingRef.current = false
    setStopping(false)
    setRunning(true)
    setRun(emptyEmailRun())
    const body: Record<string, unknown> = { month: month.month, year: month.year, scope, channel: 'email' }
    if (batchId) body.batchId = batchId
    try {
      const res = await runEmailChunks(
        (cursor) => api<Record<string, unknown>>('/api/report-cards/send', { body: cursor ? { ...body, cursor } : body }),
        {
          onProgress: (p) => {
            setWaiting(null)
            setRun(p)
          },
          onWait: (s) => setWaiting(s),
          cancelled: () => stoppingRef.current,
        }
      )
      if (stoppingRef.current) {
        toast.info('Sending stopped', { description: `Sent ${res.sent}, skipped ${res.skipped}. Send again to continue — nobody gets a duplicate.` })
      } else if (res.stoppedForLimit) {
        toast.info('Gmail daily limit reached', { description: `${res.remaining} left — send again tomorrow to continue.` })
      } else if (res.failed > 0) {
        toast.error(`${res.failed} report card${res.failed === 1 ? '' : 's'} failed`, { description: `Sent ${res.sent}, skipped ${res.skipped}.` })
      } else {
        toast.success('Report cards sent', { description: `Sent ${res.sent}, skipped ${res.skipped}.` })
      }
      void loadRoster()
    } catch (e) {
      if (isUnavailableError(e)) {
        toast.error('Report cards are not available yet', { description: 'They will work after the next server update.' })
      } else if (e instanceof ApiError && e.status === 503) {
        toast.error('Email is not available right now', { description: e.message })
      } else {
        toast.error('Could not send report cards', { description: errorMessage(e) })
      }
    } finally {
      setRunning(false)
      setWaiting(null)
    }
  }

  const stopSending = () => {
    stoppingRef.current = true
    setStopping(true)
  }

  const refreshAll = () => {
    void loadBatches()
    if (scopeReady) void loadRoster()
  }

  const sentCount = (targets: RosterTarget[]) => targets.filter((t) => t.sent || sentHere.has(t.key)).length

  // ---- pieces ----------------------------------------------------------------------------------------------
  const batchPicker = () => {
    if (batchesError && batches == null) {
      return (
        <div className="flex flex-col gap-2 rounded-xl border border-destructive/30 bg-destructive/5 p-3 text-sm sm:flex-row sm:items-center sm:justify-between">
          <span className="text-destructive">{batchesError}</span>
          <Button variant="outline" size="sm" onClick={() => void loadBatches()}>
            Try again
          </Button>
        </div>
      )
    }
    if (batchesLoading && batches == null) return <Skeleton className="h-11 w-full rounded-xl" />
    if (!batchList.length) {
      return (
        <p className="text-sm text-muted-foreground">
          {admin ? 'No active batches to choose from.' : 'You are not assigned to any batch yet. Ask an admin to add you to one.'}
        </p>
      )
    }
    return (
      <label className="block">
        <span className="mb-1.5 block text-xs font-medium text-muted-foreground">Batch</span>
        <SelectField value={batchId ?? ''} disabled={running} onChange={(e) => setPickedBatch(e.target.value)} aria-label="Batch">
          {batchList.map((b) => (
            <option key={b.id} value={b.id}>
              {b.name}
            </option>
          ))}
        </SelectField>
      </label>
    )
  }

  const stats = (d: Roster) => {
    let sent = 0
    for (const list of Object.values(d.targets)) sent += sentCount(list)
    const tiles: Array<{ label: string; value: string; icon: React.ReactNode; sub?: string; tone: string }> = [
      { label: 'Students', value: String(d.students.length), icon: <Users className="size-4" />, tone: 'text-indigo-600 dark:text-indigo-400' },
      {
        label: 'Emailed this month',
        value: d.tracking ? String(d.emailed) : '—',
        icon: <Mail className="size-4" />,
        sub: d.tracking ? undefined : 'Not tracked yet',
        tone: 'text-primary',
      },
      { label: 'WhatsApp sent', value: `${sent}/${d.queue}`, icon: <MessageCircle className="size-4" />, tone: 'text-green-600 dark:text-green-400' },
    ]
    return (
      <div className="grid grid-cols-3 gap-3">
        {tiles.map((t) => (
          <div key={t.label} className="rounded-2xl border border-border/60 bg-card p-3 sm:p-4">
            <div className={cn('flex items-center gap-2 text-xs text-muted-foreground', t.tone)}>
              {t.icon}
              <span className="truncate text-muted-foreground">{t.label}</span>
            </div>
            <div className={cn('mt-1 text-xl font-bold sm:text-2xl', tabular, t.tone)}>{t.value}</div>
            {t.sub && <div className="text-xs text-muted-foreground">{t.sub}</div>}
          </div>
        ))}
      </div>
    )
  }

  const count = (label: string, v: number, tone: string) => (
    <div className="flex-1 rounded-xl bg-muted p-2 text-center">
      <div className={cn('text-lg font-bold', tabular, tone)}>{v}</div>
      <div className="text-xs text-muted-foreground">{label}</div>
    </div>
  )

  const emailCard = (d: Roster) => {
    const n = d.students.length
    const left = n - d.emailed
    const allDone = d.tracking && d.emailed > 0 && left <= 0
    const label = !d.tracking || d.emailed === 0 ? `Email ${n} report card${n === 1 ? '' : 's'}` : left > 0 ? `Email the remaining ${left}` : 'All emailed'
    const p = run
    const done = p ? emailRunDone(p) : 0
    return (
      <Card>
        <CardHeader>
          <CardTitle className="text-base">Email report cards</CardTitle>
          <p className="text-sm text-muted-foreground">PDF to each student and their linked parents · {reportMonthLabel(month)}</p>
        </CardHeader>
        <CardContent className="space-y-3">
          <p className="text-xs text-muted-foreground">
            {d.tracking
              ? `${d.emailed} of ${n} already emailed for ${reportMonthLabel(month)}. Already-emailed students are skipped, so sending again only reaches the rest.`
              : 'Send history is not available until the next server update.'}
          </p>
          {!running ? (
            <Button className="w-full" disabled={allDone} onClick={() => setConfirmOpen(true)}>
              <Mail className="size-4" />
              {label}
            </Button>
          ) : (
            <Button className="w-full" variant="outline" disabled={stopping} onClick={stopSending}>
              {stopping ? 'Stopping after this batch…' : 'Cancel sending'}
            </Button>
          )}
          {p && (
            <>
              <div
                role="progressbar"
                aria-label="Report cards processed"
                aria-valuemin={0}
                aria-valuemax={p.total}
                aria-valuenow={done}
                className="h-2 w-full overflow-hidden rounded-full bg-muted"
              >
                <div
                  className={cn('h-full rounded-full bg-indigo-600 transition-[width] duration-300 dark:bg-indigo-400', p.total === 0 && running && 'animate-pulse')}
                  style={{ width: p.total === 0 ? (running ? '40%' : '100%') : `${Math.min(100, Math.max(0, (done / p.total) * 100))}%` }}
                />
              </div>
              <p className={cn('text-xs text-muted-foreground', tabular)}>
                {waiting != null ? `Another send is in progress · retrying in ${waiting}s…` : `Sent ${done} / ${p.total}${running ? '…' : ''}`}
              </p>
              <div className="flex gap-2">
                {count('Sent', p.sent, 'text-green-600 dark:text-green-400')}
                {count('Skipped', p.skipped, 'text-muted-foreground')}
                {count('Failed', p.failed, 'text-rose-600 dark:text-rose-400')}
              </div>
              {p.stoppedForLimit && (
                <p className="text-xs text-amber-700 dark:text-amber-400">
                  Gmail&apos;s daily sending limit was reached with {p.remaining} left. Send again tomorrow to finish — nobody gets a duplicate.
                </p>
              )}
              {p.failures.slice(0, 5).map((f, i) => (
                <p key={i} className="text-xs text-rose-600 dark:text-rose-400">
                  {f}
                </p>
              ))}
              {p.failures.length > 5 && <p className="text-xs text-muted-foreground">+{p.failures.length - 5} more failed</p>}
            </>
          )}
        </CardContent>
      </Card>
    )
  }

  const studentRow = (s: RosterStudent, d: Roster) => {
    const targets = d.targets[s.id] ?? []
    const sent = sentCount(targets)
    return (
      <li key={s.id} className="flex items-center gap-3 rounded-2xl border border-border/60 bg-card px-4 py-3">
        <button type="button" className="min-w-0 flex-1 text-left" onClick={() => setSheet(s)}>
          <div className="truncate font-medium text-foreground">{s.name}</div>
          <div className="truncate text-xs text-muted-foreground">{targets.length ? targets.map((t) => t.relation).join(' · ') : 'No WhatsApp number on file'}</div>
          {targets.length > 0 && sent > 0 && (
            <span
              className={cn(
                'mt-1 inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-medium',
                sent === targets.length ? 'bg-green-500/10 text-green-700 dark:text-green-400' : 'bg-sky-500/10 text-sky-700 dark:text-sky-400'
              )}
            >
              {sent === targets.length ? (
                <>
                  <CheckCircle2 className="size-3" /> WhatsApp sent
                </>
              ) : (
                `${sent}/${targets.length} sent`
              )}
            </span>
          )}
        </button>
        <div className="flex shrink-0 items-center">
          <Button variant="ghost" size="icon" aria-label={`Preview report card of ${s.name}`} onClick={() => setSheet(s)}>
            <FileText className="size-[18px] text-indigo-600 dark:text-indigo-400" />
          </Button>
          {targets.length > 0 && (
            <Button variant="ghost" size="icon" aria-label={`Send report card of ${s.name} on WhatsApp`} onClick={() => setSheet(s)}>
              <Send className="size-[18px] text-green-600 dark:text-green-400" />
            </Button>
          )}
        </div>
      </li>
    )
  }

  // ---- page state ------------------------------------------------------------------------------------------
  let state: React.ReactNode = null
  if (!scopeReady) state = null
  else if (rosterLoading && r == null) {
    state = (
      <ul className="space-y-2">
        {Array.from({ length: 5 }, (_, i) => (
          <li key={i}>
            <Skeleton className="h-16 w-full rounded-2xl" />
          </li>
        ))}
      </ul>
    )
  } else if (isUnavailableError(rosterError) && r == null) {
    state = (
      <EmptyBlock
        icon={<FileText className="size-7 text-muted-foreground" />}
        title="Report cards are not available yet"
        description="They will appear here after the next server update."
        action={{ label: 'Try again', onClick: () => void loadRoster() }}
      />
    )
  } else if (rosterError && r == null) {
    state = <ErrorBlock error={errorMessage(rosterError)} onRetry={() => void loadRoster()} />
  } else if (r == null || r.students.length === 0) {
    state = (
      <EmptyBlock
        icon={<Users className="size-7 text-muted-foreground" />}
        title="No students"
        description={
          scope === 'batch'
            ? 'This batch has no active students. Pick another batch or switch to all students.'
            : 'Report cards are made for students with an active enrollment. Enroll students in a batch to see them here.'
        }
        action={
          scope === 'batch'
            ? { label: admin ? 'Show all students' : 'Show all my students', onClick: () => setScope('all') }
            : { label: 'Refresh', onClick: () => void loadRoster() }
        }
      />
    )
  }
  const students = state == null && r ? r.students : []

  return (
    <div className="space-y-6">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
        <div>
          <h1 className="text-2xl font-bold tracking-tight text-foreground sm:text-3xl">Report Cards</h1>
          <p className="mt-1 text-sm text-muted-foreground">
            Monthly report cards for {admin ? 'every student' : 'your students'}: email the PDF to families or send it on WhatsApp with your note.
          </p>
        </div>
        <div className="flex flex-wrap gap-2">
          <Button asChild size="sm" variant="outline"><Link href={`/${role}/report-cards/remarks`}>Draft teacher remarks</Link></Button>
          <Button variant="outline" size="sm" onClick={refreshAll} disabled={running} aria-label="Refresh">
            <RefreshCw className={cn('size-4', (rosterLoading || batchesLoading) && 'animate-spin')} />
            Refresh
          </Button>
        </div>
      </div>

      <Card>
        <CardContent className="space-y-4 pt-6">
          <label className="block">
            <span className="mb-1.5 block text-xs font-medium text-muted-foreground">Month</span>
            <SelectField
              value={reportMonthKey(month)}
              disabled={running}
              aria-label="Month"
              onChange={(e) => {
                const next = months.find((x) => reportMonthKey(x) === e.target.value)
                if (next) setMonth(next)
              }}
            >
              {months.map((x) => (
                <option key={reportMonthKey(x)} value={reportMonthKey(x)}>
                  {reportMonthLabel(x)}
                </option>
              ))}
            </SelectField>
          </label>
          <div role="radiogroup" aria-label="Scope" className="grid grid-cols-2 gap-1 rounded-xl bg-muted p-1">
            {(
              [
                ['all', admin ? 'All students' : 'All my students'],
                ['batch', 'One batch'],
              ] as Array<[Scope, string]>
            ).map(([v, label]) => (
              <button
                key={v}
                type="button"
                role="radio"
                aria-checked={scope === v}
                disabled={running}
                onClick={() => {
                  if (!running && v !== scope) setScope(v)
                }}
                className={cn(
                  'h-9 rounded-lg text-sm font-medium transition-colors',
                  scope === v ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground',
                  running && 'opacity-60'
                )}
              >
                {label}
              </button>
            ))}
          </div>
          {scope === 'batch' && batchPicker()}
        </CardContent>
      </Card>

      {r && r.students.length > 0 && state == null && (
        <>
          {stats(r)}
          {emailCard(r)}
          <div>
            <h2 className="text-base font-semibold text-foreground">Students</h2>
            <p className="text-sm text-muted-foreground">Preview a report card, or send it on WhatsApp with your note</p>
          </div>
        </>
      )}

      {state ?? <ul className="space-y-2">{students.map((s) => studentRow(s, r!))}</ul>}

      <DialogBase open={confirmOpen} onOpenChange={setConfirmOpen} title="Send report cards" size="sm">
        <p className="text-sm text-muted-foreground">
          Email the {reportMonthLabel(month)} report card to {r?.students.length ?? 0} student{(r?.students.length ?? 0) === 1 ? '' : 's'} and their linked
          parents? Students already emailed for this month are skipped.
        </p>
        <DialogFooter>
          <Button variant="outline" onClick={() => setConfirmOpen(false)}>
            Cancel
          </Button>
          <Button onClick={() => r && void emailAll(r)}>
            <Mail className="size-4" />
            Send
          </Button>
        </DialogFooter>
      </DialogBase>

      {sheet && r && (
        <ReportSheet
          student={sheet}
          month={month}
          targets={r.targets[sheet.id] ?? []}
          sentHere={sentHere}
          markSent={(key, on) =>
            setSentHere((prev) => {
              const next = new Set(prev)
              if (on) next.add(key)
              else next.delete(key)
              return next
            })
          }
          cache={summaries.current}
          tracking={r.tracking}
          uid={uid}
          admin={admin}
          onClose={() => setSheet(null)}
        />
      )}
    </div>
  )
}

function EmptyBlock({ icon, title, description, action }: { icon: React.ReactNode; title: string; description: string; action?: { label: string; onClick: () => void } }) {
  return (
    <Card>
      <CardContent className="flex flex-col items-center px-6 py-12 text-center">
        <div className="mb-4 flex size-14 items-center justify-center rounded-full bg-muted">{icon}</div>
        <h3 className="text-lg font-semibold text-foreground">{title}</h3>
        <p className="mt-1 max-w-sm text-sm text-muted-foreground">{description}</p>
        {action && (
          <Button variant="outline" className="mt-6" onClick={action.onClick}>
            {action.label}
          </Button>
        )}
      </CardContent>
    </Card>
  )
}

function ErrorBlock({ error, onRetry }: { error: string; onRetry: () => void }) {
  return (
    <Card>
      <CardContent className="flex flex-col items-center px-6 py-12 text-center">
        <h3 className="text-lg font-semibold text-foreground">Something went wrong</h3>
        <p className="mt-1 max-w-sm text-sm text-muted-foreground">{error}</p>
        <Button className="mt-6" onClick={onRetry}>
          <RefreshCw className="size-4" />
          Try again
        </Button>
      </CardContent>
    </Card>
  )
}

/** Best effort, like the app: the roster flags this number as messaged next time. */
async function recordWhatsAppSend(studentId: string, m: ReportMonth, phone: string, uid: string): Promise<void> {
  try {
    await createClient()
      .from('report_card_sends')
      .insert({ student_id: studentId, month: m.month, year: m.year, channel: 'whatsapp', status: 'sent', recipient: phone, sent_by: uid })
  } catch {
    // A missing table / RLS policy only means the flag stays on this device for now.
  }
}

/** Preview + WhatsApp hand-off for one student: the month's numbers, the PDF, the teacher's note and one send button per phone. */
function ReportSheet(props: {
  student: RosterStudent
  month: ReportMonth
  targets: RosterTarget[]
  sentHere: Set<string>
  markSent: (key: string, on: boolean) => void
  cache: Map<string, ReportCardSummary>
  tracking: boolean
  uid: string
  admin: boolean
  onClose: () => void
}) {
  const { student, month, targets, sentHere, markSent, cache, tracking, uid, admin, onClose } = props
  const key = `${month.year}-${month.month}|${student.id}`
  const [s, setS] = useState<ReportCardSummary | null>(() => cache.get(key) ?? null)
  const [error, setError] = useState<unknown>(null)
  const [attempt, setAttempt] = useState(0)
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState<string | null>(null)

  useEffect(() => {
    const hit = cache.get(key)
    if (hit) {
      setS(hit)
      return
    }
    let active = true
    setError(null)
    api<Record<string, unknown>>(`/api/report-cards/pdf?studentId=${encodeURIComponent(student.id)}&month=${month.month}&year=${month.year}&format=json`)
      .then((j) => {
        const parsed = parseReportCardSummary(j)
        cache.set(key, parsed)
        if (active) setS(parsed)
      })
      .catch((e) => {
        if (active) setError(e)
      })
    return () => {
      active = false
    }
  }, [key, attempt, cache, student.id, month.month, month.year])

  const send = async (t: RosterTarget) => {
    if (busy || !s) return
    const was = t.sent || sentHere.has(t.key)
    setBusy(t.key)
    if (!was) markSent(t.key, true)
    const text = reportCardWhatsAppMessage({ relation: t.relation, contactName: t.contactName, s, note, noteLabel: admin ? 'Note' : "Tutor's note" })
    const link = whatsAppLink(t.phone, text)
    const ok = link ? openLink(link) : false
    setBusy(null)
    if (!ok) {
      if (!was) markSent(t.key, false)
      toast.error('Could not open WhatsApp', { description: `Check the number ${t.phone}.` })
      return
    }
    if (!was && tracking) void recordWhatsAppSend(t.studentId, month, t.phone, uid)
  }

  const figure = (label: string, value: string) => (
    <div className="rounded-xl bg-muted p-3">
      <div className={cn('truncate text-lg font-bold text-foreground', tabular)}>{value}</div>
      <div className="truncate text-xs text-muted-foreground">{label}</div>
    </div>
  )
  const late = s?.lateCount ?? 0
  const downloadUrl = `/api/report-cards/pdf?studentId=${encodeURIComponent(student.id)}&month=${month.month}&year=${month.year}&download=1`

  return (
    <DialogBase open onOpenChange={(open) => !open && onClose()} title={student.name} description={`${reportMonthLabel(month)} report card`} size="lg">
      {!s && error ? (
        <ErrorBlock error={isUnavailableError(error) ? 'Report cards are not available yet.' : errorMessage(error)} onRetry={() => setAttempt((a) => a + 1)} />
      ) : !s ? (
        <div className="space-y-3">
          <div className="grid grid-cols-2 gap-2">
            <Skeleton className="h-16 rounded-xl" />
            <Skeleton className="h-16 rounded-xl" />
            <Skeleton className="h-16 rounded-xl" />
            <Skeleton className="h-16 rounded-xl" />
          </div>
          <Skeleton className="h-10 w-full rounded-xl" />
          <Skeleton className="h-10 w-full rounded-xl" />
        </div>
      ) : (
        <div className="space-y-4">
          <div className="grid grid-cols-2 gap-2">
            {figure(late > 0 ? `Attendance · ${late} late` : 'Attendance', s.attendancePercent == null ? '—' : `${fmtNum(s.attendancePercent)}%`)}
            {figure('Average', s.averagePercent == null ? '—' : `${fmtNum(s.averagePercent)}%`)}
            {figure('Grade', s.grade)}
            {figure('Fee', s.feeStatus)}
          </div>
          {s.summary.trim() && <p className="text-sm text-foreground">{s.summary.trim()}</p>}
          <div className="grid grid-cols-1 gap-2 sm:grid-cols-2">
            <Button variant="outline" className="w-full" disabled={!s.link} onClick={() => s.link && openLink(s.link)}>
              <FileText className="size-4" />
              Open PDF
            </Button>
            <Button variant="outline" className="w-full" asChild>
              <a href={downloadUrl} download>
                <Download className="size-4" />
                Download PDF
              </a>
            </Button>
          </div>
          <label className="block">
            <span className="mb-1.5 block text-xs font-medium text-muted-foreground">Your note (optional)</span>
            <Input
              value={note}
              maxLength={140}
              placeholder="One line for the family, e.g. Great progress in algebra!"
              onChange={(e) => setNote(e.target.value)}
            />
            <span className="mt-1 block text-xs text-muted-foreground">Added to the WhatsApp message only.</span>
          </label>
          {targets.length === 0 ? (
            <p className="text-xs text-muted-foreground">No parent or student phone number on file for WhatsApp.</p>
          ) : (
            <ul className="space-y-2">
              {targets.map((t) => {
                const sent = t.sent || sentHere.has(t.key)
                const valid = toWhatsAppNumber(t.phone) != null
                return (
                  <li key={t.key} className="flex items-center gap-3 rounded-xl border border-border/60 px-3 py-2">
                    <div className="min-w-0 flex-1">
                      <div className="truncate text-sm font-medium text-foreground">
                        {t.contactName} · {t.relation}
                      </div>
                      <div className="truncate text-xs text-muted-foreground">{valid ? t.phone : `${t.phone} · invalid number`}</div>
                      {sent && (
                        <span className="mt-1 inline-flex items-center gap-1 rounded-full bg-green-500/10 px-2 py-0.5 text-[11px] font-medium text-green-700 dark:text-green-400">
                          <CheckCircle2 className="size-3" /> Sent
                        </span>
                      )}
                    </div>
                    <Button
                      variant="ghost"
                      size="icon"
                      aria-label={`${sent ? 'Send again' : 'Send'} to ${t.contactName} on WhatsApp`}
                      disabled={!valid || busy != null}
                      onClick={() => void send(t)}
                    >
                      {sent ? (
                        <RotateCcw className={cn('size-[18px]', valid ? 'text-green-600 dark:text-green-400' : 'text-muted-foreground')} />
                      ) : (
                        <Send className={cn('size-[18px]', valid ? 'text-green-600 dark:text-green-400' : 'text-muted-foreground')} />
                      )}
                    </Button>
                  </li>
                )
              })}
            </ul>
          )}
          {!tracking && <p className="text-xs text-muted-foreground">Sends are not saved until the next server update.</p>}
        </div>
      )}
    </DialogBase>
  )
}
