'use client'

import { useEffect, useMemo, useState } from 'react'
import { BadgeCheck, Loader2 } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { formatRupees } from '@/lib/fee-format'
import { normalizePaymentStatus } from '@/lib/payment-status'
import { createClient } from '@/lib/supabase/client'
import { resolveStoredFileUrl } from '@/lib/stored-file-url'
import { errorMessage, type PaymentRow } from '@/lib/payments-common'

export interface ProofTarget {
  url: string
  studentName: string
  amount: number
  payment: PaymentRow
}

interface Props {
  target: ProofTarget | null
  onOpenChange: (open: boolean) => void
  verify: (p: PaymentRow, newStatus: 'paid' | 'failed') => Promise<boolean>
}

/** "Payment Screenshot" sheet with Verify / Reject actions. Closes itself after a successful verify. */
export function ProofPreviewDialog({ target, onOpenChange, verify }: Props) {
  const supabase = useMemo(() => createClient(), [])
  const [verifying, setVerifying] = useState(false)
  // Proofs live in the private payment-proofs bucket (or behind /api/files tokens): mint a viewable URL on open.
  const [src, setSrc] = useState<{ uri?: string; error?: string } | null>(null)
  const url = target?.url ?? ''

  useEffect(() => {
    setSrc(null)
    if (!url) return
    let active = true
    resolveStoredFileUrl(supabase, url)
      .then((uri) => {
        if (active) setSrc({ uri })
      })
      .catch((e: unknown) => {
        if (active) setSrc({ error: errorMessage(e, 'Could not load screenshot') })
      })
    return () => {
      active = false
    }
  }, [url, supabase])

  async function run(status: 'paid' | 'failed') {
    if (!target) return
    setVerifying(true)
    const ok = await verify(target.payment, status)
    setVerifying(false)
    if (ok) onOpenChange(false)
  }

  const notPaid = target ? normalizePaymentStatus(target.payment.status) !== 'paid' : false

  return (
    <DialogBase
      open={target !== null}
      onOpenChange={(o) => {
        if (!verifying) onOpenChange(o)
      }}
      title="Payment Screenshot"
      description={target ? `${target.studentName} · ${formatRupees(target.amount)}` : undefined}
      size="md"
    >
      {url && (
        <div className="flex min-h-[200px] items-center justify-center rounded-2xl bg-black/[0.06] p-2 dark:bg-white/[0.06]">
          {src?.uri ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={src.uri} alt="Payment screenshot" className="max-h-[380px] w-full rounded-xl object-contain" onError={() => setSrc({ error: 'Could not load screenshot' })} />
          ) : src?.error ? (
            <p className="text-sm text-destructive">{src.error}</p>
          ) : (
            <Loader2 className="h-6 w-6 animate-spin text-primary" aria-label="Loading screenshot" />
          )}
        </div>
      )}
      <DialogFooter>
        <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={verifying}>
          Close
        </Button>
        {notPaid && (
          <>
            <Button type="button" variant="destructive" onClick={() => run('failed')} disabled={verifying}>
              Reject
            </Button>
            <Button type="button" className="bg-green-600 text-white hover:bg-green-700 sm:flex-[2]" onClick={() => run('paid')} disabled={verifying}>
              <BadgeCheck className="h-4 w-4" />
              {verifying ? 'Verifying...' : 'Verify & Mark Paid'}
            </Button>
          </>
        )}
      </DialogFooter>
    </DialogBase>
  )
}
