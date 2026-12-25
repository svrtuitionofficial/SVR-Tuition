'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import Link from 'next/link'
import { useRouter, useSearchParams } from 'next/navigation'
import { createClient } from '@/lib/supabase/client'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Skeleton } from '@/components/ui/skeleton'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { cn } from '@/lib/utils'
import { useAdminScope } from '@/hooks/use-admin-scope'
import {
  batchSearchOr,
  groupResults,
  ilikeOr,
  ilikeTerm,
  paymentRefOr,
  paymentTermIsRef,
  profileSearchOr,
  pushRecent,
  searchGroupLimit,
  searchKindLabels,
  searchKindListPath,
  searchKindsFor,
  searchMinChars,
  withQ,
  type SearchGroup,
  type SearchHit,
  type SearchKind,
} from '@/lib/admin-search'
import { ArrowUpLeft, ChevronRight, CreditCard, HeartHandshake, History, Layers, Lock, Search, SearchX, UserCog, Users, X, type LucideIcon } from 'lucide-react'

const kindIcons: Record<SearchKind, LucideIcon> = {
  students: Users,
  tutors: UserCog,
  parents: HeartHandshake,
  batches: Layers,
  payments: CreditCard,
}

type Row = Record<string, unknown>

/**
 * Narrow parallel queries, each capped at limit + 1. A group failing alone (e.g. a column not deployed yet)
 * is left out; all failing throws.
 */
async function searchEverything(term: string, kinds: SearchKind[]): Promise<SearchGroup[]> {
  const supabase = createClient()
  const n = searchGroupLimit + 1
  const people = async (k: SearchKind, role: string, cols: string): Promise<Row[]> => {
    const { data, error } = await supabase.from('profiles').select(cols).eq('role', role).or(profileSearchOr(k, term)).order('is_active', { ascending: false }).order('full_name').order('id').limit(n)
    if (error) throw error
    return (data ?? []) as Row[]
  }
  const payments = async (): Promise<Row[]> => {
    const cols = 'id, amount, status, month, year, reference_id, transaction_id, created_at'
    const q = paymentTermIsRef(term)
      ? supabase.from('payments').select(`${cols}, student:profiles!payments_student_id_fkey(full_name, email)`).or(paymentRefOr(term))
      : supabase.from('payments').select(`${cols}, student:profiles!payments_student_id_fkey!inner(full_name, email)`).or(ilikeOr(['full_name', 'email'], term), { referencedTable: 'student' })
    const { data, error } = await q.order('created_at', { ascending: false }).limit(n)
    if (error) throw error
    return (data ?? []) as Row[]
  }
  const batches = async (): Promise<Row[]> => {
    const { data, error } = await supabase.from('batches').select('id, name, subject, is_active').or(batchSearchOr(term)).order('is_active', { ascending: false }).order('name').order('id').limit(n)
    if (error) throw error
    return (data ?? []) as Row[]
  }
  const query = (k: SearchKind): Promise<Row[]> => {
    switch (k) {
      case 'students':
        return people(k, 'student', 'id, full_name, email, phone, is_active, father_name, father_phone, mother_name, mother_phone')
      case 'tutors':
        return people(k, 'tutor', 'id, full_name, email, phone, is_active')
      case 'parents':
        return people(k, 'parent', 'id, full_name, email, phone, is_active')
      case 'batches':
        return batches()
      case 'payments':
        return payments()
    }
  }

  let firstError: unknown = null
  const results = await Promise.all(
    kinds.map((k) =>
      query(k).catch((e: unknown) => {
        firstError ??= e
        return null
      })
    )
  )
  if (firstError != null && results.every((r) => r == null)) throw firstError
  const rows: Partial<Record<SearchKind, Row[] | null>> = {}
  kinds.forEach((k, i) => {
    rows[k] = results[i]
  })
  return groupResults(rows, term)
}

const recentsKey = (uid: string) => `svr:cache:admin-search-recents:${uid}`

function readRecents(uid: string): string[] {
  try {
    const v: unknown = JSON.parse(window.localStorage.getItem(recentsKey(uid)) ?? 'null')
    return Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string') : []
  } catch {
    return []
  }
}

function writeRecents(uid: string, recents: string[] | null) {
  try {
    if (recents == null) window.localStorage.removeItem(recentsKey(uid))
    else window.localStorage.setItem(recentsKey(uid), JSON.stringify(recents))
  } catch {
    // storage unavailable
  }
}

function errorText(e: unknown): string {
  if (e && typeof e === 'object' && 'message' in e && typeof (e as { message: unknown }).message === 'string') return (e as { message: string }).message
  return 'Search failed'
}

