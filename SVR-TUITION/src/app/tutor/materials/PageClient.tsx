'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { FileText, FileUp, FolderUp, Loader2, Trash2 } from 'lucide-react'
import { toast } from 'sonner'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Textarea } from '@/components/ui/textarea'
import { SelectField } from '@/components/ui/select-field'
import { DialogBase, DialogFooter, DialogSection } from '@/components/ui/DialogBase'
import { PageState } from '@/components/ui/PageState'
import { ListSkeleton } from '@/components/ui/skeleton'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { formatRelativeTime } from '@/lib/fee-format'
import { resolveStoredFileUrl } from '@/lib/stored-file-url'
import { MATERIAL_ACCEPT, uploadMaterial, validateMaterialFile } from '@/lib/upload-material'
import { cn } from '@/lib/utils'

interface BatchLite {
  id: string
  name: string
  subject: string
}

interface BatchMaterial {
  id: string
  batch_id: string
  uploaded_by: string
  title: string
  description: string | null
  file_url: string
  file_name: string | null
  created_at: string | null
}

interface MaterialsData {
  batches: BatchLite[]
  materials: BatchMaterial[]
}

const PAGE = 20

/** Port of the Flutter app's screens/tutor/materials_screen.dart (batch notes / worksheets). */
export default function TutorMaterialsPageClient() {
  const supabase = createClient()
  const searchParams = useSearchParams()
  const deepLinkBatch = searchParams.get('batch') ?? searchParams.get('batchId')

  const [uid, setUid] = useState<string | null>(null)
  const [data, setData] = useState<MaterialsData | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [batchFilter, setBatchFilter] = useState(deepLinkBatch || 'all')
  const [limit, setLimit] = useState(PAGE)
  const [uploadOpen, setUploadOpen] = useState(false)

  const fetchData = useCallback(async () => {
    const {
      data: { user },
    } = await supabase.auth.getUser()
    if (!user) {
      setLoading(false)
      return
    }
    setUid(user.id)
    const cacheKey = `offline:tutor-materials:${user.id}`
    const cached = await readOfflineCache<MaterialsData>(cacheKey)
    if (cached) {
      setData(cached)
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) return
    }
    try {
      const { data: links, error: linkErr } = await supabase.from('batch_tutors').select('batches:batch_id(id, name, subject, is_active)').eq('tutor_id', user.id)
      if (linkErr) throw linkErr
      const batches: BatchLite[] = []
      for (const l of (links ?? []) as Array<{ batches: any }>) {
        const b = Array.isArray(l.batches) ? l.batches[0] : l.batches
        if (!b || b.is_active !== true) continue
        batches.push({ id: String(b.id ?? ''), name: String(b.name ?? ''), subject: String(b.subject ?? '') })
      }
      let materials: BatchMaterial[] = []
      if (batches.length) {
        const { data: rows, error: matErr } = await supabase
          .from('batch_materials')
          .select('*')
          .in('batch_id', batches.map((b) => b.id))
          .order('created_at', { ascending: false })
          .limit(200)
        if (matErr) throw matErr
        materials = (rows ?? []) as BatchMaterial[]
      }
      const next = { batches, materials }
      setData(next)
      setError(null)
      await writeOfflineCache(cacheKey, next, 20 * 60 * 1000)
    } catch (err) {
      if (!cached) setError(err instanceof Error ? err.message : 'Could not load materials')
    } finally {
      setLoading(false)
    }
  }, [supabase])

  useEffect(() => {
    fetchData()
  }, [fetchData])
  useOnlineSync(fetchData)

  const batches = useMemo(() => data?.batches ?? [], [data])
  const batchMap = useMemo(() => new Map(batches.map((b) => [b.id, b])), [batches])
  // A deep link can carry a batch this tutor is not linked to; leaving the filter on it shows
  // "Nothing shared yet" with no way back.
  useEffect(() => {
    if (data && batchFilter !== 'all' && !batchMap.has(batchFilter)) setBatchFilter('all')
  }, [batchMap, data, batchFilter])
  const list = useMemo(() => (data?.materials ?? []).filter((m) => batchFilter === 'all' || m.batch_id === batchFilter), [data, batchFilter])
  useEffect(() => setLimit(PAGE), [list])
  const visible = list.slice(0, limit)
  const remaining = Math.max(0, list.length - limit)

  const remove = async (m: BatchMaterial) => {
    if (!window.confirm(`Remove "${m.title}" for the whole batch?`)) return
    const { error: delErr } = await supabase.from('batch_materials').delete().eq('id', m.id)
    if (delErr) {
      toast.error(delErr.message || 'Could not remove material')
      return
    }
    toast.success('Removed')
    await fetchData()
  }

  const open = async (m: BatchMaterial) => {
    try {
      // Storage fallbacks are stored as 7-day signed URLs, so a file older than a week stops opening.
      // Mint a fresh short-lived link with the viewer's session instead.
      const url = await resolveStoredFileUrl(supabase, m.file_url)
      window.open(url, '_blank', 'noopener,noreferrer')
    } catch (err) {
      toast.error(err instanceof Error && err.message ? err.message : 'Could not open file')
    }
  }

  return (
    <div className="space-y-6">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-cyan-50 via-white to-sky-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-cyan-500/10 blur-3xl" />
        <div className="relative flex flex-wrap items-start justify-between gap-3">
          <div className="min-w-0">
            <h1 className="text-2xl font-bold tracking-tight text-foreground sm:text-3xl">Class Materials</h1>
            <p className="mt-1 text-sm text-muted-foreground">Notes, worksheets and PDFs for your batches</p>
          </div>
          <Button size="sm" className="rounded-xl" onClick={() => setUploadOpen(true)} disabled={batches.length === 0}>
            <FolderUp className="h-4 w-4" /> Upload
          </Button>
        </div>
      </section>

      {loading && !data ? (
        <ListSkeleton />
      ) : error && !data ? (
        <PageState isError error={error} onRetry={fetchData} />
      ) : !data || batches.length === 0 ? (
        <PageState isEmpty emptyTitle="No batches assigned" emptyDescription="Ask an admin to link you to a batch first." />
      ) : (
        <>
          <SelectField value={batchFilter} onChange={(e) => setBatchFilter(e.target.value)} aria-label="Filter by batch" className="md:max-w-sm">
            <option value="all">All batches</option>
            {batches.map((b) => (
              <option key={b.id} value={b.id}>
                {b.name} · {b.subject}
              </option>
            ))}
          </SelectField>

          {list.length === 0 ? (
            <PageState isEmpty emptyTitle="Nothing shared yet" emptyDescription="Upload notes or worksheets and every student in the batch gets notified." emptyAction={{ label: 'Upload', onClick: () => setUploadOpen(true), icon: <FolderUp className="h-4 w-4" /> }} />
          ) : (
            <Card>
              <CardHeader className="pb-2">
                <CardTitle className="text-base">
                  {list.length} file{list.length === 1 ? '' : 's'}
                </CardTitle>
              </CardHeader>
              <CardContent className="divide-y divide-border">
                {visible.map((m) => (
                  <div key={m.id} className="flex items-center gap-3 py-3">
                    <button type="button" onClick={() => open(m)} className="flex min-w-0 flex-1 items-center gap-3 text-left">
                      <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-muted">
                        <FileText className="h-4 w-4 text-primary" />
                      </span>
                      <span className="min-w-0">
                        <span className="block truncate text-sm font-medium text-foreground">{m.title}</span>
                        <span className="block truncate text-xs text-muted-foreground">
                          {batchMap.get(m.batch_id)?.name ?? 'Batch'} · {formatRelativeTime(m.created_at ?? '')}
                          {m.description ? ` · ${m.description}` : ''}
                        </span>
                      </span>
                    </button>
                    {m.uploaded_by === uid && (
                      <Button type="button" variant="ghost" size="icon-sm" aria-label="Remove material" onClick={() => remove(m)}>
                        <Trash2 className="h-4 w-4 text-destructive" />
                      </Button>
                    )}
                  </div>
                ))}
                {remaining > 0 && (
                  <div className="pt-3">
                    <Button type="button" variant="outline" size="sm" className="w-full rounded-xl" onClick={() => setLimit((n) => n + PAGE)}>
                      Show {Math.min(PAGE, remaining)} more ({remaining} remaining)
                    </Button>
                  </div>
                )}
              </CardContent>
            </Card>
          )}
        </>
      )}

      <UploadMaterialDialog
        open={uploadOpen}
        onOpenChange={setUploadOpen}
        uid={uid}
        batches={batches}
        batchMap={batchMap}
        initialBatchId={batchFilter !== 'all' ? batchFilter : batches[0]?.id ?? ''}
        onSaved={fetchData}
      />
    </div>
  )
}

