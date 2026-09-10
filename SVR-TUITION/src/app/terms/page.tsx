import type { Metadata } from 'next'
import Link from 'next/link'
import {
  FileText,
  Shield,
  UserCheck,
  CreditCard,
  AlertTriangle,
  ArrowLeft,
  Calendar,
  Building2,
  CheckCircle2,
  Mail,
} from 'lucide-react'

export const metadata: Metadata = {
  title: 'Terms of Service | SVR Tuition',
  description:
    'Terms of Service governing the use of SVR Tuition for students, parents, tutors, and administrators.',
}

export default function TermsPage() {
  const lastUpdated = 'August 10, 2026'

  return (
    <main className="min-h-screen bg-gradient-to-b from-background via-muted/20 to-background py-12 px-4 sm:px-6 lg:px-8">
      <div className="mx-auto max-w-4xl space-y-8">
        {/* Navigation & Header */}
        <div>
          <Link
            href="/"
            className="inline-flex items-center gap-2 text-sm font-medium text-muted-foreground hover:text-foreground transition-colors mb-6 group"
          >
            <ArrowLeft className="h-4 w-4 transition-transform group-hover:-translate-x-1" />
            Back to Home
          </Link>

          <div className="rounded-3xl border border-border/80 bg-card p-6 sm:p-10 shadow-sm relative overflow-hidden">
            <div className="absolute top-0 right-0 -mt-10 -mr-10 h-48 w-48 rounded-full bg-primary/10 blur-3xl pointer-events-none" />

            <div className="inline-flex items-center gap-2 rounded-full border border-primary/20 bg-primary/10 px-3 py-1 text-xs font-semibold text-primary mb-4">
              <FileText className="h-3.5 w-3.5" />
              User Agreement
            </div>

            <h1 className="text-3xl sm:text-4xl font-bold tracking-tight text-foreground">
              Terms of Service
            </h1>
            <p className="mt-3 text-base text-muted-foreground max-w-2xl leading-relaxed">
              These Terms of Service govern your access to and use of SVR Tuition&apos;s web platform,
              Progressive Web Application (PWA), and mobile services.
            </p>

            <div className="mt-6 flex flex-wrap items-center gap-4 text-xs text-muted-foreground border-t border-border/60 pt-4">
              <div className="flex items-center gap-1.5">
                <Calendar className="h-3.5 w-3.5" />
                <span>Last Updated: {lastUpdated}</span>
              </div>
              <div className="flex items-center gap-1.5">
                <Building2 className="h-3.5 w-3.5" />
                <span>SVR Tuition Educational Services</span>
              </div>
              <div className="flex items-center gap-1.5">
                <CheckCircle2 className="h-3.5 w-3.5 text-emerald-600 dark:text-emerald-400" />
                <span>Applies to Students, Tutors & Parents</span>
              </div>
            </div>
          </div>
        </div>

        {/* Core Principles Grid */}
        <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
          <div className="rounded-2xl border border-border/60 bg-card p-5 shadow-xs">
            <div className="h-9 w-9 rounded-xl bg-blue-500/10 text-blue-600 dark:text-blue-400 flex items-center justify-center mb-3">
              <UserCheck className="h-5 w-5" />
            </div>
            <h3 className="text-sm font-semibold text-foreground">Academic Integrity</h3>
            <p className="mt-1 text-xs text-muted-foreground leading-relaxed">
              Users agree to maintain educational honesty in homework submissions, quiz completions, and test papers.
            </p>
          </div>

          <div className="rounded-2xl border border-border/60 bg-card p-5 shadow-xs">
            <div className="h-9 w-9 rounded-xl bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 flex items-center justify-center mb-3">
              <CreditCard className="h-5 w-5" />
            </div>
            <h3 className="text-sm font-semibold text-foreground">Transparent Billing</h3>
            <p className="mt-1 text-xs text-muted-foreground leading-relaxed">
              Clear fee structures with instant electronic receipt generation and traceable UPI transaction logs.
            </p>
          </div>

          <div className="rounded-2xl border border-border/60 bg-card p-5 shadow-xs">
            <div className="h-9 w-9 rounded-xl bg-amber-500/10 text-amber-600 dark:text-amber-400 flex items-center justify-center mb-3">
              <Shield className="h-5 w-5" />
            </div>
            <h3 className="text-sm font-semibold text-foreground">Account Security</h3>
            <p className="mt-1 text-xs text-muted-foreground leading-relaxed">
              Users are responsible for safeguarding login credentials and reporting unauthorized account activity.
            </p>
          </div>
        </div>

        {/* Content Sections */}
        <div className="rounded-3xl border border-border/80 bg-card p-6 sm:p-10 shadow-sm space-y-10 text-foreground leading-relaxed">
          {/* Section 1 */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                1
              </span>
              Acceptance of Terms
            </h2>
            <p className="text-sm text-muted-foreground">
              By accessing, browsing, registering for, or using the SVR Tuition portal, you acknowledge that you
              have read, understood, and agree to be bound by these Terms of Service and our Privacy Policy.
              If you do not agree to these terms, please discontinue using the platform.
            </p>
          </section>

          {/* Section 2 */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                2
              </span>
              User Roles & Responsibilities
            </h2>
            <div className="space-y-2 text-sm text-muted-foreground">
              <p>
                <strong>Students:</strong> Must submit original work, attend scheduled batches punctually, and treat tutors and fellow students with respect in chat channels.
              </p>
              <p>
                <strong>Tutors:</strong> Responsible for accurate attendance marking, timely grading, maintaining student confidentiality, and professional academic guidance.
              </p>
              <p>
                <strong>Parents & Guardians:</strong> Authorized to monitor child progress, view fee schedules, and communicate with administration regarding student welfare.
              </p>
            </div>
          </section>

          {/* Section 3 */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                3
              </span>
              Fee Payments & Electronic Receipts
            </h2>
            <p className="text-sm text-muted-foreground">
              Tuition fees are billed periodically per assigned batch/course. Payments made via UPI or authorized gateways
              generate official electronic receipts with unique receipt identifiers for audit and record verification.
              Disputes regarding fee calculations should be raised with administration within 14 business days.
            </p>
          </section>

          {/* Section 4 */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                4
              </span>
              Prohibited Activities
            </h2>
            <div className="rounded-xl border border-destructive/20 bg-destructive/5 p-4 text-sm text-muted-foreground space-y-1.5">
              <p className="font-semibold text-foreground flex items-center gap-1.5">
                <AlertTriangle className="h-4 w-4 text-destructive" />
                The following actions are strictly prohibited:
              </p>
              <ul className="list-disc list-inside space-y-1 text-xs pl-1">
                <li>Sharing account credentials or attempting unauthorized access to other accounts or batches.</li>
                <li>Uploading malicious files, spam, or abusive messages via the chat system.</li>
                <li>Scraping, copying, or distributing proprietary tuition question papers and study materials.</li>
                <li>Attempting to bypass platform security measures or row-level access controls.</li>
              </ul>
            </div>
          </section>

          {/* Section 5 */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                5
              </span>
              Limitation of Liability & Termination
            </h2>
            <p className="text-sm text-muted-foreground">
              SVR Tuition strives for 99.9% platform availability but is not liable for intermittent internet disruptions or third-party service outages.
              We reserve the right to suspend or terminate accounts that violate our code of conduct or terms of service.
            </p>
          </section>

          {/* Section 6 */}
          <section className="space-y-3 border-t border-border/60 pt-6">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <Mail className="h-5 w-5 text-primary" />
              Contact & Inquiries
            </h2>
            <p className="text-sm text-muted-foreground">
              For questions regarding these Terms of Service or administrative policies, contact us:
            </p>
            <div className="flex flex-wrap items-center gap-3 pt-2">
              <a
                href="mailto:svr.tuition.official@gmail.com"
                className="inline-flex items-center gap-2 rounded-xl bg-primary px-4 py-2.5 text-xs font-semibold text-primary-foreground hover:bg-primary/90 transition-colors"
              >
                <Mail className="h-3.5 w-3.5" />
                Contact Administration
              </a>
              <Link
                href="/privacy"
                className="inline-flex items-center gap-2 rounded-xl border border-border px-4 py-2.5 text-xs font-semibold text-foreground hover:bg-muted transition-colors"
              >
                <Shield className="h-3.5 w-3.5 text-muted-foreground" />
                Privacy Policy
              </Link>
            </div>
          </section>
        </div>

        {/* Footer info */}
        <div className="text-center text-xs text-muted-foreground pb-8">
          <p>© {new Date().getFullYear()} SVR Tuition. All rights reserved.</p>
        </div>
      </div>
    </main>
  )
}
