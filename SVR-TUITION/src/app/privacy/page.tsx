import type { Metadata } from 'next'
import Link from 'next/link'
import {
  ShieldCheck,
  Lock,
  UserCheck,
  FileText,
  Mail,
  Database,
  Bell,
  Trash2,
  ArrowLeft,
  Calendar,
  CheckCircle2,
  Building2,
  Users,
} from 'lucide-react'

export const metadata: Metadata = {
  title: 'Privacy Policy | SVR Tuition',
  description:
    'Comprehensive Privacy Policy for SVR Tuition. Learn how student, parent, tutor, and administrator data is collected, protected, and managed.',
}

export default function PrivacyPage() {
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
              <ShieldCheck className="h-3.5 w-3.5" />
              Official Legal Document
            </div>

            <h1 className="text-3xl sm:text-4xl font-bold tracking-tight text-foreground">
              Privacy Policy
            </h1>
            <p className="mt-3 text-base text-muted-foreground max-w-2xl leading-relaxed">
              SVR Tuition (&quot;we&quot;, &quot;our&quot;, or &quot;us&quot;) is committed to protecting the privacy,
              confidentiality, and security of students, parents, tutors, and administrators
              utilizing our educational platform.
            </p>

            <div className="mt-6 flex flex-wrap items-center gap-4 text-xs text-muted-foreground border-t border-border/60 pt-4">
              <div className="flex items-center gap-1.5">
                <Calendar className="h-3.5 w-3.5" />
                <span>Last Updated: {lastUpdated}</span>
              </div>
              <div className="flex items-center gap-1.5">
                <Building2 className="h-3.5 w-3.5" />
                <span>Entity: SVR Tuition</span>
              </div>
              <div className="flex items-center gap-1.5">
                <CheckCircle2 className="h-3.5 w-3.5 text-emerald-600 dark:text-emerald-400" />
                <span>Compliant with DPDPA 2023 & Google Play Families Policy</span>
              </div>
            </div>
          </div>
        </div>

        {/* Quick Summary Grid */}
        <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
          <div className="rounded-2xl border border-border/60 bg-card p-5 shadow-xs">
            <div className="h-9 w-9 rounded-xl bg-blue-500/10 text-blue-600 dark:text-blue-400 flex items-center justify-center mb-3">
              <Lock className="h-5 w-5" />
            </div>
            <h3 className="text-sm font-semibold text-foreground">End-to-End Protection</h3>
            <p className="mt-1 text-xs text-muted-foreground leading-relaxed">
              All communications, grades, and attendance data are protected by strict Row-Level Security and encryption in transit.
            </p>
          </div>

          <div className="rounded-2xl border border-border/60 bg-card p-5 shadow-xs">
            <div className="h-9 w-9 rounded-xl bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 flex items-center justify-center mb-3">
              <UserCheck className="h-5 w-5" />
            </div>
            <h3 className="text-sm font-semibold text-foreground">Zero Data Selling</h3>
            <p className="mt-1 text-xs text-muted-foreground leading-relaxed">
              We never sell student, tutor, or parent personal information or engage in targeted behavioral advertising.
            </p>
          </div>

          <div className="rounded-2xl border border-border/60 bg-card p-5 shadow-xs">
            <div className="h-9 w-9 rounded-xl bg-amber-500/10 text-amber-600 dark:text-amber-400 flex items-center justify-center mb-3">
              <Trash2 className="h-5 w-5" />
            </div>
            <h3 className="text-sm font-semibold text-foreground">Complete Data Control</h3>
            <p className="mt-1 text-xs text-muted-foreground leading-relaxed">
              Users can request account deletion, data correction, or export of their educational records at any time.
            </p>
          </div>
        </div>

        {/* Policy Content Sections */}
        <div className="rounded-3xl border border-border/80 bg-card p-6 sm:p-10 shadow-sm space-y-10 text-foreground leading-relaxed">
          {/* Section 1: Overview */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                1
              </span>
              Introduction & Scope
            </h2>
            <p className="text-sm text-muted-foreground">
              This Privacy Policy applies to the SVR Tuition web platform, Progressive Web Application (PWA),
              and Android Application (distributed via Google Play and Trusted Web Activity). It describes our
              policies on the collection, storage, use, processing, and disclosure of your personal data when
              accessing our educational management services.
            </p>
          </section>

          {/* Section 2: Data Controller */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                2
              </span>
              Data Controller Information
            </h2>
            <p className="text-sm text-muted-foreground">
              The data controller responsible for the processing of your personal data is:
            </p>
            <div className="rounded-2xl border border-border/60 bg-muted/30 p-4 text-xs sm:text-sm space-y-1 text-muted-foreground font-mono">
              <p className="font-semibold text-foreground">SVR Tuition Administration</p>
              <p>Email: <a href="mailto:svr.tuition.official@gmail.com" className="text-primary hover:underline font-sans">svr.tuition.official@gmail.com</a></p>
              <p>Operational Address: SVR Tuition Educational Centre, India</p>
              <p>Grievance & Data Inquiries: <a href="mailto:svr.tuition.official@gmail.com" className="text-primary hover:underline font-sans">svr.tuition.official@gmail.com</a></p>
            </div>
          </section>

          {/* Section 3: Data We Collect */}
          <section className="space-y-4">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                3
              </span>
              Information We Collect
            </h2>
            <p className="text-sm text-muted-foreground">
              We collect information solely to provide academic tracking, tuition administration, and communication.
              Categories of data collected include:
            </p>

            <div className="space-y-3">
              <div className="rounded-xl border border-border/60 p-4 bg-background/50">
                <h4 className="text-sm font-semibold text-foreground flex items-center gap-2">
                  <Users className="h-4 w-4 text-primary" /> A. Account & Profile Information
                </h4>
                <p className="mt-1 text-xs text-muted-foreground">
                  Full name, email address, phone number, account role (Student, Parent, Tutor, Admin),
                  assigned tuition batch, academic grade/standard, and optional profile pictures.
                </p>
              </div>

              <div className="rounded-xl border border-border/60 p-4 bg-background/50">
                <h4 className="text-sm font-semibold text-foreground flex items-center gap-2">
                  <FileText className="h-4 w-4 text-primary" /> B. Academic & Performance Records
                </h4>
                <p className="mt-1 text-xs text-muted-foreground">
                  Daily attendance logs, homework assignment submissions, test paper answer files, marks and grading
                  assessments, tutor evaluations, and academic feedback.
                </p>
              </div>

              <div className="rounded-xl border border-border/60 p-4 bg-background/50">
                <h4 className="text-sm font-semibold text-foreground flex items-center gap-2">
                  <Database className="h-4 w-4 text-primary" /> C. Financial & Fee Management Records
                </h4>
                <p className="mt-1 text-xs text-muted-foreground">
                  Tuition fee payment statuses, UPI transaction reference IDs, payment month/year, generated electronic receipts,
                  and transaction timestamps. We do <strong>not</strong> collect or store raw debit/credit card numbers or banking passwords.
                </p>
              </div>

              <div className="rounded-xl border border-border/60 p-4 bg-background/50">
                <h4 className="text-sm font-semibold text-foreground flex items-center gap-2">
                  <Bell className="h-4 w-4 text-primary" /> D. Technical, Device & Push Notification Data
                </h4>
                <p className="mt-1 text-xs text-muted-foreground">
                  Browser type, device operating system, PWA installation metrics, service worker caching state for offline access,
                  and Web Push Notification subscription tokens (VAPID endpoint URLs).
                </p>
              </div>
            </div>
          </section>

          {/* Section 4: Purpose of Data Use */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                4
              </span>
              How We Use Your Information
            </h2>
            <ul className="list-disc list-inside space-y-1.5 text-sm text-muted-foreground pl-2">
              <li>To manage student enrollment, batch scheduling, and classroom operations.</li>
              <li>To record attendance, publish tests, evaluate homework, and compute performance analytics.</li>
              <li>To allow tutors to provide feedback and facilitate academic messaging between tutors and students.</li>
              <li>To provide parents with direct visibility into their child&apos;s academic progress and fee payment records.</li>
              <li>To deliver real-time push notifications regarding assignments, test announcements, and payment reminders.</li>
              <li>To enable offline access through Progressive Web App local storage and background synchronization.</li>
            </ul>
          </section>

          {/* Section 5: Children & Student Privacy */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                5
              </span>
              Children & Student Data Protection
            </h2>
            <div className="rounded-2xl border border-primary/20 bg-primary/5 p-4 text-sm text-muted-foreground space-y-2">
              <p className="font-semibold text-foreground">
                Commitment to Young Learners & Google Play Families Policy:
              </p>
              <p>
                SVR Tuition is designed for educational coaching. When student accounts belong to minors (under 18),
                they are enrolled with parent or institutional guardian consent.
              </p>
              <p>
                We do not serve third-party ads, behavioral tracking pixels, or commercial promotions to students.
                Student data is restricted to authorized faculty and linked guardians.
              </p>
            </div>
          </section>

          {/* Section 6: Third-Party Service Providers */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                6
              </span>
              Third-Party Sub-Processors
            </h2>
            <p className="text-sm text-muted-foreground">
              We partner only with vetted cloud infrastructure providers subject to strict data protection standards:
            </p>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 text-xs">
              <div className="rounded-xl border border-border/60 p-3 bg-muted/20">
                <p className="font-semibold text-foreground">Supabase Inc.</p>
                <p className="text-muted-foreground mt-0.5">PostgreSQL database, Row-Level Security, and cloud storage.</p>
              </div>
              <div className="rounded-xl border border-border/60 p-3 bg-muted/20">
                <p className="font-semibold text-foreground">Vercel Inc.</p>
                <p className="text-muted-foreground mt-0.5">Application hosting, CDN edge delivery, and TLS encryption.</p>
              </div>
              <div className="rounded-xl border border-border/60 p-3 bg-muted/20">
                <p className="font-semibold text-foreground">Google Identity Services</p>
                <p className="text-muted-foreground mt-0.5">Secure OAuth 2.0 single sign-on authentication.</p>
              </div>
              <div className="rounded-xl border border-border/60 p-3 bg-muted/20">
                <p className="font-semibold text-foreground">Web Push (VAPID)</p>
                <p className="text-muted-foreground mt-0.5">Push notification delivery to supported browsers and mobile devices.</p>
              </div>
            </div>
          </section>

          {/* Section 7: Data Retention & Deletion */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                7
              </span>
              Data Retention & Account Deletion Policy
            </h2>
            <p className="text-sm text-muted-foreground">
              We retain educational records for the duration of a student&apos;s enrollment and for up to 3 years following
              course completion for academic transcript and tax/receipt auditing compliance.
            </p>
            <div className="rounded-2xl border border-border/60 bg-muted/30 p-4 space-y-3 text-sm">
              <p className="font-semibold text-foreground flex items-center gap-2">
                <Trash2 className="h-4 w-4 text-destructive" /> How to Request Account & Data Deletion:
              </p>
              <p className="text-xs text-muted-foreground leading-relaxed">
                In compliance with Google Play Store data safety requirements and privacy regulations, users may request
                complete deletion of their account and associated personal data at any time either via our dedicated online portal or by emailing our privacy team.
              </p>
              <div className="flex flex-wrap items-center gap-3 pt-1">
                <Link
                  href="/delete-account"
                  className="inline-flex items-center gap-1.5 rounded-lg bg-destructive/10 border border-destructive/30 px-3 py-1.5 text-xs font-semibold text-destructive hover:bg-destructive/20 transition-colors"
                >
                  <Trash2 className="h-3.5 w-3.5" />
                  Account Deletion Request Portal
                </Link>
                <a
                  href="mailto:svr.tuition.official@gmail.com?subject=Account%20and%20Data%20Deletion%20Request"
                  className="inline-flex items-center gap-1.5 rounded-lg border border-border/60 bg-card px-3 py-1.5 text-xs font-medium text-muted-foreground hover:text-foreground transition-colors"
                >
                  <Mail className="h-3.5 w-3.5" />
                  svr.tuition.official@gmail.com
                </a>
              </div>
              <p className="text-[11px] text-muted-foreground">
                All requests are verified and permanently fulfilled within 30 days.
              </p>
            </div>
          </section>

          {/* Section 8: Your Rights */}
          <section className="space-y-3">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-primary/10 text-primary text-xs font-bold">
                8
              </span>
              User Rights (DPDPA 2023 & GDPR)
            </h2>
            <p className="text-sm text-muted-foreground">
              Under applicable data protection laws, you possess the right to:
            </p>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2 text-xs text-muted-foreground">
              <div className="flex items-center gap-2 p-2 rounded-lg bg-muted/30 border border-border/40">
                <CheckCircle2 className="h-3.5 w-3.5 text-primary shrink-0" />
                <span>Access your personal and academic records</span>
              </div>
              <div className="flex items-center gap-2 p-2 rounded-lg bg-muted/30 border border-border/40">
                <CheckCircle2 className="h-3.5 w-3.5 text-primary shrink-0" />
                <span>Request rectification of incorrect details</span>
              </div>
              <div className="flex items-center gap-2 p-2 rounded-lg bg-muted/30 border border-border/40">
                <CheckCircle2 className="h-3.5 w-3.5 text-primary shrink-0" />
                <span>Request permanent data erasure</span>
              </div>
              <div className="flex items-center gap-2 p-2 rounded-lg bg-muted/30 border border-border/40">
                <CheckCircle2 className="h-3.5 w-3.5 text-primary shrink-0" />
                <span>Withdraw push notification consent anytime</span>
              </div>
            </div>
          </section>

          {/* Section 9: Contact */}
          <section className="space-y-3 border-t border-border/60 pt-6">
            <h2 className="text-xl font-bold flex items-center gap-2.5 text-foreground">
              <Mail className="h-5 w-5 text-primary" />
              Contact Us
            </h2>
            <p className="text-sm text-muted-foreground">
              If you have any questions, concerns, or requests regarding this Privacy Policy or our data handling practices, please reach out to us:
            </p>
            <div className="flex flex-wrap items-center gap-3 pt-2">
              <a
                href="mailto:svr.tuition.official@gmail.com"
                className="inline-flex items-center gap-2 rounded-xl bg-primary px-4 py-2.5 text-xs font-semibold text-primary-foreground hover:bg-primary/90 transition-colors"
              >
                <Mail className="h-3.5 w-3.5" />
                Contact Privacy Team
              </a>
              <Link
                href="/terms"
                className="inline-flex items-center gap-2 rounded-xl border border-border px-4 py-2.5 text-xs font-semibold text-foreground hover:bg-muted transition-colors"
              >
                <FileText className="h-3.5 w-3.5 text-muted-foreground" />
                Terms of Service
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
