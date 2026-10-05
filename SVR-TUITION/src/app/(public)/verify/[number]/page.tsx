import type { Metadata } from 'next'
import { BadgeCheck, ShieldAlert, ShieldX } from 'lucide-react'
import { createAdminClient } from '@/lib/supabase/admin'
import { certificateTypeLabel, formatIssuedOn, loadCertificate, normalizeCertificateNumber } from '@/lib/engagement/public'

export const dynamic = 'force-dynamic'
export const metadata: Metadata = { title: 'Verify certificate', robots: { index: false } }

type Props = { params: Promise<{ number: string }> }

function Shell({ children }: { children: React.ReactNode }) {
  return (
    <main className="flex min-h-screen items-center justify-center bg-neutral-50 px-4 py-10 dark:bg-neutral-950">
      <div className="w-full max-w-md overflow-hidden rounded-2xl border border-neutral-200 bg-white shadow-sm dark:border-neutral-800 dark:bg-neutral-900">
        <div className="bg-neutral-950 px-6 py-4 text-center">
          <p className="text-xs font-semibold uppercase tracking-[0.3em] text-amber-400">SVR Tuition</p>
          <p className="text-sm text-neutral-300">Certificate verification</p>
        </div>
        <div className="h-1 bg-amber-400" />
        <div className="p-6">{children}</div>
      </div>
    </main>
  )
}

export default async function VerifyCertificatePage({ params }: Props) {
  const { number: raw } = await params
  const number = normalizeCertificateNumber(raw)
  const result = number ? await loadCertificate(createAdminClient(), number) : null

  if (!number || (result?.ok && !result.data)) {
    return (
      <Shell>
        <div className="flex flex-col items-center gap-3 text-center">
          <ShieldX className="h-12 w-12 text-red-600" aria-hidden />
          <h1 className="text-xl font-bold text-neutral-900 dark:text-neutral-50">Not a valid certificate</h1>
          <p className="text-sm text-neutral-600 dark:text-neutral-300">
            We could not find a certificate numbered <span className="font-mono">{String(raw).slice(0, 40)}</span>. Check the number printed on the certificate.
          </p>
        </div>
      </Shell>
    )
  }
  if (!result || !result.ok) {
    return (
      <Shell>
        <div className="flex flex-col items-center gap-3 text-center">
          <ShieldAlert className="h-12 w-12 text-amber-500" aria-hidden />
          <h1 className="text-xl font-bold text-neutral-900 dark:text-neutral-50">Verification unavailable</h1>
          <p className="text-sm text-neutral-600 dark:text-neutral-300">Please try again in a few minutes.</p>
        </div>
      </Shell>
    )
  }

  const c = result.data!
  return (
    <Shell>
      <div className="flex flex-col items-center gap-2 text-center">
        {c.revoked ? <ShieldX className="h-12 w-12 text-red-600" aria-hidden /> : <BadgeCheck className="h-12 w-12 text-emerald-600" aria-hidden />}
        <h1 className="text-xl font-bold text-neutral-900 dark:text-neutral-50">{c.revoked ? 'This certificate was withdrawn' : 'Genuine certificate'}</h1>
        <p className="font-mono text-xs text-neutral-500">{c.number}</p>
      </div>
      <dl className="mt-6 space-y-3 text-sm">
        {[
          ['Awarded to', c.student_name],
          ['Certificate', certificateTypeLabel(c.type)],
          ['For', c.title],
          ['Issued on', formatIssuedOn(c.issued_on)],
        ].map(([k, v]) => (
          <div key={k} className="flex justify-between gap-4 border-b border-neutral-100 pb-2 dark:border-neutral-800">
            <dt className="text-neutral-500">{k}</dt>
            <dd className="text-right font-semibold text-neutral-900 dark:text-neutral-50">{v}</dd>
          </div>
        ))}
      </dl>
    </Shell>
  )
}
