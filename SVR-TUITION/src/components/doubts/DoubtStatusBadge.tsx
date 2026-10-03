import React from 'react'
import { cn } from '@/lib/utils'
import type { BadgeTone } from '@/lib/doubts'

const TONE: Record<BadgeTone, string> = {
  success: 'bg-emerald-100 text-emerald-700 dark:bg-emerald-900/30 dark:text-emerald-400',
  info: 'bg-blue-100 text-blue-700 dark:bg-blue-900/30 dark:text-blue-400',
  warning: 'bg-amber-100 text-amber-700 dark:bg-amber-900/30 dark:text-amber-400',
  destructive: 'bg-rose-100 text-rose-700 dark:bg-rose-900/30 dark:text-rose-400',
  neutral: 'bg-muted text-muted-foreground',
}

/** Flutter `AppBadge(label, tone)` for the Doubt Desk. */
export function DoubtStatusBadge({ label, tone, className }: { label: string; tone: BadgeTone; className?: string }) {
  return <span className={cn('inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-semibold whitespace-nowrap', TONE[tone], className)}>{label}</span>
}
