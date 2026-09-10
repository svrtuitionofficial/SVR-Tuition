'use client'

import * as React from 'react'
import * as DialogPrimitive from '@radix-ui/react-dialog'
import { X } from 'lucide-react'
import { cn } from '@/lib/utils'

/**
 * DialogBase - Accessible modal primitive (UX-004)
 * 
 * Features:
 * - Focus trap (handled by Radix Dialog)
 * - Esc close (handled by Radix Dialog)
 * - Return focus to trigger element on close
 * - ARIA attributes for screen readers
 * - Consistent styling across all roles
 */

interface DialogBaseProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  title: string
  description?: string
  children: React.ReactNode
  className?: string
  size?: 'sm' | 'md' | 'lg' | 'xl' | 'full'
  showClose?: boolean
}

const sizeClasses = {
  sm: 'max-w-sm',
  md: 'max-w-md',
  lg: 'max-w-lg',
  xl: 'max-w-xl',
  full: 'max-w-[calc(100%-2rem)] sm:max-w-2xl',
}

export function DialogBase({
  open,
  onOpenChange,
  title,
  description,
  children,
  className,
  size = 'md',
  showClose = true,
}: DialogBaseProps) {
  const triggerRef = React.useRef<HTMLElement | null>(null)

  React.useEffect(() => {
    if (open) {
      triggerRef.current = document.activeElement as HTMLElement
    }
  }, [open])

  const handleOpenChange = (isOpen: boolean) => {
    onOpenChange(isOpen)
    if (!isOpen && triggerRef.current) {
      requestAnimationFrame(() => {
        triggerRef.current?.focus()
      })
    }
  }

  return (
    <DialogPrimitive.Root open={open} onOpenChange={handleOpenChange}>
      <DialogPrimitive.Portal>
        <DialogPrimitive.Overlay
          className={cn(
            'fixed inset-0 z-50 bg-black/55 backdrop-blur-sm',
            'data-[state=open]:animate-in data-[state=open]:fade-in-0',
            'data-[state=closed]:animate-out data-[state=closed]:fade-out-0'
          )}
        />
        <DialogPrimitive.Content
          className={cn(
            'fixed left-1/2 top-1/2 z-50 w-[calc(100%-2rem)] -translate-x-1/2 -translate-y-1/2',
            'rounded-2xl border border-border/60 bg-card p-6 shadow-2xl',
            'text-card-foreground',
            'data-[state=open]:animate-in data-[state=open]:fade-in-0 data-[state=open]:zoom-in-95',
            'data-[state=closed]:animate-out data-[state=closed]:fade-out-0 data-[state=closed]:zoom-out-95',
            'max-h-[85vh] overflow-y-auto',
            'focus:outline-none focus-visible:ring-2 focus-visible:ring-ring/50',
            sizeClasses[size],
            className
          )}
          aria-describedby={description ? 'dialog-description' : undefined}
        >
          {/* Header */}
          <div className="mb-4 flex flex-col gap-1.5 pr-8">
            <DialogPrimitive.Title className="text-lg font-semibold leading-tight">
              {title}
            </DialogPrimitive.Title>
            {description && (
              <DialogPrimitive.Description
                id="dialog-description"
                className="text-sm text-muted-foreground"
              >
                {description}
              </DialogPrimitive.Description>
            )}
          </div>

          {/* Content */}
          <div>{children}</div>

          {/* Close Button */}
          {showClose && (
            <DialogPrimitive.Close
              className={cn(
                'absolute right-4 top-4 rounded-lg p-1.5',
                'text-muted-foreground transition-colors',
                'hover:bg-muted hover:text-foreground',
                'focus-visible:ring-2 focus-visible:ring-ring/50 focus-visible:outline-none'
              )}
              aria-label="Close dialog"
            >
              <X className="size-4" />
            </DialogPrimitive.Close>
          )}
        </DialogPrimitive.Content>
      </DialogPrimitive.Portal>
    </DialogPrimitive.Root>
  )
}

/**
 * DialogFooter - Consistent footer layout for dialog actions
 */
interface DialogFooterProps {
  children: React.ReactNode
  className?: string
}

export function DialogFooter({ children, className }: DialogFooterProps) {
  return (
    <div
      className={cn(
        'mt-6 flex flex-col-reverse gap-2 sm:flex-row sm:justify-end',
        className
      )}
    >
      {children}
    </div>
  )
}

/**
 * DialogSection - Semantic section within dialog content
 */
interface DialogSectionProps {
  children: React.ReactNode
  className?: string
}

export function DialogSection({ children, className }: DialogSectionProps) {
  return <div className={cn('space-y-4', className)}>{children}</div>
}
