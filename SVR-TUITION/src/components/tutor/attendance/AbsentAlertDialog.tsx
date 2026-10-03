'use client'

import { useEffect, useState } from 'react'
import { BellRing, MessageCircle } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { DialogBase } from '@/components/ui/DialogBase'
import { absenceText, pushAbsenceAlert, rememberAlerted, type AbsentStudent } from '@/lib/attendance-alerts'
import { toWhatsAppNumber, whatsAppUrl } from '@/lib/whatsapp'

interface Props {
  open: boolean
  absentees: AbsentStudent[]
  alertKey: string
  date: string
  batchName: string
  onClose: () => void
}

/**
 * Absentee family alert sheet (Flutter `_AbsentAlertSheet`): WhatsApp per student or push to all; each alerted id is
 * remembered under `absent-alerts:<batch>:<date>` so a family is nudged once per day.
 */
export function AbsentAlertDialog({ open, absentees, alertKey, date, batchName, onClose }: Props) {
  const [list, setList] = useState(absentees)
  const [alerting, setAlerting] = useState(false)

  useEffect(() => {
    if (open) setList(absentees)
  }, [open, absentees])

  function markAlerted(ids: string[]) {
    rememberAlerted(alertKey, ids)
    const next = list.filter((s) => !ids.includes(s.id))
    if (!next.length) onClose()
    else setList(next)
  }

  function whatsappFamily(s: AbsentStudent) {
    const url = whatsAppUrl(s.phone, absenceText(s, date, batchName))
    if (!url) {
      toast.error('No parent phone number on this profile')
      return
    }
    window.open(url, '_blank', 'noopener,noreferrer')
    markAlerted([s.id])
  }

  async function pushAllFamilies() {
    const targets = list
    setAlerting(true)
    const sent: string[] = []
    let lastError = ''
    for (const s of targets) {
      try {
        await pushAbsenceAlert(s, date, batchName)
        sent.push(s.id)
      } catch (e) {
        lastError = e instanceof Error && e.message ? e.message : 'Request failed'
      }
    }
    setAlerting(false)
    if (sent.length) {
      toast.success(`Alert sent to ${sent.length} famil${sent.length === 1 ? 'y' : 'ies'}`)
      markAlerted(sent)
    }
    if (sent.length < targets.length) {
      const n = targets.length - sent.length
      toast.error(`Could not alert ${n} famil${n === 1 ? 'y' : 'ies'}`, { description: lastError })
    }
  }

  const count = list.length

  return (
    <DialogBase
      open={open}
      onOpenChange={(o) => {
        if (!o && !alerting) onClose()
      }}
      title={`Notify ${count} absentee famil${count === 1 ? 'y' : 'ies'}?`}
      description="Parents get an instant alert. Skip if the absence was already informed."
      size="md"
    >
      <div className="max-h-[45vh] space-y-2 overflow-y-auto pr-1">
        {list.map((s) => (
          <div key={s.id} className="flex items-center gap-3 rounded-xl border border-border p-3">
            <div className="min-w-0 flex-1">
              <p className="truncate text-sm font-medium">{s.full_name || s.email}</p>
              <p className="truncate text-xs text-muted-foreground">{s.phone || 'No parent phone on file'}</p>
            </div>
            {toWhatsAppNumber(s.phone) ? (
              <Button type="button" variant="outline" size="sm" disabled={alerting} onClick={() => whatsappFamily(s)}>
                <MessageCircle className="h-3.5 w-3.5 text-green-600" />
                WhatsApp
              </Button>
            ) : null}
          </div>
        ))}
      </div>
      <div className="mt-4 flex gap-3">
        <Button type="button" variant="outline" className="flex-1" onClick={onClose} disabled={alerting}>
          Skip
        </Button>
        <Button type="button" className="flex-1" onClick={pushAllFamilies} disabled={alerting || !count}>
          <BellRing className="h-4 w-4" />
          {alerting ? 'Sending...' : 'Push alert to all'}
        </Button>
      </div>
    </DialogBase>
  )
}
