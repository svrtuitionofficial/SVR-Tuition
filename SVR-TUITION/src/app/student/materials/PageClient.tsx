'use client'

import React, { useCallback, useEffect, useMemo, useState } from 'react'
import Link from 'next/link'
import { ArrowLeft, FileText, FolderDown, RefreshCw } from 'lucide-react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { PageState } from '@/components/ui/PageState'
import { ListSkeleton } from '@/components/ui/skeleton'
import { Button } from '@/components/ui/button'
import { formatRelativeTime } from '@/lib/relative-time'
import { openFileUrl } from '@/lib/open-file'
import { useWindowed } from '@/lib/use-windowed'
import { ShowMore } from '@/components/student-learning/ShowMore'
import { cn } from '@/lib/utils'

/** Row of `batch_materials` (supabase/migrations/20260911_batch_materials.sql). */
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

interface Data {
  batches: Record<string, string>
  materials: BatchMaterial[]
}

type EnrollmentRow = { batch_id: string; batches: { name: string } | { name: string }[] | null }

export default function StudentMaterialsPage() {
  const supabase = useMemo(() => createClient(), [])
  const [data, setData] = useState<Data | null>(null)
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const fetchData = useCallback(async (opts: { refresh?: boolean } = {}) => {
    if (opts.refresh) setRefreshing(true)
    try {
      let userId: string | null = null
      try {
        const { data: { user } } = await supabase.auth.getUser()
        userId = user?.id ?? null
        if (userId && typeof localStorage !== 'undefined') localStorage.setItem('svr:last-user-id', userId)
      } catch { /* offline */ }
      if (!userId && typeof localStorage !== 'undefined') userId = localStorage.getItem('svr:last-user-id')
      if (!userId) {
        setLoading(false)
        return
      }

      const cacheKey = `offline:student-materials:${userId}`
      const cached = await readOfflineCache<Data>(cacheKey)
      if (cached) {
        setData(cached)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }

      // Same queries as the Flutter screen: active enrollments (with batch name), then the newest 200 materials.
      const { data: enr, error: eErr } = await supabase
        .from('enrollments')
        .select('batch_id, batches:batch_id(name)')
        .eq('student_id', userId)
        .eq('is_active', true)
      if (eErr) throw eErr
      const batches: Record<string, string> = {}
      for (const r of (enr || []) as EnrollmentRow[]) {
        const b = Array.isArray(r.batches) ? r.batches[0] : r.batches
        batches[r.batch_id] = b?.name || 'Batch'
      }
      const ids = Object.keys(batches)
      let materials: BatchMaterial[] = []
      if (ids.length) {
        const { data: rows, error: mErr } = await supabase
          .from('batch_materials')
          .select('*')
          .in('batch_id', ids)
          .order('created_at', { ascending: false })
          .limit(200)
        if (mErr) throw mErr
        materials = (rows || []) as BatchMaterial[]
      }
      const next: Data = { batches, materials }
      setData(next)
      setError(null)
      await writeOfflineCache(cacheKey, next, 7 * 24 * 60 * 60 * 1000)
    } catch (err) {
      const msg = err instanceof Error ? err.message : (err as { message?: string })?.message || 'Unable to load materials right now.'
      setError(msg)
      if (data) toast.error('Unable to load materials right now.')
    } finally {
      setLoading(false)
      setRefreshing(false)
    }
  }, [supabase])

  useEffect(() => {
    fetchData()
  }, [fetchData])

  useOnlineSync(() => fetchData())

  const grouped = useMemo(() => {
    const g = new Map<string, BatchMaterial[]>()
    for (const mat of data?.materials ?? []) {
      const list = g.get(mat.batch_id)
      if (list) list.push(mat)
      else g.set(mat.batch_id, [mat])
    }
    return [...g.entries()]
  }, [data])

  return (
    <div className="space-y-4 max-w-2xl mx-auto pb-20">
      <div className="flex items-center justify-between gap-2">
        <Link
          href="/student"
          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-bold text-foreground bg-card hover:bg-muted border border-border transition-all active:scale-95 shrink-0"
        >
          <ArrowLeft className="w-3.5 h-3.5" />
          <span>Back</span>
        </Link>
        <Button
          type="button"
          variant="outline"
          size="icon-sm"
          aria-label="Refresh materials"
          onClick={() => fetchData({ refresh: true })}
          disabled={refreshing}
        >
          <RefreshCw className={cn('w-4 h-4', refreshing && 'animate-spin')} />
        </Button>
      </div>

      <div>
        <h1 className="text-2xl font-bold text-foreground">Class Materials</h1>
        <p className="text-sm text-muted-foreground">Notes and worksheets shared by your tutors</p>
      </div>

      {loading && !data ? (
        <ListSkeleton items={4} />
      ) : error && !data ? (
        <PageState isError error={error} onRetry={() => fetchData()} />
      ) : grouped.length === 0 ? (
        <div className="rounded-2xl border border-border bg-card p-8 text-center">
          <div className="mx-auto mb-4 flex h-14 w-14 items-center justify-center rounded-full bg-muted">
            <FolderDown className="h-6 w-6 text-muted-foreground" />
          </div>
          <h3 className="text-base font-semibold text-foreground">No materials yet</h3>
          <p className="mt-1 text-sm text-muted-foreground">Files your tutor shares with your batch will appear here.</p>
        </div>
      ) : (
        grouped.map(([batchId, items]) => (
          <MaterialsGroup key={batchId} title={data?.batches[batchId] || 'Batch'} materials={items} />
        ))
      )}
    </div>
  )
}

/** One batch's card. A batch can hold well over the row budget (200 cap per screen), so rows are paged with "Show more". */
function MaterialsGroup({ title, materials }: { title: string; materials: BatchMaterial[] }) {
  const windowed = useWindowed(materials)
  const rows = windowed.visible

  const open = (mat: BatchMaterial) => {
    try {
      openFileUrl(mat.file_url)
    } catch {
      toast.error('Could not open file')
    }
  }

  return (
    <section className="rounded-2xl border border-border bg-card p-4 shadow-sm">
      <header className="mb-2">
        <h2 className="text-base font-semibold text-foreground">{title}</h2>
        <p className="text-xs text-muted-foreground">
          {materials.length} file{materials.length === 1 ? '' : 's'}
        </p>
      </header>
      <ul className="divide-y divide-border">
        {rows.map((mat) => (
          <li key={mat.id}>
            <button
              type="button"
              onClick={() => open(mat)}
              className="flex w-full items-center gap-3 py-2.5 text-left rounded-lg hover:bg-muted/60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring/50 transition-colors"
            >
              <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-muted">
                <FileText className="h-[18px] w-[18px] text-primary" />
              </span>
              <span className="min-w-0 flex-1">
                <span className="block truncate text-sm font-semibold text-foreground">{mat.title}</span>
                <span className="block text-xs text-muted-foreground line-clamp-2">
                  {formatRelativeTime(mat.created_at ?? '')}
                  {mat.description ? ` · ${mat.description}` : ''}
                </span>
              </span>
            </button>
          </li>
        ))}
      </ul>
      <ShowMore remaining={windowed.remaining} pageSize={windowed.pageSize} onTap={windowed.showMore} />
    </section>
  )
}
