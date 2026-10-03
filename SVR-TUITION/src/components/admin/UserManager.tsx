'use client'

import { Suspense, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { ArrowRightLeft, BellRing, Download, Key, ListChecks, Pencil, Plus, Search, Trash2, UserCheck, UserX, X, type LucideIcon } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { FormFieldWrapper, FormSummaryErrors } from '@/components/ui/FormFieldWrapper'
import { PageState } from '@/components/ui/PageState'
import { Skeleton } from '@/components/ui/skeleton'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { ConfirmHost, useConfirm } from '@/components/admin/ConfirmDialog'
import { useDataCache } from '@/hooks/use-data-cache'
import { useDebouncedValue } from '@/hooks/use-debounced-search'
import {
  type ManagedRole,
  type ManagedUser,
  type MorePages,
  type UsersPage,
  allLoadedSelected,
  appendPage,
  applyActiveOverrides,
  bulkSummary,
  chunked,
  displayName,
  emptyMorePages,
  filterUsersLocal,
  hasMoreAfter,
  mergeUserPages,
  needsActiveChange,
  selectAllLoaded,
  selectionCsv,
  toggleSelected,
  usersPageFromResponse,
  usersPageSize,
} from '@/lib/admin-users-paging'
import { planBatchMove, seatsNeeded } from '@/lib/batch-move'
import { downloadCSV } from '@/lib/csv-export'
import { getTodayIST } from '@/lib/date-utils'
import { runPool } from '@/lib/pool'
import { createClient } from '@/lib/supabase/client'
import { cn } from '@/lib/utils'

const phoneRe = /^\+?[0-9]{10,15}$/
const dobRe = /^\d{4}-\d{2}-\d{2}$/

/** Most `family:` targets one /api/notifications/send call accepts (route MAX_TARGETS). */
const maxNotifyTargets = 500

type Form = Record<FormKey, string>
type FormKey = 'full_name' | 'email' | 'password' | 'phone' | 'father_name' | 'father_phone' | 'mother_name' | 'mother_phone' | 'address' | 'date_of_birth'

const emptyForm: Form = { full_name: '', email: '', password: '', phone: '', father_name: '', father_phone: '', mother_name: '', mother_phone: '', address: '', date_of_birth: '' }

interface Copy {
  title: string
  subtitle: string
  add: string
  loading: string
  all: string
  empty: string
  addTitle: string
  editTitle: string
  addDesc: string
  editDesc: string
  noun: string
  fetchFail: string
}

const copyByRole: Record<ManagedRole, Copy> = {
  student: {
    title: 'Students',
    subtitle: 'Manage student accounts and enrollments',
    add: 'Add Student',
    loading: 'Loading students...',
    all: 'All Students',
    empty: 'No students found',
    addTitle: 'Add New Student',
    editTitle: 'Edit Student',
    addDesc: 'Create a new student account',
    editDesc: 'Update student information',
    noun: 'Student',
    fetchFail: 'Failed to fetch students',
  },
  tutor: {
    title: 'Tutors',
    subtitle: 'Manage tutor accounts and assignments',
    add: 'Add Tutor',
    loading: 'Loading tutors...',
    all: 'All Tutors',
    empty: 'No tutors found',
    addTitle: 'Add New Tutor',
    editTitle: 'Edit Tutor',
    addDesc: 'Create a new tutor account',
    editDesc: 'Update tutor information',
    noun: 'Tutor',
    fetchFail: 'Failed to fetch tutors',
  },
  parent: {
    title: 'Parents',
    subtitle: 'Manage parent accounts and guardian links',
    add: 'Add Parent',
    loading: 'Loading parents...',
    all: 'All Parents',
    empty: 'No parents found',
    addTitle: 'Add New Parent',
    editTitle: 'Edit Parent',
    addDesc: 'Create a new parent account',
    editDesc: 'Update parent information',
    noun: 'Parent',
    fetchFail: 'Failed to fetch parents',
  },
}

function validate(form: Form, editing: boolean, role: ManagedRole): { errors: Partial<Record<FormKey, string>>; summary: string[] } {
  const errors: Partial<Record<FormKey, string>> = {}
  const summary: string[] = []
  const f = (k: FormKey) => form[k] ?? ''
  if (!f('full_name').trim()) {
    errors.full_name = 'Full name is required'
    summary.push('Full name is required')
  }
  if (!editing) {
    if (!f('email').trim()) {
      errors.email = 'Email is required'
      summary.push('Email is required')
    }
    if (!f('password')) {
      errors.password = 'Password is required'
      summary.push('Password is required')
    } else if (f('password').length < 6) {
      errors.password = 'Password must be at least 6 characters'
      summary.push('Password must be at least 6 characters')
    }
  }
  if (f('phone').trim() && !phoneRe.test(f('phone').trim())) {
    errors.phone = `Enter a valid ${role} mobile number (10-15 digits)`
    summary.push(`${copyByRole[role].noun} mobile number is invalid`)
  }
  if (role === 'student') {
    if (f('father_phone').trim() && !phoneRe.test(f('father_phone').trim())) {
      errors.father_phone = "Enter a valid father's mobile number (10-15 digits)"
      summary.push("Father's mobile number is invalid")
    }
    if (f('mother_phone').trim() && !phoneRe.test(f('mother_phone').trim())) {
      errors.mother_phone = "Enter a valid mother's mobile number (10-15 digits)"
      summary.push("Mother's mobile number is invalid")
    }
    const dob = f('date_of_birth').trim()
    if (dob) {
      if (!dobRe.test(dob)) {
        errors.date_of_birth = 'Enter a valid date of birth'
        summary.push('Date of birth is invalid')
      } else if (dob > getTodayIST()) {
        errors.date_of_birth = 'Date of birth cannot be in the future'
        summary.push('Date of birth is invalid')
      }
    }
    if (f('address').trim() && f('address').trim().length < 10) {
      errors.address = 'Address must be at least 10 characters'
      summary.push('Address must be at least 10 characters')
    }
  }
  return { errors, summary }
}

// ---- I/O ----

async function apiJson<T = Record<string, unknown>>(input: string, init?: RequestInit, fail = 'Request failed'): Promise<T> {
  const res = await fetch(input, { ...init, headers: { 'Content-Type': 'application/json', ...(init?.headers ?? {}) } })
  const body = (await res.json().catch(() => ({}))) as T & { error?: string }
  if (!res.ok) throw new Error(body.error || fail)
  return body
}

async function fetchUsersPage(role: ManagedRole, query: string, page: number, fail: string): Promise<UsersPage> {
  const qs = new URLSearchParams({ role, q: query, page: String(page), pageSize: String(usersPageSize) }).toString()
  const res = await apiJson<{ data?: unknown; count?: unknown; error?: string }>(`/api/admin/users?${qs}`, undefined, fail)
  if (res.error) throw new Error(res.error || fail)
  return usersPageFromResponse(res)
}

const patchActive = (id: string, active: boolean) => apiJson('/api/admin/users', { method: 'PATCH', body: JSON.stringify({ id, is_active: active }) }, 'Failed to update status')

class BatchFull extends Error {
  constructor() {
    super('Target batch does not have enough capacity for this move')
  }
}

/**
 * Moves `studentIds` into `targetId`: reactivate/insert the target enrollment first, then end every other
 * active enrollment of those students. Any failure undoes what was written, so nobody ends up in no batch or
 * in two. Same table writes and columns as the batch roster page.
 */
async function moveStudentsToBatch(studentIds: string[], targetId: string): Promise<{ moved: number; alreadyActive: number }> {
  const supabase = createClient()
  const existing: { id: string; student_id: string; is_active: boolean }[] = []
  const sources: string[] = []
  for (const part of chunked(studentIds, 200)) {
    const [inTarget, elsewhere] = await Promise.all([
      supabase.from('enrollments').select('id, student_id, is_active').eq('batch_id', targetId).in('student_id', part),
      supabase.from('enrollments').select('id').in('student_id', part).eq('is_active', true).neq('batch_id', targetId),
    ])
    if (inTarget.error) throw inTarget.error
    if (elsewhere.error) throw elsewhere.error
    existing.push(...((inTarget.data ?? []) as typeof existing))
    sources.push(...((elsewhere.data ?? []) as { id: string }[]).map((r) => r.id))
  }
  const plan = planBatchMove(studentIds, existing)
  const [countRes, capRes] = await Promise.all([
    supabase.from('enrollments').select('id', { count: 'exact', head: true }).eq('batch_id', targetId).eq('is_active', true),
    supabase.from('batches').select('capacity').eq('id', targetId).maybeSingle(),
  ])
  if (countRes.error) throw countRes.error
  if (capRes.error) throw capRes.error
  const capacity = (capRes.data as { capacity?: number | null } | null)?.capacity
  if (capacity != null && (countRes.count ?? 0) + seatsNeeded(plan) > capacity) throw new BatchFull()

  const now = new Date().toISOString()
  const reactivated: string[] = []
  const inserted: string[] = []
  const ended: string[] = []
  try {
    for (const part of chunked(plan.reactivate, 200)) {
      const { error } = await supabase.from('enrollments').update({ is_active: true, enrolled_at: now }).in('id', part)
      if (error) throw error
      reactivated.push(...part)
    }
    for (const part of chunked(plan.insert, 200)) {
      const { data, error } = await supabase
        .from('enrollments')
        .insert(part.map((s) => ({ student_id: s, batch_id: targetId, is_active: true })))
        .select('id')
      if (error) throw error
      inserted.push(...((data ?? []) as { id: string }[]).map((r) => r.id))
    }
    for (const part of chunked(sources, 200)) {
      const { error } = await supabase.from('enrollments').update({ is_active: false }).in('id', part)
      if (error) throw error
      ended.push(...part)
    }
  } catch (e) {
    try {
      for (const part of chunked(ended, 200)) await supabase.from('enrollments').update({ is_active: true }).in('id', part)
      for (const part of chunked([...reactivated, ...inserted], 200)) await supabase.from('enrollments').update({ is_active: false }).in('id', part)
    } catch (e2) {
      console.error('Rollback after a failed batch move also failed:', e2)
    }
    throw e
  }
  return { moved: seatsNeeded(plan), alreadyActive: plan.alreadyActive }
}

// ---- Component ----

interface UserManagerProps {
  role: ManagedRole
}

/**
 * Shared implementation of /admin/students, /admin/tutors and /admin/parents (port of the Flutter
 * `lib/screens/admin/components/user_manager.dart`): server-side search + paging (25 a page, next page as the
 * list nears its end; device-side filtering when the API sends every row) with bulk selection.
 */
export function UserManager({ role }: UserManagerProps) {
  return (
    <Suspense fallback={<PageState isLoading loadingMessage={copyByRole[role].loading} />}>
      <UserManagerInner role={role} />
    </Suspense>
  )
}

function UserManagerInner({ role }: UserManagerProps) {
  const copy = copyByRole[role]
  const noun = role
  const { confirm, host } = useConfirm()

  // ?q= (global search "See all") seeds the box; a later navigation with another q replaces it.
  const routeQ = useSearchParams().get('q')
  const [searchInput, setSearchInput] = useState(routeQ ?? '')
  useEffect(() => {
    if (routeQ != null) setSearchInput(routeQ)
  }, [routeQ])
  // The field owns keystrokes; the server is asked only after the 300 ms typing pause.
  const query = useDebouncedValue(searchInput, 300).trim()

  const fetchFirst = useCallback(() => fetchUsersPage(role, query, 0, copy.fetchFail), [role, query, copy.fetchFail])
  const { data: page0, error: firstError, isLoading, isValidating, mutate } = useDataCache(fetchFirst, { ttl: 60000, cacheKey: `admin-${noun}s:${query}` })

  const [more, setMore] = useState<MorePages>(emptyMorePages())
  const [loadingMore, setLoadingMore] = useState(false)
  const [moreError, setMoreError] = useState(false)
  // Bumped on every reset: a page that lands after a new search or a refresh is dropped.
  const gen = useRef(0)
  const [overrides, setOverrides] = useState<Record<string, boolean>>({})
  const [selecting, setSelecting] = useState(false)
  const [selected, setSelected] = useState<Record<string, ManagedUser>>({})
  const [togglingId, setTogglingId] = useState<string | null>(null)
  const [busy, setBusy] = useState<string | null>(null)
  const [formOpen, setFormOpen] = useState(false)
  const [editing, setEditing] = useState<ManagedUser | null>(null)
  const [resetUser, setResetUser] = useState<ManagedUser | null>(null)
  const [deleteUser, setDeleteUser] = useState<ManagedUser | null>(null)
  const [batchPicker, setBatchPicker] = useState(false)

  const resetPages = useCallback(() => {
    gen.current++
    setMore(emptyMorePages())
    setLoadingMore(false)
    setMoreError(false)
  }, [])

  // New search: back to page one.
  useEffect(() => {
    resetPages()
  }, [query, resetPages])

  useEffect(() => {
    if (firstError) toast.error(firstError.message || copy.fetchFail)
  }, [firstError, copy.fetchFail])

  const paged = page0?.paged ?? true
  const loaded = useMemo(() => {
    if (!page0) return [] as ManagedUser[]
    const rows = page0.paged ? mergeUserPages(page0.rows, more.rows) : filterUsersLocal(page0.rows, query, role)
    return applyActiveOverrides(rows, overrides)
  }, [page0, more, overrides, query, role])
  const total = !page0 ? 0 : paged ? page0.count : loaded.length
  const hasMore = !!page0 && hasMoreAfter(page0, more)

  const loadMore = useCallback(async () => {
    if (!hasMore || loadingMore) return
    const g = gen.current
    setLoadingMore(true)
    setMoreError(false)
    try {
      const p = await fetchUsersPage(role, query, more.pages + 1, copy.fetchFail)
      if (g !== gen.current) return
      setMore((prev) => appendPage(prev, p.rows))
    } catch {
      if (g === gen.current) setMoreError(true)
    } finally {
      if (g === gen.current) setLoadingMore(false)
    }
  }, [hasMore, loadingMore, role, query, more.pages, copy.fetchFail])

  // Next page as the list nears its end (also fires at once when a short first page never scrolls).
  const sentinelRef = useRef<HTMLDivElement | null>(null)
  const loadMoreRef = useRef(loadMore)
  loadMoreRef.current = loadMore
  useEffect(() => {
    const el = sentinelRef.current
    if (!el || !hasMore || loadingMore || moreError) return
    const io = new IntersectionObserver((entries) => {
      if (entries.some((e) => e.isIntersecting)) void loadMoreRef.current()
    }, { rootMargin: '600px 0px' })
    io.observe(el)
    return () => io.disconnect()
  }, [hasMore, loadingMore, moreError, loaded.length])

  const reload = useCallback(async () => {
    resetPages()
    await mutate()
    setOverrides({})
  }, [mutate, resetPages])

  const exitSelection = useCallback(() => {
    setSelecting(false)
    setSelected({})
  }, [])

  function openForm(u: ManagedUser | null) {
    setEditing(u)
    setFormOpen(true)
  }

  async function toggleActive(u: ManagedUser) {
    // Deactivating force-signs the user out on their next foreground; not a toggle to hit by accident next to Edit.
    if (u.is_active) {
      const ok = await confirm({
        title: 'Deactivate account',
        message: `Deactivate ${displayName(u)}? They will be signed out and cannot log in until reactivated.`,
        confirmLabel: 'Deactivate',
        destructive: true,
      })
      if (!ok) return
    }
    const next = !u.is_active
    setTogglingId(u.id)
    setOverrides((o) => ({ ...o, [u.id]: next }))
    try {
      await patchActive(u.id, next)
      toast.success(`${copy.noun} ${next ? 'activated' : 'deactivated'}`)
    } catch (e) {
      setOverrides((o) => ({ ...o, [u.id]: u.is_active }))
      toast.error(e instanceof Error ? e.message : 'Failed to update status')
    } finally {
      setTogglingId(null)
    }
  }

  // ---- Bulk actions ----

  async function bulkSetActive(active: boolean) {
    const targets = needsActiveChange(applyActiveOverrides(Object.values(selected), overrides), active)
    if (targets.length === 0) {
      toast.info('Nothing to update', { description: `Every selected ${noun} is already ${active ? 'active' : 'inactive'}` })
      return
    }
    if (!active) {
      const ok = await confirm({
        title: 'Deactivate accounts',
        message: `Deactivate ${targets.length} ${noun} account(s)? They will be signed out and cannot log in until reactivated.`,
        confirmLabel: 'Deactivate',
        destructive: true,
      })
      if (!ok) return
    }
    setBusy(active ? 'activate' : 'deactivate')
    setOverrides((o) => ({ ...o, ...Object.fromEntries(targets.map((u) => [u.id, active])) }))
    const results = await runPool(targets, 4, (u) => patchActive(u.id, active))
    const failed = targets.filter((_, i) => results[i].status === 'rejected')
    setBusy(null)
    if (failed.length === 0) {
      toast.success(bulkSummary(targets.length, 0))
      exitSelection()
    } else {
      // Roll back only the rows that failed and keep them selected for a retry.
      setOverrides((o) => ({ ...o, ...Object.fromEntries(failed.map((u) => [u.id, u.is_active])) }))
      setSelected(Object.fromEntries(failed.map((u) => [u.id, u])))
      toast.error(bulkSummary(targets.length - failed.length, failed.length))
    }
  }

  function exportSelection() {
    const users = applyActiveOverrides(Object.values(selected), overrides)
    setBusy('export')
    try {
      downloadCSV(selectionCsv(users), `${noun}s_selection`)
      toast.success(`Exported ${users.length} ${noun}(s)`)
    } catch (e) {
      toast.error(e instanceof Error ? e.message : 'Failed to export')
    } finally {
      setBusy(null)
    }
  }

  async function sendFeeReminder() {
    const ids = Object.keys(selected)
    const ok = await confirm({
      title: 'Send fee reminder',
      message: `Send a fee reminder to ${ids.length} student(s)? Linked parents who accept notifications get it too.`,
      confirmLabel: 'Send',
    })
    if (!ok) return
    setBusy('remind')
    let reached = 0
    try {
      for (const part of chunked(ids, maxNotifyTargets)) {
        const res = await apiJson<{ recipientCount?: number }>(
          '/api/notifications/send',
          {
            method: 'POST',
            body: JSON.stringify({
              title: 'Fee reminder',
              message: 'This is a gentle reminder to clear your pending tuition fee. Please ignore if already paid.',
              recipients: part.map((id) => `family:${id}`),
              type: 'payment',
              link: '/student/payments',
            }),
          },
          'Failed to send fee reminder'
        )
        reached += res.recipientCount ?? 0
      }
      toast.success('Fee reminder sent', { description: `${reached} recipient(s) notified` })
      exitSelection()
    } catch (e) {
      toast.error(e instanceof Error ? e.message : 'Failed to send fee reminder', {
        description: reached > 0 ? `${reached} recipient(s) were notified before the failure` : undefined,
      })
    } finally {
      setBusy(null)
    }
  }

  async function moveToBatch(target: { id: string; name: string }) {
    setBatchPicker(false)
    const ids = Object.keys(selected)
    const ok = await confirm({ title: 'Move to batch', message: `Move ${ids.length} student(s) to ${target.name}? Their other active batch enrollments will end.`, confirmLabel: 'Move' })
    if (!ok) return
    setBusy('move')
    try {
      const r = await moveStudentsToBatch(ids, target.id)
      toast.success(`Moved ${r.moved} student(s) to ${target.name}`, { description: r.alreadyActive > 0 ? `${r.alreadyActive} already active in ${target.name}` : undefined })
      exitSelection()
    } catch (e) {
      if (e instanceof BatchFull) toast.error(e.message)
      else {
        console.error(e)
        toast.error(e instanceof Error && e.message ? e.message : 'Failed to move selected students')
      }
    } finally {
      setBusy(null)
    }
  }

  const onSelect = (u: ManagedUser) => setSelected((s) => toggleSelected(s, u))

  const actions: SelectionAction[] = [
    { id: 'activate', label: 'Activate', icon: UserCheck, destructive: false, onPressed: () => void bulkSetActive(true) },
    { id: 'deactivate', label: 'Deactivate', icon: UserX, destructive: true, onPressed: () => void bulkSetActive(false) },
    { id: 'export', label: 'Export CSV', icon: Download, destructive: false, onPressed: exportSelection },
    ...(role === 'student'
      ? [
          { id: 'remind', label: 'Send fee reminder', icon: BellRing, destructive: false, onPressed: () => void sendFeeReminder() },
          { id: 'move', label: 'Move to batch', icon: ArrowRightLeft, destructive: false, onPressed: () => setBatchPicker(true) },
        ]
      : []),
  ]

  const allSelected = allLoadedSelected(selected, loaded)

  return (
    <div className={cn('space-y-6', selecting && 'pb-24')}>
      <ConfirmHost {...host} />
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h1 className="text-3xl font-bold text-foreground">{copy.title}</h1>
          <p className="mt-1 text-muted-foreground">{copy.subtitle}</p>
        </div>
        <div className="flex shrink-0 items-center gap-2">
          <Button
            variant="outline"
            size="icon"
            aria-label={selecting ? 'Exit selection' : `Select ${noun}s`}
            aria-pressed={selecting}
            onClick={() => (selecting ? exitSelection() : setSelecting(true))}
          >
            {selecting ? <X className="h-4 w-4" /> : <ListChecks className="h-4 w-4" />}
          </Button>
          <Button onClick={() => openForm(null)}>
            <Plus className="h-4 w-4 sm:mr-2" />
            <span className="hidden sm:inline">{copy.add}</span>
          </Button>
        </div>
      </div>

      <div className="relative">
        <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
        <Input placeholder="Search by name or email..." value={searchInput} onChange={(e) => setSearchInput(e.target.value)} className="pl-10" aria-label="Search" />
      </div>

      {page0 && (
        <h2 className="text-lg font-semibold tabular-nums">
          {copy.all} ({total}){isValidating && <span className="ml-2 text-xs font-normal text-muted-foreground">Refreshing...</span>}
        </h2>
      )}

      {!page0 && isLoading ? (
        <div className="space-y-3">
          {Array.from({ length: 6 }).map((_, i) => (
            <Skeleton key={i} className="h-28 w-full rounded-2xl" />
          ))}
        </div>
      ) : !page0 ? (
        <PageState isError error={firstError?.message || copy.fetchFail} onRetry={() => void mutate()} />
      ) : loaded.length === 0 ? (
        <div className="rounded-2xl border border-dashed p-8 text-center">
          <p className="font-medium">{copy.empty}</p>
          {query ? (
            <>
              <p className="mt-1 text-sm text-muted-foreground">Nothing matches &quot;{query}&quot;</p>
              <Button variant="outline" className="mt-4" onClick={() => setSearchInput('')}>
                Clear search
              </Button>
            </>
          ) : (
            <Button variant="outline" className="mt-4" onClick={() => openForm(null)}>
              {copy.add}
            </Button>
          )}
        </div>
      ) : (
        <>
          <div className="grid grid-cols-1 gap-3 xl:grid-cols-2">
            {loaded.map((u) => (
              <UserRow
                key={u.id}
                user={u}
                role={role}
                toggling={togglingId === u.id}
                selecting={selecting}
                selected={u.id in selected}
                onSelect={() => onSelect(u)}
                onEdit={() => openForm(u)}
                onReset={() => setResetUser(u)}
                onToggle={() => void toggleActive(u)}
                onDelete={role === 'student' ? () => setDeleteUser(u) : undefined}
              />
            ))}
          </div>
          <div ref={sentinelRef} />
          {loadingMore && (
            <div className="space-y-3">
              <Skeleton className="h-28 w-full rounded-2xl" />
              <Skeleton className="h-28 w-full rounded-2xl" />
            </div>
          )}
          {moreError && (
            <div className="flex justify-center">
              <Button variant="outline" onClick={() => void loadMore()}>
                Retry loading more
              </Button>
            </div>
          )}
        </>
      )}

      {selecting && (
        <UserSelectionBar
          count={Object.keys(selected).length}
          allSelected={allSelected}
          onToggleAll={() => setSelected(allSelected ? {} : selectAllLoaded(selected, loaded))}
          onClose={exitSelection}
          actions={actions}
          busy={busy}
        />
      )}

      <UserFormDialog
        key={editing?.id ?? (formOpen ? 'new' : 'closed')}
        open={formOpen}
        role={role}
        editing={editing}
        onClose={() => {
          setFormOpen(false)
          setEditing(null)
        }}
        onSaved={reload}
      />
      <ResetPasswordDialog user={resetUser} onClose={() => setResetUser(null)} />
      <DeleteDialog
        user={deleteUser}
        onClose={() => setDeleteUser(null)}
        onDeleted={async (id) => {
          setSelected((s) => {
            const next = { ...s }
            delete next[id]
            return next
          })
          await reload()
        }}
      />
      <BatchPickerDialog open={batchPicker} count={Object.keys(selected).length} onClose={() => setBatchPicker(false)} onPick={(b) => void moveToBatch(b)} />
    </div>
  )
}

interface SelectionAction {
  id: string
  label: string
  icon: LucideIcon
  destructive: boolean
  onPressed: () => void
}

/** Sticky bar under a people list in selection mode: count, select-all-loaded and the bulk actions. */
function UserSelectionBar({ count, allSelected, onToggleAll, onClose, actions, busy }: { count: number; allSelected: boolean; onToggleAll: () => void; onClose: () => void; actions: SelectionAction[]; busy: string | null }) {
  return (
    <div className="fixed inset-x-0 bottom-0 z-40 border-t border-border bg-card/95 backdrop-blur supports-[backdrop-filter]:bg-card/80 lg:left-64">
      <div className="flex items-center gap-2 px-3 py-2 pb-[max(0.5rem,env(safe-area-inset-bottom))]">
        <Button variant="ghost" size="icon" aria-label="Exit selection" onClick={onClose}>
          <X className="h-5 w-5" />
        </Button>
        <span className="w-24 shrink-0 text-sm font-semibold tabular-nums" aria-live="polite">
          {count} selected
        </span>
        <div className="flex flex-1 items-center gap-2 overflow-x-auto">
          <Button variant="ghost" size="sm" disabled={busy !== null} onClick={onToggleAll} className="shrink-0">
            {allSelected ? 'Clear' : 'Select all loaded'}
          </Button>
          {actions.map((a) => (
            <Button key={a.id} variant={a.destructive ? 'destructive' : 'outline'} size="sm" disabled={busy !== null || count === 0} onClick={a.onPressed} className="shrink-0 gap-1.5">
              <a.icon className="h-4 w-4" />
              {busy === a.id ? 'Working...' : a.label}
            </Button>
          ))}
        </div>
      </div>
    </div>
  )
}

interface UserRowProps {
  user: ManagedUser
  role: ManagedRole
  toggling: boolean
  selecting: boolean
  selected: boolean
  onSelect: () => void
  onEdit: () => void
  onReset: () => void
  onToggle: () => void
  onDelete?: () => void
}

/** One student / tutor / parent in the list. In selection mode a tap toggles it and the action buttons step aside. */
function UserRow({ user: u, role, toggling, selecting, selected, onSelect, onEdit, onReset, onToggle, onDelete }: UserRowProps) {
  const on = selecting && selected
  const body = (
    <>
      <div className="flex items-start gap-3">
        {selecting && (
          <input type="checkbox" checked={selected} onChange={onSelect} onClick={(e) => e.stopPropagation()} aria-label={`Select ${displayName(u)}`} className="mt-1 h-5 w-5 rounded border-border accent-primary" />
        )}
        <div className="min-w-0 flex-1">
          <p className="truncate font-semibold">{u.full_name?.trim() ? u.full_name : '-'}</p>
          <p className="break-all text-sm text-muted-foreground">{u.email}</p>
          <p className="text-xs text-muted-foreground">Phone: {u.phone?.trim() ? u.phone : '-'}</p>
        </div>
        <StatusBadge status={u.is_active ? 'Active' : 'Inactive'} variant={u.is_active ? 'success' : 'error'} />
      </div>
      {!selecting && (
        <div className="mt-2 flex flex-wrap justify-end gap-1">
          <Button variant="ghost" size="icon-sm" onClick={onEdit} aria-label={`Edit ${role}`}>
            <Pencil className="h-4 w-4" />
          </Button>
          <Button variant="ghost" size="icon-sm" onClick={onReset} aria-label="Reset password">
            <Key className="h-4 w-4 text-amber-500" />
          </Button>
          <Button variant="ghost" size="icon-sm" onClick={onToggle} disabled={toggling} aria-label={u.is_active ? `Deactivate ${role}` : `Activate ${role}`}>
            {u.is_active ? <UserX className="h-4 w-4 text-red-500" /> : <UserCheck className="h-4 w-4 text-green-500" />}
          </Button>
          {onDelete && (
            <Button variant="ghost" size="icon-sm" onClick={onDelete} aria-label="Delete student">
              <Trash2 className="h-4 w-4 text-red-600" />
            </Button>
          )}
        </div>
      )}
    </>
  )
  const className = cn('rounded-2xl border p-4 transition-colors', on ? 'border-primary bg-secondary' : 'border-border/60 bg-card')
  return selecting ? (
    <div role="checkbox" aria-checked={selected} tabIndex={0} onClick={onSelect} onKeyDown={(e) => (e.key === ' ' || e.key === 'Enter') && onSelect()} className={cn(className, 'cursor-pointer')}>
      {body}
    </div>
  ) : (
    <div className={className}>{body}</div>
  )
}

/** Dialog A: Add / Edit. */
function UserFormDialog({ open, role, editing, onClose, onSaved }: { open: boolean; role: ManagedRole; editing: ManagedUser | null; onClose: () => void; onSaved: () => Promise<void> }) {
  const copy = copyByRole[role]
  const [form, setForm] = useState<Form>(() =>
    editing
      ? {
          full_name: editing.full_name ?? '',
          email: editing.email,
          password: '',
          phone: editing.phone ?? '',
          father_name: editing.father_name ?? '',
          father_phone: editing.father_phone ?? '',
          mother_name: editing.mother_name ?? '',
          mother_phone: editing.mother_phone ?? '',
          address: editing.address ?? '',
          date_of_birth: editing.date_of_birth ?? '',
        }
      : emptyForm
  )
  const [errors, setErrors] = useState<Partial<Record<FormKey, string>>>({})
  const [summary, setSummary] = useState<string[]>([])
  const [saving, setSaving] = useState(false)

  const set = (k: FormKey) => (v: string) => {
    setForm((f) => ({ ...f, [k]: v }))
    setErrors((e) => ({ ...e, [k]: undefined }))
  }
  const t = (k: FormKey) => form[k].trim()

  async function submit(e: React.FormEvent) {
    e.preventDefault()
    const v = validate(form, !!editing, role)
    setErrors(v.errors)
    setSummary(v.summary)
    if (v.summary.length > 0) return
    setSaving(true)
    try {
      const studentFields = role === 'student' ? { father_name: t('father_name'), father_phone: t('father_phone'), mother_name: t('mother_name'), mother_phone: t('mother_phone'), address: t('address'), date_of_birth: t('date_of_birth') } : {}
      if (editing) {
        await apiJson('/api/admin/users', { method: 'PATCH', body: JSON.stringify({ id: editing.id, full_name: t('full_name'), phone: t('phone'), ...studentFields }) }, `Failed to save ${role}`)
        toast.success(`${copy.noun} updated successfully`)
      } else {
        await apiJson('/api/admin/users', { method: 'POST', body: JSON.stringify({ email: t('email'), password: form.password, full_name: t('full_name'), phone: t('phone'), ...studentFields, role }) }, `Failed to save ${role}`)
        toast.success(`${copy.noun} created successfully`)
      }
      onClose()
      await onSaved()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : `Failed to save ${role}`)
    } finally {
      setSaving(false)
    }
  }

  const field = (k: FormKey, label: string, props: React.InputHTMLAttributes<HTMLInputElement> = {}, extra: { required?: boolean; helpText?: string } = {}) => (
    <FormFieldWrapper label={label} required={extra.required} error={errors[k]} helpText={extra.helpText}>
      <Input value={form[k]} onChange={(e) => set(k)(e.target.value)} {...props} />
    </FormFieldWrapper>
  )

  return (
    <DialogBase open={open} onOpenChange={(o) => !o && !saving && onClose()} title={editing ? copy.editTitle : copy.addTitle} description={editing ? copy.editDesc : copy.addDesc} size="md">
      <form onSubmit={submit} className="space-y-4">
        <FormSummaryErrors errors={summary} />
        {field('full_name', 'Full Name', { placeholder: 'Enter full name', autoCapitalize: 'words' }, { required: true })}
        {field('email', 'Email', { type: 'email', placeholder: 'Enter email address', disabled: !!editing }, { required: !editing })}
        {!editing && field('password', 'Password', { type: 'password', placeholder: 'Enter password' }, { required: true, helpText: 'Minimum 6 characters' })}
        {field('phone', 'Phone', { placeholder: 'Enter phone number', inputMode: 'tel' }, { helpText: 'Optional contact number' })}
        {role === 'student' && (
          <>
            <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
              {field('father_name', "Father's Name", { placeholder: "Enter father's name" })}
              {field('father_phone', "Father's Phone", { placeholder: "Enter father's mobile number", inputMode: 'tel' })}
            </div>
            <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
              {field('mother_name', "Mother's Name", { placeholder: "Enter mother's name" })}
              {field('mother_phone', "Mother's Phone", { placeholder: "Enter mother's mobile number", inputMode: 'tel' })}
            </div>
            {field('date_of_birth', 'Date of Birth', { type: 'date', max: getTodayIST() })}
            <FormFieldWrapper label="Address" error={errors.address}>
              <textarea
                value={form.address}
                onChange={(e) => set('address')(e.target.value)}
                rows={3}
                placeholder="Enter full address"
                className="w-full rounded-xl border-2 border-border/60 bg-background/80 px-4 py-3 text-sm placeholder:text-muted-foreground/80 outline-none transition-[border-color,background-color,box-shadow] duration-200 ease-out focus-visible:border-primary focus-visible:ring-2 focus-visible:ring-primary/30"
              />
            </FormFieldWrapper>
          </>
        )}
        <DialogFooter>
          <Button type="button" variant="outline" onClick={onClose} disabled={saving}>
            Cancel
          </Button>
          <Button type="submit" disabled={saving}>
            {saving ? 'Saving...' : editing ? 'Update' : 'Create'}
          </Button>
        </DialogFooter>
      </form>
    </DialogBase>
  )
}

