'use client'

import { useState, useEffect } from 'react'
import Link from 'next/link'
import {
  ArrowLeft,
  Mail,
  CheckCircle2,
  AlertCircle,
  KeyRound,
  RefreshCw,
  Send,
} from 'lucide-react'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Card, CardContent, CardDescription, CardFooter, CardHeader, CardTitle } from '@/components/ui/card'
import { Logo } from '@/components/ui/logo'
import { AnimatePresence, m } from '@/lib/motion'
import { createClient } from '@/lib/supabase/client'

const EMAIL_REGEX = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
const RESEND_COOLDOWN_SECONDS = 60

export default function ForgotPasswordPage() {
  const [email, setEmail] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [loading, setLoading] = useState(false)
  const [submitted, setSubmitted] = useState(false)
  const [cooldown, setCooldown] = useState(0)
  const [isMobile, setIsMobile] = useState(false)

  useEffect(() => {
    const mediaQuery = window.matchMedia('(max-width: 1023px)')
    const updateIsMobile = () => setIsMobile(mediaQuery.matches)

    updateIsMobile()
    mediaQuery.addEventListener('change', updateIsMobile)
    return () => mediaQuery.removeEventListener('change', updateIsMobile)
  }, [])

  // Countdown timer for resending
  useEffect(() => {
    if (cooldown <= 0) return
    const timer = setInterval(() => {
      setCooldown((prev) => (prev > 0 ? prev - 1 : 0))
    }, 1000)
    return () => clearInterval(timer)
  }, [cooldown])

  const validateEmail = (val: string): boolean => {
    const trimmed = val.trim()
    if (!trimmed) {
      setError('Please enter your email address.')
      return false
    }
    if (!EMAIL_REGEX.test(trimmed)) {
      setError('Please enter a valid email address (e.g. name@example.com).')
      return false
    }
    return true
  }

  const handleSendResetLink = async (e?: React.FormEvent) => {
    if (e) e.preventDefault()
    setError(null)

    const cleanEmail = email.trim().toLowerCase()
    if (!validateEmail(cleanEmail)) {
      return
    }

    setLoading(true)

    try {
      const supabase = createClient()
      if (!supabase) {
        throw new Error('Authentication service is currently unavailable. Please try again later.')
      }

      const redirectUrl =
        typeof window !== 'undefined'
          ? `${window.location.origin}/auth/callback?next=/reset-password`
          : undefined

      const { error: resetError } = await supabase.auth.resetPasswordForEmail(cleanEmail, {
        redirectTo: redirectUrl,
      })

      if (resetError) {
        const msg = resetError.message?.toLowerCase() || ''
        if (msg.includes('rate') || msg.includes('too many')) {
          setError('Too many password reset attempts. Please wait a few minutes before trying again.')
          setLoading(false)
          return
        }
        // For general or server errors
        console.error('Password reset error:', resetError)
      }

      // In accordance with OWASP anti-account-enumeration standards:
      // Always transition to the success state whether the user exists or not.
      setSubmitted(true)
      setCooldown(RESEND_COOLDOWN_SECONDS)
    } catch (err: any) {
      console.error('Password reset failure:', err)
      setError(
        err?.message ||
          'Unable to send password reset email. Please check your internet connection and try again.'
      )
    } finally {
      setLoading(false)
    }
  }

  const handleTryDifferentEmail = () => {
    setSubmitted(false)
    setError(null)
    setEmail('')
  }

  return (
    <div className="min-h-screen flex items-center justify-center relative overflow-hidden px-4 py-8">
      {/* Animated Background */}
      <div className="fixed inset-0 bg-gradient-to-br from-slate-50 via-blue-50 to-indigo-100 dark:from-slate-950 dark:via-blue-950 dark:to-indigo-950">
        {!isMobile && (
          <>
            <m.div
              className="absolute -top-[10%] -left-[10%] w-[600px] h-[600px] rounded-full bg-gradient-to-br from-cyan-400/30 to-blue-500/30 blur-3xl"
              animate={{
                x: [0, 100, 0],
                y: [0, -50, 0],
                scale: [1, 1.1, 1],
              }}
              transition={{
                duration: 8,
                repeat: Infinity,
                ease: 'easeInOut',
              }}
            />
            <m.div
              className="absolute -bottom-[5%] -right-[5%] w-[500px] h-[500px] rounded-full bg-gradient-to-br from-indigo-400/20 to-cyan-500/20 blur-3xl"
              animate={{
                x: [0, -80, 0],
                y: [0, 60, 0],
                scale: [1, 1.2, 1],
              }}
              transition={{
                duration: 10,
                repeat: Infinity,
                ease: 'easeInOut',
              }}
            />
          </>
        )}
      </div>

      <div className="w-full max-w-md relative z-10">
        <m.div
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.4 }}
        >
          <Card className="relative overflow-hidden bg-white/90 dark:bg-slate-900/90 backdrop-blur-xl border border-white/50 dark:border-white/10 shadow-2xl shadow-blue-500/10">
            {/* Decorative top gradient */}
            <div className="absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-cyan-500 via-blue-500 to-indigo-500" />

            <CardHeader className="space-y-2 text-center pt-8 pb-4 px-6 sm:px-8">
              <m.div
                className="flex justify-center mb-4"
                initial={{ scale: 0, opacity: 0 }}
                animate={{ scale: 1, opacity: 1 }}
                transition={{ type: 'spring', stiffness: 100, delay: 0.1 }}
              >
                <div className="relative">
                  <div className="w-14 h-14 rounded-2xl bg-gradient-to-tr from-blue-600 to-cyan-500 flex items-center justify-center text-white shadow-lg shadow-blue-500/25">
                    {submitted ? (
                      <Mail className="w-7 h-7" />
                    ) : (
                      <KeyRound className="w-7 h-7" />
                    )}
                  </div>
                </div>
              </m.div>

              <CardTitle className="font-display text-2xl font-bold tracking-tight text-foreground">
                {submitted ? 'Check your email' : 'Forgot your password?'}
              </CardTitle>
              <CardDescription className="text-muted-foreground text-sm leading-relaxed">
                {submitted
                  ? `If an account exists for ${email}, you will receive a password reset link shortly.`
                  : 'Enter your registered email address and we will send you a secure link to reset your password.'}
              </CardDescription>
            </CardHeader>

            {submitted ? (
              <CardContent className="space-y-6 px-6 sm:px-8 pt-2 pb-6">
                <div className="rounded-2xl border border-emerald-500/20 bg-emerald-50/70 dark:bg-emerald-950/20 p-4 text-xs text-emerald-800 dark:text-emerald-300 space-y-2">
                  <div className="flex items-center gap-2 font-semibold text-sm">
                    <CheckCircle2 className="h-4 w-4 text-emerald-600 dark:text-emerald-400 shrink-0" />
                    Password reset instructions dispatched
                  </div>
                  <p className="leading-relaxed">
                    Please check your email inbox and spam/junk folder. Click the secure link in the email to set a new password. The link will expire in 1 hour.
                  </p>
                </div>

                <div className="space-y-3 pt-2">
                  <Button
                    type="button"
                    variant="outline"
                    onClick={() => handleSendResetLink()}
                    disabled={loading || cooldown > 0}
                    className="w-full h-11 rounded-xl gap-2 font-medium"
                  >
                    <RefreshCw className={`w-4 h-4 ${loading ? 'animate-spin' : ''}`} />
                    {cooldown > 0 ? `Resend email in ${cooldown}s` : 'Resend reset link'}
                  </Button>

                  <Button
                    type="button"
                    variant="ghost"
                    onClick={handleTryDifferentEmail}
                    className="w-full h-11 rounded-xl text-muted-foreground hover:text-foreground text-xs"
                  >
                    Try a different email address
                  </Button>
                </div>
              </CardContent>
            ) : (
              <form onSubmit={handleSendResetLink}>
                <CardContent className="space-y-4 px-6 sm:px-8 pt-2">
                  <AnimatePresence>
                    {error && (
                      <m.div
                        initial={{ opacity: 0, y: -10, height: 0 }}
                        animate={{ opacity: 1, y: 0, height: 'auto' }}
                        exit={{ opacity: 0, y: -10, height: 0 }}
                        role="alert"
                        className="p-3.5 text-xs text-red-600 bg-red-50 dark:bg-red-950/30 dark:text-red-400 rounded-xl border border-red-200 dark:border-red-900/50 flex items-start gap-2.5"
                      >
                        <AlertCircle className="w-4 h-4 text-red-500 shrink-0 mt-0.5" />
                        <span id="email-error">{error}</span>
                      </m.div>
                    )}
                  </AnimatePresence>

                  <div className="space-y-2">
                    <Label htmlFor="email" className="text-sm font-medium tracking-[0.01em] text-foreground">
                      Email address
                    </Label>
                    <div className="relative">
                      <Input
                        id="email"
                        name="email"
                        type="email"
                        placeholder="student@example.com"
                        value={email}
                        onChange={(e) => {
                          setEmail(e.target.value)
                          if (error) setError(null)
                        }}
                        required
                        autoComplete="email"
                        aria-invalid={!!error}
                        aria-describedby={error ? 'email-error' : undefined}
                        disabled={loading}
                        className="h-12 rounded-xl bg-slate-50 dark:bg-slate-800/50 border-slate-200 dark:border-slate-700 focus:bg-white dark:focus:bg-slate-800 focus:border-blue-500 focus:ring-2 focus:ring-blue-500/20 transition-[border-color,background-color,box-shadow] duration-200 placeholder:text-slate-400 pl-11"
                      />
                      <Mail className="w-5 h-5 text-slate-400 absolute left-3.5 top-1/2 -translate-y-1/2 pointer-events-none" />
                    </div>
                  </div>
                </CardContent>

                <CardFooter className="flex flex-col space-y-4 px-6 sm:px-8 pb-8 pt-4">
                  <Button
                    type="submit"
                    className="w-full h-12 rounded-xl bg-gradient-to-r from-cyan-600 via-blue-600 to-indigo-600 text-base font-semibold text-white shadow-lg shadow-cyan-500/25 transition-all duration-300 hover:-translate-y-0.5 hover:from-cyan-700 hover:via-blue-700 hover:to-indigo-700 hover:shadow-xl hover:shadow-cyan-500/30"
                    disabled={loading || !email.trim()}
                  >
                    {loading ? (
                      <span className="flex items-center gap-3">
                        <m.span
                          className="w-5 h-5 border-2 border-white/30 border-t-white rounded-full"
                          animate={{ rotate: 360 }}
                          transition={{ duration: 1, repeat: Infinity, ease: 'linear' }}
                        />
                        Sending link...
                      </span>
                    ) : (
                      <span className="flex items-center gap-2">
                        Send Reset Link
                        <Send className="w-4 h-4" />
                      </span>
                    )}
                  </Button>
                </CardFooter>
              </form>
            )}

            {/* Back to Login Footer */}
            <div className="border-t border-slate-100 dark:border-slate-800/60 bg-slate-50/50 dark:bg-slate-900/50 py-4 px-6 sm:px-8 text-center">
              <Link
                href="/login"
                className="inline-flex items-center gap-2 text-xs font-semibold text-blue-600 hover:text-blue-700 dark:text-blue-400 dark:hover:text-blue-300 transition-colors group"
              >
                <ArrowLeft className="w-4 h-4 transition-transform group-hover:-translate-x-1" />
                Back to Sign in
              </Link>
            </div>
          </Card>

          {/* Footer branding */}
          <div className="text-center mt-6 space-y-2">
            <p className="text-xs text-muted-foreground/80">
              © {new Date().getFullYear()} SVR Tuition • Excellence in Education
            </p>
          </div>
        </m.div>
      </div>
    </div>
  )
}