export default function AdminSearchPage() {
  const router = useRouter()
  const searchParams = useSearchParams()
  const initial = useMemo(() => searchParams.get('q') ?? '', [searchParams])
  const [text, setText] = useState(initial)
  const inputRef = useRef<HTMLInputElement | null>(null)
  const [debounced, setDebounced] = useState(initial)
  useEffect(() => {
    const t = setTimeout(() => setDebounced(text), 250)
    return () => clearTimeout(t)
  }, [text])
  const term = ilikeTerm(debounced)
  const ready = term.length >= searchMinChars

  const scope = useAdminScope()
  const kinds = useMemo(() => searchKindsFor(scope).filter((k) => k !== 'parents'), [scope])
  const scopeTag = kinds.join(',')

  const [uid, setUid] = useState('')
  const [recents, setRecents] = useState<string[]>([])
  useEffect(() => {
    let cancelled = false
    void (async () => {
      const { data } = await createClient().auth.getUser()
      const user = data.user
      if (cancelled || !user) return
      setUid(user.id)
      setRecents(readRecents(user.id))
    })()
    return () => {
      cancelled = true
    }
  }, [])

  const [groups, setGroups] = useState<SearchGroup[] | null>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [retry, setRetry] = useState(0)
  const gen = useRef(0)
  // Keep the previous answer on screen while the next keystroke's query runs (a progress bar shows instead of
  // a skeleton flash on every debounce). Responses for an outdated term are dropped.
  useEffect(() => {
    if (!ready || kinds.length === 0) {
      setGroups(null)
      setLoading(false)
      setError(null)
      return
    }
    const g = ++gen.current
    setLoading(true)
    setError(null)
    searchEverything(term, kinds)
      .then((gs) => {
        if (g !== gen.current) return
        setGroups(gs)
      })
      .catch((e: unknown) => {
        if (g !== gen.current) return
        setGroups(null)
        setError(errorText(e))
      })
      .finally(() => {
        if (g === gen.current) setLoading(false)
      })
  }, [term, scopeTag, ready, retry])

  const remember = useCallback(() => {
    if (!ready) return
    setRecents((prev) => {
      const next = pushRecent(prev, term)
      if (next !== prev && uid) writeRecents(uid, next)
      return next
    })
  }, [ready, term, uid])

  function clearRecents() {
    setRecents([])
    if (uid) writeRecents(uid, null)
  }

  function setQuery(s: string) {
    setText(s)
    inputRef.current?.focus()
  }

  function openHit(h: SearchHit) {
    remember()
    router.push(h.href)
  }

  function seeAll(kind: SearchKind) {
    remember()
    router.push(withQ(searchKindListPath(kind), term))
  }

  let body: React.ReactNode
  if (kinds.length === 0 && scope != null) {
    body = <Empty icon={Lock} title="Search is not part of your access" description="Ask a full admin to add People, Batches or Finance to your workspace." />
  } else if (!ready) {
    body = (
      <div className="space-y-4">
        {recents.length > 0 && <RecentSearchesCard recents={recents} onPick={setQuery} onClear={clearRecents} />}
        <Empty
          icon={Search}
          title="Find anyone in the centre"
          description={`Type at least ${searchMinChars} letters of a name, a phone number (of the student or a parent), an email, a batch, or a payment amount or reference.`}
        />
      </div>
    )
  } else if (groups == null) {
    body = error ? (
      <div className="rounded-2xl border border-border bg-card p-8 text-center">
        <p className="font-medium text-foreground">{error}</p>
        <Button variant="outline" className="mt-4" onClick={() => setRetry((r) => r + 1)}>
          Retry
        </Button>
      </div>
    ) : (
      <div className="space-y-4" aria-busy="true" aria-label="Searching">
        {Array.from({ length: 3 }, (_, i) => (
          <Skeleton key={i} className="h-40 w-full rounded-2xl" />
        ))}
      </div>
    )
  } else if (groups.length === 0) {
    body = (
      <Empty icon={SearchX} title={`Nothing matches “${term}”`} description="Check the spelling, or try a phone number, an email or a payment reference.">
        <Button variant="outline" onClick={() => setQuery('')}>
          Clear search
        </Button>
      </Empty>
    )
  } else {
    body = (
      <div className="grid grid-cols-1 gap-4 xl:grid-cols-2">
        {groups.map((g) => (
          <SearchGroupCard key={g.kind} group={g} onHit={openHit} onSeeAll={() => seeAll(g.kind)} />
        ))}
      </div>
    )
  }

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-3xl font-bold text-foreground">Search</h1>
        <p className="mt-1 text-muted-foreground">Students, tutors, parents, batches and payments in one place</p>
      </div>

      <form
        role="search"
        className="relative"
        onSubmit={(e) => {
          e.preventDefault()
          remember()
          inputRef.current?.focus()
        }}
      >
        <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
        <Input
          ref={inputRef}
          type="search"
          value={text}
          onChange={(e) => setText(e.target.value)}
          placeholder="Name, phone, email, batch or amount…"
          aria-label="Search"
          autoFocus={initial === ''}
          className="pl-10 pr-10"
          enterKeyHint="search"
        />
        {text !== '' && (
          <button type="button" aria-label="Clear search" onClick={() => setQuery('')} className="absolute right-2 top-1/2 -translate-y-1/2 rounded-lg p-1.5 text-muted-foreground hover:bg-muted hover:text-foreground">
            <X className="h-4 w-4" />
          </button>
        )}
        <div className="absolute inset-x-3 -bottom-1 h-0.5 overflow-hidden rounded-full" aria-hidden="true">
          {ready && loading && groups != null && <div className="h-full w-1/3 animate-pulse rounded-full bg-primary" />}
        </div>
      </form>

      {body}
    </div>
  )
}

