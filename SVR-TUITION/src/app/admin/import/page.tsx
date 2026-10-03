'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { Download, FileSpreadsheet, FileUp, FileX, Layers, Upload } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { Input } from '@/components/ui/input'
import { PageState } from '@/components/ui/PageState'
import { Skeleton } from '@/components/ui/skeleton'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { useDebouncedValue } from '@/hooks/use-debounced-search'
import { getTodayIST } from '@/lib/date-utils'
import { createClient } from '@/lib/supabase/client'
import { cn } from '@/lib/utils'
import {
  decodeCsvBytes,
  importCreateBody,
  importErrorReportCsv,
  importRowReady,
  importTemplateCsv,
  normalizeBatchName,
  parseStudentCsv,
  runPool,
  validateImport,
  type ImportBatch,
  type ImportOutcome,
  type ImportResult,
  type ImportRow,
  type ParsedImport,
} from '@/lib/student-import'

// ───────────────────────────── Dry-run context (existing accounts, batches) ─────────────────────────────

interface Ctx {
  batches: Record<string, ImportBatch>
  existing: Set<string>
}

/**
 * Lower-cased emails among `emails` that already have a profile. `in.()` lists go 200 at a time; the original
 * and lower-cased spellings are both sent because profiles.email keeps whatever case the account was created with.
 */
async function existingEmails(emails: Iterable<string>): Promise<Set<string>> {
  const supabase = createClient()
  const values = [...new Set([...emails].flatMap((e) => [e, e.toLowerCase()]))].filter((e) => e.length > 0)
  const chunks: string[][] = []
  for (let i = 0; i < values.length; i += 200) chunks.push(values.slice(i, i + 200))
  const res = await Promise.all(
    chunks.map(async (c) => {
      const { data, error } = await supabase.from('profiles').select('email').in('email', c)
      if (error) throw error
      return (data as Array<{ email: string | null }>) || []
    })
  )
  return new Set(res.flat().map((r) => (r.email ?? '').toLowerCase()))
}

/** Active batches named in the file, with seats left (capacity − active enrolments). */
async function matchBatches(lowerNames: Set<string>): Promise<Record<string, ImportBatch>> {
  if (lowerNames.size === 0) return {}
  const supabase = createClient()
  const { data, error } = await supabase.from('batches').select('id, name, capacity').eq('is_active', true)
  if (error) throw error
  const rows = (data as Array<{ id: string; name: string | null; capacity: number | null }>) || []
  const matched = rows.filter((b) => lowerNames.has(normalizeBatchName(b.name ?? '').toLowerCase()))
  const counts = await Promise.all(
    matched.map(async (b) => {
      const { count, error: countError } = await supabase.from('enrollments').select('id', { count: 'exact', head: true }).eq('batch_id', b.id).eq('is_active', true)
      return countError ? null : count
    })
  )
  const out: Record<string, ImportBatch> = {}
  matched.forEach((b, i) => {
    const n = counts[i]
    out[normalizeBatchName(b.name ?? '').toLowerCase()] = {
      id: b.id,
      name: b.name ?? '',
      seatsLeft: n === null || n === undefined ? null : Math.max((b.capacity ?? 0) - n, 0),
    }
  })
  return out
}

function errorMessage(e: unknown, fallback: string): string {
  if (e instanceof Error && e.message) return e.message
  if (e && typeof e === 'object' && 'message' in e && typeof (e as { message: unknown }).message === 'string') return (e as { message: string }).message
  return fallback
}

function downloadText(content: string, name: string) {
  const blob = new Blob([content], { type: 'text/csv;charset=utf-8;' })
  const url = URL.createObjectURL(blob)
  const a = document.createElement('a')
  a.href = url
  a.download = name
  a.style.visibility = 'hidden'
  document.body.appendChild(a)
  a.click()
  document.body.removeChild(a)
  URL.revokeObjectURL(url)
}

// ───────────────────────────── Screen ─────────────────────────────

type Results = Record<number, ImportResult | undefined>

