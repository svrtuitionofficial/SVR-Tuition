'use client'

import { useEffect, useState } from 'react'
import { login } from '@/app/auth/actions'
import { useSearchParams } from 'next/navigation'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Card, CardContent, CardDescription, CardFooter, CardHeader, CardTitle } from '@/components/ui/card'
import Link from 'next/link'
import { ArrowRight, Sparkles, GraduationCap, BookOpen, Users, Eye, EyeOff } from 'lucide-react'
import { Logo } from '@/components/ui/logo'
import { AnimatePresence, m } from '@/lib/motion'
import { GoogleSignInButton } from '@/components/auth/google-sign-in-button'


export default function LoginPage() {
  const searchParams = useSearchParams()
  const [error, setError] = useState<string | null>(null)
  const [loading, setLoading] = useState(false)
  const [showPassword, setShowPassword] = useState(false)
  const [isMobile, setIsMobile] = useState(false)

  useEffect(() => {
    const mediaQuery = window.matchMedia('(max-width: 1023px)')
    const updateIsMobile = () => setIsMobile(mediaQuery.matches)

    updateIsMobile()
    mediaQuery.addEventListener('change', updateIsMobile)

    return () => mediaQuery.removeEventListener('change', updateIsMobile)
  }, [])

  useEffect(() => {
    const errorCode = searchParams.get('error')
    if (!errorCode) {
      return
    }

    const messageByCode: Record<string, string> = {
      account_disabled: 'Your account is disabled. Please contact support.',
      profile_unavailable: 'Unable to load your profile right now. Please try again in a moment.',
      configuration: 'Authentication is not configured correctly. Please contact support.',
    }

    setError(messageByCode[errorCode] ?? 'Unable to sign in right now. Please try again.')
  }, [searchParams])

  async function handleSubmit(formData: FormData) {
    setLoading(true)
    setError(null)
    
    const result = await login(formData)
    
    if (result?.error) {
      setError(result.error)
      setLoading(false)
    }
  }

  const redirectTarget = searchParams.get('redirect') || ''

  return (
    <div className="min-h-screen flex items-center justify-center relative overflow-hidden">
      {/* Animated Background */}
      <div className="fixed inset-0 bg-gradient-to-br from-slate-50 via-blue-50 to-indigo-100 dark:from-slate-950 dark:via-blue-950 dark:to-indigo-950">
        {/* Animated gradient orbs (desktop only) */}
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
                ease: "easeInOut",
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
                ease: "easeInOut",
              }}
            />
            <m.div
              className="absolute top-[40%] right-[10%] w-[300px] h-[300px] rounded-full bg-gradient-to-br from-emerald-400/20 to-cyan-500/20 blur-3xl"
              animate={{
                x: [0, 50, 0],
                y: [0, -30, 0],
              }}
              transition={{
                duration: 6,
                repeat: Infinity,
                ease: "easeInOut",
              }}
            />

          </>
        )}
        
        {/* Grid pattern overlay */}
        <div className="absolute inset-0 bg-[linear-gradient(rgba(0,0,0,0.02)_1px,transparent_1px),linear-gradient(90deg,rgba(0,0,0,0.02)_1px,transparent_1px)] bg-[size:60px_60px] dark:bg-[linear-gradient(rgba(255,255,255,0.02)_1px,transparent_1px),linear-gradient(90deg,rgba(255,255,255,0.02)_1px,transparent_1px)]" />
      </div>

      <div className="relative z-10 w-full max-w-6xl mx-auto px-4 py-8 flex flex-col lg:flex-row items-center gap-8 lg:gap-16">
        {/* Left side - Branding (desktop only) */}
        {!isMobile && (
          <m.div 
            className="hidden lg:flex flex-col flex-1 text-left"
            initial={{ opacity: 0, x: -50 }}
            animate={{ opacity: 1, x: 0 }}
            transition={{ duration: 0.8, ease: "easeOut" }}
          >
            <div className="space-y-6">
              <m.div
                initial={{ opacity: 0, y: 20 }}
                animate={{ opacity: 1, y: 0 }}
                transition={{ delay: 0.2 }}
                className="inline-flex items-center gap-2 px-4 py-2 bg-blue-100 dark:bg-blue-900/30 rounded-full text-blue-700 dark:text-blue-300 text-sm font-medium"
              >
                <Sparkles className="w-4 h-4" />
                Welcome to SVR Tuition
              </m.div>
              
              <m.h1
                initial={{ opacity: 0, y: 20 }}
                animate={{ opacity: 1, y: 0 }}
                transition={{ delay: 0.3 }}
                className="font-display text-5xl xl:text-6xl font-bold tracking-tight"
              >
                <span className="text-foreground">Excellence in</span>
                <br />
                <span className="bg-gradient-to-r from-cyan-600 via-blue-600 to-indigo-600 bg-clip-text text-transparent">
                  Education
                </span>
              </m.h1>
              
              <m.p
                initial={{ opacity: 0, y: 20 }}
                animate={{ opacity: 1, y: 0 }}
                transition={{ delay: 0.4 }}
                className="max-w-md text-lg text-muted-foreground"
              >
                Join thousands of students achieving their academic goals with our expert tutors and modern learning platform.
              </m.p>

              {/* Feature highlights */}
              <m.div
                initial={{ opacity: 0, y: 20 }}
                animate={{ opacity: 1, y: 0 }}
                transition={{ delay: 0.5 }}
                className="grid grid-cols-1 gap-4 pt-4"
              >
                {[
                  { icon: GraduationCap, text: "Expert Tutors", desc: "Learn from the best" },
                  { icon: BookOpen, text: "Comprehensive Courses", desc: "All subjects covered" },
                  { icon: Users, text: "Small Batch Sizes", desc: "Personal attention" },
                ].map((feature, index) => (
                  <m.div
                    key={feature.text}
                    initial={{ opacity: 0, x: -20 }}
                    animate={{ opacity: 1, x: 0 }}
                    transition={{ delay: 0.6 + index * 0.1 }}
                    className="flex items-center gap-4 rounded-xl border border-white/60 bg-white/50 p-3 backdrop-blur-sm dark:border-white/10 dark:bg-white/5"
                  >
                    <div className="flex h-12 w-12 items-center justify-center rounded-xl bg-gradient-to-br from-cyan-500 to-blue-600 shadow-lg shadow-cyan-500/20">
                      <feature.icon className="w-6 h-6 text-white" />
                    </div>
                    <div>
                      <p className="font-display font-semibold text-foreground">{feature.text}</p>
                      <p className="text-sm text-muted-foreground">{feature.desc}</p>
                    </div>
                  </m.div>
                ))}
              </m.div>
            </div>
          </m.div>
        )}

        {/* Right side - Login Card */}
        <m.div 
          className="w-full max-w-md"
          initial={{ opacity: 0, y: 30, scale: 0.95 }}
          animate={{ opacity: 1, y: 0, scale: 1 }}
          transition={{ duration: 0.6, ease: "easeOut" }}
        >
          {/* Glow effect */}
          <div className="absolute inset-0 -z-10 rounded-3xl bg-gradient-to-r from-cyan-500/20 via-blue-500/20 to-indigo-500/20 blur-xl lg:blur-3xl" />
          
          <Card className="relative overflow-hidden bg-white/90 dark:bg-slate-900/90 lg:bg-white/80 lg:dark:bg-slate-900/80 lg:backdrop-blur-xl border border-white/50 dark:border-white/10 shadow-2xl shadow-blue-500/10">
            {/* Decorative top gradient */}
            <div className="absolute top-0 left-0 right-0 h-1 bg-gradient-to-r from-cyan-500 via-blue-500 to-indigo-500" />
            
            <CardHeader className="space-y-1 text-center pt-8 pb-2 px-8">
              <m.div 
                className="flex justify-center mb-8"
                initial={{ scale: 0, opacity: 0 }}
                animate={{ scale: 1, opacity: 1 }}
                transition={{ type: "spring", stiffness: 100, delay: 0.2 }}
              >
                <Logo size="lg" showText={false} />
              </m.div>
              
              <CardTitle className="font-display text-2xl font-bold tracking-tight">Welcome back!</CardTitle>
              <CardDescription className="text-muted-foreground">
                Sign in to continue your learning journey
              </CardDescription>
            </CardHeader>
            
            <form action={handleSubmit}>
              <input type="hidden" name="redirectTo" value={redirectTarget} />
              <CardContent className="space-y-5 px-8 pt-2">
                <AnimatePresence>
                  {error && (
                    <m.div
                      initial={{ opacity: 0, y: -10, height: 0 }}
                      animate={{ opacity: 1, y: 0, height: 'auto' }}
                      exit={{ opacity: 0, y: -10, height: 0 }}
                      className="p-4 text-sm text-red-600 bg-red-50 dark:bg-red-950/30 dark:text-red-400 rounded-xl border border-red-200 dark:border-red-900/50 flex items-start gap-3"
                    >
                      <span className="w-5 h-5 rounded-full bg-red-100 dark:bg-red-900/50 flex items-center justify-center flex-shrink-0 mt-0.5">
                        <span className="text-red-500 text-xs">!</span>
                      </span>
                      <span>{error}</span>
                    </m.div>
                  )}
                </AnimatePresence>
                
                <div className="space-y-2">
                  <Label htmlFor="email" className="text-sm font-medium tracking-[0.01em] text-foreground">
                    Email address
                  </Label>
                  <Input
                    id="email"
                    name="email"
                    type="email"
                    placeholder="you@example.com"
                    required
                    autoComplete="email"
                    className="h-12 rounded-xl bg-slate-50 dark:bg-slate-800/50 border-slate-200 dark:border-slate-700 focus:bg-white dark:focus:bg-slate-800 focus:border-blue-500 focus:ring-2 focus:ring-blue-500/20 transition-[border-color,background-color,box-shadow] duration-200 placeholder:text-slate-400"
                  />
                </div>
                
                <div className="space-y-2">
                  <div className="flex items-center justify-between">
                    <Label htmlFor="password" className="text-sm font-medium tracking-[0.01em] text-foreground">
                      Password
                    </Label>
                    <Link href="/forgot-password" className="text-xs text-blue-600 hover:text-blue-700 dark:text-blue-400 dark:hover:text-blue-300 font-medium transition-colors">
                      Forgot password?
                    </Link>
                  </div>
                  <div className="relative">
                    <Input
                      id="password"
                      name="password"
                      type={showPassword ? "text" : "password"}
                      placeholder="••••••••"
                      required
                      autoComplete="current-password"
                      className="h-12 rounded-xl bg-slate-50 dark:bg-slate-800/50 border-slate-200 dark:border-slate-700 focus:bg-white dark:focus:bg-slate-800 focus:border-blue-500 focus:ring-2 focus:ring-blue-500/20 transition-[border-color,background-color,box-shadow] duration-200 pr-12 placeholder:text-slate-400"
                    />
                    <button
                      type="button"
                      onClick={() => setShowPassword(!showPassword)}
                      className="absolute right-3 top-1/2 -translate-y-1/2 p-1.5 rounded-lg text-slate-400 hover:text-slate-600 dark:hover:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-700 transition-all"
                    >
                      {showPassword ? <EyeOff className="w-5 h-5" /> : <Eye className="w-5 h-5" />}
                    </button>
                  </div>
                </div>
              </CardContent>
              
              <CardFooter className="flex flex-col space-y-4 px-8 pb-8 pt-2">
                <Button 
                  type="submit" 
                  className="w-full h-12 rounded-xl bg-gradient-to-r from-cyan-600 via-blue-600 to-indigo-600 text-base font-semibold text-white shadow-lg shadow-cyan-500/25 transition-all duration-300 hover:-translate-y-0.5 hover:from-cyan-700 hover:via-blue-700 hover:to-indigo-700 hover:shadow-xl hover:shadow-cyan-500/30"
                  disabled={loading}
                >
                  {loading ? (
                    <span className="flex items-center gap-3">
                      <m.span
                        className="w-5 h-5 border-2 border-white/30 border-t-white rounded-full"
                        animate={{ rotate: 360 }}
                        transition={{ duration: 1, repeat: Infinity, ease: "linear" }}
                      />
                      Signing in...
                    </span>
                  ) : (
                    <span className="flex items-center gap-2">
                      Sign in
                      <ArrowRight className="w-5 h-5" />
                    </span>
                  )}
                </Button>
                
                {/* Divider */}
                <div className="relative w-full">
                  <div className="absolute inset-0 flex items-center">
                    <div className="w-full border-t border-slate-200 dark:border-slate-700" />
                  </div>
                  <div className="relative flex justify-center text-xs uppercase">
                    <span className="bg-white dark:bg-slate-900 px-2 text-slate-500">or</span>
                  </div>
                </div>

                <GoogleSignInButton text="Sign in with Google" redirectTo={redirectTarget} />
                
                <p className="text-sm text-center text-muted-foreground">

                  New to SVR Tuition?{' '}
                  <Link href="/signup" className="font-semibold text-blue-600 hover:text-blue-700 dark:text-blue-400 dark:hover:text-blue-300 transition-colors">
                    Create an account
                  </Link>
                </p>
              </CardFooter>
            </form>
          </Card>
          
          {/* Mobile branding & Legal Links */}
          <div className="text-center mt-6 space-y-2">
            <div className="flex items-center justify-center gap-3 text-xs text-muted-foreground">
              <Link href="/privacy" className="hover:text-foreground hover:underline transition-colors">
                Privacy Policy
              </Link>
              <span>•</span>
              <Link href="/terms" className="hover:text-foreground hover:underline transition-colors">
                Terms of Service
              </Link>
            </div>
            <p className="text-xs text-muted-foreground/80">
              © {new Date().getFullYear()} SVR Tuition • Excellence in Education
            </p>
          </div>
        </m.div>
      </div>
    </div>
  )
}
