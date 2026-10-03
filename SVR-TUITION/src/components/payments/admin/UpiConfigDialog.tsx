'use client'

import { useEffect, useMemo, useState } from 'react'
import { QRCodeSVG } from 'qrcode.react'
import { Plus, Trash2 } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { FormFieldWrapper } from '@/components/ui/FormFieldWrapper'
import { Input } from '@/components/ui/input'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { createClient } from '@/lib/supabase/client'
import { errorMessage } from '@/lib/payments-common'
import { UPI_CONFIG_SETTING_KEY, generateUPILinkFor, type UpiAccount } from '@/lib/upi-accounts'
import { cn } from '@/lib/utils'

interface Props {
  open: boolean
  onOpenChange: (open: boolean) => void
  accounts: UpiAccount[]
  onSaved: (accounts: UpiAccount[]) => void
}

/** "UPI & Dual QR Setup" sheet: Primary + up to two backup UPI accounts, each with a live QR preview. */
export function UpiConfigDialog({ open, onOpenChange, accounts: initial, onSaved }: Props) {
  const supabase = useMemo(() => createClient(), [])
  const [accounts, setAccounts] = useState<UpiAccount[]>(initial)
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    if (open) setAccounts(initial)
  }, [open, initial])

  async function save() {
    for (let i = 0; i < accounts.length; i++) {
      const a = accounts[i]
      if (!a.upiId.trim() || !a.upiId.includes('@')) {
        toast.error(`Account #${i + 1}: Valid UPI ID (e.g. name@bank) is required`)
        return
      }
      if (!a.phone.trim() || a.phone.trim().length < 10) {
        toast.error(`Account #${i + 1}: Valid 10-digit phone number is required`)
        return
      }
    }
    setSaving(true)
    try {
      const { error } = await supabase
        .from('chat_settings')
        .upsert({ setting_key: UPI_CONFIG_SETTING_KEY, setting_value: { accounts }, updated_at: new Date().toISOString() }, { onConflict: 'setting_key' })
      if (error) throw new Error(error.message)
      toast.success('UPI & QR settings updated! Students will now see these options.')
      onSaved(accounts)
      onOpenChange(false)
    } catch (err) {
      toast.error(errorMessage(err, 'Failed to save UPI config'))
    } finally {
      setSaving(false)
    }
  }

  function add() {
    if (accounts.length >= 3) {
      toast.error('Maximum 3 UPI accounts supported')
      return
    }
    const newIdx = accounts.length + 1
    setAccounts([...accounts, { id: `backup_${Date.now()}`, label: `Backup UPI #${newIdx}`, upiId: '', phone: '9344628724', merchantName: 'SVR Tuition', isDefault: false }])
  }

  function remove(index: number) {
    if (accounts.length <= 1) {
      toast.error('At least 1 UPI account is required')
      return
    }
    setAccounts(accounts.filter((_, i) => i !== index))
  }

  function update(index: number, patch: Partial<UpiAccount>) {
    setAccounts(accounts.map((a, i) => (i === index ? { ...a, ...patch } : a)))
  }

  return (
    <DialogBase
      open={open}
      onOpenChange={(o) => {
        if (!saving) onOpenChange(o)
      }}
      title="UPI & Dual QR Setup"
      description="Manage Primary & Backup UPI accounts. If bank servers are busy or a scanner fails, students can switch to the backup QR."
      size="lg"
    >
      <div className="space-y-4">
        {accounts.map((acc, idx) => {
          const validUpi = acc.upiId.length > 0 && acc.upiId.includes('@')
          return (
            <div key={acc.id || idx} className={cn('space-y-3 rounded-2xl border bg-card p-4', idx === 0 ? 'border-blue-500' : 'border-border')}>
              <div className="flex items-center justify-between gap-2">
                <div className="flex min-w-0 items-center gap-2">
                  <StatusBadge status={idx === 0 ? 'Primary QR #1' : `Backup QR #${idx + 1}`} variant={idx === 0 ? 'info' : 'warning'} />
                  <span className="truncate font-bold">{acc.label || `Account ${idx + 1}`}</span>
                </div>
                {accounts.length > 1 && (
                  <Button type="button" variant="ghost" size="icon-sm" onClick={() => remove(idx)} aria-label="Remove UPI account">
                    <Trash2 className="h-[15px] w-[15px] text-destructive" />
                  </Button>
                )}
              </div>
              <FormFieldWrapper label="Account Label" required>
                <Input value={acc.label} placeholder="e.g. Primary Account (PhonePe / YBL)" onChange={(e) => update(idx, { label: e.target.value })} />
              </FormFieldWrapper>
              <FormFieldWrapper label="UPI ID (VPA)" required>
                <Input value={acc.upiId} placeholder="e.g. 9344628724@ybl" onChange={(e) => update(idx, { upiId: e.target.value })} />
              </FormFieldWrapper>
              <div className="grid grid-cols-2 gap-2">
                <FormFieldWrapper label="Phone Number" required>
                  <Input value={acc.phone} type="tel" placeholder="10-digit phone" onChange={(e) => update(idx, { phone: e.target.value })} />
                </FormFieldWrapper>
                <FormFieldWrapper label="Payee Name">
                  <Input value={acc.merchantName} placeholder="SVR Tuition" onChange={(e) => update(idx, { merchantName: e.target.value })} />
                </FormFieldWrapper>
              </div>
              {validUpi ? (
                <div className="flex flex-col items-center gap-1.5 rounded-xl bg-black/[0.03] p-2 dark:bg-white/[0.04]">
                  <p className="text-center text-[11px] font-semibold uppercase text-muted-foreground">Live QR preview for {acc.label}:</p>
                  <div className="rounded-xl border border-black/10 bg-white p-2">
                    <QRCodeSVG
                      value={generateUPILinkFor({ amount: 1500, studentId: 'preview', studentName: 'Student', description: 'Tuition Fee' }, acc)}
                      size={110}
                      fgColor="#0f172a"
                      bgColor="#ffffff"
                    />
                  </div>
                  <p className="text-center text-[11px] text-muted-foreground">
                    Scans directly to: {acc.upiId} ({acc.merchantName})
                  </p>
                </div>
              ) : (
                <p className="text-xs italic text-muted-foreground">Enter a valid UPI ID (e.g. 9344628724@ybl) to preview its QR code</p>
              )}
            </div>
          )
        })}
        {accounts.length < 3 && (
          <Button type="button" variant="outline" className="w-full" onClick={add}>
            <Plus className="h-[15px] w-[15px]" /> + Add Another UPI ID & QR
          </Button>
        )}
      </div>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={saving}>
          Cancel
        </Button>
        <Button type="button" onClick={save} disabled={saving}>
          {saving ? 'Saving...' : 'Save Settings'}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}