function Empty({ icon: Icon, title, description, children }: { icon: LucideIcon; title: string; description: string; children?: React.ReactNode }) {
  return (
    <div className="flex flex-col items-center rounded-2xl border border-border bg-card p-8 text-center">
      <div className="mb-3 flex h-12 w-12 items-center justify-center rounded-full bg-muted">
        <Icon className="h-6 w-6 text-muted-foreground" />
      </div>
      <p className="font-semibold text-foreground">{title}</p>
      <p className="mt-1 max-w-md text-sm text-muted-foreground">{description}</p>
      {children && <div className="mt-4">{children}</div>}
    </div>
  )
}

/** One result group: "Students (5+)" header with See all, then up to `searchGroupLimit` hits. */
function SearchGroupCard({ group, onHit, onSeeAll }: { group: SearchGroup; onHit: (h: SearchHit) => void; onSeeAll: () => void }) {
  const Icon = kindIcons[group.kind]
  const label = searchKindLabels[group.kind]
  return (
    <section className="rounded-2xl border border-border bg-card p-3 pl-4" aria-label={label}>
      <div className="flex items-center gap-2">
        <Icon className="h-4 w-4 shrink-0 text-muted-foreground" aria-hidden="true" />
        <h2 className="min-w-0 flex-1 truncate text-base font-bold tabular-nums">
          {label} ({group.hits.length}
          {group.hasMore ? '+' : ''})
        </h2>
        <Button variant="ghost" size="sm" onClick={onSeeAll} aria-label={`See all ${label.toLowerCase()}`} className="text-primary">
          See all
        </Button>
      </div>
      <ul className="mt-1">
        {group.hits.map((h) => (
          <li key={h.id}>
            <SearchHitRow hit={h} icon={Icon} onClick={() => onHit(h)} />
          </li>
        ))}
      </ul>
    </section>
  )
}

function SearchHitRow({ hit, icon: Icon, onClick }: { hit: SearchHit; icon: LucideIcon; onClick: () => void }) {
  return (
    <Link
      href={hit.href}
      onClick={(e) => {
        e.preventDefault()
        onClick()
      }}
      aria-label={`Open ${hit.title}`}
      className="flex min-h-12 items-center gap-3 rounded-xl py-1.5 pr-1 transition-colors hover:bg-muted/60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40"
    >
      <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-primary/10">
        <Icon className="h-4 w-4 text-primary" aria-hidden="true" />
      </span>
      <span className="min-w-0 flex-1">
        <span className="block truncate text-sm font-semibold text-foreground">{hit.title}</span>
        {hit.subtitle !== '' && <span className="block truncate text-xs tabular-nums text-muted-foreground">{hit.subtitle}</span>}
      </span>
      {!hit.active && <StatusBadge status="Inactive" variant="error" />}
      <ChevronRight className="h-4 w-4 shrink-0 text-muted-foreground" aria-hidden="true" />
    </Link>
  )
}

function RecentSearchesCard({ recents, onPick, onClear }: { recents: string[]; onPick: (s: string) => void; onClear: () => void }) {
  return (
    <section className="rounded-2xl border border-border bg-card p-3 pl-4" aria-label="Recent searches">
      <div className="flex items-center gap-2">
        <h2 className="min-w-0 flex-1 truncate text-base font-bold">Recent searches</h2>
        <Button variant="ghost" size="sm" onClick={onClear} aria-label="Clear recent searches" className="text-muted-foreground">
          Clear
        </Button>
      </div>
      <ul className="mt-1">
        {recents.map((r) => (
          <li key={r}>
            <button
              type="button"
              onClick={() => onPick(r)}
              aria-label={`Search ${r} again`}
              className={cn('flex min-h-11 w-full items-center gap-3 rounded-xl pr-1 text-left transition-colors hover:bg-muted/60', 'focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40')}
            >
              <History className="h-4 w-4 shrink-0 text-muted-foreground" aria-hidden="true" />
              <span className="min-w-0 flex-1 truncate text-sm text-foreground">{r}</span>
              <ArrowUpLeft className="h-4 w-4 shrink-0 text-muted-foreground" aria-hidden="true" />
            </button>
          </li>
        ))}
      </ul>
    </section>
  )
}