export default function AdminImportPage() {
  const fileInput = useRef<HTMLInputElement | null>(null)
  const [fileName, setFileName] = useState<string | null>(null)
  const [parsed, setParsed] = useState<ParsedImport | null>(null)
  const [ctx, setCtx] = useState<Ctx | null>(null)
  const [ctxError, setCtxError] = useState<unknown>(null)
  const [busy, setBusy] = useState(false)
  const [errorsOnly, setErrorsOnly] = useState(false)
  const [results, setResults] = useState<Results>({})
  const [running, setRunning] = useState(false)
  const [cancelling, setCancelling] = useState(false)
  const [finished, setFinished] = useState(false)
  const [confirmOpen, setConfirmOpen] = useState(false)
  const abort = useRef<AbortController | null>(null)
  const [pw, setPw] = useState('')
  const defaultPw = useDebouncedValue(pw, 300)
  const today = useMemo(() => getTodayIST(), [])

  useEffect(() => () => abort.current?.abort(), [])

  // Leaving mid-import: the browser asks first.
  useEffect(() => {
    if (!running) return
    const onUnload = (e: BeforeUnloadEvent) => {
      e.preventDefault()
    }
    window.addEventListener('beforeunload', onUnload)
    return () => window.removeEventListener('beforeunload', onUnload)
  }, [running])

  const rows = useMemo<ImportRow[]>(() => {
    if (!parsed || !ctx || parsed.fatal) return []
    return validateImport(parsed.records, { batchesByName: ctx.batches, existingEmails: ctx.existing, defaultPassword: defaultPw, today })
  }, [parsed, ctx, defaultPw, today])
  const readyCount = useMemo(() => rows.filter(importRowReady).length, [rows])
  const visible = useMemo(() => (errorsOnly ? rows.filter((r) => !importRowReady(r) || results[r.line]?.message) : rows), [rows, errorsOnly, results])
  const needsDefaultPw = parsed?.records.some((r) => !(r.fields.password ?? '')) ?? false

  const check = useCallback(async (p: ParsedImport) => {
    if (p.fatal) return
    setBusy(true)
    setCtxError(null)
    try {
      const emails = new Set(p.records.map((r) => (r.fields.email ?? '').trim()).filter(Boolean))
      const batchNames = new Set(p.records.map((r) => normalizeBatchName(r.fields.batch ?? '').toLowerCase()).filter(Boolean))
      const [existing, batches] = await Promise.all([existingEmails(emails), matchBatches(batchNames)])
      setCtx({ existing, batches })
    } catch (e) {
      console.error(e)
      setCtxError(e)
    } finally {
      setBusy(false)
    }
  }, [])

  const onFile = useCallback(
    async (file: File) => {
      const ext = file.name.toLowerCase().split('.').pop()
      if (ext !== 'csv' && ext !== 'txt') {
        toast.error('Choose a .csv file', { description: 'In Excel or Google Sheets: File → Save as / Download → CSV.' })
        return
      }
      setBusy(true)
      try {
        const text = decodeCsvBytes(await file.arrayBuffer())
        const p = parseStudentCsv(text)
        setFileName(file.name)
        setParsed(p)
        setCtx(null)
        setResults({})
        setFinished(false)
        setErrorsOnly(false)
        if (p.fatal) {
          setBusy(false)
          return
        }
        await check(p)
      } catch (e) {
        console.error(e)
        toast.error(errorMessage(e, 'Could not read the file'))
        setBusy(false)
      }
    },
    [check]
  )

  const pick = () => {
    if (fileInput.current) {
      fileInput.current.value = ''
      fileInput.current.click()
    }
  }

  const reset = () => {
    setFileName(null)
    setParsed(null)
    setCtx(null)
    setCtxError(null)
    setResults({})
    setFinished(false)
    setErrorsOnly(false)
  }

  const commit = async () => {
    const ready = rows.filter(importRowReady)
    if (ready.length === 0 || !parsed) return
    setConfirmOpen(false)
    const n = ready.length
    const ctl = new AbortController()
    abort.current = ctl
    setRunning(true)
    setCancelling(false)
    const live: Results = {}
    setResults({})
    const put = (line: number, r: ImportResult) => {
      live[line] = r
      setResults((prev) => ({ ...prev, [line]: r }))
    }

    const password = defaultPw
    await runPool(
      ready,
      3,
      async (r) => {
        put(r.line, { outcome: 'running' })
        let id: string | null = null
        try {
          const res = await fetch('/api/admin/users', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(importCreateBody(r, password)),
          })
          const json = await res.json().catch(() => ({}))
          if (!res.ok) throw new Error(json.error || 'Could not create the account')
          id = typeof json.user?.id === 'string' ? json.user.id : null
        } catch (e) {
          put(r.line, { outcome: 'failed', message: errorMessage(e, 'Could not create the account') })
          return
        }
        if (!r.batch || !id) {
          put(r.line, { outcome: 'created' })
          return
        }
        try {
          // Brand-new student: no earlier enrolment to reactivate, so a plain insert.
          const { error } = await createClient().from('enrollments').insert({ student_id: id, batch_id: r.batch.id, is_active: true })
          if (error) throw error
          put(r.line, { outcome: 'enrolled' })
        } catch (e) {
          put(r.line, { outcome: 'enrolFailed', message: `Account created, but enrolling in ${r.batch.name} failed: ${errorMessage(e, 'unknown error')}` })
        }
      },
      ctl.signal
    )
    for (const r of ready) {
      if (!live[r.line] || live[r.line]?.outcome === 'running') put(r.line, { outcome: 'cancelled', message: 'Cancelled before import' })
    }
    setRunning(false)
    setFinished(true)
    abort.current = null
    const vals = Object.values(live).filter((r): r is ImportResult => !!r)
    const created = vals.filter((r) => r.outcome === 'created' || r.outcome === 'enrolled' || r.outcome === 'enrolFailed').length
    const failed = vals.filter((r) => r.outcome === 'failed' || r.outcome === 'enrolFailed').length
    if (failed === 0 && !ctl.signal.aborted) {
      toast.success(`Imported ${created} student${created === 1 ? '' : 's'}`)
    } else {
      toast.info(`Imported ${created} of ${n}`, { description: failed > 0 ? `${failed} need attention — download the error report.` : 'Import cancelled.' })
    }
  }

  const p = parsed
  const hasErrors = rows.length !== readyCount || Object.values(results).some((r) => r?.message)
  const done = Object.values(results).filter((r) => r && r.outcome !== 'running').length
  const problems = p?.problems ?? []
  const noun = `student account${readyCount === 1 ? '' : 's'}`

  const sidebar = (
    <div className="space-y-4">
      {p === null && !busy && (
        <>
          <PageState
            isEmpty
            emptyTitle="Import students from a CSV"
            emptyDescription="Columns: Full Name, Email, Password, Phone, Parent Phone, Batch (and more in the template). Nothing is created until you review the dry run."
            emptyAction={{ label: 'Choose CSV file', onClick: pick, icon: <FileUp className="h-4 w-4" /> }}
            className="min-h-0"
          />
          <div className="flex justify-center">
            <Button type="button" variant="ghost" size="sm" onClick={() => downloadText(importTemplateCsv, 'student_import_template.csv')}>
              <Download className="h-4 w-4 text-primary" />
              Download template
            </Button>
          </div>
        </>
      )}
      {p !== null && (
        <div className="flex items-center gap-3 rounded-2xl border border-border/50 bg-card p-4">
          <FileSpreadsheet className="h-[22px] w-[22px] shrink-0 text-primary" />
          <p className="min-w-0 flex-1 truncate text-sm font-medium">{fileName ?? 'CSV file'}</p>
          <Button type="button" size="sm" variant="outline" disabled={running} onClick={() => (finished ? reset() : pick())}>
            Change
          </Button>
        </div>
      )}
      {p?.fatal && (
        <PageState
          isEmpty
          emptyTitle="Cannot import this file"
          emptyDescription={p.fatal}
          emptyAction={{ label: 'Choose another file', onClick: pick, icon: <FileX className="h-4 w-4" /> }}
          className="min-h-0"
        />
      )}
      {p !== null && problems.length > 0 && <ImportProblemsCard problems={problems} />}
      {p !== null && !p.fatal && needsDefaultPw && !finished && (
        <div className="space-y-1.5">
          <label htmlFor="default-password" className="text-sm font-medium">
            Default password
          </label>
          <Input id="default-password" value={pw} onChange={(e) => setPw(e.target.value)} disabled={running} autoComplete="off" />
          <p className="text-xs text-muted-foreground">Used for rows without a password (min 6 characters). Share it with those students.</p>
        </div>
      )}
      {busy && (
        <div className="space-y-2">
          {Array.from({ length: 3 }).map((_, i) => (
            <Skeleton key={i} className="h-16 w-full rounded-2xl" />
          ))}
        </div>
      )}
      {!busy && ctxError !== null && p && (
        <div className="rounded-2xl border border-destructive/30 bg-destructive/5 p-4 text-sm">
          <p className="font-semibold">Could not check the file against existing accounts</p>
          <p className="mt-1 text-muted-foreground">{errorMessage(ctxError, 'Unknown error')}</p>
          <Button type="button" size="sm" variant="outline" className="mt-3" onClick={() => void check(p)}>
            Try again
          </Button>
        </div>
      )}
      {rows.length > 0 && (
        <>
          <ImportCounts total={rows.length} ready={readyCount} results={results} />
          {hasErrors && (
            <div className="flex flex-wrap items-center gap-2">
              <Chip selected={!errorsOnly} onClick={() => setErrorsOnly(false)}>
                All rows
              </Chip>
              <Chip selected={errorsOnly} onClick={() => setErrorsOnly(true)}>
                Errors only
              </Chip>
              <Button type="button" size="sm" variant="ghost" onClick={() => downloadText(importErrorReportCsv(rows, results), `student_import_errors_${getTodayIST()}.csv`)}>
                <Download className="h-4 w-4 text-primary" />
                Error report
              </Button>
            </div>
          )}
        </>
      )}
    </div>
  )

  const list =
    rows.length > 0 ? (
      visible.length === 0 ? (
        <PageState isEmpty emptyTitle="No rows with errors" emptyDescription="Every row is ready to import." className="min-h-0" />
      ) : (
        <div className="space-y-2">
          {visible.map((r) => (
            <ImportRowTile key={r.line} row={r} result={results[r.line]} />
          ))}
        </div>
      )
    ) : null

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Import Students</h1>
        <p className="text-gray-500 dark:text-gray-400 mt-1">Create student accounts in bulk from a CSV and enrol them into batches.</p>
      </div>
      <input
        ref={fileInput}
        type="file"
        accept=".csv,.txt,text/csv"
        className="hidden"
        aria-label="Choose CSV file"
        onChange={(e) => {
          const f = e.target.files?.[0]
          if (f) void onFile(f)
        }}
      />

      {rows.length > 0 ? (
        <div className="grid gap-6 lg:grid-cols-[380px_1fr]">
          <div>{sidebar}</div>
          <div>{list}</div>
        </div>
      ) : (
        <div className="mx-auto max-w-2xl">{sidebar}</div>
      )}

      {rows.length > 0 && (
        <ImportCommitBar
          ready={readyCount}
          done={done}
          running={running}
          finished={finished}
          cancelling={cancelling}
          onImport={() => setConfirmOpen(true)}
          onCancel={() => {
            abort.current?.abort()
            setCancelling(true)
          }}
          onStartOver={reset}
        />
      )}

      <DialogBase
        open={confirmOpen}
        onOpenChange={setConfirmOpen}
        title={problems.length === 0 ? 'Import students' : 'Import despite file problems?'}
        size="sm"
      >
        {problems.length === 0 ? (
          <p className="text-sm text-muted-foreground">
            Create {readyCount} {noun}? Rows with errors are skipped.
          </p>
        ) : (
          <div className="space-y-3 text-sm text-muted-foreground">
            <p>
              The file had {problems.length} problem{problems.length === 1 ? '' : 's'}:
            </p>
            <ul className="list-disc space-y-1 pl-5">
              {problems.slice(0, 4).map((s) => (
                <li key={s}>{s}</li>
              ))}
              {problems.length > 4 && <li>…</li>}
            </ul>
            <p>
              Create the {readyCount} ready {noun} anyway?
            </p>
          </div>
        )}
        <DialogFooter>
          <Button type="button" variant="outline" onClick={() => setConfirmOpen(false)}>
            Cancel
          </Button>
          <Button type="button" variant={problems.length === 0 ? 'default' : 'destructive'} onClick={() => void commit()}>
            {problems.length === 0 ? 'Import' : 'Import anyway'}
          </Button>
        </DialogFooter>
      </DialogBase>
    </div>
  )
}