/** Dialog B: Reset password. */
function ResetPasswordDialog({ user, onClose }: { user: ManagedUser | null; onClose: () => void }) {
  const [newPassword, setNewPassword] = useState('')
  const [resetting, setResetting] = useState(false)
  useEffect(() => {
    if (user) setNewPassword('')
  }, [user])

  async function reset(e: React.FormEvent) {
    e.preventDefault()
    if (!user) return
    if (newPassword.length < 6) {
      toast.error('Password must be at least 6 characters')
      return
    }
    setResetting(true)
    try {
      await apiJson('/api/admin/users/reset-password', { method: 'POST', body: JSON.stringify({ userId: user.id, newPassword }) }, 'Failed to reset password')
      toast.success('Password reset successfully')
      onClose()
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to reset password')
    } finally {
      setResetting(false)
    }
  }

  return (
    <DialogBase open={user !== null} onOpenChange={(o) => !o && !resetting && onClose()} title="Reset Password" description={user ? `Set a new password for ${displayName(user)}` : ''} size="sm">
      <form onSubmit={reset} className="space-y-4">
        <FormFieldWrapper label="New Password" required helpText="Minimum 6 characters">
          <Input type="password" value={newPassword} onChange={(e) => setNewPassword(e.target.value)} placeholder="Min. 6 characters" minLength={6} autoFocus />
        </FormFieldWrapper>
        <DialogFooter>
          <Button type="button" variant="outline" onClick={onClose} disabled={resetting}>
            Cancel
          </Button>
          <Button type="submit" disabled={resetting || !newPassword} className="bg-amber-600 hover:bg-amber-700">
            {resetting ? 'Resetting...' : 'Update Password'}
          </Button>
        </DialogFooter>
      </form>
    </DialogBase>
  )
}

