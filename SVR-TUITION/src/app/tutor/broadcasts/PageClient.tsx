'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { BellRing, Check, CheckCheck, Clock, Loader2, Megaphone, Send, Users } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { PageState } from '@/components/ui/PageState'
import { ListSkeleton } from '@/components/ui/skeleton'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { formatDisplayDateIST } from '@/lib/date-utils'
import { formatRelativeTime } from '@/lib/fee-format'
import { broadcastBody, broadcastReadCount, broadcastTitle, groupBroadcasts, type Broadcast, type SentMessageRow } from '@/lib/broadcasts'
import { cn } from '@/lib/utils'
import { BroadcastComposerDialog, type BatchLite } from './BroadcastComposerDialog'

/** Table/column/RPC not deployed yet: the feature hides instead of erroring. */
const MISSING_CODES = new Set(['42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204'])
const isMissing = (e: unknown) => !!e && typeof e === 'object' && 'code' in e && MISSING_CODES.has(String((e as { code?: unknown }).code))

/** Sent rows of the last 30 days, newest first, up to 2000 (PostgREST serves 1000 a page). */
async function sentRows(supabase: ReturnType<typeof createClient>, uid: string): Promise<SentMessageRow[]> {
  const since = new Date(Date.now() - 30 * 24 * 60 * 60 * 1000).toISOString()
  const page = async (from: number, skipDeleted = true): Promise<SentMessageRow[]> => {
    let q = supabase.from('messages').select('receiver_id, text, is_read, created_at').eq('sender_id', uid).gte('created_at', since)
    if (skipDeleted) q = q.is('deleted_at', null)
    const { data, error } = await q.order('created_at', { ascending: false }).range(from, from + 999)
    if (error) {
      // deleted_at (20260909_chat_edit_delete_forward.sql) not applied: read every row.
      if (skipDeleted && (error as { code?: string }).code === '42703') return page(from, false)
      throw error
    }
    return (data ?? []) as SentMessageRow[]
  }
  const first = await page(0)
  return first.length < 1000 ? first : [...first, ...(await page(1000))]
}

