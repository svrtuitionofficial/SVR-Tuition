'use client'

import { useEffect, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { completeGoogleProfile } from '@/app/auth/actions'
import { useRouter } from 'next/navigation'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Card, CardContent, CardDescription, CardFooter, CardHeader, CardTitle } from '@/components/ui/card'
import { ArrowRight, Sparkles, UserCheck, X } from 'lucide-react'
import { Logo } from '@/components/ui/logo'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { AnimatePresence, m, useReducedMotion } from '@/lib/motion'

export default function CompleteProfilePage() {
  const router = useRouter()
  const prefersReducedMotion = useReducedMotion()
  const [error, setError] = useState<string | null>(null)
  const [loading, setLoading] = useState(false)
  const [initialLoading, setInitialLoading] = useState(true)
  const [userEmail, setUserEmail] = useState<string>('')
  const [fullName, setFullName] = useState<string>('')

  useEffect(() => {
    async function loadUser() {
      const supabase = createClient()
      const { data: { user } } = await supabase.auth.getUser()

      if (!user) {
        router.push('/login')
        return
      }

      setUserEmail(user.email || '')
      
      const metaName = (user.user_metadata?.full_name || user.user_metadata?.name || '') as string
      setFullName(metaName)

      // Also check if profile already has partial data saved
      const { data: profile } = await supabase
        .from('profiles')
        .select('*')
        .eq('id', user.id)
        .maybeSingle()

      if (profile?.full_name) {
        setFullName(profile.full_name)
      }

      setInitialLoading(false)
    }

    loadUser()
  }, [router])

  async function handleSubmit(formData: FormData) {
    setLoading(true)
    setError(null)

    const result = await completeGoogleProfile(formData)

    if (result?.error) {
      setError(result.error)
      setLoading(false)
    }
  }

  if (initialLoading) {
    return (
      <div className="min-h-screen flex items-center justify-center bg-background">
        <m.div
          className="w-10 h-10 border-4 border-primary/30 border-t-primary rounded-full"
          animate={{ rotate: 360 }}
          transition={{ duration: 1, repeat: Infinity, ease: 'linear' }}
        />
      </div>
    )
  }

  return (
    <div className="relative min-h-screen overflow-hidden bg-background">
      {/* Background Orbs */}
      <div className="fixed inset-0 pointer-events-none">
        <div className={`orb orb-primary h-[500px] w-[500px] -top-40 -left-20 ${prefersReducedMotion ? '' : 'animate-float'}`} />
        <div className={`orb orb-accent h-[450px] w-[450px] top-1/2 -right-32 ${prefersReducedMotion ? '' : 'animate-float'}`} style={{ animationDelay: '1.5s' }} />
        <div className="grid-pattern absolute inset-0 opacity-40" />
      </div>

      <div className="relative z-10 mx-auto flex min-h-screen w-full max-w-3xl items-center justify-center px-4 py-10 sm:px-6">
        <m.div
          className="w-full"
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.5, ease: 'easeOut' }}
        >
          <div className="absolute inset-0 -z-10 rounded-3xl bg-gradient-to-r from-blue-500/15 via-cyan-500/15 to-indigo-500/15 blur-3xl" />

          <Card className="relative overflow-hidden border border-white/50 bg-card/90 shadow-2xl shadow-blue-600/10 backdrop-blur-xl dark:border-white/10">
            <div className="absolute inset-x-0 top-0 h-1.5 bg-gradient-to-r from-cyan-500 via-blue-500 to-indigo-500" />

            <CardHeader className="space-y-2 px-6 pb-2 pt-8 text-center sm:px-10 sm:pt-10">
              <m.div
                className="mb-3 flex flex-col items-center justify-center gap-2"
                initial={{ opacity: 0, scale: 0.8 }}
                animate={{ opacity: 1, scale: 1 }}
                transition={{ type: 'spring', stiffness: 130, damping: 16 }}
              >
                <UserAvatar
                  name={fullName || userEmail}
                  size="2xl"
                  animated={true}
                  showStatus={true}
                  isOnline={true}
                />
                <span className="text-xs font-semibold text-muted-foreground">
                  Your Animated Student Persona
                </span>
              </m.div>

              <div className="inline-flex items-center gap-2 px-3.5 py-1.5 bg-blue-100 dark:bg-blue-950/50 rounded-full text-blue-700 dark:text-blue-300 text-xs font-semibold mx-auto border border-blue-200 dark:border-blue-900">
                <Sparkles className="w-3.5 h-3.5" />
                Signed in with Google ({userEmail})
              </div>

              <CardTitle className="font-display text-2xl font-bold tracking-tight sm:text-3xl">
                Complete Your Profile Details
              </CardTitle>
              <CardDescription className="text-sm text-muted-foreground max-w-md mx-auto">
                Please provide your student and parent contact details to complete your enrollment with SVR Tuition.
              </CardDescription>
            </CardHeader>

            <form action={handleSubmit}>
              <CardContent className="space-y-5 px-6 pt-4 sm:px-10">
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
                </AnimatePresence>

                <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
                  <div className="space-y-2">
                    <Label htmlFor="fullName" className="text-sm font-medium tracking-[0.01em]">
                      Full Name
                    </Label>
                    <Input
                      id="fullName"
                      name="fullName"
                      type="text"
                      value={fullName}
                      onChange={(e) => setFullName(e.target.value)}
                      placeholder="John Doe"
                      required
                      autoComplete="name"
                      className="h-12 rounded-xl border-border/60 bg-background/80 focus-visible:border-primary focus-visible:ring-primary/30"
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
                      className="h-12 rounded-xl border-border/60 bg-background/80 focus-visible:border-primary focus-visible:ring-primary/30"
                    />
                  </div>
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
                      className="h-12 rounded-xl border-border/60 bg-background/80 focus-visible:border-primary focus-visible:ring-primary/30"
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
                      className="h-12 rounded-xl border-border/60 bg-background/80 focus-visible:border-primary focus-visible:ring-primary/30"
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
                      className="h-12 rounded-xl border-border/60 bg-background/80 focus-visible:border-primary focus-visible:ring-primary/30"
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
                      className="h-12 rounded-xl border-border/60 bg-background/80 focus-visible:border-primary focus-visible:ring-primary/30"
                    />
                  </div>
                </div>

                <div className="space-y-2">
                  <Label htmlFor="address" className="text-sm font-medium tracking-[0.01em]">
                    Residential Address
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
                    className="h-12 rounded-xl border-border/60 bg-background/80 focus-visible:border-primary focus-visible:ring-primary/30"
                  />
                </div>
              </CardContent>

              <CardFooter className="flex flex-col space-y-4 px-6 pb-8 pt-4 sm:px-10">
                <Button
                  type="submit"
                  className="btn-gradient h-12 w-full rounded-xl text-base font-semibold shadow-lg shadow-primary/25 hover:shadow-primary/35 disabled:opacity-60"
                  disabled={loading}
                >
                  {loading ? (
                    <span className="flex items-center gap-3">
                      <m.span
                        className="h-5 w-5 rounded-full border-2 border-white/30 border-t-white"
                        animate={{ rotate: 360 }}
                        transition={{ duration: 1, repeat: Infinity, ease: 'linear' }}
                      />
                      Saving Details...
                    </span>
                  ) : (
                    <span className="flex items-center gap-2">
                      Complete Registration
                      <UserCheck className="h-5 w-5" />
                    </span>
                  )}
                </Button>
              </CardFooter>
            </form>
          </Card>
        </m.div>
      </div>
    </div>
  )
}