/** Dialog C: Delete (students only). */
function DeleteDialog({ user, onClose, onDeleted }: { user: ManagedUser | null; onClose: () => void; onDeleted: (id: string) => Promise<void> }) {
  const [deleting, setDeleting] = useState(false)

  async function remove() {
    if (!user) return
    setDeleting(true)
    try {
      await apiJson(`/api/admin/users?id=${encodeURIComponent(user.id)}`, { method: 'DELETE' }, 'Failed to delete student')
      toast.success('Student deleted successfully')
      onClose()
      await onDeleted(user.id)
    } catch (err) {
      toast.error(err instanceof Error ? err.message : 'Failed to delete student')
    } finally {
      setDeleting(false)
    }
  }

  return (
    <DialogBase
      open={user !== null}
      onOpenChange={(o) => !o && !deleting && onClose()}
      title="Confirm Deletion"
      description={user ? `Are you sure you want to permanently delete ${displayName(user)}? This action cannot be undone.` : ''}
      size="sm"
    >
      <div className="flex flex-col items-center justify-center space-y-4 py-4 text-center">
        <div className="rounded-full bg-red-100 p-4 dark:bg-red-900/30">
          <Trash2 className="h-10 w-10 text-red-600 dark:text-red-400" />
        </div>
        <p className="text-sm text-muted-foreground">All data associated with this student, including their authentication account, will be permanently removed.</p>
      </div>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={onClose} disabled={deleting}>
          Cancel
        </Button>
        <Button type="button" variant="destructive" onClick={() => void remove()} disabled={deleting} className="bg-red-600 hover:bg-red-700">
          {deleting ? 'Deleting...' : 'Delete Permanently'}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}

/** Active batches to move a selection into. */
function BatchPickerDialog({ open, count, onClose, onPick }: { open: boolean; count: number; onClose: () => void; onPick: (b: { id: string; name: string }) => void }) {
  const [batches, setBatches] = useState<{ id: string; name: string }[] | null>(null)
  const [error, setError] = useState<string | null>(null)
  const load = useCallback(async () => {
    setError(null)
    const { data, error: err } = await createClient().from('batches').select('id, name').eq('is_active', true).order('name', { ascending: true })
    if (err) setError(err.message)
    else setBatches((data ?? []) as { id: string; name: string }[])
  }, [])
  useEffect(() => {
    if (open) void load()
  }, [open, load])

  return (
    <DialogBase open={open} onOpenChange={(o) => !o && onClose()} title="Move to batch" description={`Pick the batch for ${count} student(s)`} size="sm">
      {error ? (
        <div className="space-y-3 text-center">
          <p className="text-sm text-muted-foreground">{error}</p>
          <Button variant="outline" onClick={() => void load()}>
            Retry
          </Button>
        </div>
      ) : !batches ? (
        <div className="space-y-2">
          <Skeleton className="h-10 w-full" />
          <Skeleton className="h-10 w-full" />
          <Skeleton className="h-10 w-full" />
        </div>
      ) : batches.length === 0 ? (
        <p className="py-4 text-center text-sm text-muted-foreground">No active batches</p>
      ) : (
        <ul className="max-h-[50vh] divide-y overflow-y-auto">
          {batches.map((b) => (
            <li key={b.id}>
              <button type="button" onClick={() => onPick({ id: b.id, name: b.name || 'Batch' })} className="w-full px-2 py-3 text-left text-sm hover:bg-muted">
                {b.name || 'Batch'}
              </button>
            </li>
          ))}
        </ul>
      )}
    </DialogBase>
  )
}
