'use client'

import React from 'react'
import { AlertTriangle, RefreshCw, Home, Lock, Ban, CreditCard } from 'lucide-react'
import Link from 'next/link'

interface ErrorBoundaryProps {
  children: React.ReactNode
  fallback?: React.ReactNode
}

interface ErrorBoundaryState {
  hasError: boolean
  error?: Error
}

// Generic Error Boundary Component
export class ErrorBoundary extends React.Component<ErrorBoundaryProps, ErrorBoundaryState> {
  constructor(props: ErrorBoundaryProps) {
    super(props)
    this.state = { hasError: false }
  }

  static getDerivedStateFromError(error: Error) {
    return { hasError: true, error }
  }

  componentDidCatch(error: Error, errorInfo: React.ErrorInfo) {
    console.error('Error caught by boundary:', error, errorInfo)
  }

  render() {
    if (this.state.hasError) {
      if (this.props.fallback) {
        return this.props.fallback
      }

      return (
        <div className="min-h-[400px] flex items-center justify-center p-8">
          <div className="text-center max-w-md">
            <div className="w-16 h-16 rounded-full bg-red-500/10 flex items-center justify-center mx-auto mb-4">
              <AlertTriangle className="w-8 h-8 text-red-400" />
            </div>
            <h2 className="text-xl font-semibold text-white mb-2">Something went wrong</h2>
            <p className="text-slate-400 mb-6">
              We encountered an unexpected error. Please try refreshing the page.
            </p>
            <button
              onClick={() => this.setState({ hasError: false })}
              className="inline-flex items-center gap-2 px-4 py-2 rounded-lg bg-slate-800 text-white hover:bg-slate-700 transition-colors"
            >
              <RefreshCw className="w-4 h-4" />
              Try Again
            </button>
          </div>
        </div>
      )
    }

    return this.props.children
  }
}

// Access Denied Component
interface AccessDeniedProps {
  title?: string
  message?: string
  showHomeLink?: boolean
}

export function AccessDenied({ 
  title = "Access Denied", 
  message = "You don't have permission to access this page.",
  showHomeLink = true 
}: AccessDeniedProps) {
  return (
    <div className="min-h-screen flex items-center justify-center p-8 bg-gradient-to-br from-slate-950 via-slate-900 to-slate-950">
      <div className="text-center max-w-md">
        <div className="w-20 h-20 rounded-full bg-red-500/10 flex items-center justify-center mx-auto mb-6">
          <Lock className="w-10 h-10 text-red-400" />
        </div>
        <h1 className="text-2xl font-bold text-white mb-3">{title}</h1>
        <p className="text-slate-400 mb-8">{message}</p>
        {showHomeLink && (
          <Link 
            href="/"
            className="inline-flex items-center gap-2 px-6 py-3 rounded-xl bg-gradient-to-r from-blue-600 to-indigo-600 text-white font-medium hover:opacity-90 transition-opacity"
          >
            <Home className="w-4 h-4" />
            Return Home
          </Link>
        )}
      </div>
    </div>
  )
}

// Account Suspended Component
interface AccountSuspendedProps {
  reason?: string
  endsAt?: string
}

export function AccountSuspended({ reason, endsAt }: AccountSuspendedProps) {
  return (
    <div className="min-h-screen flex items-center justify-center p-8 bg-gradient-to-br from-slate-950 via-slate-900 to-slate-950">
      <div className="text-center max-w-md">
        <div className="w-20 h-20 rounded-full bg-orange-500/10 flex items-center justify-center mx-auto mb-6">
          <Ban className="w-10 h-10 text-orange-400" />
        </div>
        <h1 className="text-2xl font-bold text-white mb-3">Account Suspended</h1>
        <p className="text-slate-400 mb-4">
          Your account has been temporarily suspended.
        </p>
        {reason && (
          <div className="p-4 rounded-xl bg-slate-800/50 border border-slate-700 mb-4">
            <p className="text-sm text-slate-400 mb-1">Reason:</p>
            <p className="text-white">{reason}</p>
          </div>
        )}
        {endsAt && (
          <p className="text-sm text-slate-400">
            Suspension ends: {new Date(endsAt).toLocaleDateString('en-IN', {
              day: 'numeric',
              month: 'long',
              year: 'numeric',
              hour: '2-digit',
              minute: '2-digit'
            })}
          </p>
        )}
        <div className="mt-8">
          <p className="text-xs text-slate-500">
            Please contact the administrator for more information.
          </p>
        </div>
      </div>
    </div>
  )
}

// Payment Required Component
interface PaymentRequiredProps {
  amount?: number
  dueDate?: string
}

