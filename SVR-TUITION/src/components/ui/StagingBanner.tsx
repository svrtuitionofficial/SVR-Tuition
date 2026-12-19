'use client'

import { isStaging } from '@/lib/staging-guard'

export function StagingBanner() {
  if (!isStaging()) return null

  return (
    <div
      role="status"
      aria-label="Staging environment notice"
      className="w-full bg-amber-500 text-amber-950 text-xs font-semibold px-3 py-1.5 text-center border-b border-amber-600/30 z-50"
    >
      STAGING ENVIRONMENT · Synthetic data only · Outbound email, push, WhatsApp &amp; Drive sync are sandboxed
    </div>
  )
}