/** Port of the Flutter app's screens/tutor/broadcasts_screen.dart (sent batch messages + read receipts). */
export default function TutorBroadcastsPageClient() {
  const supabase = createClient()
  const [uid, setUid] = useState<string | null>(null)
  const [items, setItems] = useState<Broadcast[] | null>(null)
  const [batches, setBatches] = useState<BatchLite[] | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [composerOpen, setComposerOpen] = useState(false)
  const [receipts, setReceipts] = useState<Broadcast | null>(null)

  const fetchData = useCallback(async () => {
    const {
      data: { user },
    } = await supabase.auth.getUser()
    if (!user) {
      setLoading(false)
      return
    }
    setUid(user.id)
    const cacheKey = `offline:tutor-broadcasts:${user.id}`
    const cached = await readOfflineCache<{ items: Broadcast[]; batches: BatchLite[] }>(cacheKey)
    if (cached) {
      setItems(cached.items)
      setBatches(cached.batches)
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) return
    }
    try {
      const [grouped, batchList] = await Promise.all([
        sentRows(supabase, user.id)
          .then(groupBroadcasts)
          .catch((e) => {
            if (isMissing(e)) return [] as Broadcast[]
            throw e
          }),
        // Prefetched so "New broadcast" opens instantly.
        (async () => {
          const { data: links, error: linkErr } = await supabase.from('batch_tutors').select('batches:batch_id(id, name, is_active)').eq('tutor_id', user.id)
          if (linkErr) throw linkErr
          const out: BatchLite[] = []
          for (const l of (links ?? []) as Array<{ batches: any }>) {
            const b = Array.isArray(l.batches) ? l.batches[0] : l.batches
            if (b && b.is_active === true) out.push({ id: String(b.id ?? ''), name: String(b.name ?? '') })
          }
          return out.sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()))
        })(),
      ])
      setItems(grouped)
      setBatches(batchList)
      setError(null)
      await writeOfflineCache(cacheKey, { items: grouped, batches: batchList }, 20 * 60 * 1000)
    } catch (err) {
      if (!cached) setError(err instanceof Error ? err.message : 'Could not load broadcasts')
    } finally {
      setLoading(false)
    }
  }, [supabase])

  useEffect(() => {
    fetchData()
  }, [fetchData])
  useOnlineSync(fetchData)

  const newBroadcast = () => {
    if (!batches || batches.length === 0) {
      toast.info(loading ? 'Loading your batches…' : 'No active batches', { description: loading ? 'Try again in a moment.' : 'You need an active batch to send a broadcast.' })
      return
    }
    setComposerOpen(true)
  }

  const list = items ?? []

  return (
    <div className="space-y-6">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-pink-50 via-white to-rose-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-pink-500/10 blur-3xl" />
        <div className="relative flex flex-wrap items-start justify-between gap-3">
          <div className="min-w-0">
            <h1 className="text-2xl font-bold tracking-tight text-foreground sm:text-3xl">Broadcasts</h1>
            <p className="mt-1 text-sm text-muted-foreground">Send a message to a whole batch and see who has read it.</p>
          </div>
          {(list.length > 0 || loading || error) && (
            <Button size="sm" className="rounded-xl" onClick={newBroadcast}>
              <Send className="h-4 w-4" /> New broadcast
            </Button>
          )}
        </div>
      </section>

      {loading && items == null ? (
        <ListSkeleton />
      ) : error && items == null ? (
        <PageState isError error={error} onRetry={fetchData} />
      ) : list.length === 0 ? (
        <PageState isEmpty emptyTitle="No broadcasts in the last 30 days" emptyDescription="Send a message to a whole batch and see who has read it here." emptyAction={{ label: 'New broadcast', onClick: newBroadcast, icon: <Megaphone className="h-4 w-4" /> }} />
      ) : (
        <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
          {list.map((b) => {
            const total = b.recipients.length
            const read = broadcastReadCount(b)
            const allRead = read === total
            const title = broadcastTitle(b) || 'Broadcast'
            const body = broadcastBody(b)
            const tint = allRead ? 'text-emerald-600 dark:text-emerald-400' : 'text-primary'
            return (
              <button
                key={`${b.sentAt}|${title}`}
                type="button"
                onClick={() => setReceipts(b)}
                aria-label={`${title}. Read by ${read} of ${total}. Open read receipts`}
                className="space-y-2 rounded-2xl border border-border/60 bg-card p-4 text-left shadow-sm transition hover:bg-accent/40"
              >
                <div className="flex items-start justify-between gap-3">
                  <p className="line-clamp-2 font-semibold text-foreground">{title}</p>
                  <span className="shrink-0 text-xs tabular-nums text-muted-foreground">{formatRelativeTime(b.sentAt)}</span>
                </div>
                {body && <p className="line-clamp-2 text-sm text-muted-foreground">{body}</p>}
                <div className="flex items-center gap-2 text-xs text-muted-foreground">
                  <Users className="h-3.5 w-3.5" />
                  <span className="flex-1 truncate tabular-nums">{total} recipients</span>
                  {allRead ? <CheckCheck className={cn('h-3.5 w-3.5', tint)} /> : <Check className={cn('h-3.5 w-3.5', tint)} />}
                  <span className={cn('font-medium tabular-nums', tint)}>
                    Read {read} / {total}
                  </span>
                </div>
                <div className="h-1.5 w-full overflow-hidden rounded-full bg-muted">
                  <div className={cn('h-full rounded-full', allRead ? 'bg-emerald-600' : 'bg-primary')} style={{ width: `${total === 0 ? 0 : (read / total) * 100}%` }} />
                </div>
              </button>
            )
          })}
        </div>
      )}

      <BroadcastComposerDialog open={composerOpen} onOpenChange={setComposerOpen} batches={batches ?? []} onSent={fetchData} />
      <ReceiptsDialog broadcast={receipts} uid={uid} onOpenChange={(v) => !v && setReceipts(null)} />
    </div>
  )
}

interface ReceiptsDialogProps {
  broadcast: Broadcast | null
  uid: string | null
  onOpenChange: (open: boolean) => void
}

