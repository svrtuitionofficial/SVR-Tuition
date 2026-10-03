'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { FormFieldWrapper, FormSummaryErrors } from '@/components/ui/FormFieldWrapper'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { Skeleton } from '@/components/ui/skeleton'
import { cn } from '@/lib/utils'
import { getTodayIST } from '@/lib/date-utils'
import {
  allLoadedSelected,
  appendPage,
  applyActiveOverrides,
  bulkSummary,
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
  type ManagedUser,
  type MorePages,
  type UsersPage,
} from '@/lib/admin-users-paging'
import { Check, Download, Key, ListChecks, Pencil, Plus, Search, UserCheck, UserX, X } from 'lucide-react'
import { toast } from 'sonner'

// Copy for the parent role (Flutter `_copy[UserRole.parent]`).
const copy = {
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
}
const role = 'parent' as const
const PHONE_RE = /^\+?[0-9]{10,15}$/

type Form = { full_name: string; email: string; password: string; phone: string }
const emptyForm: Form = { full_name: '', email: '', password: '', phone: '' }

function validate(form: Form, editing: boolean): { errors: Record<string, string>; summary: string[] } {
  const errors: Record<string, string> = {}
  const summary: string[] = []
  if (!form.full_name.trim()) {
    errors.full_name = 'Full name is required'
    summary.push('Full name is required')
  }
  if (!editing) {
    if (!form.email.trim()) {
      errors.email = 'Email is required'
      summary.push('Email is required')
    }
    if (!form.password) {
      errors.password = 'Password is required'
      summary.push('Password is required')
    } else if (form.password.length < 6) {
      errors.password = 'Password must be at least 6 characters'
      summary.push('Password must be at least 6 characters')
    }
  }
  if (form.phone.trim() && !PHONE_RE.test(form.phone.trim())) {
    errors.phone = `Enter a valid ${role} mobile number (10-15 digits)`
    summary.push(`${copy.noun} mobile number is invalid`)
  }
  return { errors, summary }
}

async function api<T = unknown>(path: string, init?: RequestInit, fail = 'Request failed'): Promise<T> {
  const res = await fetch(path, { ...init, headers: { 'Content-Type': 'application/json', ...(init?.headers || {}) } })
  const json = await res.json().catch(() => ({}))
  if (!res.ok || json?.error) throw new Error(typeof json?.error === 'string' && json.error ? json.error : fail)
  return json as T
}

function fetchUsersPage(query: string, page: number): Promise<UsersPage<ManagedUser>> {
  const qs = new URLSearchParams({ role, q: query, page: String(page), pageSize: String(usersPageSize) })
  return api<{ data?: unknown; count?: unknown }>(`/api/admin/users?${qs}`, undefined, copy.fetchFail).then(usersPageFromResponse<ManagedUser>)
}

const patchActive = (id: string, active: boolean) => api('/api/admin/users', { method: 'PATCH', body: JSON.stringify({ id, is_active: active }) }, 'Failed to update status')

/** Runs `fn` over `items` with at most `n` in flight; resolves with one settled result per item. */
async function runPool<T, R>(items: T[], n: number, fn: (item: T) => Promise<R>): Promise<PromiseSettledResult<R>[]> {
  const out: PromiseSettledResult<R>[] = new Array(items.length)
  let next = 0
  const worker = async () => {
    while (next < items.length) {
      const i = next++
      try {
        out[i] = { status: 'fulfilled', value: await fn(items[i]) }
      } catch (reason) {
        out[i] = { status: 'rejected', reason }
      }
    }
  }
  await Promise.all(Array.from({ length: Math.min(n, items.length) }, worker))
  return out
}

function downloadText(text: string, filename: string, type = 'text/csv;charset=utf-8;') {
  const url = URL.createObjectURL(new Blob([text], { type }))
  const a = document.createElement('a')
  a.href = url
  a.download = filename
  a.style.visibility = 'hidden'
  document.body.appendChild(a)
  a.click()
  document.body.removeChild(a)
  URL.revokeObjectURL(url)
}

function errorMessage(e: unknown, fallback: string): string {
  return e instanceof Error && e.message ? e.message : fallback
}

type ConfirmState = { title: string; message: string; confirmLabel: string; destructive?: boolean; onConfirm: () => void } | null

