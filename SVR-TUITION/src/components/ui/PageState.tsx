'use client'

import React from 'react'
import { 
  Loader2, 
  Search, 
  AlertCircle, 
  RefreshCw, 
  ArrowLeft,
  Inbox
} from 'lucide-react'
import { Button } from '@/components/ui/button'
import { cn } from '@/lib/utils'
import { m } from '@/lib/motion'

interface PageStateProps {
  children?: React.ReactNode
  isLoading?: boolean
  isEmpty?: boolean
  isError?: boolean
  error?: string | Error
  emptyTitle?: string
  emptyDescription?: string
  emptyAction?: {
    label: string
    onClick: () => void
    icon?: React.ReactNode
  }
  onRetry?: () => void
  loadingMessage?: string
  className?: string
}

/**
 * A unified component to handle common page states (Loading, Empty, Error)
 * satisfies UX-006: Standard Loading/Empty/Error States
 */
export function PageState({
  children,
  isLoading,
  isEmpty,
  isError,
  error,
  emptyTitle = "No data found",
  emptyDescription = "There's nothing to show here right now.",
  emptyAction,
  onRetry,
  loadingMessage = "Loading content...",
  className
}: PageStateProps) {
  
  // 1. Loading State
  if (isLoading) {
    return (
      <div className={cn("flex flex-col items-center justify-center min-h-[400px] p-8 animate-fade-in", className)}>
        <div className="relative">
          <Loader2 className="w-12 h-12 text-primary animate-spin opacity-20" />
          <Loader2 className="w-12 h-12 text-primary animate-spin absolute inset-0 [animation-duration:1.5s]" />
        </div>
        <p className="mt-6 text-sm font-medium text-muted-foreground animate-pulse">
          {loadingMessage}
        </p>
      </div>
    )
  }

  // 2. Error State
  if (isError) {
    return (
      <div className={cn("flex flex-col items-center justify-center min-h-[400px] p-8 text-center animate-shake", className)}>
        <div className="w-20 h-20 rounded-3xl bg-red-500/10 flex items-center justify-center mb-6">
          <AlertCircle className="w-10 h-10 text-red-500" />
        </div>
        <h3 className="text-xl font-bold text-foreground mb-2">Something went wrong</h3>
        <p className="text-muted-foreground max-w-xs mb-8">
          {typeof error === 'string' ? error : error?.message || "An unexpected error occurred while fetching data."}
        </p>
        <div className="flex items-center gap-3">
          {onRetry && (
            <Button onClick={onRetry} className="gap-2 rounded-xl">
              <RefreshCw className="w-4 h-4" />
              Try Again
            </Button>
          )}
          <Button variant="outline" onClick={() => window.history.back()} className="rounded-xl">
            <ArrowLeft className="w-4 h-4 mr-2" />
            Go Back
          </Button>
        </div>
      </div>
    )
  }

  // 3. Empty State
  if (isEmpty) {
    return (
      <m.div 
        initial={{ opacity: 0, scale: 0.95 }}
        animate={{ opacity: 1, scale: 1 }}
        className={cn("flex flex-col items-center justify-center min-h-[400px] p-8 text-center", className)}
      >
        <div className="w-24 h-24 rounded-full bg-sidebar-accent flex items-center justify-center mb-6 relative overflow-hidden group">
          <Inbox className="w-12 h-12 text-muted-foreground/40 transition-transform group-hover:scale-110 duration-500" />
          <div className="absolute inset-0 bg-gradient-to-tr from-primary/5 to-transparent opacity-0 group-hover:opacity-100 transition-opacity" />
        </div>
        <h3 className="text-xl font-bold text-foreground mb-2">{emptyTitle}</h3>
        <p className="text-muted-foreground max-w-sm mb-10">
          {emptyDescription}
        </p>
        {emptyAction && (
          <Button 
            onClick={emptyAction.onClick} 
            className="gap-2 rounded-2xl h-12 px-6 shadow-xl shadow-primary/20 hover:shadow-primary/30 transition-all font-semibold"
          >
            {emptyAction.icon}
            {emptyAction.label}
          </Button>
        )}
      </m.div>
    )
  }

  // 4. Content State
  return <>{children}</>
}
