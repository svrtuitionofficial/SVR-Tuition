'use client'

import Link from 'next/link'
import { AlertCircle, Eye, RefreshCw } from 'lucide-react'
import { SelectField } from '@/components/ui/select-field'
import { Button } from '@/components/ui/button'
import { cn } from '@/lib/utils'
import type { Profile } from '@/types/database'

function nameOf(s: Profile): string {
  return s.full_name && s.full_name.length > 0 ? s.full_name : s.email
}

/** Segmented control for up to 3 children, native select beyond that; hidden with a single child. */
export function StudentSelector({ students, value, onChange, className }: { students: Profile[]; value: string | null; onChange: (id: string) => void; className?: string }) {
  if (students.length <= 1) return null
  if (students.length <= 3) {
    return (
      <div role="tablist" aria-label="Select student" className={cn('inline-flex w-full sm:w-auto items-center gap-1 rounded-2xl bg-muted p-1', className)}>
        {students.map((s) => (
          <button
            key={s.id}
            type="button"
            role="tab"
            aria-selected={value === s.id}
            onClick={() => onChange(s.id)}
            className={cn(
              'flex-1 sm:flex-none truncate rounded-xl px-3 py-1.5 text-xs font-bold transition-colors cursor-pointer',
              value === s.id ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground'
            )}
          >
            {nameOf(s)}
          </button>
        ))}
      </div>
    )
  }
  return (
    <SelectField value={value || ''} onChange={(e) => onChange(e.target.value)} className={cn('w-full sm:w-auto', className)} aria-label="Select student">
      {students.map((s) => (
        <option key={s.id} value={s.id}>
          {nameOf(s)}
        </option>
      ))}
    </SelectField>
  )
}

/** Amber "read-only" strip used at the bottom of attendance / results / payments. */
export function ReadOnlyNotice({ text }: { text: string }) {
  return (
    <div className="p-4 rounded-xl bg-amber-50 dark:bg-amber-500/10 border border-amber-200 dark:border-amber-500/30 flex items-center gap-3">
      <Eye className="w-5 h-5 text-amber-600 dark:text-amber-400 shrink-0" />
      <p className="text-sm text-muted-foreground">{text}</p>
    </div>
  )
}

export function NoStudentsLinked({ description = 'Contact the administrator to link your account.' }: { description?: string }) {
  return (
    <div className="min-h-[50vh] flex items-center justify-center">
      <div className="text-center max-w-sm px-4">
        <Eye className="w-16 h-16 text-muted-foreground/50 mx-auto mb-4" />
        <h2 className="text-2xl font-bold text-foreground mb-2">No Students Linked</h2>
        <p className="text-muted-foreground">{description}</p>
        <Button asChild variant="outline" className="mt-4 rounded-xl">
          <Link href="/contact">Contact Admin</Link>
        </Button>
      </div>
    </div>
  )
}

export function ParentErrorState({ error, onRetry }: { error: string; onRetry: () => void }) {
  return (
    <div className="rounded-2xl border border-rose-200/70 dark:border-rose-900/50 bg-card p-8 text-center space-y-2">
      <AlertCircle className="w-6 h-6 text-rose-500 mx-auto" />
      <p className="text-sm font-semibold text-foreground">Something went wrong</p>
      <p className="text-xs text-muted-foreground">{error}</p>
      <Button size="sm" variant="outline" className="rounded-xl gap-1.5" onClick={onRetry}>
        <RefreshCw className="w-3.5 h-3.5" /> Try again
      </Button>
    </div>
  )
}

/** Admin-set restriction on a child's profile, so the parent sees why a child cannot chat or is chased for fees. */
export function accountIssueOf(s: Profile): { label: string; reason: string } | null {
  const pick = (given: string | null | undefined, fallback: string) => (given && given.trim().length > 0 ? given.trim() : fallback)
  if (s.is_active === false) return { label: 'Deactivated', reason: 'This account has been deactivated by the administrator.' }
  if (s.is_suspended) return { label: 'Suspended', reason: pick(s.suspension_reason, 'This account is currently suspended.') }
  if (s.is_payment_locked) return { label: 'Payment Locked', reason: pick(s.payment_lock_reason, 'Access is restricted due to pending payments.') }
  return null
}
