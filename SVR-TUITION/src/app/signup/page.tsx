'use client'

import { useState, useCallback } from 'react'
import { signup } from '@/app/auth/actions'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Card, CardContent, CardDescription, CardFooter, CardHeader, CardTitle } from '@/components/ui/card'
import Link from 'next/link'
import { ArrowRight, CheckCircle2, Eye, EyeOff, Check, X, Shield, GraduationCap, Users, BookOpen } from 'lucide-react'
import { validatePasswordStrength } from '@/lib/sanitize'
import { Logo } from '@/components/ui/logo'
import { AnimatePresence, m, useReducedMotion } from '@/lib/motion'
import { GoogleSignInButton } from '@/components/auth/google-sign-in-button'


export default function SignupPage() {
  const prefersReducedMotion = useReducedMotion()
  const [error, setError] = useState<string | null>(null)
  const [success, setSuccess] = useState<string | null>(null)
  const [loading, setLoading] = useState(false)
  const [showPassword, setShowPassword] = useState(false)
  const [password, setPassword] = useState('')
  const [passwordValidation, setPasswordValidation] = useState<{
    valid: boolean
    errors: string[]
    strength: 'weak' | 'medium' | 'strong'
  }>({ valid: false, errors: [], strength: 'weak' })

  const handlePasswordChange = useCallback((value: string) => {
    setPassword(value)
    if (value.length > 0) {
      setPasswordValidation(validatePasswordStrength(value))
    } else {
      setPasswordValidation({ valid: false, errors: [], strength: 'weak' })
    }
  }, [])

  async function handleSubmit(formData: FormData) {
    // Validate password before submission
    const pwd = formData.get('password') as string
    const validation = validatePasswordStrength(pwd)
    
    if (!validation.valid) {
      setError(validation.errors[0])
      return
    }

    setLoading(true)
    setError(null)
    setSuccess(null)
    
    const result = await signup(formData)
    
    if (result?.error) {
      setError(result.error)
    } else if (result?.success) {
      setSuccess(result.success)
    }
    setLoading(false)
  }

  const strengthColors = {
    weak: 'bg-red-500',
    medium: 'bg-yellow-500',
    strong: 'bg-green-500',
  }

  return (
    <div className="relative min-h-screen overflow-hidden bg-background">
      <div className="fixed inset-0 pointer-events-none">
        <div className={`orb orb-primary h-[560px] w-[560px] -top-56 -left-32 ${prefersReducedMotion ? '' : 'animate-float'}`} />
        <div className={`orb orb-accent h-[500px] w-[500px] top-1/3 -right-40 ${prefersReducedMotion ? '' : 'animate-float'}`} style={{ animationDelay: '1s' }} />
        <div className={`orb orb-success h-[420px] w-[420px] -bottom-40 left-1/3 ${prefersReducedMotion ? '' : 'animate-float'}`} style={{ animationDelay: '2s' }} />
        <div className="grid-pattern absolute inset-0 opacity-50" />
      </div>

      <div className="relative z-10 mx-auto flex min-h-screen w-full max-w-7xl items-center px-4 py-10 sm:px-6 lg:px-8">
        <div className="grid w-full grid-cols-1 gap-10 lg:grid-cols-[1fr_480px] lg:gap-14">
          <m.div
            className="hidden lg:flex flex-col justify-center"
            initial={{ opacity: 0, x: -32 }}
            animate={{ opacity: 1, x: 0 }}
            transition={{ duration: 0.55, ease: 'easeOut' }}
          >
            <div className="mb-8 inline-flex w-fit items-center gap-2 rounded-full glass border border-blue-300/40 px-4 py-2 text-sm font-semibold text-blue-700 dark:text-blue-300">
              <Shield className="h-4 w-4" />
              Admissions Open for 2026
            </div>

            <h1 className="font-display text-5xl font-bold tracking-tight xl:text-6xl">
              <span className="text-foreground">Build Your</span>
              <br />
              <span className="text-gradient">Academic Momentum</span>
            </h1>

            <p className="mt-6 max-w-xl text-lg text-muted-foreground">
              Create your account to unlock guided batches, expert tutors, and a modern learning workflow designed for consistent progress.
            </p>

            <div className="mt-10 grid gap-4">
              {[
                { icon: GraduationCap, title: 'Structured Learning', desc: 'Clear schedules and daily progress tracking' },
                { icon: Users, title: 'Expert Mentor Network', desc: 'Learn from qualified and focused tutors' },
                { icon: BookOpen, title: 'Practice-First System', desc: 'Tests, homework, and feedback in one place' },
              ].map((item, index) => (
                <m.div
                  key={item.title}
                  initial={{ opacity: 0, x: -18 }}
                  animate={{ opacity: 1, x: 0 }}
                  transition={{ delay: 0.12 + index * 0.08, duration: 0.4 }}
                  className="flex items-start gap-4 rounded-2xl glass p-4"
                >
                  <div className="flex h-11 w-11 shrink-0 items-center justify-center rounded-xl bg-gradient-to-br from-blue-600 to-cyan-600 shadow-md shadow-blue-600/25">
                    <item.icon className="h-5 w-5 text-white" />
                  </div>
                  <div>
                    <p className="font-display text-base font-semibold text-foreground">{item.title}</p>
                    <p className="text-sm text-muted-foreground">{item.desc}</p>
                  </div>
                </m.div>
              ))}
            </div>

            <div className="mt-10 flex items-center gap-4">
              {[
                { value: '1000+', label: 'Students' },
                { value: '50+', label: 'Tutors' },
                { value: '95%', label: 'Success' },
              ].map((stat) => (
                <div key={stat.label} className="rounded-xl glass px-5 py-3 text-center min-w-28">
                  <p className="text-2xl font-bold text-gradient">{stat.value}</p>
                  <p className="text-xs uppercase tracking-wide text-muted-foreground">{stat.label}</p>
                </div>
              ))}
            </div>
          </m.div>

          <m.div
            className="relative"
            initial={{ opacity: 0, y: 24, scale: 0.98 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            transition={{ duration: 0.45, ease: 'easeOut' }}
          >
            <div className="absolute inset-0 -z-10 rounded-3xl bg-gradient-to-r from-blue-500/20 to-cyan-500/20 blur-3xl" />

            <Card className="relative overflow-hidden border border-white/50 bg-card/85 shadow-2xl shadow-blue-600/10 backdrop-blur-xl dark:border-white/10">
              <div className="absolute inset-x-0 top-0 h-1 bg-[linear-gradient(90deg,oklch(0.46_0.18_250),oklch(0.54_0.13_195))]" />

              <CardHeader className="space-y-1 px-7 pb-2 pt-7 text-center sm:px-8 sm:pt-8">
                <m.div
                  className="mb-5 flex justify-center"
                  initial={{ opacity: 0, scale: 0.8 }}
                  animate={{ opacity: 1, scale: 1 }}
                  transition={{ type: 'spring', stiffness: 130, damping: 16, delay: 0.08 }}
                >
                  <Logo size="lg" showText={false} />
                </m.div>

                <CardTitle className="font-display text-2xl font-bold tracking-tight">Create your account</CardTitle>
                <CardDescription className="text-sm text-muted-foreground">
                  Join SVR Tuition and start learning with confidence
                </CardDescription>
              </CardHeader>

              <form action={handleSubmit}>
                <CardContent className="space-y-4 px-7 pt-2 sm:px-8">
                  <GoogleSignInButton text="Sign up with Google" />

                  <div className="relative w-full py-1">
                    <div className="absolute inset-0 flex items-center">
                      <div className="w-full border-t border-border/70" />
                    </div>
                    <div className="relative flex justify-center text-xs uppercase">
                      <span className="bg-card px-2 text-muted-foreground">or fill details manually</span>
                    </div>
                  </div>

                  <AnimatePresence>

                    {error && (
                      <m.div
                        initial={{ opacity: 0, y: -8, height: 0 }}
                        animate={{ opacity: 1, y: 0, height: 'auto' }}
                        exit={{ opacity: 0, y: -8, height: 0 }}
                        className="flex items-start gap-3 rounded-xl border border-red-200 bg-red-50 p-4 text-sm text-red-600 dark:border-red-900/50 dark:bg-red-950/30 dark:text-red-400"
                      >
                        <X className="h-5 w-5 shrink-0" />
                        <span>{error}</span>
                      </m.div>
                    )}
                    {success && (
                      <m.div
                        initial={{ opacity: 0, y: -8, height: 0 }}
                        animate={{ opacity: 1, y: 0, height: 'auto' }}
                        className="flex items-start gap-3 rounded-xl border border-emerald-200 bg-emerald-50 p-4 text-sm text-emerald-600 dark:border-emerald-900/50 dark:bg-emerald-950/30 dark:text-emerald-400"
                      >
                        <CheckCircle2 className="h-5 w-5 shrink-0" />
                        <span>{success}</span>
                      </m.div>
                    )}
                  </AnimatePresence>

                  <div className="space-y-2">
                    <Label htmlFor="fullName" className="text-sm font-medium tracking-[0.01em]">
                      Full Name
                    </Label>
                    <Input
                      id="fullName"
                      name="fullName"
                      type="text"
                      placeholder="John Doe"
                      required
                      autoComplete="name"
                      className="h-12 rounded-xl border-border/60 bg-background/80 placeholder:text-muted-foreground/80 focus-visible:border-primary focus-visible:ring-primary/30"
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="email" className="text-sm font-medium tracking-[0.01em]">
                      Email Address
                    </Label>
                    <Input
                      id="email"
                      name="email"
                      type="email"
                      placeholder="you@example.com"
                      required
                      autoComplete="email"
                      className="h-12 rounded-xl border-border/60 bg-background/80 placeholder:text-muted-foreground/80 focus-visible:border-primary focus-visible:ring-primary/30"
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="phone" className="text-sm font-medium tracking-[0.01em]">
                      Mobile Number
                    </Label>
                    <Input
                      id="phone"
                      name="phone"
                      type="tel"
                      placeholder="9876543210"
                      required
                      autoComplete="tel"
                      pattern="^\+?[0-9]{10,15}$"
                      title="Enter a valid mobile number (10-15 digits)"
                      className="h-12 rounded-xl border-border/60 bg-background/80 placeholder:text-muted-foreground/80 focus-visible:border-primary focus-visible:ring-primary/30"
                    />
                  </div>

                  <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                    <div className="space-y-2">
                      <Label htmlFor="fatherName" className="text-sm font-medium tracking-[0.01em]">
                        Father Name
                      </Label>
                      <Input
                        id="fatherName"
                        name="fatherName"
                        type="text"
                        placeholder="Father's full name"
                        required
                        autoComplete="off"
                        className="h-12 rounded-xl border-border/60 bg-background/80 placeholder:text-muted-foreground/80 focus-visible:border-primary focus-visible:ring-primary/30"
                      />
                    </div>

                    <div className="space-y-2">
                      <Label htmlFor="fatherPhone" className="text-sm font-medium tracking-[0.01em]">
                        Father Mobile Number
                      </Label>
                      <Input
                        id="fatherPhone"
                        name="fatherPhone"
                        type="tel"
                        placeholder="9876543210"
                        required
                        autoComplete="off"
                        pattern="^\+?[0-9]{10,15}$"
                        title="Enter a valid mobile number (10-15 digits)"
                        className="h-12 rounded-xl border-border/60 bg-background/80 placeholder:text-muted-foreground/80 focus-visible:border-primary focus-visible:ring-primary/30"
                      />
                    </div>
                  </div>

                  <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                    <div className="space-y-2">
                      <Label htmlFor="motherName" className="text-sm font-medium tracking-[0.01em]">
                        Mother Name
                      </Label>
                      <Input
                        id="motherName"
                        name="motherName"
                        type="text"
                        placeholder="Mother's full name"
                        required
                        autoComplete="off"
                        className="h-12 rounded-xl border-border/60 bg-background/80 placeholder:text-muted-foreground/80 focus-visible:border-primary focus-visible:ring-primary/30"
                      />
                    </div>

                    <div className="space-y-2">
                      <Label htmlFor="motherPhone" className="text-sm font-medium tracking-[0.01em]">
                        Mother Mobile Number
                      </Label>
                      <Input
                        id="motherPhone"
                        name="motherPhone"
                        type="tel"
                        placeholder="9876543210"
                        required
                        autoComplete="off"
                        pattern="^\+?[0-9]{10,15}$"
                        title="Enter a valid mobile number (10-15 digits)"
                        className="h-12 rounded-xl border-border/60 bg-background/80 placeholder:text-muted-foreground/80 focus-visible:border-primary focus-visible:ring-primary/30"
                      />
                    </div>
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="address" className="text-sm font-medium tracking-[0.01em]">
                      Address
                    </Label>
                    <textarea
                      id="address"
                      name="address"
                      rows={3}
                      required
                      autoComplete="street-address"
                      placeholder="Enter full residential address"
                      className="w-full rounded-xl border-2 border-border/60 bg-background/80 px-4 py-3 text-sm placeholder:text-muted-foreground/80 outline-none transition-[border-color,background-color,box-shadow] duration-200 ease-out focus-visible:border-primary focus-visible:ring-2 focus-visible:ring-primary/30"
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="dateOfBirth" className="text-sm font-medium tracking-[0.01em]">
                      Date of Birth
                    </Label>
                    <Input
                      id="dateOfBirth"
                      name="dateOfBirth"
                      type="date"
                      required
                      autoComplete="bday"
                      className="h-12 rounded-xl border-border/60 bg-background/80 placeholder:text-muted-foreground/80 focus-visible:border-primary focus-visible:ring-primary/30"
                    />
                  </div>

                  <div className="space-y-2">
                    <Label htmlFor="password" className="text-sm font-medium tracking-[0.01em]">
                      Password
                    </Label>
                    <div className="relative">
                      <Input
                        id="password"
                        name="password"
                        type={showPassword ? 'text' : 'password'}
                        placeholder="Create a strong password"
                        required
                        value={password}
                        onChange={(e) => handlePasswordChange(e.target.value)}
                        className="h-12 rounded-xl border-border/60 bg-background/80 pr-12 placeholder:text-muted-foreground/80 focus-visible:border-primary focus-visible:ring-primary/30"
                      />
                      <button
                        type="button"
                        aria-label={showPassword ? 'Hide password' : 'Show password'}
                        onClick={() => setShowPassword(!showPassword)}
                        className="absolute right-3 top-1/2 -translate-y-1/2 rounded-lg p-1.5 text-muted-foreground hover:bg-muted hover:text-foreground transition-colors"
                      >
                        {showPassword ? <EyeOff className="h-5 w-5" /> : <Eye className="h-5 w-5" />}
                      </button>
                    </div>

                    {password.length > 0 && (
                      <m.div
                        initial={{ opacity: 0, height: 0 }}
                        animate={{ opacity: 1, height: 'auto' }}
                        className="space-y-2 pt-2"
                      >
                        <div className="flex items-center gap-2">
                          <div className="h-1.5 flex-1 overflow-hidden rounded-full bg-muted">
                            <m.div
                              className={`h-full ${strengthColors[passwordValidation.strength]} rounded-full`}
                              initial={{ width: 0 }}
                              animate={{
                                width:
                                  passwordValidation.strength === 'weak'
                                    ? '33%'
                                    : passwordValidation.strength === 'medium'
                                      ? '66%'
                                      : '100%',
                              }}
                              transition={{ duration: 0.25 }}
                            />
                          </div>
                          <span
                            className={`text-xs font-semibold uppercase tracking-wide ${
                              passwordValidation.strength === 'weak'
                                ? 'text-red-500'
                                : passwordValidation.strength === 'medium'
                                  ? 'text-amber-600'
                                  : 'text-emerald-600'
                            }`}
                          >
                            {passwordValidation.strength}
                          </span>
                        </div>

                        <div className="grid grid-cols-2 gap-1.5 text-xs">
                          {[
                            { check: password.length >= 8, text: '8+ characters' },
                            { check: /[A-Z]/.test(password), text: 'Uppercase' },
                            { check: /[a-z]/.test(password), text: 'Lowercase' },
                            { check: /[0-9]/.test(password), text: 'Number' },
                            { check: /[^A-Za-z0-9]/.test(password), text: 'Special char' },
                          ].map((req) => (
                            <div key={req.text} className={`flex items-center gap-1.5 ${req.check ? 'text-emerald-600' : 'text-muted-foreground'}`}>
                              {req.check ? <Check className="h-3.5 w-3.5" /> : <X className="h-3.5 w-3.5" />}
                              {req.text}
                            </div>
                          ))}
                        </div>
                      </m.div>
                    )}
                  </div>
                </CardContent>

                <CardFooter className="flex flex-col space-y-4 px-7 pb-7 pt-3 sm:px-8 sm:pb-8">
                  <Button
                    type="submit"
                    className="btn-gradient h-12 w-full rounded-xl text-base font-semibold shadow-lg shadow-primary/25 hover:shadow-primary/35 disabled:opacity-60 disabled:hover:translate-y-0"
                    disabled={loading || !!success || !passwordValidation.valid}
                  >
                    {loading ? (
                      <span className="flex items-center gap-3">
                        <m.span
                          className="h-5 w-5 rounded-full border-2 border-white/30 border-t-white"
                          animate={{ rotate: 360 }}
                          transition={{ duration: 1, repeat: Infinity, ease: 'linear' }}
                        />
                        Creating account...
                      </span>
                    ) : (
                      <span className="flex items-center gap-2">
                        Create Account
                        <ArrowRight className="h-5 w-5" />
                      </span>
                    )}
                  </Button>

                  <div className="relative w-full">
                    <div className="absolute inset-0 flex items-center">
                      <div className="w-full border-t border-border/70" />
                    </div>
                    <div className="relative flex justify-center text-xs uppercase">
                      <span className="bg-card px-2 text-muted-foreground">or</span>
                    </div>
                  </div>

                  <p className="text-center text-sm text-muted-foreground">
                    Already have an account?{' '}
                    <Link href="/login" className="font-semibold text-primary hover:text-primary/80 transition-colors">
                      Sign in
                    </Link>
                  </p>
                </CardFooter>
              </form>
            </Card>

            <div className="mt-7 space-y-2 text-center lg:hidden">
              <p className="text-sm font-medium text-foreground">Join 1000+ students learning with SVR Tuition</p>
              <p className="text-xs text-muted-foreground">Structured batches, dedicated tutors, and measurable progress</p>
            </div>
          </m.div>
        </div>
      </div>
    </div>
  )
}
