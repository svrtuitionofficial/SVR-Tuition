'use client';

import Link from 'next/link';
import { Button } from '@/components/ui/button';
import { InstallAppNavButton } from '@/components/ui/install-app-nav-button';
import { ThemeToggle } from '@/components/ui/ThemeToggle';
import { ArrowRight, BookOpen, Zap } from 'lucide-react';
import { m, useReducedMotion } from '@/lib/motion';

import { CinematicBackground } from '@/components/landing/CinematicBackground';
import { BentoGrid } from '@/components/landing/BentoGrid';

const REVEAL_COPY =
  "Learning shouldn't be a chore. It should be an experience. We built SVR Tuition to automate the boring stuff, so you can focus on what matters: achieving excellence.";

export function LandingPageContent() {
  const prefersReducedMotion = useReducedMotion();
  return (
    <div className="min-h-screen bg-background relative overflow-x-hidden selection:bg-primary/30 text-foreground">
      
      {/* Cinematic Background (Lazy Loaded) */}
      <CinematicBackground />

      {/* Floating Pill Nav */}
      <header className="fixed top-4 sm:top-6 inset-x-0 mx-auto w-[95%] sm:w-11/12 max-w-5xl z-50">
        <div className="glass-frost transition-all duration-300 rounded-full border border-white/20 dark:border-white/10 shadow-lg shadow-black/5 dark:shadow-black/20">
          <div className="px-6 py-3 flex items-center justify-between">
            <Link href="/" aria-label="SVR Tuition home" className="flex items-center gap-3 group">
              <div className="relative flex items-center justify-center w-8 h-8 rounded-full bg-gradient-to-tr from-blue-600 to-indigo-500 shadow-md group-hover:scale-105 transition-transform">
                <BookOpen className="w-4 h-4 text-white" />
              </div>
              <span className="text-lg font-bold text-foreground leading-tight tracking-tight">SVR Tuition</span>
            </Link>
            <div className="flex items-center gap-2 sm:gap-4">
              <ThemeToggle />
              <InstallAppNavButton />
              <Link href="/login" className="hidden sm:block">
                <Button size="sm" variant="ghost" className="rounded-full font-medium hover:bg-foreground/5">Sign In</Button>
              </Link>
              <Link href="/signup">
                <Button size="sm" className="btn-gradient rounded-full shadow-lg shadow-blue-500/25 px-6">
                  Get Started
                </Button>
              </Link>
            </div>
          </div>
        </div>
      </header>

      <main className="relative z-10">
        {/* HERO SECTION (ATTENTION) */}
        <section className="relative pt-48 pb-32 px-4 md:pt-56 md:pb-48 flex items-center justify-center min-h-[90vh]">
          <div
            className="landing-hero container mx-auto text-center relative max-w-6xl"
          >
            <div
              className="inline-flex items-center gap-2 px-4 py-2 rounded-full border border-blue-200/50 dark:border-blue-800/50 bg-blue-50/50 dark:bg-blue-900/20 mb-8 backdrop-blur-sm"
            >
              <span className="flex h-2 w-2 rounded-full bg-blue-600 animate-pulse"></span>
              <span className="text-sm font-semibold text-blue-700 dark:text-blue-300 tracking-wide uppercase">
                The Next Generation of Learning
              </span>
            </div>

            <h1
              className="text-5xl sm:text-7xl lg:text-8xl font-black tracking-tighter mb-8 leading-[1.05] max-w-5xl mx-auto"
            >
              <span className="text-foreground">Dominate your</span>{' '}
              <span className="text-transparent bg-clip-text bg-gradient-to-r from-blue-600 via-indigo-600 to-violet-600">
                Academic Journey
              </span>
            </h1>

            <p
              className="text-lg sm:text-xl text-muted-foreground mb-12 max-w-2xl mx-auto leading-relaxed font-medium"
            >
              A powerful, cinematic, all-in-one suite designed for tutors, students, and parents to track progress, schedule batches, and unlock potential.
            </p>

            <div
              className="flex flex-col sm:flex-row gap-4 justify-center w-full sm:w-auto"
            >
              <Link href="/signup" className="w-full sm:w-auto">
                <Button size="lg" className="w-full sm:w-auto overflow-hidden relative group btn-gradient text-lg px-8 h-14 rounded-full shadow-2xl shadow-blue-600/30 hover:shadow-blue-600/50 transition-all">
                  <span className="relative z-10 flex items-center font-bold">
                    Join as Student <ArrowRight className="ml-2 w-5 h-5 group-hover:translate-x-1 transition-transform" />
                  </span>
                </Button>
              </Link>
              <Link href="/login" className="w-full sm:w-auto">
                <Button size="lg" variant="outline" className="w-full sm:w-auto text-lg px-8 h-14 rounded-full border-border bg-background/50 backdrop-blur-md text-foreground hover:bg-muted font-bold transition-all relative z-0">
                  I have an account
                </Button>
              </Link>
            </div>
          </div>
        </section>

        {/* SCRUBBING TEXT REVEAL (DESIRE) */}
        <section className="py-32 md:py-48 px-4 relative bg-foreground text-background">
          <div className="container mx-auto max-w-5xl">
            <m.h2
              className="text-4xl md:text-6xl lg:text-7xl font-bold tracking-tight leading-tight"
              initial={false}
              whileInView={prefersReducedMotion ? undefined : { y: [12, 0] }}
              transition={{ duration: 0.32, ease: 'easeOut' }}
              viewport={{ once: true, amount: 0.1 }}
            >
              {REVEAL_COPY}
            </m.h2>
          </div>
        </section>

        {/* GAPLESS BENTO GRID (Lazy Loaded) */}
        <BentoGrid />

        {/* MASSIVE CTA (ACTION) */}
        <section className="py-32 px-4 mb-20 relative overflow-hidden">
          <div className="container mx-auto max-w-5xl">
            <m.div
              className="relative rounded-[3rem] overflow-hidden p-12 md:p-24 text-center glass border border-blue-500/20 shadow-2xl bg-gradient-to-br from-card/90 to-background/90 backdrop-blur-xl"
              initial={false}
              whileInView={prefersReducedMotion ? undefined : { scale: [0.98, 1] }}
              viewport={{ once: true, amount: 0.5 }}
              transition={{ duration: prefersReducedMotion ? 0 : 0.32, ease: [0.16, 1, 0.3, 1] }}
            >
              <div className="absolute inset-0 bg-gradient-to-br from-blue-600/10 via-indigo-600/5 to-purple-600/10" />
              <div className="absolute top-0 right-0 w-[500px] h-[500px] bg-blue-500/20 blur-[100px] rounded-full pointer-events-none" />
              <div className="absolute bottom-0 left-0 w-[500px] h-[500px] bg-purple-500/20 blur-[100px] rounded-full pointer-events-none" />
              
              <div className="relative z-10 max-w-3xl mx-auto flex flex-col items-center">
                <m.div className="mb-8" whileInView={prefersReducedMotion ? undefined : { y: [0, -12, 0] }} viewport={{ once: true }} transition={{ duration: 1.2 }}>
                  <Zap className="w-16 h-16 text-blue-500 drop-shadow-[0_0_20px_rgba(59,130,246,0.6)]" />
                </m.div>
                <h2 className="text-5xl md:text-7xl font-black tracking-tighter mb-8 text-foreground leading-tight">
                  Your grades won&apos;t raise themselves.
                </h2>
                <p className="text-xl md:text-2xl text-muted-foreground mb-12 font-medium">
                  Join a community dedicated to educational excellence. Get access to the best tutors, smartest workflows, and instant insights.
                </p>
                <Link href="/signup">
                  <Button size="lg" className="btn-gradient text-lg md:text-xl px-8 md:px-12 h-16 md:h-20 rounded-full shadow-[0_0_50px_rgba(79,70,229,0.4)] hover:shadow-[0_0_80px_rgba(79,70,229,0.6)] group overflow-hidden transition-all duration-300 transform hover:-translate-y-1">
                    <span className="relative z-10 font-black tracking-wide flex items-center">
                      Join SVR Tuition Today
                      <ArrowRight className="ml-3 w-6 h-6 group-hover:translate-x-2 transition-transform duration-300" />
                    </span>
                  </Button>
                </Link>
              </div>
            </m.div>
          </div>
        </section>

      </main>

      <footer className="border-t border-border/40 py-12 px-4 bg-background/80 backdrop-blur-md relative z-20">
        <div className="container mx-auto max-w-6xl">
          <div className="flex flex-col md:flex-row justify-between items-center gap-8">
            <div className="flex items-center gap-4 opacity-80 hover:opacity-100 transition-opacity cursor-pointer">
              <div className="w-10 h-10 rounded-xl bg-foreground/10 flex items-center justify-center">
                <BookOpen className="w-5 h-5 text-foreground" />
              </div>
              <span className="text-xl font-bold tracking-tight text-foreground">SVR Tuition</span>
            </div>
            <div className="flex gap-8">
              <Link href="/privacy" className="text-sm font-semibold text-muted-foreground hover:text-foreground transition-colors">Privacy</Link>
              <Link href="/terms" className="text-sm font-semibold text-muted-foreground hover:text-foreground transition-colors">Terms</Link>
              <Link href="/contact" className="text-sm font-semibold text-muted-foreground hover:text-foreground transition-colors">Contact</Link>
            </div>
            <p className="text-sm font-semibold text-muted-foreground">
              © {new Date().getFullYear()} SVR Tuition. Level up.
            </p>
          </div>
        </div>
      </footer>
    </div>
  );
}
