import type { Metadata } from 'next'
import Image from 'next/image'
import { EnquireForm } from './enquire-form'

export const metadata: Metadata = {
  title: 'Admission enquiry',
  description: 'Enquire about admission at SVR Tuition. Leave your details and our team will call you back.',
}

/** Public admission enquiry page (shared as a link / QR from the admin app). `?ref=CODE` prefills a referral code. */
export default async function EnquirePage({ searchParams }: { searchParams: Promise<Record<string, string | string[] | undefined>> }) {
  const sp = await searchParams
  const ref = typeof sp.ref === 'string' ? sp.ref.toUpperCase().replace(/[^A-Z0-9-]/g, '').slice(0, 40) : ''
  return (
    <main className="min-h-screen bg-[#0b0b0a] px-4 py-8 text-[#f5f1e6] sm:py-14">
      <div className="mx-auto w-full max-w-lg">
        <header className="mb-6 flex items-center gap-3">
          <Image src="/svr-logo.jpeg" alt="SVR Tuition" width={52} height={52} className="rounded-xl border border-[#d4a72c]/40" priority />
          <div>
            <p className="text-xs font-semibold uppercase tracking-[0.2em] text-[#d4a72c]">SVR Tuition</p>
            <h1 className="text-2xl font-bold leading-tight sm:text-3xl">Admission enquiry</h1>
          </div>
        </header>
        <p className="mb-6 text-sm leading-relaxed text-[#cfc8b6]">
          Tell us about the student and we will call you back to explain batches, timings and fees, and to book a free demo class.
        </p>
        <EnquireForm initialRef={ref} />
        <p className="mt-8 text-center text-xs text-[#8a8370]">
          Your details are used only to contact you about admission. See our{' '}
          <a href="/privacy" className="text-[#d4a72c] underline-offset-2 hover:underline">
            privacy policy
          </a>
          .
        </p>
      </div>
    </main>
  )
}
