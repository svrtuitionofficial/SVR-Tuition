'use client'

import { useCallback, useRef, useState, type ReactNode } from 'react'
import { ConfirmDialog } from '@/components/student-learning/ConfirmDialog'

type ConfirmOptions = { title?: string; confirmLabel?: string; cancelLabel?: string; destructive?: boolean }

/**
 * Promise-based confirm (web counterpart of the Flutter `confirm(context, message, ...)`):
 * `const ok = await confirm('Delete?', { destructive: true })`. Render `{dialog}` once in the page.
 */
export function useConfirm(): { confirm: (message: string, options?: ConfirmOptions) => Promise<boolean>; dialog: ReactNode } {
  const [state, setState] = useState<{ message: string; options: ConfirmOptions } | null>(null)
  const resolver = useRef<((v: boolean) => void) | null>(null)

  const confirm = useCallback((message: string, options: ConfirmOptions = {}) => {
    return new Promise<boolean>((resolve) => {
      resolver.current?.(false)
      resolver.current = resolve
      setState({ message, options })
    })
  }, [])

  const settle = (v: boolean) => {
    resolver.current?.(v)
    resolver.current = null
    setState(null)
  }

  const dialog = (
    <ConfirmDialog
      open={!!state}
      title={state?.options.title ?? 'Confirm'}
      message={state?.message ?? ''}
      confirmLabel={state?.options.confirmLabel}
      cancelLabel={state?.options.cancelLabel}
      destructive={state?.options.destructive}
      onConfirm={() => settle(true)}
      onCancel={() => settle(false)}
    />
  )

  return { confirm, dialog }
}