export default function AdminParentsPage() {
  const searchParams = useSearchParams()
  const routeQ = searchParams.get('q')

  // ?q= (global search "See all") seeds the box; a later navigation with another q replaces it.
  const [searchInput, setSearchInput] = useState(routeQ ?? '')
  useEffect(() => {
    if (routeQ !== null) setSearchInput(routeQ)
  }, [routeQ])
  // The field owns keystrokes; the server is asked only after the 300 ms typing pause.
  const [query, setQuery] = useState((routeQ ?? '').trim())
  useEffect(() => {
    const t = setTimeout(() => setQuery(searchInput.trim()), 300)
    return () => clearTimeout(t)
  }, [searchInput])

  const [page0, setPage0] = useState<UsersPage<ManagedUser> | null>(null)
  const [firstError, setFirstError] = useState<string | null>(null)
  const [firstLoading, setFirstLoading] = useState(true)
  const [more, setMore] = useState<MorePages<ManagedUser>>(emptyMorePages)
  const [loadingMore, setLoadingMore] = useState(false)
  const [moreError, setMoreError] = useState(false)
  // Bumped on every reset: a page that lands after a new search or a refresh is dropped.
  const gen = useRef(0)
  const [overrides, setOverrides] = useState<Record<string, boolean>>({})
  const [selecting, setSelecting] = useState(false)
  const [selected, setSelected] = useState<Record<string, ManagedUser>>({})
  const [togglingId, setTogglingId] = useState<string | null>(null)
  const [busy, setBusy] = useState<string | null>(null)
  const [confirm, setConfirm] = useState<ConfirmState>(null)

  const loadFirst = useCallback(
    async (q: string, silent = false) => {
      const g = ++gen.current
      setMore(emptyMorePages())
      setLoadingMore(false)
      setMoreError(false)
      if (!silent) {
        setFirstLoading(true)
        setFirstError(null)
      }
      try {
        const p = await fetchUsersPage(q, 0)
        if (g !== gen.current) return
        setPage0(p)
        setFirstError(null)
      } catch (e) {
        if (g !== gen.current) return
        setFirstError(errorMessage(e, copy.fetchFail))
        if (!silent) setPage0(null)
      } finally {
        if (g === gen.current) setFirstLoading(false)
      }
    },
    []
  )

  useEffect(() => {
    void loadFirst(query)
  }, [query, loadFirst])

  const paged = page0?.paged ?? true
  const loaded = useMemo(() => {
    if (!page0) return [] as ManagedUser[]
    const rows = page0.paged ? mergeUserPages(page0.rows, more.rows) : filterUsersLocal(page0.rows, query, role)
    return applyActiveOverrides(rows, overrides)
  }, [page0, more, overrides, query])
  const total = page0 == null ? 0 : paged ? page0.count : loaded.length
  const hasMore = page0 != null && hasMoreAfter(page0, more)

  const loadMore = useCallback(async () => {
    if (!hasMore || loadingMore) return
    const g = gen.current
    setLoadingMore(true)
    setMoreError(false)
    try {
      const p = await fetchUsersPage(query, more.pages + 1)
      if (g !== gen.current) return
      setMore((m) => appendPage(m, p.rows))
    } catch {
      if (g === gen.current) setMoreError(true)
    } finally {
      if (g === gen.current) setLoadingMore(false)
    }
  }, [hasMore, loadingMore, query, more.pages])

  // Next page as the list nears its end.
  const sentinel = useRef<HTMLDivElement | null>(null)
  const loadMoreRef = useRef(loadMore)
  loadMoreRef.current = loadMore
  useEffect(() => {
    const el = sentinel.current
    if (!el || !hasMore || loadingMore || moreError || typeof IntersectionObserver === 'undefined') return
    const io = new IntersectionObserver((entries) => {
      if (entries.some((e) => e.isIntersecting)) void loadMoreRef.current()
    }, { rootMargin: '600px 0px' })
    io.observe(el)
    return () => io.disconnect()
  }, [hasMore, loadingMore, moreError, loaded.length])

  async function reload() {
    await loadFirst(query, true)
    setOverrides({})
  }

  function exitSelection() {
    setSelecting(false)
    setSelected({})
  }

  // ---- Form / reset dialogs ----
  const [showForm, setShowForm] = useState(false)
  const [editing, setEditing] = useState<ManagedUser | null>(null)
  const [form, setForm] = useState<Form>(emptyForm)
  const [formErrors, setFormErrors] = useState<Record<string, string>>({})
  const [summaryErrors, setSummaryErrors] = useState<string[]>([])
  const [saving, setSaving] = useState(false)
  const [resetUser, setResetUser] = useState<ManagedUser | null>(null)
  const [newPassword, setNewPassword] = useState('')
  const [resetting, setResetting] = useState(false)

  function openForm(u: ManagedUser | null) {
    setEditing(u)
    setForm(u ? { full_name: u.full_name ?? '', email: u.email, password: '', phone: u.phone ?? '' } : emptyForm)
    setFormErrors({})
    setSummaryErrors([])
    setShowForm(true)
  }

  const setField = (k: keyof Form) => (v: string) => {
    setForm((f) => ({ ...f, [k]: v }))
    setFormErrors((prev) => {
      const next = { ...prev }
      delete next[k]
      return next
    })
  }

  async function submitForm(e: React.FormEvent) {
    e.preventDefault()
    const v = validate(form, editing != null)
    setFormErrors(v.errors)
    setSummaryErrors(v.summary)
    if (v.summary.length > 0) return
    setSaving(true)
    try {
      if (editing) {
        await api('/api/admin/users', { method: 'PATCH', body: JSON.stringify({ id: editing.id, full_name: form.full_name.trim(), phone: form.phone.trim() }) }, `Failed to save ${role}`)
        toast.success(`${copy.noun} updated successfully`)
      } else {
        await api('/api/admin/users', { method: 'POST', body: JSON.stringify({ email: form.email.trim(), password: form.password, full_name: form.full_name.trim(), phone: form.phone.trim(), role }) }, `Failed to save ${role}`)
        toast.success(`${copy.noun} created successfully`)
      }
      setShowForm(false)
      setEditing(null)
      await reload()
    } catch (err) {
      toast.error(errorMessage(err, `Failed to save ${role}`))
    } finally {
      setSaving(false)
    }
  }

  async function resetPassword(e: React.FormEvent) {
    e.preventDefault()
    if (!resetUser) return
    if (newPassword.length < 6) {
      toast.error('Password must be at least 6 characters')
      return
    }
    setResetting(true)
    try {
      await api('/api/admin/users/reset-password', { method: 'POST', body: JSON.stringify({ userId: resetUser.id, newPassword }) }, 'Failed to reset password')
      toast.success('Password reset successfully')
      setResetUser(null)
      setNewPassword('')
    } catch (err) {
      toast.error(errorMessage(err, 'Failed to reset password'))
    } finally {
      setResetting(false)
    }
  }

  // ---- Status ----
  async function setActive(u: ManagedUser, next: boolean) {
    setTogglingId(u.id)
    setOverrides((o) => ({ ...o, [u.id]: next }))
    try {
      await patchActive(u.id, next)
      toast.success(`${copy.noun} ${next ? 'activated' : 'deactivated'}`)
    } catch (err) {
      setOverrides((o) => ({ ...o, [u.id]: u.is_active }))
      toast.error(errorMessage(err, 'Failed to update status'))
    } finally {
      setTogglingId(null)
    }
  }

  function toggleActive(u: ManagedUser) {
    // Deactivating signs the user out; not a toggle to hit by accident next to Edit.
    if (u.is_active) {
      setConfirm({
        title: 'Deactivate account',
        message: `Deactivate ${displayName(u)}? They will be signed out and cannot log in until reactivated.`,
        confirmLabel: 'Deactivate',
        destructive: true,
        onConfirm: () => void setActive(u, false),
      })
      return
    }
    void setActive(u, true)
  }

  // ---- Bulk actions ----
  async function runBulkSetActive(targets: ManagedUser[], active: boolean) {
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

  function bulkSetActive(active: boolean) {
    const targets = needsActiveChange(applyActiveOverrides(Object.values(selected), overrides), active)
    if (targets.length === 0) {
      toast.info('Nothing to update', { description: `Every selected ${role} is already ${active ? 'active' : 'inactive'}` })
      return
    }
    if (!active) {
      setConfirm({
        title: 'Deactivate accounts',
        message: `Deactivate ${targets.length} ${role} account(s)? They will be signed out and cannot log in until reactivated.`,
        confirmLabel: 'Deactivate',
        destructive: true,
        onConfirm: () => void runBulkSetActive(targets, false),
      })
      return
    }
    void runBulkSetActive(targets, true)
  }

  function exportSelection() {
    const users = applyActiveOverrides(Object.values(selected), overrides)
    setBusy('export')
    try {
      downloadText(selectionCsv(users), `${role}s_selection_${getTodayIST()}.csv`)
      toast.success(`Exported ${users.length} ${role}(s)`)
    } catch (err) {
      toast.error(errorMessage(err, 'Failed to export'))
    } finally {
      setBusy(null)
    }
  }

  const allSelected = allLoadedSelected(selected, loaded)
  const selectedCount = Object.keys(selected).length

  const actions = [
    { id: 'activate', label: 'Activate', icon: UserCheck, destructive: false, onPress: () => bulkSetActive(true) },
    { id: 'deactivate', label: 'Deactivate', icon: UserX, destructive: true, onPress: () => bulkSetActive(false) },
    { id: 'export', label: 'Export CSV', icon: Download, destructive: false, onPress: exportSelection },
  ]

  return (
    <div className={cn('space-y-6', selecting && 'pb-24')}>
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0">
          <h1 className="text-3xl font-bold text-foreground">{copy.title}</h1>
          <p className="mt-1 text-muted-foreground">{copy.subtitle}</p>
        </div>
        <div className="flex shrink-0 items-center gap-2">
          <Button
            variant="outline"
            size="icon"
            aria-label={selecting ? 'Exit selection' : `Select ${role}s`}
            aria-pressed={selecting}
            onClick={() => (selecting ? exitSelection() : setSelecting(true))}
          >
            {selecting ? <X className="h-4 w-4" /> : <ListChecks className="h-4 w-4" />}
          </Button>
          <Button onClick={() => openForm(null)}>
            <Plus className="h-4 w-4" />
            <span className="hidden sm:inline">{copy.add}</span>
            <span className="sm:hidden">Add</span>
          </Button>
        </div>
      </div>

      <div className="relative">
        <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
        <Input
          placeholder="Search by name or email..."
          value={searchInput}
          onChange={(e) => setSearchInput(e.target.value)}
          className="pl-10"
          aria-label={`Search ${role}s`}
        />
      </div>

      {page0 != null && (
        <h2 className="text-xl font-bold tabular-nums">
          {copy.all} ({total})
        </h2>
      )}

      {firstLoading && page0 == null ? (
        <div className="space-y-3" aria-busy="true" aria-label={copy.loading}>
          {Array.from({ length: 6 }, (_, i) => (
            <Skeleton key={i} className="h-28 w-full rounded-2xl" />
          ))}
        </div>
      ) : page0 == null ? (
        <div className="rounded-2xl border border-border bg-card p-8 text-center">
          <p className="font-medium text-foreground">{firstError ?? copy.fetchFail}</p>
          <Button variant="outline" className="mt-4" onClick={() => void loadFirst(query)}>
            Retry
          </Button>
        </div>
      ) : loaded.length === 0 ? (
        <div className="rounded-2xl border border-border bg-card p-8 text-center">
          <p className="font-semibold text-foreground">{copy.empty}</p>
          {query ? (
            <>
              <p className="mt-1 text-sm text-muted-foreground">Nothing matches &ldquo;{query}&rdquo;</p>
              <Button variant="outline" className="mt-4" onClick={() => setSearchInput('')}>
                Clear search
              </Button>
            </>
          ) : (
            <Button className="mt-4" onClick={() => openForm(null)}>
              {copy.add}
            </Button>
          )}
        </div>
      ) : (
        <>
          <ul className="grid grid-cols-1 gap-3 lg:grid-cols-2" aria-label={copy.all}>
            {loaded.map((u) => (
              <UserRow
                key={u.id}
                user={u}
                toggling={togglingId === u.id}
                selecting={selecting}
                selected={u.id in selected}
                onSelect={() => setSelected((s) => toggleSelected(s, u))}
                onEdit={() => openForm(u)}
                onReset={() => {
                  setResetUser(u)
                  setNewPassword('')
                }}
                onToggle={() => toggleActive(u)}
              />
            ))}
          </ul>
          <div ref={sentinel} />
          {loadingMore ? (
            <div className="space-y-3" aria-busy="true">
              <Skeleton className="h-28 w-full rounded-2xl" />
              <Skeleton className="h-28 w-full rounded-2xl" />
            </div>
          ) : moreError ? (
            <div className="flex justify-center">
              <Button variant="outline" onClick={() => void loadMore()}>
                Retry loading more
              </Button>
            </div>
          ) : hasMore ? (
            <div className="flex justify-center">
              <Button variant="ghost" onClick={() => void loadMore()}>
                Load more
              </Button>
            </div>
          ) : null}
        </>
      )}

      {/* Selection bar */}
      {selecting && (
        <div
          className="sticky bottom-[calc(env(safe-area-inset-bottom)+4.5rem)] z-30 -mx-4 rounded-t-2xl border border-border bg-card/95 shadow-lg backdrop-blur lg:bottom-0 lg:mx-0"
          role="toolbar"
          aria-label="Bulk actions"
        >
          <div className="flex items-center gap-2 px-3 py-2">
            <Button variant="ghost" size="icon" aria-label="Exit selection" onClick={exitSelection}>
              <X className="h-5 w-5" />
            </Button>
            <span className="shrink-0 text-sm font-medium tabular-nums" aria-live="polite">
              {selectedCount} selected
            </span>
            <div className="flex min-w-0 flex-1 items-center gap-2 overflow-x-auto">
              <Button variant="ghost" size="sm" disabled={busy != null} onClick={() => setSelected((s) => (allSelected ? {} : selectAllLoaded(s, loaded)))}>
                {allSelected ? 'Clear' : 'Select all loaded'}
              </Button>
              {actions.map((a) => (
                <Button key={a.id} size="sm" variant={a.destructive ? 'destructive' : 'outline'} disabled={busy != null || selectedCount === 0} onClick={a.onPress}>
                  <a.icon className="h-4 w-4" />
                  {busy === a.id ? 'Working…' : a.label}
                </Button>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* Add / Edit */}
      <DialogBase
        open={showForm}
        onOpenChange={(open) => {
          if (saving) return
          setShowForm(open)
          if (!open) setEditing(null)
        }}
        title={editing ? copy.editTitle : copy.addTitle}
        description={editing ? copy.editDesc : copy.addDesc}
        size="md"
      >
        <form onSubmit={submitForm} className="space-y-4">
          <FormSummaryErrors errors={summaryErrors} />
          <FormFieldWrapper label="Full Name" required error={formErrors.full_name}>
            <Input value={form.full_name} onChange={(e) => setField('full_name')(e.target.value)} placeholder="Enter full name" autoComplete="off" />
          </FormFieldWrapper>
          <FormFieldWrapper label="Email" required={!editing} error={formErrors.email}>
            <Input type="email" value={form.email} onChange={(e) => setField('email')(e.target.value)} placeholder="Enter email address" disabled={!!editing} autoComplete="off" />
          </FormFieldWrapper>
          {!editing && (
            <FormFieldWrapper label="Password" required error={formErrors.password} helpText="Minimum 6 characters">
              <Input type="password" value={form.password} onChange={(e) => setField('password')(e.target.value)} placeholder="Enter password" autoComplete="new-password" />
            </FormFieldWrapper>
          )}
          <FormFieldWrapper label="Phone" helpText="Optional contact number" error={formErrors.phone}>
            <Input value={form.phone} onChange={(e) => setField('phone')(e.target.value)} placeholder="Enter phone number" inputMode="tel" />
          </FormFieldWrapper>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => setShowForm(false)} disabled={saving}>
              Cancel
            </Button>
            <Button type="submit" disabled={saving}>
              {saving ? 'Saving...' : editing ? 'Update' : 'Create'}
            </Button>
          </DialogFooter>
        </form>
      </DialogBase>

      {/* Reset password */}
      <DialogBase
        open={resetUser != null}
        onOpenChange={(open) => {
          if (!open && !resetting) setResetUser(null)
        }}
        title="Reset Password"
        description={resetUser ? `Set a new password for ${displayName(resetUser)}` : undefined}
        size="sm"
      >
        <form onSubmit={resetPassword} className="space-y-4">
          <FormFieldWrapper label="New Password" required helpText="Minimum 6 characters">
            <Input type="password" value={newPassword} onChange={(e) => setNewPassword(e.target.value)} placeholder="Min. 6 characters" autoFocus autoComplete="new-password" />
          </FormFieldWrapper>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => setResetUser(null)} disabled={resetting}>
              Cancel
            </Button>
            <Button type="submit" className="bg-amber-600 text-white hover:bg-amber-700" disabled={resetting}>
              {resetting ? 'Resetting...' : 'Update Password'}
            </Button>
          </DialogFooter>
        </form>
      </DialogBase>

      {/* Confirm */}
      <DialogBase open={confirm != null} onOpenChange={(open) => !open && setConfirm(null)} title={confirm?.title ?? ''} size="sm">
        <p className="text-sm text-muted-foreground">{confirm?.message}</p>
        <DialogFooter>
          <Button variant="outline" onClick={() => setConfirm(null)}>
            Cancel
          </Button>
          <Button
            variant={confirm?.destructive ? 'destructive' : 'default'}
            onClick={() => {
              const c = confirm
              setConfirm(null)
              c?.onConfirm()
            }}
          >
            {confirm?.confirmLabel}
          </Button>
        </DialogFooter>
      </DialogBase>
    </div>
  )
}

/** One parent in the list. In selection mode a tap toggles it and the action buttons step aside. */
function UserRow({
  user: u,
  toggling,
  selecting,
  selected,
  onSelect,
  onEdit,
  onReset,
  onToggle,
}: {
  user: ManagedUser
  toggling: boolean
  selecting: boolean
  selected: boolean
  onSelect: () => void
  onEdit: () => void
  onReset: () => void
  onToggle: () => void
}) {
  const on = selecting && selected
  const body = (
    <>
      <div className="flex items-start gap-3">
        {selecting && (
          <span
            aria-hidden="true"
            className={cn('mt-0.5 flex h-5 w-5 shrink-0 items-center justify-center rounded-md border-2', on ? 'border-primary bg-primary text-primary-foreground' : 'border-border bg-background')}
          >
            {on && <Check className="h-3.5 w-3.5" />}
          </span>
        )}
        <div className="min-w-0 flex-1">
          <p className="truncate font-semibold text-foreground">{u.full_name && u.full_name.trim() !== '' ? u.full_name : '-'}</p>
          <p className="break-all text-xs text-muted-foreground">{u.email}</p>
          <p className="truncate text-sm text-muted-foreground">Phone: {u.phone && u.phone !== '' ? u.phone : '-'}</p>
        </div>
        <StatusBadge status={u.is_active ? 'Active' : 'Inactive'} variant={u.is_active ? 'success' : 'error'} />
      </div>
      {!selecting && (
        <div className="flex flex-wrap justify-end gap-1">
          <Button variant="ghost" size="icon" aria-label={`Edit ${role}`} onClick={onEdit}>
            <Pencil className="h-4 w-4" />
          </Button>
          <Button variant="ghost" size="icon" aria-label="Reset password" onClick={onReset}>
            <Key className="h-4 w-4 text-amber-500" />
          </Button>
          <Button variant="ghost" size="icon" aria-label={u.is_active ? `Deactivate ${role}` : `Activate ${role}`} onClick={onToggle} disabled={toggling}>
            {u.is_active ? <UserX className="h-4 w-4 text-red-500" /> : <UserCheck className="h-4 w-4 text-green-500" />}
          </Button>
        </div>
      )}
    </>
  )
  const cls = cn('flex flex-col gap-3 rounded-2xl border p-4 transition-colors', on ? 'border-primary bg-secondary' : 'border-border bg-card')
  return (
    <li>
      {selecting ? (
        <button type="button" role="checkbox" aria-checked={selected} onClick={onSelect} className={cn(cls, 'w-full text-left')}>
          {body}
        </button>
      ) : (
        <div className={cls}>{body}</div>
      )}
    </li>
  )
}
