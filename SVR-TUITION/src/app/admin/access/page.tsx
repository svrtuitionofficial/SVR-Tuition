'use client'

import { useCallback, useEffect, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Button } from '@/components/ui/button'
import { Switch } from '@/components/ui/switch'
import { Skeleton } from '@/components/ui/skeleton'
import { DialogBase } from '@/components/ui/DialogBase'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { cn } from '@/lib/utils'
import { useAdminScope } from '@/hooks/use-admin-scope'
import { adminSectionLabels, adminSectionList, adminSections, parseAdminSections, type AdminSection } from '@/lib/admin-scope'
import { ChevronRight, DatabaseZap, Lock, ShieldAlert, ShieldCheck, type LucideIcon } from 'lucide-react'
import { toast } from 'sonner'

const MISSING_CODES = new Set(['42P01', 'PGRST205', 'PGRST202', '42703', 'PGRST204'])
const missingTable = (e: unknown): boolean => !!e && typeof e === 'object' && 'code' in e && MISSING_CODES.has(String((e as { code: unknown }).code))

interface AccessAdmin {
  id: string
  name: string
  email: string
  /** null = full access (no admin_scopes row). */
  sections: Set<AdminSection> | null
}

/** `missing` = admin_scopes is not deployed (20261003_admin_scopes.sql not applied). */
interface AccessData {
  admins: AccessAdmin[]
  missing: boolean
}

async function fetchAccess(): Promise<AccessData> {
  const supabase = createClient()
  const [profiles, scopes] = await Promise.all([
    supabase.from('profiles').select('id, full_name, email').eq('role', 'admin').eq('is_active', true).order('full_name', { ascending: true }),
    supabase.from('admin_scopes').select('admin_id, sections'),
  ])
  if (profiles.error) throw profiles.error
  let missing = false
  const byId = new Map<string, Set<AdminSection>>()
  if (scopes.error) {
    if (!missingTable(scopes.error)) throw scopes.error
    missing = true
  } else {
    for (const r of (scopes.data ?? []) as { admin_id: string; sections: unknown }[]) byId.set(r.admin_id, parseAdminSections(r.sections) ?? new Set())
  }
  return {
    admins: ((profiles.data ?? []) as { id: string; full_name: string | null; email: string | null }[]).map((p) => ({
      id: p.id,
      name: (p.full_name ?? '').trim(),
      email: p.email ?? '',
      sections: byId.get(p.id) ?? null,
    })),
    missing,
  }
}

function errorText(e: unknown, fallback: string): string {
  if (e && typeof e === 'object' && 'message' in e && typeof (e as { message: unknown }).message === 'string') return (e as { message: string }).message
  return fallback
}

