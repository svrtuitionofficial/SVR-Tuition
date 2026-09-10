import type { Metadata } from 'next'
import Link from 'next/link'
import { UnavailableMetrics } from '@/components/ui/UnavailableMetrics'

type UnavailablePageProps = {
  searchParams?: {
    next?: string
  }
}

export const metadata: Metadata = {
  title: 'Temporary Issue',
  robots: {
    index: false,
    follow: false,
  },
}

export default function UnavailablePage({ searchParams }: UnavailablePageProps) {
  const nextPath = typeof searchParams?.next === 'string' && searchParams.next.startsWith('/')
    ? searchParams.next
    : '/'

  return (
    <main className="min-h-screen bg-background text-foreground flex items-center justify-center px-6 py-16">
      <UnavailableMetrics nextPath={nextPath} />
      <section className="w-full max-w-md rounded-2xl border border-border/70 bg-card/70 p-8 text-center shadow-sm backdrop-blur-sm">
        <p className="text-xs font-semibold uppercase tracking-[0.2em] text-muted-foreground">Temporary issue</p>
        <h1 className="mt-3 text-2xl font-semibold tracking-tight">We could not reach the server</h1>
        <p className="mt-3 text-sm text-muted-foreground">
          This is usually short-lived. Try again in a moment, and make sure your connection is stable.
        </p>
        <div className="mt-6 flex flex-col gap-3">
          <a
            href={nextPath}
            className="inline-flex items-center justify-center rounded-lg bg-primary px-4 py-2.5 text-sm font-medium text-primary-foreground transition-opacity hover:opacity-90"
          >
            Try Again
          </a>
          <Link
            href="/"
            className="inline-flex items-center justify-center rounded-lg border border-border px-4 py-2.5 text-sm font-medium text-foreground transition-colors hover:bg-muted"
          >
            Back to Home
          </Link>
        </div>
      </section>
    </main>
  )
}
