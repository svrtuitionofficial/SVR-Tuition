'use client'

import { Button } from '@/components/ui/button'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'

export interface ConfirmDialogProps {
  open: boolean
  title: string
  message: string
  confirmLabel?: string
  cancelLabel?: string
  destructive?: boolean
  busy?: boolean
  onConfirm: () => void
  onCancel: () => void
}

/** Web counterpart of the Flutter `confirm(context, message, title:, confirmLabel:, destructive:)` dialog. */
export function ConfirmDialog({
  open,
  title,
  message,
  confirmLabel = 'Confirm',
  cancelLabel = 'Cancel',
  destructive = false,
  busy = false,
  onConfirm,
  onCancel,
}: ConfirmDialogProps) {
  return (
    <DialogBase open={open} onOpenChange={(o) => { if (!o) onCancel() }} title={title} size="sm" showClose={false}>
      <p className="text-sm text-muted-foreground">{message}</p>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={onCancel} disabled={busy}>
          {cancelLabel}
        </Button>
        <Button type="button" variant={destructive ? 'destructive' : 'default'} onClick={onConfirm} disabled={busy}>
          {confirmLabel}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}
