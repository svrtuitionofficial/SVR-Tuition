'use client'

import { useCallback, useRef, useState } from 'react'
import { Button } from '@/components/ui/button'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'

export interface ConfirmOptions {
  message: string
  title?: string
  confirmLabel?: string
  cancelLabel?: string
  destructive?: boolean
}

interface PendingConfirm extends ConfirmOptions {
  resolve: (ok: boolean) => void
}

/**
 * Promise-based confirmation (port of the Flutter `lib/lib/confirm.dart`): `const ok = await confirm({...})`.
 * Render `<ConfirmHost {...host} />` once in the page. Replaces `window.confirm` so the dialog is themed,
 * labelled ("Deactivate", "Remove", ...) and keyboard-accessible.
 */
export function useConfirm() {
  const [pending, setPending] = useState<PendingConfirm | null>(null)
  const pendingRef = useRef<PendingConfirm | null>(null)

  const confirm = useCallback((options: ConfirmOptions): Promise<boolean> => {
    // A second request while one is open answers the first with "no".
    pendingRef.current?.resolve(false)
    return new Promise<boolean>((resolve) => {
      const next = { ...options, resolve }
      pendingRef.current = next
      setPending(next)
    })
  }, [])

  const settle = useCallback((ok: boolean) => {
    const p = pendingRef.current
    pendingRef.current = null
    setPending(null)
    p?.resolve(ok)
  }, [])

  return { confirm, host: { pending, settle } }
}

export function ConfirmHost({ pending, settle }: { pending: PendingConfirm | null; settle: (ok: boolean) => void }) {
  return (
    <DialogBase
      open={pending !== null}
      onOpenChange={(open) => {
        if (!open) settle(false)
      }}
      title={pending?.title ?? 'Please confirm'}
      size="sm"
    >
      <p className="text-sm text-muted-foreground">{pending?.message}</p>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={() => settle(false)}>
          {pending?.cancelLabel ?? 'Cancel'}
        </Button>
        <Button type="button" variant={pending?.destructive ? 'destructive' : 'default'} onClick={() => settle(true)} autoFocus>
          {pending?.confirmLabel ?? 'Confirm'}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}