// ───────────────────────────── Pieces ─────────────────────────────

function Chip({ selected, onClick, children }: { selected: boolean; onClick: () => void; children: React.ReactNode }) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-pressed={selected}
      className={cn(
        'rounded-full border px-3.5 py-1.5 text-sm font-medium transition',
        selected ? 'border-primary bg-primary text-primary-foreground' : 'border-border bg-card text-foreground hover:bg-accent'
      )}
    >
      {children}
    </button>
  )
}

function ImportProblemsCard({ problems }: { problems: string[] }) {
  return (
    <div className="rounded-xl border border-amber-200 bg-amber-50 p-4 dark:border-amber-500/40 dark:bg-amber-500/10">
      <p className="text-sm font-medium text-amber-700 dark:text-amber-400">File problems — you will be asked to confirm before importing</p>
      <ul className="mt-1 space-y-0.5 text-xs text-amber-800 dark:text-amber-300">
        {problems.slice(0, 8).map((s) => (
          <li key={s}>• {s}</li>
        ))}
      </ul>
      {problems.length > 8 && <p className="mt-1 text-xs text-muted-foreground">…and {problems.length - 8} more</p>}
    </div>
  )
}

const countTone = {
  neutral: 'bg-muted text-foreground',
  success: 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400',
  destructive: 'bg-red-100 text-red-700 dark:bg-red-900/30 dark:text-red-400',
  primary: 'bg-primary/10 text-primary',
} as const

