import Link from 'next/link'
import { Mail, ArrowLeft, ShieldCheck, HelpCircle } from 'lucide-react'

export default function ContactPage() {
  return (
    <main className="min-h-screen bg-gradient-to-b from-background via-muted/20 to-background px-4 py-16 sm:px-6 lg:px-8">
      <div className="mx-auto max-w-3xl space-y-6">
        <Link
          href="/"
          className="inline-flex items-center gap-2 text-sm font-medium text-muted-foreground hover:text-foreground transition-colors group"
        >
          <ArrowLeft className="h-4 w-4 transition-transform group-hover:-translate-x-1" />
          Back to Home
        </Link>

        <div className="rounded-3xl border border-border/80 bg-card p-6 sm:p-10 shadow-sm relative overflow-hidden space-y-6">
          <div className="inline-flex items-center gap-2 rounded-full border border-primary/20 bg-primary/10 px-3 py-1 text-xs font-semibold text-primary">
            <HelpCircle className="h-3.5 w-3.5" />
            Official Support Channel
          </div>

          <h1 className="text-3xl sm:text-4xl font-bold tracking-tight text-foreground">
            Contact SVR Tuition
          </h1>

          <p className="text-base text-muted-foreground leading-relaxed">
            Need help with admissions, tuition schedules, fee payments, attendance, or technical account access? Reach out directly to our official support team.
          </p>

          <div className="rounded-2xl border border-border/70 bg-muted/40 p-5 space-y-3">
            <div className="flex items-center gap-3">
              <div className="flex h-10 w-10 items-center justify-center rounded-xl bg-primary/10 text-primary">
                <Mail className="h-5 w-5" />
              </div>
              <div>
                <p className="text-xs font-medium text-muted-foreground">Official Support & Administration Email</p>
                <a
                  href="mailto:svr.tuition.official@gmail.com"
                  className="text-base font-semibold text-primary hover:underline"
                >
                  svr.tuition.official@gmail.com
                </a>
              </div>
            </div>
            <p className="text-xs text-muted-foreground border-t border-border/50 pt-3">
              We aim to respond to all student, parent, and tutor inquiries within 24 hours.
            </p>
          </div>

          <div className="flex flex-wrap items-center gap-3 pt-2">
            <a
              href="mailto:svr.tuition.official@gmail.com"
              className="inline-flex items-center gap-2 rounded-xl bg-primary px-5 py-2.5 text-xs font-semibold text-primary-foreground hover:bg-primary/90 transition-colors shadow-sm"
            >
              <Mail className="h-4 w-4" />
              Send Email
            </a>
            <Link
              href="/login"
              className="inline-flex items-center gap-2 rounded-xl border border-border px-5 py-2.5 text-xs font-semibold text-foreground hover:bg-muted transition-colors"
            >
              Go to Sign In
            </Link>
          </div>
        </div>
      </div>
    </main>
  )
}
