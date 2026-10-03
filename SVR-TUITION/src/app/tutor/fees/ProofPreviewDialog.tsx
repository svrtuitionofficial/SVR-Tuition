'use client'

import { useEffect, useState } from 'react'
import { BadgeCheck, Loader2 } from 'lucide-react'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { normalizePaymentStatus } from '@/lib/payment-status'
import { formatRupees } from '@/lib/fee-format'
import { resolveStoredFileUrl } from '@/lib/stored-file-url'
import type { FeePayment } from './types'

interface ProofPreviewDialogProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  payment: FeePayment | null
  studentName: string
  /** Resolves true when the status change went through (the sheet then closes itself). */
  verify: (p: FeePayment, status: 'paid' | 'failed') => Promise<boolean>
}

/** "Payment Screenshot" sheet with Verify / Reject actions (port of the Flutter proof_preview_sheet). */
export function ProofPreviewDialog({ open, onOpenChange, payment, studentName, verify }: ProofPreviewDialogProps) {
  const supabase = createClient()
  const [src, setSrc] = useState<{ uri: string | null; error: string | null } | null>(null)
  const [verifying, setVerifying] = useState(false)
  const url = payment?.proof_url ?? ''

  useEffect(() => {
    setSrc(null)
    if (!open || !url) return
    let active = true
    // Proofs live in the private payment-proofs bucket (or behind /api/files tokens): mint a viewable URL on open.
    resolveStoredFileUrl(supabase, url)
      .then((uri) => active && setSrc({ uri, error: null }))
      .catch((e: unknown) => active && setSrc({ uri: null, error: e instanceof Error && e.message ? e.message : 'Could not load screenshot' }))
    return () => {
      active = false
    }
  }, [open, url, supabase])

  const run = async (status: 'paid' | 'failed') => {
    if (!payment) return
    setVerifying(true)
    const ok = await verify(payment, status)
    setVerifying(false)
    if (ok) onOpenChange(false)
  }

  const pending = payment ? normalizePaymentStatus(payment.status) !== 'paid' : false

  return (
    <DialogBase open={open} onOpenChange={(v) => (!v && verifying ? undefined : onOpenChange(v))} title="Payment Screenshot" description={payment ? `${studentName} · ${formatRupees(payment.amount)}` : undefined} size="lg">
      {url && (
        <div className="flex min-h-[200px] items-center justify-center rounded-2xl bg-black/5 p-2 dark:bg-white/5">
          {src?.uri ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={src.uri} alt="Payment screenshot" className="max-h-[60vh] w-auto max-w-full rounded-xl object-contain" />
          ) : src?.error ? (
            <p className="text-sm text-destructive">{src.error}</p>
          ) : (
            <Loader2 className="h-6 w-6 animate-spin text-primary" />
          )}
        </div>
      )}
      <DialogFooter className="mt-4">
        <Button type="button" variant="outline" className="rounded-xl" onClick={() => onOpenChange(false)} disabled={verifying}>
          Close
        </Button>
        {pending && (
          <>
            <Button type="button" variant="destructive" className="rounded-xl" onClick={() => run('failed')} disabled={verifying}>
              Reject
            </Button>
            <Button type="button" className="rounded-xl bg-green-600 text-white hover:bg-green-600/90" onClick={() => run('paid')} disabled={verifying}>
              {verifying ? <Loader2 className="h-4 w-4 animate-spin" /> : <BadgeCheck className="h-4 w-4" />}
              {verifying ? 'Verifying...' : 'Verify & Mark Paid'}
            </Button>
          </>
        )}
      </DialogFooter>
    </DialogBase>
  )
}