export default function AdminAccessPage() {
  const [uid, setUid] = useState<string | null>(null)
  // Only a full admin may change scopes (RLS: is_full_admin()); a limited admin sees the list read-only.
  const readOnly = useAdminScope() != null
  const [data, setData] = useState<AccessData | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [refreshing, setRefreshing] = useState(false)
  const [editing, setEditing] = useState<AccessAdmin | null>(null)

  const load = useCallback(async (silent = false) => {
    if (silent) setRefreshing(true)
    try {
      setData(await fetchAccess())
      setError(null)
    } catch (e) {
      setError(errorText(e, 'Could not load admin access'))
    } finally {
      setRefreshing(false)
    }
  }, [])

  useEffect(() => {
    void (async () => {
      const { data } = await createClient().auth.getUser()
      setUid(data.user?.id ?? null)
    })()
    void load()
  }, [load])

  async function save(admin: AccessAdmin, next: Set<AdminSection> | null): Promise<boolean> {
    const apply = (s: Set<AdminSection> | null) => setData((prev) => (prev == null ? null : { ...prev, admins: prev.admins.map((a) => (a.id === admin.id ? { ...a, sections: s } : a)) }))
    apply(next) // optimistic
    const supabase = createClient()
    try {
      if (next == null) {
        const { error: e } = await supabase.from('admin_scopes').delete().eq('admin_id', admin.id)
        if (e) throw e
      } else {
        const { error: e } = await supabase.from('admin_scopes').upsert({ admin_id: admin.id, sections: adminSectionList(next), updated_by: uid, updated_at: new Date().toISOString() })
        if (e) throw e
      }
      toast.success(next == null ? `${admin.name === '' ? admin.email : admin.name} now has full access` : 'Workspaces updated')
      return true
    } catch (e) {
      apply(admin.sections) // rollback
      if (missingTable(e)) await load(true)
      else toast.error(errorText(e, 'Could not update access'))
      return false
    }
  }

  return (
    <div className="space-y-6">
      <div className="flex items-start justify-between gap-3">
        <div>
          <h1 className="text-3xl font-bold text-foreground">Admin Access</h1>
          <p className="mt-1 text-muted-foreground">Choose the workspaces each admin can open</p>
        </div>
        <Button variant="outline" size="sm" onClick={() => void load(true)} disabled={refreshing}>
          {refreshing ? 'Refreshing…' : 'Refresh'}
        </Button>
      </div>

      <AccessNotice icon={ShieldAlert} text="Workspaces limit what this admin sees in the app. Database permissions still treat them as an admin — give access only to trusted staff." />
      {readOnly && <AccessNotice icon={Lock} text="Only a full admin can change workspaces. You can view them here." />}

      {data == null && error == null ? (
        <div className="space-y-3" aria-busy="true" aria-label="Loading admins">
          {Array.from({ length: 3 }, (_, i) => (
            <Skeleton key={i} className="h-28 w-full rounded-2xl" />
          ))}
        </div>
      ) : data == null ? (
        <div className="rounded-2xl border border-border bg-card p-8 text-center">
          <p className="font-medium text-foreground">{error}</p>
          <Button variant="outline" className="mt-4" onClick={() => void load()}>
            Retry
          </Button>
        </div>
      ) : data.missing ? (
        <div className="flex flex-col items-center rounded-2xl border border-border bg-card p-8 text-center">
          <div className="mb-3 flex h-12 w-12 items-center justify-center rounded-full bg-muted">
            <DatabaseZap className="h-6 w-6 text-muted-foreground" />
          </div>
          <p className="font-semibold text-foreground">Workspaces are not enabled yet</p>
          <p className="mt-1 text-sm text-muted-foreground">Run 20261003_admin_scopes.sql to enable workspaces.</p>
          <Button variant="outline" className="mt-4" onClick={() => void load(true)}>
            Check again
          </Button>
        </div>
      ) : data.admins.length === 0 ? (
        <div className="rounded-2xl border border-border bg-card p-8 text-center">
          <p className="font-semibold text-foreground">No active admin accounts</p>
          <Button variant="outline" className="mt-4" onClick={() => void load(true)}>
            Refresh
          </Button>
        </div>
      ) : (
        <ul className="space-y-3">
          {data.admins.map((a) => (
            <AdminAccessRow key={a.id} admin={a} isYou={a.id === uid} readOnly={readOnly} onOpen={readOnly || a.id === uid ? null : () => setEditing(a)} />
          ))}
        </ul>
      )}

      <DialogBase
        open={editing != null}
        onOpenChange={(open) => !open && setEditing(null)}
        title={editing ? (editing.name === '' ? editing.email : editing.name) : ''}
        description="Choose the workspaces this admin can open"
        size="sm"
      >
        {editing && <AdminScopeForm key={editing.id} initial={editing.sections} onSave={(next) => save(editing, next)} onDone={() => setEditing(null)} />}
      </DialogBase>
    </div>
  )
}

function AccessNotice({ icon: Icon, text }: { icon: LucideIcon; text: string }) {
  return (
    <div className="flex items-start gap-2 rounded-xl border border-amber-200 bg-amber-50 p-4 text-sm text-amber-800 dark:border-amber-500/40 dark:bg-amber-500/10 dark:text-amber-300" role="note">
      <Icon className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
      <p>{text}</p>
    </div>
  )
}

