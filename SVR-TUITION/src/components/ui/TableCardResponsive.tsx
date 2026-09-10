'use client'

import * as React from 'react'
import { cn } from '@/lib/utils'
import { ChevronRight } from 'lucide-react'

/**
 * TableCardResponsive - Mobile-first data display pattern (UX-007)
 * 
 * Shows data as cards on mobile (<768px) and table on desktop.
 * Preserves all actions in both views.
 */

interface Column<T> {
  key: keyof T | string
  header: string
  render?: (item: T) => React.ReactNode
  hideOnMobile?: boolean
  width?: string
}

interface TableCardResponsiveProps<T> {
  data: T[]
  columns: Column<T>[]
  keyExtractor: (item: T) => string
  onRowClick?: (item: T) => void
  renderMobileCard?: (item: T, columns: Column<T>[]) => React.ReactNode
  renderActions?: (item: T) => React.ReactNode
  emptyMessage?: string
  className?: string
}

export function TableCardResponsive<T>({
  data,
  columns,
  keyExtractor,
  onRowClick,
  renderMobileCard,
  renderActions,
  emptyMessage = 'No data found',
  className,
}: TableCardResponsiveProps<T>) {
  if (data.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center py-12 text-center">
        <p className="text-muted-foreground">{emptyMessage}</p>
      </div>
    )
  }

  return (
    <div className={cn('w-full', className)}>
      {/* Desktop Table View */}
      <div className="hidden md:block overflow-x-auto">
        <table className="w-full">
          <thead>
            <tr className="border-b border-border/60">
              {columns.map((col) => (
                <th
                  key={String(col.key)}
                  className={cn(
                    'text-left py-3 px-3 text-sm font-medium text-muted-foreground',
                    col.width && `w-[${col.width}]`
                  )}
                >
                  {col.header}
                </th>
              ))}
              {renderActions && (
                <th className="text-right py-3 px-3 text-sm font-medium text-muted-foreground w-24">
                  Actions
                </th>
              )}
            </tr>
          </thead>
          <tbody className="divide-y divide-border/40">
            {data.map((item) => (
              <tr
                key={keyExtractor(item)}
                className={cn(
                  'transition-colors hover:bg-muted/50',
                  onRowClick && 'cursor-pointer'
                )}
                onClick={() => onRowClick?.(item)}
              >
                {columns.map((col) => (
                  <td key={String(col.key)} className="py-3 px-3">
                    {col.render
                      ? col.render(item)
                      : String((item as Record<string, unknown>)[String(col.key)] ?? '')}
                  </td>
                ))}
                {renderActions && (
                  <td className="py-3 px-3 text-right">
                    <div onClick={(e) => e.stopPropagation()}>
                      {renderActions(item)}
                    </div>
                  </td>
                )}
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {/* Mobile Card View */}
      <div className="md:hidden space-y-3">
        {data.map((item) => {
          if (renderMobileCard) {
            return (
              <div key={keyExtractor(item)}>
                {renderMobileCard(item, columns)}
              </div>
            )
          }

          // Default mobile card layout
          const mobileColumns = columns.filter((col) => !col.hideOnMobile)
          const primaryCol = mobileColumns[0]
          const secondaryCol = mobileColumns[1]

          return (
            <div
              key={keyExtractor(item)}
              className={cn(
                'rounded-xl border border-border/60 bg-card p-4',
                'transition-all hover:border-border hover:shadow-sm',
                onRowClick && 'cursor-pointer active:scale-[0.99]'
              )}
              onClick={() => onRowClick?.(item)}
            >
              {/* Card Header */}
              <div className="flex items-start justify-between gap-3">
                <div className="flex-1 min-w-0">
                  {/* Primary Content */}
                  {primaryCol && (
                    <div className="font-medium truncate">
                      {primaryCol.render
                        ? primaryCol.render(item)
                        : String((item as Record<string, unknown>)[String(primaryCol.key)] ?? '')}
                    </div>
                  )}
                  {/* Secondary Content */}
                  {secondaryCol && (
                    <div className="text-sm text-muted-foreground mt-0.5">
                      {secondaryCol.render
                        ? secondaryCol.render(item)
                        : String((item as Record<string, unknown>)[String(secondaryCol.key)] ?? '')}
                    </div>
                  )}
                </div>

                {/* Chevron or Actions */}
                {renderActions ? (
                  <div onClick={(e) => e.stopPropagation()}>
                    {renderActions(item)}
                  </div>
                ) : onRowClick ? (
                  <ChevronRight className="w-5 h-5 text-muted-foreground shrink-0" />
                ) : null}
              </div>

              {/* Additional Fields */}
              {mobileColumns.length > 2 && (
                <div className="mt-3 pt-3 border-t border-border/40 grid grid-cols-2 gap-2">
                  {mobileColumns.slice(2).map((col) => (
                    <div key={String(col.key)} className="text-sm">
                      <span className="text-muted-foreground">{col.header}: </span>
                      <span>
                        {col.render
                          ? col.render(item)
                          : String((item as Record<string, unknown>)[String(col.key)] ?? '')}
                      </span>
                    </div>
                  ))}
                </div>
              )}
            </div>
          )
        })}
      </div>
    </div>
  )
}

/**
 * MobileCardField - Individual field display within a mobile card
 */
interface MobileCardFieldProps {
  label: string
  value: React.ReactNode
  className?: string
}

export function MobileCardField({ label, value, className }: MobileCardFieldProps) {
  return (
    <div className={cn('text-sm', className)}>
      <span className="text-muted-foreground">{label}: </span>
      <span className="font-medium">{value}</span>
    </div>
  )
}

/**
 * StatusBadge - Consistent status display for tables/cards
 */
interface StatusBadgeProps {
  status: string
  variant?: 'success' | 'warning' | 'error' | 'info' | 'neutral'
}

const variantStyles = {
  success: 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400',
  warning: 'bg-yellow-100 text-yellow-700 dark:bg-yellow-900/30 dark:text-yellow-400',
  error: 'bg-red-100 text-red-700 dark:bg-red-900/30 dark:text-red-400',
  info: 'bg-blue-100 text-blue-700 dark:bg-blue-900/30 dark:text-blue-400',
  neutral: 'bg-gray-100 text-gray-700 dark:bg-gray-900/30 dark:text-gray-400',
}

export function StatusBadge({ status, variant = 'neutral' }: StatusBadgeProps) {
  return (
    <span
      className={cn(
        'inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-medium',
        variantStyles[variant]
      )}
    >
      {status}
    </span>
  )
}