export function PaymentRequired({ amount, dueDate }: PaymentRequiredProps) {
  return (
    <div className="min-h-screen flex items-center justify-center p-8 bg-gradient-to-br from-slate-950 via-slate-900 to-slate-950">
      <div className="text-center max-w-md">
        <div className="w-20 h-20 rounded-full bg-amber-500/10 flex items-center justify-center mx-auto mb-6">
          <CreditCard className="w-10 h-10 text-amber-400" />
        </div>
        <h1 className="text-2xl font-bold text-white mb-3">Payment Required</h1>
        <p className="text-slate-400 mb-6">
          Your account access is restricted due to pending payments.
        </p>
        {amount && (
          <div className="p-4 rounded-xl bg-amber-500/10 border border-amber-500/20 mb-4">
            <p className="text-sm text-slate-400 mb-1">Amount Due:</p>
            <p className="text-2xl font-bold text-amber-400">₹{amount / 100}</p>
          </div>
        )}
        {dueDate && (
          <p className="text-sm text-slate-400 mb-6">
            Due Date: {new Date(dueDate).toLocaleDateString('en-IN')}
          </p>
        )}
        <div className="space-y-3">
          <Link 
            href="/student/payments"
            className="inline-flex items-center gap-2 px-6 py-3 rounded-xl bg-gradient-to-r from-amber-500 to-orange-500 text-white font-medium hover:opacity-90 transition-opacity w-full justify-center"
          >
            <CreditCard className="w-4 h-4" />
            View Payments
          </Link>
          <p className="text-xs text-slate-500">
            Contact the administrator if you believe this is an error.
          </p>
        </div>
      </div>
    </div>
  )
}

// Not Found Component
interface NotFoundProps {
  title?: string
  message?: string
  backHref?: string
  backLabel?: string
}

export function NotFound({ 
  title = "Page Not Found",
  message = "The page you're looking for doesn't exist or has been moved.",
  backHref = "/",
  backLabel = "Go Back Home"
}: NotFoundProps) {
  return (
    <div className="min-h-screen flex items-center justify-center p-8 bg-gradient-to-br from-slate-950 via-slate-900 to-slate-950">
      <div className="text-center max-w-md">
        <div className="text-8xl font-bold text-slate-800 mb-4">404</div>
        <h1 className="text-2xl font-bold text-white mb-3">{title}</h1>
        <p className="text-slate-400 mb-8">{message}</p>
        <Link 
          href={backHref}
          className="inline-flex items-center gap-2 px-6 py-3 rounded-xl bg-gradient-to-r from-blue-600 to-indigo-600 text-white font-medium hover:opacity-90 transition-opacity"
        >
          <Home className="w-4 h-4" />
          {backLabel}
        </Link>
      </div>
    </div>
  )
}

// Loading Component
export function Loading({ message = "Loading..." }: { message?: string }) {
  return (
    <div className="min-h-[400px] flex items-center justify-center">
      <div className="text-center">
        <div className="w-12 h-12 border-4 border-blue-500/20 border-t-blue-500 rounded-full animate-spin mx-auto mb-4" />
        <p className="text-slate-400">{message}</p>
      </div>
    </div>
  )
}

// Empty State Component
interface EmptyStateProps {
  icon?: React.ReactNode
  title: string
  message?: string
  action?: {
    label: string
    onClick: () => void
  }
}

export function EmptyState({ icon, title, message, action }: EmptyStateProps) {
  return (
    <div className="min-h-[400px] flex items-center justify-center p-8">
      <div className="text-center max-w-sm">
        {icon && (
          <div className="w-16 h-16 rounded-full bg-slate-800/50 flex items-center justify-center mx-auto mb-4">
            {icon}
          </div>
        )}
        <h3 className="text-lg font-semibold text-white mb-2">{title}</h3>
        {message && <p className="text-slate-400 mb-6">{message}</p>}
        {action && (
          <button
            onClick={action.onClick}
            className="px-4 py-2 rounded-lg bg-blue-600 text-white hover:bg-blue-500 transition-colors"
          >
            {action.label}
          </button>
        )}
      </div>
    </div>
  )
}

// Offline Component
export function Offline() {
  return (
    <div className="min-h-screen flex items-center justify-center p-8 bg-gradient-to-br from-slate-950 via-slate-900 to-slate-950">
      <div className="text-center max-w-md">
        <div className="w-20 h-20 rounded-full bg-slate-800/50 flex items-center justify-center mx-auto mb-6">
          <svg className="w-10 h-10 text-slate-400" fill="none" viewBox="0 0 24 24" stroke="currentColor">
            <path strokeLinecap="round" strokeLinejoin="round" strokeWidth={2} d="M18.364 5.636a9 9 0 010 12.728m0 0l-2.829-2.829m2.829 2.829L21 21M15.536 8.464a5 5 0 010 7.072m0 0l-2.829-2.829m-4.243 2.829a4.978 4.978 0 01-1.414-2.83m-1.414 5.658a9 9 0 01-2.167-9.238m7.824 2.167a1 1 0 111.414 1.414m-1.414-1.414L3 3m8.293 8.293l1.414 1.414" />
          </svg>
        </div>
        <h1 className="text-2xl font-bold text-white mb-3">You&apos;re Offline</h1>
        <p className="text-slate-400 mb-8">
          Please check your internet connection and try again.
        </p>
        <button
          onClick={() => window.location.reload()}
          className="inline-flex items-center gap-2 px-6 py-3 rounded-xl bg-slate-800 text-white font-medium hover:bg-slate-700 transition-colors"
        >
          <RefreshCw className="w-4 h-4" />
          Retry
        </button>
      </div>
    </div>
  )
}