/** One admin account: name/email and either "Full access" or a chip per workspace. */
function AdminAccessRow({ admin, isYou, readOnly, onOpen }: { admin: AccessAdmin; isYou: boolean; readOnly: boolean; onOpen: (() => void) | null }) {
  const s = admin.sections
  const title = admin.name === '' ? admin.email : admin.name
  const summary = s == null ? 'full access' : s.size === 0 ? 'no workspaces' : adminSectionList(s).map((x) => adminSectionLabels[x]).join(', ')
  const inner = (
    <>
      <div className="flex items-center gap-3">
        <UserAvatar name={admin.name || admin.email} role="admin" size="md" animated={false} />
        <div className="min-w-0 flex-1">
          <p className="truncate font-semibold text-foreground">{title}</p>
          {admin.name !== '' && <p className="truncate text-xs text-muted-foreground">{admin.email}</p>}
        </div>
        {isYou && <span className="shrink-0 rounded-full bg-primary/10 px-2.5 py-0.5 text-xs font-medium text-primary">You</span>}
        {onOpen && <ChevronRight className="h-4 w-4 shrink-0 text-muted-foreground" aria-hidden="true" />}
      </div>
      <div className="flex flex-wrap gap-1.5">
        {s == null ? (
          <Chip tone="success">
            <ShieldCheck className="h-3 w-3" aria-hidden="true" />
            Full access
          </Chip>
        ) : s.size === 0 ? (
          <Chip tone="warning">No workspaces</Chip>
        ) : (
          adminSections.filter((x) => s.has(x)).map((x) => (
            <Chip key={x} tone="indigo">
              {adminSectionLabels[x]}
            </Chip>
          ))
        )}
      </div>
      {isYou && !readOnly && <p className="text-sm text-muted-foreground">You can&apos;t change your own access. Another full admin can.</p>}
    </>
  )
  const cls = 'flex w-full flex-col gap-3 rounded-2xl border border-border bg-card p-4 text-left'
  return (
    <li>
      {onOpen ? (
        <button type="button" onClick={onOpen} aria-label={`${title}, ${summary}`} className={cn(cls, 'transition-colors hover:border-primary/40 hover:bg-muted/40 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40')}>
          {inner}
        </button>
      ) : (
        <div className={cls} aria-label={`${title}, ${summary}`}>
          {inner}
        </div>
      )}
    </li>
  )
}

function Chip({ tone, children }: { tone: 'success' | 'warning' | 'indigo'; children: React.ReactNode }) {
  const tones = {
    success: 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400',
    warning: 'bg-yellow-100 text-yellow-700 dark:bg-yellow-900/30 dark:text-yellow-400',
    indigo: 'bg-indigo-100 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-300',
  }
  return <span className={cn('inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-xs font-medium', tones[tone])}>{children}</span>
}

function Toggle({ label, hint, checked, disabled, onChange }: { label: string; hint?: string; checked: boolean; disabled?: boolean; onChange?: (v: boolean) => void }) {
  return (
    <label className="flex min-h-11 items-center gap-3">
      <span className="min-w-0 flex-1">
        <span className={cn('block text-sm font-medium', disabled ? 'text-muted-foreground' : 'text-foreground')}>{label}</span>
        {hint && <span className="block text-xs text-muted-foreground">{hint}</span>}
      </span>
      <Switch checked={checked} disabled={disabled} onCheckedChange={onChange} aria-label={label} />
    </label>
  )
}

/** Full access switch (= no admin_scopes row) or one switch per workspace. At least one workspace when limited. */
function AdminScopeForm({ initial, onSave, onDone }: { initial: Set<AdminSection> | null; onSave: (next: Set<AdminSection> | null) => Promise<boolean>; onDone: () => void }) {
  const [full, setFull] = useState(initial == null)
  const [picked, setPicked] = useState<Set<AdminSection>>(initial ?? new Set(adminSections))
  const [saving, setSaving] = useState(false)
  const invalid = !full && picked.size === 0

  return (
    <div className="space-y-1">
      <Toggle label="Full access" hint="Every admin area, including Admin Access" checked={full} disabled={saving} onChange={setFull} />
      <hr className="my-3 border-border" />
      {adminSections.map((s) => (
        <Toggle
          key={s}
          label={adminSectionLabels[s]}
          checked={full || picked.has(s)}
          disabled={full || saving}
          onChange={(v) =>
            setPicked((p) => {
              const next = new Set(p)
              if (v) next.add(s)
              else next.delete(s)
              return next
            })
          }
        />
      ))}
      {invalid && <p className="text-sm text-destructive">Pick at least one workspace, or turn on Full access.</p>}
      <Button
        className="mt-3 w-full"
        disabled={invalid || saving}
        onClick={async () => {
          setSaving(true)
          const ok = await onSave(full ? null : picked)
          setSaving(false)
          if (ok) onDone()
        }}
      >
        {saving ? 'Saving…' : 'Save'}
      </Button>
    </div>
  )
}
