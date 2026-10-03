'use client'

import { cn } from '@/lib/utils'
import type { LucideIcon } from 'lucide-react'

export function StatGrid({ children }: { children: React.ReactNode }) {
  return <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">{children}</div>
}

/** One headline number (Flutter `StatTile`). `tone` is the Tailwind text colour class for the value and icon. */
export function StatTile({ label, value, sub, tone, icon: Icon, onClick }: { label: string; value: string; sub?: string | null; tone?: string; icon: LucideIcon; onClick?: (() => void) | null }) {
  const body = (
    <>
      <div className="flex items-center justify-between gap-2">
        <p className="truncate text-xs font-medium text-muted-foreground">{label}</p>
        <Icon className={cn('h-5 w-5 shrink-0', tone ?? 'text-primary')} aria-hidden="true" />
      </div>
      <p className={cn('mt-1 truncate text-xl font-extrabold tabular-nums', tone ?? 'text-foreground')}>{value}</p>
      {sub && <p className="truncate text-xs tabular-nums text-muted-foreground">{sub}</p>}
    </>
  )
  const cls = 'flex w-full flex-col rounded-2xl border border-border bg-card p-4 text-left'
  return onClick ? (
    <button type="button" onClick={onClick} className={cn(cls, 'transition-colors hover:border-primary/40 hover:bg-muted/40 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary/40')}>
      {body}
    </button>
  ) : (
    <div className={cls}>{body}</div>
  )
}