function ReceiptsDialog({ broadcast: b, uid, onOpenChange }: ReceiptsDialogProps) {
  const supabase = createClient()
  const [tab, setTab] = useState<'unread' | 'read'>('unread')
  const [names, setNames] = useState<Map<string, string> | null>(null)
  const [nudging, setNudging] = useState(false)
  const [nudged, setNudged] = useState(false)

  const unreadIds = useMemo(() => (b ? b.recipients.filter((r) => !r.read).map((r) => r.id) : []), [b])

  useEffect(() => {
    if (!b) return
    setTab(unreadIds.length === 0 ? 'read' : 'unread')
    setNudged(false)
    setNudging(false)
    setNames(null)
    let active = true
    ;(async () => {
      const ids = b.recipients.map((r) => r.id)
      const parts = await Promise.all(
        Array.from({ length: Math.ceil(ids.length / 200) }, (_, i) => supabase.from('profiles').select('id, full_name, email').in('id', ids.slice(i * 200, i * 200 + 200)))
      )
      if (!active) return
      const m = new Map<string, string>()
      for (const part of parts) {
        for (const p of (part.data ?? []) as Array<{ id: string; full_name: string | null; email: string | null }>) {
          m.set(p.id, p.full_name?.trim() ? p.full_name : p.email || 'Student')
        }
      }
      setNames(m)
    })()
    return () => {
      active = false
    }
  }, [b, unreadIds.length, supabase])

  const shown = useMemo(() => {
    if (!b) return []
    const wantRead = tab === 'read'
    const list = b.recipients.filter((r) => r.read === wantRead).map((r) => r.id)
    const n = names ?? new Map<string, string>()
    return list.sort((x, y) => (n.get(x) ?? '').toLowerCase().localeCompare((n.get(y) ?? '').toLowerCase()))
  }, [b, tab, names])

  const nudge = async () => {
    if (!b || unreadIds.length === 0 || nudging) return
    setNudging(true)
    try {
      // The route rejects the whole call (403) if any target left this tutor's batches since the broadcast:
      // only nudge students still actively enrolled in one of them.
      const { data: links } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid ?? '')
      const batchIds = ((links ?? []) as Array<{ batch_id: string }>).map((l) => l.batch_id)
      const active = new Set<string>()
      if (batchIds.length) {
        const parts = await Promise.all(
          Array.from({ length: Math.ceil(unreadIds.length / 200) }, (_, i) =>
            supabase.from('enrollments').select('student_id').in('batch_id', batchIds).in('student_id', unreadIds.slice(i * 200, i * 200 + 200)).eq('is_active', true)
          )
        )
        for (const part of parts) for (const r of (part.data ?? []) as Array<{ student_id: string }>) active.add(r.student_id)
      }
      const targets = unreadIds.filter((id) => active.has(id))
      if (targets.length === 0) {
        toast.info('Nobody to nudge', { description: 'The unread students are no longer in your batches.' })
        return
      }
      const title = broadcastTitle(b)
      const body = broadcastBody(b)
      // The route takes at most 500 targets a call.
      for (let i = 0; i < targets.length; i += 500) {
        const res = await fetch('/api/notifications/send', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            title: `Reminder: ${title || 'New message'}`,
            message: body || 'You have an unread message from your teacher.',
            recipients: targets.slice(i, i + 500).map((id) => `student:${id}`),
            type: 'announcement',
            link: '/student/chat',
          }),
        })
        if (!res.ok) {
          const data = await res.json().catch(() => ({}))
          throw new Error(typeof data?.error === 'string' && data.error ? data.error : `Request failed (${res.status})`)
        }
      }
      setNudged(true)
      const skipped = unreadIds.length - targets.length
      toast.success('Reminder sent', { description: `${targets.length} student${targets.length === 1 ? '' : 's'} nudged${skipped > 0 ? ` (${skipped} left your batches)` : ''}` })
    } catch (e) {
      toast.error('Could not send reminder', { description: e instanceof Error ? e.message : undefined })
    } finally {
      setNudging(false)
    }
  }

  const total = b?.recipients.length ?? 0
  const read = b ? broadcastReadCount(b) : 0
  const body = b ? broadcastBody(b) : ''

  return (
    <DialogBase open={!!b} onOpenChange={onOpenChange} title={b ? broadcastTitle(b) || 'Broadcast' : ''} description={b ? `Sent ${formatDisplayDateIST(b.sentAt, { day: 'numeric', month: 'short', year: 'numeric', hour: 'numeric', minute: '2-digit' })}` : undefined} size="md">
      <div className="space-y-4">
        {body && <p className="line-clamp-4 text-sm text-muted-foreground">{body}</p>}
        <div className="grid grid-cols-2 gap-1 rounded-xl bg-muted p-1" role="tablist">
          {(
            [
              ['unread', 'Unread', total - read],
              ['read', 'Read', read],
            ] as Array<['unread' | 'read', string, number]>
          ).map(([v, label, count]) => (
            <button key={v} type="button" role="tab" aria-selected={tab === v} onClick={() => setTab(v)} className={cn('h-9 rounded-lg text-sm font-medium transition', tab === v ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground')}>
              {label} <span className="tabular-nums opacity-70">({count})</span>
            </button>
          ))}
        </div>
        <div className="max-h-[40vh] overflow-y-auto">
          {names == null ? (
            <div className="flex items-center gap-2 py-4 text-sm text-muted-foreground">
              <Loader2 className="h-4 w-4 animate-spin" /> Loading...
            </div>
          ) : shown.length === 0 ? (
            <p className="py-6 text-center text-sm text-muted-foreground">{tab === 'read' ? 'No one has read this yet.' : 'Everyone has read this.'}</p>
          ) : (
            <ul className="divide-y divide-border">
              {shown.map((id) => {
                const name = names.get(id) ?? 'Student'
                return (
                  <li key={id} className="flex items-center gap-3 py-2">
                    <UserAvatar name={name} size="sm" />
                    <span className="min-w-0 flex-1 truncate text-sm text-foreground">{name}</span>
                    {tab === 'read' ? <CheckCheck className="h-4 w-4 text-emerald-600" /> : <Clock className="h-4 w-4 text-muted-foreground" />}
                  </li>
                )
              })}
            </ul>
          )}
        </div>
        {unreadIds.length > 0 && (
          <DialogFooter>
            <Button type="button" className="w-full rounded-xl" onClick={nudge} disabled={nudged || nudging}>
              {nudging ? <Loader2 className="h-4 w-4 animate-spin" /> : nudged ? <Check className="h-4 w-4" /> : <BellRing className="h-4 w-4" />}
              {nudged ? 'Reminder sent' : `Nudge unread (${unreadIds.length})`}
            </Button>
          </DialogFooter>
        )}
      </div>
    </DialogBase>
  )
}