function Count({ label, value, tone }: { label: string; value: number; tone: keyof typeof countTone }) {
  return (
    <span className={cn('inline-flex min-h-8 items-center rounded-full px-3 py-1 text-sm font-medium tabular-nums', countTone[tone])}>
      {value} {label}
    </span>
  )
}

function ImportCounts({ total, ready, results }: { total: number; ready: number; results: Results }) {
  const vals = Object.values(results).filter((r): r is ImportResult => !!r)
  const count = (o: ImportOutcome[]) => vals.filter((r) => o.includes(r.outcome)).length
  const created = count(['created', 'enrolled', 'enrolFailed'])
  const failed = count(['failed'])
  return (
    <div className="flex flex-wrap gap-2">
      <Count label="rows" value={total} tone="neutral" />
      <Count label="ready" value={ready} tone="success" />
      <Count label="with errors" value={total - ready} tone={total === ready ? 'neutral' : 'destructive'} />
      {vals.length > 0 && (
        <>
          <Count label="created" value={created} tone="primary" />
          {failed > 0 && <Count label="failed" value={failed} tone="destructive" />}
        </>
      )}
    </div>
  )
}

function statusOf(row: ImportRow, res: ImportResult | undefined): { label: string; variant: 'success' | 'warning' | 'error' | 'info' | 'neutral' } {
  switch (res?.outcome) {
    case 'running':
      return { label: 'Importing…', variant: 'info' }
    case 'created':
      return { label: 'Created', variant: 'success' }
    case 'enrolled':
      return { label: 'Created + enrolled', variant: 'success' }
    case 'enrolFailed':
      return { label: 'Not enrolled', variant: 'warning' }
    case 'failed':
      return { label: 'Failed', variant: 'error' }
    case 'cancelled':
      return { label: 'Cancelled', variant: 'neutral' }
    default:
      return importRowReady(row) ? { label: 'Ready', variant: 'success' } : { label: 'Error', variant: 'error' }
  }
}

