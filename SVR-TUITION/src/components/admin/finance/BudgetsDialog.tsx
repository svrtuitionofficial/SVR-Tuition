'use client'

import { useState } from 'react'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { categoryLabel, expenseCategories, maxEntryPaise, paiseToInput, parseRupeesToPaise, rupees } from '@/lib/finance-math'

/**
 * Monthly limit per expense category (Flutter `showBudgetsSheet`); blank = no budget. Hands only the changed
 * categories (null = cleared) to `onSave`; closes when it succeeds.
 */
export function BudgetsDialog({
  open,
  onOpenChange,
  limits,
  spent,
  periodLabel,
  onSave,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
  limits: Record<string, number>
  spent: Record<string, number>
  periodLabel: string
  onSave: (changes: Record<string, number | null>) => Promise<boolean>
}) {
  return (
    <DialogBase open={open} onOpenChange={onOpenChange} title="Monthly budgets" description="Leave blank for no limit" size="md">
      {open && <BudgetsForm key={JSON.stringify(limits)} limits={limits} spent={spent} periodLabel={periodLabel} onSave={onSave} onClose={() => onOpenChange(false)} />}
    </DialogBase>
  )
}

function BudgetsForm({
  limits,
  spent,
  periodLabel,
  onSave,
  onClose,
}: {
  limits: Record<string, number>
  spent: Record<string, number>
  periodLabel: string
  onSave: (changes: Record<string, number | null>) => Promise<boolean>
  onClose: () => void
}) {
  const [values, setValues] = useState<Record<string, string>>(() => Object.fromEntries(expenseCategories.map((k) => [k, limits[k] == null ? '' : paiseToInput(limits[k])])))
  const [errors, setErrors] = useState<Record<string, string>>({})
  const [busy, setBusy] = useState(false)

  async function save(e: React.FormEvent) {
    e.preventDefault()
    const errs: Record<string, string> = {}
    const changes: Record<string, number | null> = {}
    for (const k of expenseCategories) {
      const t = (values[k] ?? '').trim()
      const v = t === '' ? null : parseRupeesToPaise(t)
      if (t !== '' && (v == null || v <= 0 || v > maxEntryPaise)) errs[k] = 'Enter a valid amount'
      else if (v !== (limits[k] ?? null)) changes[k] = v
    }
    setErrors(errs)
    if (Object.keys(errs).length > 0) return
    if (Object.keys(changes).length === 0) {
      onClose()
      return
    }
    setBusy(true)
    const ok = await onSave(changes)
    setBusy(false)
    if (ok) onClose()
  }

  return (
    <form onSubmit={save} className="space-y-3">
      <div className="max-h-[50vh] space-y-2 overflow-y-auto pr-1">
        {expenseCategories.map((k) => (
          <div key={k} className="flex items-start gap-2">
            <label htmlFor={`budget-${k}`} className="min-w-0 flex-1 pt-2">
              <span className="block text-sm font-medium text-foreground">{categoryLabel(k)}</span>
              {(spent[k] ?? 0) > 0 && (
                <span className="block text-xs text-muted-foreground">
                  {rupees(spent[k])} in {periodLabel}
                </span>
              )}
            </label>
            <div className="w-[130px] shrink-0">
              <Input
                id={`budget-${k}`}
                inputMode="decimal"
                placeholder="No limit"
                value={values[k] ?? ''}
                aria-invalid={!!errors[k]}
                onChange={(e) => setValues((v) => ({ ...v, [k]: e.target.value }))}
              />
              {errors[k] && <p className="mt-1 text-xs text-destructive">{errors[k]}</p>}
            </div>
          </div>
        ))}
      </div>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={onClose} disabled={busy}>
          Cancel
        </Button>
        <Button type="submit" disabled={busy}>
          {busy ? 'Saving…' : 'Save budgets'}
        </Button>
      </DialogFooter>
    </form>
  )
}
