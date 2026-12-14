'use client'

import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'

export type Database = ReturnType<typeof createClient>
export type Role = 'admin' | 'tutor' | 'student' | 'parent'
export type Named = { id: string; name: string; subject?: string | null }

type Result = { data: unknown; error: { message: string; code?: string } | null }

export async function read<T>(request: PromiseLike<Result>): Promise<T> {
  const { data, error } = await request
  if (error) {
    if (['42P01', '42703', '42883', 'PGRST202', 'PGRST204', 'PGRST205'].includes(error.code ?? '')) {
      throw new Error('This feature requires the matching Supabase migration before it can be used.')
    }
    throw new Error(error.message)
  }
  return data as T
}

export async function api<T>(url: string, body?: unknown, method = body === undefined ? 'GET' : 'POST'): Promise<T> {
  const response = await fetch(url, {
    method,
    headers: body === undefined ? undefined : { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  })
  const result = await response.json().catch(() => null)
  if (!response.ok || result === null) throw new Error(result?.error || 'The request failed. Please try again.')
  return result as T
}

export async function userId() {
  const { data, error } = await createClient().auth.getUser()
  if (!data.user) throw new Error(error?.message || 'Please sign in again.')
  return data.user.id
}

export async function batches(role: Role): Promise<Named[]> {
  const db = createClient()
  const query = db.from('batches').select('id, name, subject').eq('is_active', true).order('name')
  if (role === 'admin') return read<Named[]>(query)
  const uid = await userId()
  const links = await read<{ batch_id: string }[]>(role === 'tutor'
    ? db.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
    : db.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true))
  const ids = [...new Set(links.map(link => link.batch_id))]
  return ids.length ? read<Named[]>(query.in('id', ids)) : []
}

export async function roster(batchId: string): Promise<Named[]> {
  const db = createClient()
  const links = await read<{ student_id: string }[]>(db.from('enrollments').select('student_id').eq('batch_id', batchId).eq('is_active', true))
  const ids = [...new Set(links.map(link => link.student_id))]
  if (!ids.length) return []
  const profiles = await read<{ id: string; full_name: string | null; email: string }[]>(
    db.from('profiles').select('id,full_name,email').in('id', ids).order('full_name'),
  )
  return profiles.map(profile => ({ id: profile.id, name: profile.full_name || profile.email }))
}

export function useResource<T>(load: () => Promise<T>) {
  const [version, setVersion] = useState(0)
  const [state, setState] = useState<{ load: typeof load; value?: T; error?: string }>()
  const reload = useCallback(() => setVersion(value => value + 1), [])
  useEffect(() => {
    let active = true
    void load().then(
      value => { if (active) setState({ load, value }) },
      error => { if (active) setState({ load, error: messageOf(error) }) },
    )
    return () => { active = false }
  }, [load, version])
  return { value: state?.load === load ? state.value : undefined, error: state?.load === load ? state.error : undefined, reload }
}

export function messageOf(error: unknown) {
  if (error instanceof Error) return error.message
  if (error && typeof error === 'object' && 'message' in error && typeof error.message === 'string') return error.message
  return 'Something went wrong. Please try again.'
}

export function useAction() {
  const running = useRef(false)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')
  const [failed, setFailed] = useState(false)
  async function run(operation: () => Promise<void>, success = '') {
    if (running.current) return
    running.current = true
    setBusy(true)
    setMessage('')
    setFailed(false)
    try {
      await operation()
      setMessage(success)
    } catch (error) {
      setFailed(true)
      setMessage(messageOf(error))
    } finally {
      running.current = false
      setBusy(false)
    }
  }
  return { busy, message, failed, run }
}

export const fieldClass = 'w-full min-w-0 rounded-xl border bg-background px-3 py-2 text-base'
export const formClass = 'grid gap-4 sm:grid-cols-2'
export const rowClass = 'flex flex-wrap items-center gap-2'

export function Field({ label, children }: { label: string; children: ReactNode }) {
  return <label className="grid content-start gap-1.5 text-sm font-medium">{label}{children}</label>
}

export function Picker({
  label, options, value, onChange, placeholder = 'Choose one', required = false,
}: {
  label: string; options: Named[]; value: string; onChange: (id: string) => void; placeholder?: string; required?: boolean
}) {
  return <Field label={label}><select className={fieldClass} value={value} onChange={event => onChange(event.target.value)} required={required}>
    <option value="">{placeholder}</option>
    {options.map(option => <option key={option.id} value={option.id}>{option.name}</option>)}
  </select></Field>
}

export function Workspace({ title, children }: { title: string; children: ReactNode }) {
  return <div className="mx-auto w-full max-w-5xl space-y-5">
    <h1 className="text-2xl font-bold tracking-tight sm:text-3xl">{title}</h1>
    {children}
  </div>
}

export function Panel({ title, children }: { title?: string; children: ReactNode }) {
  return <section className="min-w-0 space-y-4 rounded-2xl border bg-card p-4 shadow-sm sm:p-5">
    {title && <h2 className="text-lg font-semibold">{title}</h2>}
    {children}
  </section>
}

export function Status({ message, error, retry }: { message?: string; error?: boolean; retry?: () => void }) {
  if (!message) return null
  return <div className={`flex flex-wrap items-center gap-2 rounded-xl border p-3 text-sm ${error ? 'border-destructive/50 text-destructive' : 'text-muted-foreground'}`} role={error ? 'alert' : 'status'}>
    {message}{retry && <Button size="sm" variant="outline" onClick={retry}>Try again</Button>}
  </div>
}

export function ResourceStatus({ resource }: { resource: { value?: unknown; error?: string; reload: () => void } }) {
  if (resource.error) return <Status message={resource.error} error retry={resource.reload} />
  return resource.value === undefined ? <Status message="Loading…" /> : null
}

const timeFormatter = new Intl.DateTimeFormat('en-IN', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Asia/Kolkata' })
export function dateTime(value?: string | null) {
  const timestamp = value ? Date.parse(value) : NaN
  return Number.isFinite(timestamp) ? timeFormatter.format(timestamp) : '—'
}
export const today = getTodayIST
export const money = (value: number) => new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format(value)
