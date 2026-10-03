'use client'

import { useCallback, useRef, useState, type ReactNode } from 'react'
import { Button } from '@/components/ui/button'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'

export interface ConfirmOptions {
  title?: string
  confirmLabel?: string
  cancelLabel?: string
  destructive?: boolean
}

interface Pending extends ConfirmOptions {
  message: string
  resolve: (ok: boolean) => void
}

/**
 * Promise-style confirmation (the web equivalent of the Flutter app's `confirm(context, message, ...)`).
 * `const { confirm, dialog } = useConfirm()` — render `{dialog}` once, then `if (!(await confirm('...'))) return`.
 */
export function useConfirm(): { confirm: (message: string, options?: ConfirmOptions) => Promise<boolean>; dialog: ReactNode } {
  const [pending, setPending] = useState<Pending | null>(null)
  const pendingRef = useRef<Pending | null>(null)

  const settle = useCallback((ok: boolean) => {
    const p = pendingRef.current
    pendingRef.current = null
    setPending(null)
    p?.resolve(ok)
  }, [])

  const confirm = useCallback(
    (message: string, options: ConfirmOptions = {}) =>
      new Promise<boolean>((resolve) => {
        // A second ask while one is open cancels the first, same as a dismissed sheet.
        pendingRef.current?.resolve(false)
        const next: Pending = { message, resolve, ...options }
        pendingRef.current = next
        setPending(next)
      }),
    []
  )

  const dialog = (
    <DialogBase
      open={pending !== null}
      onOpenChange={(open) => {
        if (!open) settle(false)
      }}
      title={pending?.title ?? 'Please confirm'}
      size="sm"
    >
      <p className="text-sm text-muted-foreground whitespace-pre-wrap">{pending?.message}</p>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={() => settle(false)}>
          {pending?.cancelLabel ?? 'Cancel'}
        </Button>
        <Button type="button" variant={pending?.destructive ? 'destructive' : 'default'} onClick={() => settle(true)}>
          {pending?.confirmLabel ?? 'Confirm'}
        </Button>
      </DialogFooter>
    </DialogBase>
  )

  return { confirm, dialog }
}
