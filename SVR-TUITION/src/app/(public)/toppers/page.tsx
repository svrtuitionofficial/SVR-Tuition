import type { Metadata } from 'next'
import Link from 'next/link'
import { Trophy, Medal, GraduationCap } from 'lucide-react'
import { createAdminClient } from '@/lib/supabase/admin'
import { formatPercent, groupToppersByBatch, initialsOf, loadToppers, type Topper } from '@/lib/engagement/public'

// Public, no sign-in. Rebuilt at most every 10 minutes.
export const revalidate = 600

export const metadata: Metadata = {
  title: 'Our Toppers',
  description: 'SVR Tuition toppers: students who scored the highest average in their tests this term.',
  openGraph: { title: 'SVR Tuition — Our Toppers', description: 'Celebrating the hard work of our top students.' },
}

function Medallion({ rank }: { rank: number }) {
  if (rank > 3) return <span className="text-sm font-semibold tabular-nums text-neutral-500">#{rank}</span>
  const tone = rank === 1 ? 'text-amber-500' : rank === 2 ? 'text-neutral-400' : 'text-orange-700'
  return <Medal aria-label={`Rank ${rank}`} className={`h-5 w-5 ${tone}`} />
}

function TopperRow({ t }: { t: Topper }) {
  return (
    <li className="flex items-center gap-3 rounded-xl border border-neutral-200 bg-white px-3 py-2.5 dark:border-neutral-800 dark:bg-neutral-900">
      <div className="flex w-8 shrink-0 justify-center"><Medallion rank={t.rank} /></div>
      {t.photo_url ? (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={t.photo_url} alt="" width={40} height={40} loading="lazy" className="h-10 w-10 shrink-0 rounded-full object-cover ring-2 ring-amber-400/60" />
      ) : (
        <div aria-hidden className="flex h-10 w-10 shrink-0 items-center justify-center rounded-full bg-neutral-900 text-sm font-bold text-amber-400">{initialsOf(t.display_name)}</div>
      )}
      <div className="min-w-0 flex-1">
        <p className="truncate font-semibold text-neutral-900 dark:text-neutral-50">{t.display_name}</p>
        <p className="text-xs text-neutral-500">{t.tests} test{t.tests === 1 ? '' : 's'} · best {formatPercent(t.best_percent)}</p>
      </div>
      <p className="shrink-0 text-lg font-bold tabular-nums text-neutral-900 dark:text-neutral-50">{formatPercent(t.avg_percent)}</p>
    </li>
  )
}

export default async function ToppersPage() {
  const result = await loadToppers(createAdminClient())
  const groups = result.ok ? groupToppersByBatch(result.data) : []

  return (
    <main className="min-h-screen bg-neutral-50 dark:bg-neutral-950">
      <header className="bg-neutral-950 px-4 pb-10 pt-12 text-center text-white">
        <div className="mx-auto flex max-w-2xl flex-col items-center gap-3">
          <Trophy className="h-10 w-10 text-amber-400" aria-hidden />
          <p className="text-xs font-semibold uppercase tracking-[0.3em] text-amber-400">SVR Tuition</p>
          <h1 className="text-3xl font-bold sm:text-4xl">Our Toppers</h1>
          <p className="max-w-md text-sm text-neutral-300">Average test scores over the last four months. Shown with the family&apos;s permission.</p>
        </div>
      </header>
      <div className="h-1 bg-amber-400" />

      <div className="mx-auto max-w-2xl space-y-8 px-4 py-8">
        {!result.ok ? (
          <p className="rounded-xl border border-neutral-200 bg-white p-6 text-center text-neutral-600 dark:border-neutral-800 dark:bg-neutral-900 dark:text-neutral-300">
            {result.reason === 'setup' ? 'The toppers board is being set up. Please check back soon.' : 'The toppers board is unavailable right now. Please try again later.'}
          </p>
        ) : groups.length === 0 ? (
          <p className="rounded-xl border border-neutral-200 bg-white p-6 text-center text-neutral-600 dark:border-neutral-800 dark:bg-neutral-900 dark:text-neutral-300">
            Results for this term will appear here soon.
          </p>
        ) : (
          groups.map((g) => (
            <section key={g.batch} aria-labelledby={`b-${g.batch}`}>
              <h2 id={`b-${g.batch}`} className="mb-3 flex items-center gap-2 text-sm font-bold uppercase tracking-wider text-neutral-700 dark:text-neutral-300">
                <GraduationCap className="h-4 w-4 text-amber-500" aria-hidden /> {g.batch}
              </h2>
              <ol className="space-y-2">{g.rows.slice(0, 10).map((t, i) => <TopperRow key={`${t.display_name}-${i}`} t={t} />)}</ol>
            </section>
          ))
        )}

        <div className="rounded-2xl bg-neutral-950 p-6 text-center text-white">
          <p className="text-lg font-semibold">Want your child on this board?</p>
          <p className="mt-1 text-sm text-neutral-300">Join SVR Tuition — small batches, weekly tests and personal attention.</p>
          <Link href="/enquire" className="mt-4 inline-block rounded-full bg-amber-400 px-5 py-2 text-sm font-semibold text-neutral-950 hover:bg-amber-300">
            Enquire about admission
          </Link>
        </div>
      </div>
    </main>
  )
}
