'use client'

import { useState, useEffect } from 'react'
import Link from 'next/link'
import {
  Trash2,
  ShieldAlert,
  ArrowLeft,
  CheckCircle2,
  Clock,
  AlertTriangle,
  FileText,
  UserX,
  HelpCircle,
  LogIn,
  Loader2,
} from 'lucide-react'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { createClient } from '@/lib/supabase/client'

export default function DeleteAccountPage() {
  const [email, setEmail] = useState('')
  const [reason, setReason] = useState('')
  const [submitted, setSubmitted] = useState(false)
  const [loading, setLoading] = useState(false)
  const [authChecking, setAuthChecking] = useState(true)
  const [isAuthenticated, setIsAuthenticated] = useState(false)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    async function checkAuth() {
      try {
        const supabase = createClient()
        if (supabase) {
          const { data } = await supabase.auth.getUser()
          if (data?.user) {
            setIsAuthenticated(true)
            setEmail(data.user.email || '')
          } else {
            setIsAuthenticated(false)
          }
        }
      } catch (err) {
        console.error('Error checking auth state:', err)
        setIsAuthenticated(false)
      } finally {
        setAuthChecking(false)
      }
    }

    checkAuth()
  }, [])

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault()
    if (!email.trim()) {
      setError('Please enter your registered email address.')
      return
    }

    if (!isAuthenticated) {
      setError('You must be signed in to submit an account deletion request.')
      return
    }

    setLoading(true)
    setError(null)

    try {
      const res = await fetch('/api/account/delete', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email: email.trim(), reason: reason.trim() }),
      })

      const data = await res.json()

      if (!res.ok) {
        throw new Error(data.error || 'Failed to submit account deletion request.')
      }

      setSubmitted(true)
    } catch (err: any) {
      setError(err?.message || 'An error occurred. Please try again or email svr.tuition.official@gmail.com.')
    } finally {
      setLoading(false)
    }
  }

  return (
    <main className="min-h-screen bg-gradient-to-b from-background via-muted/20 to-background py-12 px-4 sm:px-6 lg:px-8">
      <div className="mx-auto max-w-3xl space-y-8">
        {/* Navigation */}
        <div>
          <Link
            href="/"
            className="inline-flex items-center gap-2 text-sm font-medium text-muted-foreground hover:text-foreground transition-colors mb-6 group"
          >
            <ArrowLeft className="h-4 w-4 transition-transform group-hover:-translate-x-1" />
            Back to Home
          </Link>

          <div className="rounded-3xl border border-destructive/20 bg-card p-6 sm:p-10 shadow-sm relative overflow-hidden">
            <div className="absolute top-0 right-0 -mt-10 -mr-10 h-48 w-48 rounded-full bg-destructive/10 blur-3xl pointer-events-none" />

            <div className="inline-flex items-center gap-2 rounded-full border border-destructive/30 bg-destructive/10 px-3 py-1 text-xs font-semibold text-destructive mb-4">
              <UserX className="h-3.5 w-3.5" />
              Google Play Account Deletion Portal
            </div>

            <h1 className="text-3xl sm:text-4xl font-bold tracking-tight text-foreground">
              Request Account & Data Deletion
            </h1>
            <p className="mt-3 text-base text-muted-foreground max-w-2xl leading-relaxed">
              In accordance with Google Play Store policies and global data privacy standards (DPDPA 2023 & GDPR),
              you can request permanent deletion of your SVR Tuition account and all associated personal records.
            </p>
          </div>
        </div>

        {/* Informational Cards */}
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div className="rounded-2xl border border-border/80 bg-card p-5 space-y-3">
            <div className="flex items-center gap-2 text-sm font-semibold text-foreground">
              <Trash2 className="h-4 w-4 text-destructive" />
              What will be permanently deleted:
            </div>
            <ul className="space-y-2 text-xs text-muted-foreground">
              <li className="flex items-start gap-2">
                <CheckCircle2 className="h-3.5 w-3.5 text-emerald-600 shrink-0 mt-0.5" />
                <span>Profile info (name, email, phone numbers, standard, DOB, address).</span>
              </li>
              <li className="flex items-start gap-2">
                <CheckCircle2 className="h-3.5 w-3.5 text-emerald-600 shrink-0 mt-0.5" />
                <span>Uploaded homework answers, test paper submissions, and avatars.</span>
              </li>
              <li className="flex items-start gap-2">
                <CheckCircle2 className="h-3.5 w-3.5 text-emerald-600 shrink-0 mt-0.5" />
                <span>In-app chat messages, announcements, and push notification tokens.</span>
              </li>
              <li className="flex items-start gap-2">
                <CheckCircle2 className="h-3.5 w-3.5 text-emerald-600 shrink-0 mt-0.5" />
                <span>Authentication login credentials and OAuth linkage.</span>
              </li>
            </ul>
          </div>

          <div className="rounded-2xl border border-border/80 bg-card p-5 space-y-3">
            <div className="flex items-center gap-2 text-sm font-semibold text-foreground">
              <AlertTriangle className="h-4 w-4 text-amber-600 dark:text-amber-400" />
              What is retained & Timeline:
            </div>
            <ul className="space-y-2 text-xs text-muted-foreground">
              <li className="flex items-start gap-2">
                <Clock className="h-3.5 w-3.5 text-amber-600 shrink-0 mt-0.5" />
                <span><strong>Timeline:</strong> Account access and personal records are permanently erased upon confirmation.</span>
              </li>
              <li className="flex items-start gap-2">
                <FileText className="h-3.5 w-3.5 text-amber-600 shrink-0 mt-0.5" />
                <span><strong>Legal Compliance:</strong> Payment receipts and tax records may be retained for statutory audit compliance.</span>
              </li>
              <li className="flex items-start gap-2">
                <ShieldAlert className="h-3.5 w-3.5 text-destructive shrink-0 mt-0.5" />
                <span><strong>Irreversible:</strong> Once deleted, your account and academic progress cannot be restored.</span>
              </li>
            </ul>
          </div>
        </div>

        {/* Submission Form / Success State */}
        <div className="rounded-3xl border border-border/80 bg-card p-6 sm:p-10 shadow-sm space-y-6">
          {authChecking ? (
            <div className="flex flex-col items-center justify-center py-10 space-y-3">
              <Loader2 className="h-6 w-6 animate-spin text-muted-foreground" />
              <p className="text-xs text-muted-foreground">Verifying authentication status...</p>
            </div>
          ) : submitted ? (
            <div className="text-center py-8 space-y-4">
              <div className="mx-auto flex h-14 w-14 items-center justify-center rounded-full bg-emerald-500/10 text-emerald-600 dark:text-emerald-400">
                <CheckCircle2 className="h-8 w-8" />
              </div>
              <h2 className="text-2xl font-bold text-foreground">Account Deleted Successfully</h2>
              <p className="text-sm text-muted-foreground max-w-md mx-auto leading-relaxed">
                Your account and all associated personal data for <strong className="text-foreground">{email}</strong> have been permanently deleted from our records.
              </p>
              <div className="pt-4 flex justify-center gap-3">
                <Link href="/">
                  <Button variant="outline">Return to Home</Button>
                </Link>
              </div>
            </div>
          ) : !isAuthenticated ? (
            <div className="space-y-6 text-center py-4">
              <div className="mx-auto flex h-12 w-12 items-center justify-center rounded-full bg-amber-500/10 text-amber-600">
                <ShieldAlert className="h-6 w-6" />
              </div>
              <div className="space-y-2">
                <h2 className="text-xl font-bold text-foreground">Identity Verification Required</h2>
                <p className="text-sm text-muted-foreground max-w-md mx-auto leading-relaxed">
                  To protect our students, parents, and tutors from unauthorized account deletion, you must be signed in to verify ownership before submitting a deletion request.
                </p>
              </div>

              <div className="flex flex-col sm:flex-row items-center justify-center gap-3 pt-2">
                <Link href="/login?next=/delete-account" className="w-full sm:w-auto">
                  <Button className="w-full sm:w-auto gap-2">
                    <LogIn className="h-4 w-4" />
                    Sign In to Continue
                  </Button>
                </Link>
                <a href="mailto:svr.tuition.official@gmail.com" className="w-full sm:w-auto">
                  <Button variant="outline" className="w-full sm:w-auto">
                    Contact Privacy Team
                  </Button>
                </a>
              </div>
            </div>
          ) : (
            <form onSubmit={handleSubmit} className="space-y-5">
              <h2 className="text-xl font-bold text-foreground flex items-center gap-2">
                <Trash2 className="h-5 w-5 text-destructive" />
                Confirm Account Deletion
              </h2>
              <p className="text-xs text-muted-foreground">
                You are currently signed in as <strong className="text-foreground">{email}</strong>. Deleting your account will immediately revoke access and erase your student/parent/tutor profile.
              </p>

              {error && (
                <div className="rounded-xl border border-destructive/30 bg-destructive/10 p-3 text-xs text-destructive flex items-center gap-2">
                  <AlertTriangle className="h-4 w-4 shrink-0" />
                  <span>{error}</span>
                </div>
              )}

              <div className="space-y-2">
                <Label htmlFor="email" className="text-xs font-semibold">
                  Authenticated Account Email
                </Label>
                <Input
                  id="email"
                  type="email"
                  value={email}
                  disabled={true}
                  className="rounded-xl bg-muted/50 cursor-not-allowed"
                />
              </div>

              <div className="space-y-2">
                <Label htmlFor="reason" className="text-xs font-semibold">
                  Reason for Deletion (Optional)
                </Label>
                <textarea
                  id="reason"
                  rows={3}
                  placeholder="e.g. Completed academic tuition term, no longer studying with SVR Tuition..."
                  value={reason}
                  onChange={(e) => setReason(e.target.value)}
                  className="w-full rounded-xl border border-input bg-transparent px-3 py-2 text-xs shadow-xs focus-visible:outline-none focus-visible:ring-1 focus-visible:ring-ring disabled:cursor-not-allowed disabled:opacity-50"
                  disabled={loading}
                />
              </div>

              <div className="pt-2">
                <Button
                  type="submit"
                  variant="destructive"
                  disabled={loading || !email.trim()}
                  className="w-full sm:w-auto rounded-xl font-semibold"
                >
                  {loading ? 'Deleting Account...' : 'Permanently Delete My Account'}
                </Button>
              </div>
            </form>
          )}
        </div>

        {/* Direct Contact Support */}
        <div className="text-center text-xs text-muted-foreground space-y-2 pb-8">
          <p className="flex items-center justify-center gap-1.5">
            <HelpCircle className="h-3.5 w-3.5" />
            Questions regarding data privacy? Contact our Data Protection Officer at{' '}
            <a href="mailto:svr.tuition.official@gmail.com" className="text-primary hover:underline font-medium">
              svr.tuition.official@gmail.com
            </a>
          </p>
          <p>© {new Date().getFullYear()} SVR Tuition. All rights reserved.</p>
        </div>
      </div>
    </main>
  )
}
