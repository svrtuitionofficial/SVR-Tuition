'use client'

import { useEffect, useState } from 'react'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import { Input } from '@/components/ui/input'

interface Props {
  open: boolean
  examName: string
  initial: number
  onCancel: () => void
  onSave: (total: number) => void
}

/** Total-marks prompt (Flutter `_TotalMarksSheet`). */
export function TotalMarksDialog({ open, examName, initial, onCancel, onSave }: Props) {
  const [value, setValue] = useState(String(initial))
  useEffect(() => {
    if (open) setValue(String(initial))
  }, [open, initial])
  const parsed = parseInt(value.trim(), 10)

  return (
    <DialogBase open={open} onOpenChange={(o) => { if (!o) onCancel() }} title="Total marks" description={examName} size="sm">
      <form
        className="space-y-4"
        onSubmit={(e) => {
          e.preventDefault()
          if (Number.isFinite(parsed) && parsed > 0) onSave(parsed)
        }}
      >
        <div className="space-y-1.5">
          <label htmlFor="total-marks" className="text-sm font-medium">Total marks</label>
          <Input id="total-marks" inputMode="numeric" value={value} onChange={(e) => setValue(e.target.value)} placeholder="e.g. 20" autoFocus />
        </div>
        <Button type="submit" className="w-full" disabled={!Number.isFinite(parsed) || parsed <= 0}>
          Save
        </Button>
      </form>
    </DialogBase>
  )
}
