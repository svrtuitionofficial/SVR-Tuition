'use client'

import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { useEffect, useState } from 'react'
import { Copy, X } from 'lucide-react'
import { loadUpiConfig, UPI_CONFIG } from '@/lib/upi-payment'
import { toast } from 'sonner'

interface PaymentConfirmationModalProps {
  open: boolean
  paymentLabel: string
  dueAmountPaise: number
  studentLabel?: string
  transactionId: string
  paidAmount: string
  paidAt: string
  saving: boolean
  onClose: () => void
  onOpenGPayAgain: () => void
  onSubmit: () => void
  onTransactionIdChange: (value: string) => void
  onPaidAmountChange: (value: string) => void
  onPaidAtChange: (value: string) => void
}

export function PaymentConfirmationModal({
  open,
  paymentLabel,
  dueAmountPaise,
  studentLabel,
  transactionId,
  paidAmount,
  paidAt,
  saving,
  onClose,
  onOpenGPayAgain,
  onSubmit,
  onTransactionIdChange,
  onPaidAmountChange,
  onPaidAtChange,
}: PaymentConfirmationModalProps) {
  const [upiId, setUpiId] = useState(UPI_CONFIG.merchantId)

  useEffect(() => {
    let active = true
    loadUpiConfig().then((config) => {
      if (active) setUpiId(config.merchantId)
    })
    return () => {
      active = false
    }
  }, [])

  if (!open) {
    return null
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4 backdrop-blur-sm">
      <div className="max-h-[90vh] w-full max-w-md overflow-y-auto rounded-2xl border bg-background shadow-2xl">
        <div className="sticky top-0 flex items-center justify-between border-b bg-background p-4">
          <h3 className="text-lg font-semibold">Submit Payment Details</h3>
          <Button
            variant="ghost"
            size="icon"
            onClick={onClose}
            disabled={saving}
            aria-label="Close payment confirmation"
          >
            <X className="h-5 w-5" />
          </Button>
        </div>

        <div className="space-y-4 p-4">
          <div className="rounded-xl border bg-muted/40 p-3">
            <p className="text-sm font-medium">{paymentLabel}</p>
            {studentLabel && (
              <p className="mt-1 text-xs text-muted-foreground">Student: {studentLabel}</p>
            )}
            <p className="mt-1 text-xs text-muted-foreground">
              Due Amount: ₹{(dueAmountPaise / 100).toLocaleString('en-IN')}
            </p>
          </div>

          <div className="flex items-center justify-between rounded-xl border border-primary/20 bg-primary/5 p-3 text-xs">
            <div>
              <span className="text-muted-foreground">Tuition UPI ID: </span>
              <span className="font-mono font-semibold text-foreground">{upiId}</span>
            </div>
            <Button
              type="button"
              variant="outline"
              size="sm"
              className="h-7 px-2 text-xs"
              onClick={() => {
                navigator.clipboard.writeText(upiId)
                toast.success('UPI ID copied to clipboard!')
              }}
            >
              <Copy className="h-3.5 w-3.5 mr-1" />
              Copy UPI
            </Button>
          </div>

          <div className="space-y-2">
            <Label htmlFor="payment-transaction-id">Transaction ID / UTR</Label>
            <Input
              id="payment-transaction-id"
              type="text"
              value={transactionId}
              onChange={(e) => onTransactionIdChange(e.target.value)}
              placeholder="Enter UTR from GPay"
              disabled={saving}
            />
          </div>

          <div className="space-y-2">
            <Label htmlFor="payment-amount">Amount Paid (₹)</Label>
            <Input
              id="payment-amount"
              type="number"
              min="0"
              step="0.01"
              value={paidAmount}
              onChange={(e) => onPaidAmountChange(e.target.value)}
              placeholder="Enter amount paid"
              disabled={saving}
            />
          </div>

          <div className="space-y-2">
            <Label htmlFor="payment-paid-at">Paid On</Label>
            <Input
              id="payment-paid-at"
              type="datetime-local"
              value={paidAt}
              onChange={(e) => onPaidAtChange(e.target.value)}
              disabled={saving}
            />
          </div>

          <div className="flex flex-col justify-end gap-2 pt-2 sm:flex-row">
            <Button variant="outline" onClick={onOpenGPayAgain} disabled={saving}>
              Open GPay Again
            </Button>
            <Button variant="outline" onClick={onClose} disabled={saving}>
              Cancel
            </Button>
            <Button onClick={onSubmit} disabled={saving}>
              {saving ? 'Saving...' : 'I Have Paid'}
            </Button>
          </div>
        </div>
      </div>
    </div>
  )
}