interface UploadMaterialDialogProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  uid: string | null
  batches: BatchLite[]
  batchMap: Map<string, BatchLite>
  initialBatchId: string
  onSaved: () => Promise<void> | void
}

function UploadMaterialDialog({ open, onOpenChange, uid, batches, batchMap, initialBatchId, onSaved }: UploadMaterialDialogProps) {
  const supabase = createClient()
  const [batchId, setBatchId] = useState(initialBatchId)
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const [file, setFile] = useState<File | null>(null)
  const [saving, setSaving] = useState(false)
  const fileRef = useRef<HTMLInputElement>(null)

  useEffect(() => {
    if (!open) return
    setBatchId(initialBatchId)
    setTitle('')
    setDescription('')
    setFile(null)
    setSaving(false)
  }, [open, initialBatchId])

  const pick = (f: File | null) => {
    if (!f) return
    const problem = validateMaterialFile(f)
    if (problem) {
      toast.error(problem)
      return
    }
    setFile(f)
    if (!title) setTitle(f.name.replace(/\.[^.]+$/, ''))
  }

  const submit = async () => {
    if (!batchId) {
      toast.error('Choose a batch')
      return
    }
    if (!file) {
      toast.error('Attach a file')
      return
    }
    if (!title.trim()) {
      toast.error('Enter a title')
      return
    }
    if (!uid) {
      toast.error('Not authenticated')
      return
    }
    setSaving(true)
    try {
      const up = await uploadMaterial(supabase, file, batchId)
      const { error: insErr } = await supabase.from('batch_materials').insert({
        batch_id: batchId,
        uploaded_by: uid,
        title: title.trim(),
        description: description.trim() || null,
        file_url: up.url,
        file_name: up.fileName || file.name,
      })
      if (insErr) throw new Error(insErr.message)
      // Notify + push the batch; failure here must not undo the upload.
      fetch('/api/notifications/send', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          title: 'New class material',
          message: `${title.trim()} (${batchMap.get(batchId)?.name ?? 'your batch'})`,
          recipients: `batch:${batchId}`,
          type: 'announcement',
          link: '/student/materials',
        }),
      })
        .then((r) => {
          if (!r.ok) toast.info('Uploaded, but students were not notified.')
        })
        .catch(() => toast.info('Uploaded, but students were not notified.'))
      toast.success('Material shared with the batch')
      onOpenChange(false)
      await onSaved()
    } catch (err) {
      toast.error(err instanceof Error && err.message ? err.message : 'Upload failed')
    } finally {
      setSaving(false)
    }
  }

  return (
    <DialogBase open={open} onOpenChange={(v) => (!v && saving ? undefined : onOpenChange(v))} title="Upload material" description="Students in the batch get a notification" size="md">
      <DialogSection>
        <div className="grid gap-2">
          <Label htmlFor="material-batch">
            Batch <span className="text-destructive">*</span>
          </Label>
          <SelectField id="material-batch" value={batchId} onChange={(e) => setBatchId(e.target.value)}>
            {!batchId && <option value="">Choose batch</option>}
            {batches.map((b) => (
              <option key={b.id} value={b.id}>
                {b.name} · {b.subject}
              </option>
            ))}
          </SelectField>
        </div>

        <input
          ref={fileRef}
          type="file"
          accept={MATERIAL_ACCEPT}
          className="hidden"
          onChange={(e) => {
            pick(e.target.files?.[0] ?? null)
            e.target.value = ''
          }}
        />
        <button
          type="button"
          onClick={() => fileRef.current?.click()}
          className={cn('flex w-full flex-col items-center gap-1.5 rounded-xl border-2 border-dashed border-border bg-muted/40 p-6 text-center transition hover:bg-muted/70', file && 'border-primary/40')}
        >
          {file ? <FileText className="h-7 w-7 text-primary" /> : <FileUp className="h-7 w-7 text-muted-foreground" />}
          <span className="line-clamp-2 break-all text-sm font-medium text-foreground">{file ? file.name : 'Tap to attach PDF, DOC or image'}</span>
        </button>

        <div className="grid gap-2">
          <Label htmlFor="material-title">
            Title <span className="text-destructive">*</span>
          </Label>
          <Input id="material-title" value={title} onChange={(e) => setTitle(e.target.value)} placeholder="e.g. Chapter 3 notes" className="rounded-xl" />
        </div>
        <div className="grid gap-2">
          <Label htmlFor="material-description">Description</Label>
          <Textarea id="material-description" value={description} onChange={(e) => setDescription(e.target.value)} placeholder="Optional" className="min-h-[72px] rounded-xl" />
        </div>
      </DialogSection>

      <DialogFooter>
        <Button type="button" variant="outline" className="rounded-xl" onClick={() => !saving && onOpenChange(false)} disabled={saving}>
          Cancel
        </Button>
        <Button type="button" className="rounded-xl" onClick={submit} disabled={saving}>
          {saving ? (
            <>
              <Loader2 className="h-4 w-4 animate-spin" /> Uploading...
            </>
          ) : (
            'Share'
          )}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}
