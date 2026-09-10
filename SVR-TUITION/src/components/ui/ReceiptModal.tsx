'use client'

import React, { useState, useEffect, useRef } from 'react'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogDescription,
} from '@/components/ui/dialog'
import { Button } from '@/components/ui/button'
import { ReceiptData, buildReceiptHtml, formatAmount, formatDate, getBillingPeriod } from '@/lib/receipt'
import { Printer, Download, Copy, Check, Receipt, CheckCircle2, Clock, AlertCircle } from 'lucide-react'
import { toast } from 'sonner'

interface ReceiptModalProps {
  receipt?: ReceiptData | null
  open?: boolean
  onOpenChange?: (open: boolean) => void
}

export function ReceiptModal({
  receipt: controlledReceipt,
  open: controlledOpen,
  onOpenChange: controlledOnOpenChange,
}: ReceiptModalProps = {}) {
  const [internalReceipt, setInternalReceipt] = useState<ReceiptData | null>(null)
  const [internalOpen, setInternalOpen] = useState(false)
  const [copied, setCopied] = useState(false)
  const printFrameRef = useRef<HTMLIFrameElement | null>(null)

  // Listen for global custom event 'svr:show-receipt'
  useEffect(() => {
    const handleShowReceipt = (event: Event) => {
      const customEvent = event as CustomEvent<ReceiptData>
      if (customEvent.detail) {
        setInternalReceipt(customEvent.detail)
        setInternalOpen(true)
      }
    }

    window.addEventListener('svr:show-receipt', handleShowReceipt)
    return () => {
      window.removeEventListener('svr:show-receipt', handleShowReceipt)
    }
  }, [])

  const isControlled = controlledOpen !== undefined
  const isOpen = isControlled ? controlledOpen : internalOpen
  const receipt = isControlled ? controlledReceipt || null : internalReceipt

  const handleOpenChange = (nextOpen: boolean) => {
    if (isControlled) {
      controlledOnOpenChange?.(nextOpen)
    } else {
      setInternalOpen(nextOpen)
      if (!nextOpen) {
        setInternalReceipt(null)
      }
    }
  }

  if (!receipt) return null

  const isPaid = ['paid', 'completed', 'success'].includes(
    (receipt.paymentStatus || '').toLowerCase()
  )

  const handleCopyDetails = async () => {
    try {
      const details = [
        `SVR Tuition - Payment Receipt`,
        `Receipt No: ${receipt.receiptNumber}`,
        `Student: ${receipt.studentName}`,
        `Amount: ${formatAmount(receipt.amountPaise)}`,
        `Status: ${receipt.paymentStatus.toUpperCase()}`,
        `Billing Period: ${getBillingPeriod(receipt.month, receipt.year)}`,
        `Payment Method: ${(receipt.paymentMethod || 'UPI').toUpperCase()}`,
        `Transaction ID: ${receipt.transactionId || 'N/A'}`,
        `Date: ${formatDate(receipt.paidAt || receipt.createdAt)}`,
      ].join('\n')

      await navigator.clipboard.writeText(details)
      setCopied(true)
      toast.success('Receipt details copied to clipboard')
      setTimeout(() => setCopied(false), 2000)
    } catch {
      toast.error('Failed to copy receipt details')
    }
  }

  const handlePrint = () => {
    try {
      const html = buildReceiptHtml(receipt)

      // Create a hidden iframe for isolated print rendering (safe in PWAs/TWAs)
      let iframe = printFrameRef.current
      if (!iframe) {
        iframe = document.createElement('iframe')
        iframe.style.position = 'fixed'
        iframe.style.right = '0'
        iframe.style.bottom = '0'
        iframe.style.width = '0'
        iframe.style.height = '0'
        iframe.style.border = '0'
        iframe.style.visibility = 'hidden'
        document.body.appendChild(iframe)
        printFrameRef.current = iframe
      }

      const doc = iframe.contentWindow?.document || iframe.contentDocument
      if (doc) {
        doc.open()
        doc.write(html)
        doc.close()

        setTimeout(() => {
          try {
            iframe?.contentWindow?.focus()
            iframe?.contentWindow?.print()
          } catch (e) {
            console.warn('Iframe print failed, falling back to window.print', e)
            window.print()
          }
        }, 300)
      } else {
        window.print()
      }
    } catch (err) {
      console.error('Print receipt failed:', err)
      toast.error('Unable to open print preview on this device.')
    }
  }

  const handleDownload = () => {
    try {
      const html = buildReceiptHtml(receipt)
      const blob = new Blob([html], { type: 'text/html;charset=utf-8' })
      const url = URL.createObjectURL(blob)
      const a = document.createElement('a')
      a.href = url
      a.download = `Receipt-${receipt.receiptNumber}.html`
      document.body.appendChild(a)
      a.click()
      document.body.removeChild(a)
      URL.revokeObjectURL(url)
      toast.success('Receipt downloaded successfully')
    } catch (err) {
      console.error('Download receipt failed:', err)
      toast.error('Unable to download receipt')
    }
  }

  return (
    <Dialog open={isOpen} onOpenChange={handleOpenChange}>
      <DialogContent className="max-w-xl p-0 overflow-hidden border-border/80 bg-card">
        {/* Receipt Header Banner */}
        <div className="bg-gradient-to-r from-blue-600 via-indigo-600 to-indigo-700 p-6 text-white">
          <div className="flex items-start justify-between gap-4">
            <div className="flex items-center gap-3">
              <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-white/15 backdrop-blur-md">
                <Receipt className="h-6 w-6 text-white" />
              </div>
              <div>
                <DialogTitle className="text-xl font-bold text-white tracking-tight">
                  {receipt.institutionName || 'SVR Tuition'}
                </DialogTitle>
                <DialogDescription className="text-xs text-white/80">
                  Official Payment Receipt
                </DialogDescription>
              </div>
            </div>
            <div
              className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-semibold uppercase tracking-wider ${
                isPaid
                  ? 'bg-emerald-500/20 text-emerald-200 border border-emerald-400/30'
                  : 'bg-amber-500/20 text-amber-200 border border-amber-400/30'
              }`}
            >
              {isPaid ? (
                <CheckCircle2 className="h-3.5 w-3.5" />
              ) : (
                <Clock className="h-3.5 w-3.5" />
              )}
              {receipt.paymentStatus}
            </div>
          </div>
        </div>

        {/* Receipt Content Body */}
        <div className="p-6 space-y-6">
          {/* Main Amount Card */}
          <div className="rounded-xl border border-border/60 bg-muted/30 p-4 text-center">
            <p className="text-xs font-medium uppercase tracking-wider text-muted-foreground">
              Amount Paid
            </p>
            <p className="mt-1 text-3xl font-extrabold tracking-tight text-primary">
              {formatAmount(receipt.amountPaise)}
            </p>
            <p className="mt-1 text-xs text-muted-foreground">
              {receipt.description || 'Tuition Fee Payment'}
            </p>
          </div>

          {/* Details Grid */}
          <div className="grid grid-cols-1 sm:grid-cols-2 gap-3 text-sm">
            <div className="rounded-lg border border-border/50 bg-background/50 p-3">
              <p className="text-[11px] font-semibold uppercase tracking-wider text-muted-foreground">
                Receipt Number
              </p>
              <p className="mt-0.5 font-mono font-medium text-foreground">
                {receipt.receiptNumber}
              </p>
            </div>

            <div className="rounded-lg border border-border/50 bg-background/50 p-3">
              <p className="text-[11px] font-semibold uppercase tracking-wider text-muted-foreground">
                Date & Time
              </p>
              <p className="mt-0.5 font-medium text-foreground">
                {formatDate(receipt.paidAt || receipt.createdAt)}
              </p>
            </div>

            <div className="rounded-lg border border-border/50 bg-background/50 p-3">
              <p className="text-[11px] font-semibold uppercase tracking-wider text-muted-foreground">
                Student Name
              </p>
              <p className="mt-0.5 font-medium text-foreground truncate">
                {receipt.studentName}
                {receipt.studentEmail ? ` (${receipt.studentEmail})` : ''}
              </p>
            </div>

            <div className="rounded-lg border border-border/50 bg-background/50 p-3">
              <p className="text-[11px] font-semibold uppercase tracking-wider text-muted-foreground">
                Payer
              </p>
              <p className="mt-0.5 font-medium text-foreground truncate">
                {receipt.payerName || receipt.studentName}
              </p>
            </div>

            <div className="rounded-lg border border-border/50 bg-background/50 p-3">
              <p className="text-[11px] font-semibold uppercase tracking-wider text-muted-foreground">
                Billing Period
              </p>
              <p className="mt-0.5 font-medium text-foreground">
                {getBillingPeriod(receipt.month, receipt.year)}
              </p>
            </div>

            <div className="rounded-lg border border-border/50 bg-background/50 p-3">
              <p className="text-[11px] font-semibold uppercase tracking-wider text-muted-foreground">
                Payment Method
              </p>
              <p className="mt-0.5 font-medium text-foreground uppercase">
                {receipt.paymentMethod || 'UPI'}
              </p>
            </div>

            {receipt.transactionId && (
              <div className="col-span-1 sm:col-span-2 rounded-lg border border-border/50 bg-background/50 p-3">
                <p className="text-[11px] font-semibold uppercase tracking-wider text-muted-foreground">
                  Transaction / Reference ID
                </p>
                <p className="mt-0.5 font-mono text-xs font-medium text-foreground break-all">
                  {receipt.transactionId}
                </p>
              </div>
            )}
          </div>

          {/* Legal Note */}
          <div className="flex items-start gap-2 rounded-lg bg-muted/40 p-3 text-xs text-muted-foreground">
            <AlertCircle className="h-4 w-4 shrink-0 mt-0.5 text-muted-foreground/80" />
            <p>
              This is an electronic receipt issued for records and verification.
              For queries, contact support quoting receipt #{receipt.receiptNumber}.
            </p>
          </div>
        </div>

        {/* Action Buttons */}
        <div className="flex flex-wrap items-center justify-end gap-2 border-t border-border/60 bg-muted/20 px-6 py-4">
          <Button
            type="button"
            variant="outline"
            size="sm"
            onClick={handleCopyDetails}
            className="gap-1.5"
          >
            {copied ? (
              <Check className="h-4 w-4 text-emerald-600" />
            ) : (
              <Copy className="h-4 w-4" />
            )}
            {copied ? 'Copied' : 'Copy'}
          </Button>

          <Button
            type="button"
            variant="outline"
            size="sm"
            onClick={handleDownload}
            className="gap-1.5"
          >
            <Download className="h-4 w-4" />
            Download
          </Button>

          <Button
            type="button"
            size="sm"
            onClick={handlePrint}
            className="gap-1.5 bg-primary text-primary-foreground hover:bg-primary/90"
          >
            <Printer className="h-4 w-4" />
            Print / Save PDF
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  )
}