/** One dry-run / import row. */
function ImportRowTile({ row, result }: { row: ImportRow; result: ImportResult | undefined }) {
  const status = statusOf(row, result)
  const messages = [...row.errors, ...(result?.message ? [result.message] : [])]
  const name = row.fields.full_name
  const sub = [row.fields.email, row.fields.phone].filter(Boolean).join(' · ')
  return (
    <div className="rounded-2xl border border-border/50 bg-card p-4" aria-label={`Line ${row.line}, ${name || 'no name'}, ${status.label}`}>
      <div className="flex items-start gap-2">
        <span className="w-6 shrink-0 pt-0.5 text-xs tabular-nums text-muted-foreground">{row.line}</span>
        <div className="min-w-0 flex-1">
          <p className="truncate text-base font-semibold">{name || '(no name)'}</p>
          {sub && <p className="line-clamp-2 text-sm text-muted-foreground">{sub}</p>}
        </div>
        <StatusBadge status={status.label} variant={status.variant} />
      </div>
      {row.batch && (
        <p className="mt-1 flex items-center gap-1 text-xs text-muted-foreground">
          <Layers className="h-3.5 w-3.5" />
          <span className="truncate">{row.batch.name}</span>
        </p>
      )}
      {messages.map((m) => (
        <p key={m} className={cn('mt-1 text-xs', result?.outcome === 'enrolFailed' ? 'text-muted-foreground' : 'text-destructive')}>
          • {m}
        </p>
      ))}
    </div>
  )
}

function ImportCommitBar({
  ready,
  done,
  running,
  finished,
  cancelling,
  onImport,
  onCancel,
  onStartOver,
}: {
  ready: number
  done: number
  running: boolean
  finished: boolean
  cancelling: boolean
  onImport: () => void
  onCancel: () => void
  onStartOver: () => void
}) {
  const status = running
    ? cancelling
      ? 'Stopping after the current rows…'
      : `Importing ${done} of ${ready}`
    : finished
      ? `Import finished: ${done} of ${ready} processed`
      : ready === 0
        ? 'Fix the errors in the file to import'
        : `${ready} row${ready === 1 ? '' : 's'} ready. Rows with errors are skipped.`
  return (
    <div className="sticky bottom-[calc(env(safe-area-inset-bottom)+4rem)] z-30 -mx-2 rounded-2xl border border-border bg-card/95 shadow-lg backdrop-blur lg:bottom-0 lg:mx-0">
      <div className="space-y-2 px-4 py-3">
        {(running || finished) && (
          <div className="h-1.5 w-full overflow-hidden rounded-full bg-muted">
            <div className="h-full rounded-full bg-primary transition-[width]" style={{ width: `${ready === 0 ? 0 : (done / ready) * 100}%` }} />
          </div>
        )}
        <div className="flex items-center gap-3">
          <p className="min-w-0 flex-1 text-sm text-muted-foreground tabular-nums line-clamp-2">{status}</p>
          {running ? (
            <Button type="button" size="sm" variant="outline" disabled={cancelling} onClick={onCancel}>
              Cancel
            </Button>
          ) : finished ? (
            <Button type="button" size="sm" variant="outline" onClick={onStartOver}>
              New import
            </Button>
          ) : (
            <Button type="button" size="sm" disabled={ready === 0} onClick={onImport}>
              <Upload className="h-4 w-4" />
              Import {ready}
            </Button>
          )}
        </div>
      </div>
    </div>
  )
}
