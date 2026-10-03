'use client'

import { useState } from 'react'
import { BellRing, Mail, SendHorizontal } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Switch } from '@/components/ui/switch'
import { nextReminderRuns, rupees, type AgeBucket } from '@/lib/finance-math'
import { DUNNING_STAGES, dunningSummary, reminderSummary, type Dunning } from '@/lib/payments-admin'
import { errorMessage } from '@/lib/payments-common'
import { cn } from '@/lib/utils'
import type { ConfirmOptions } from '@/components/payments/ConfirmDialog'

export type ConfirmFn = (message: string, options?: ConfirmOptions) => Promise<boolean>

/** Confirm, then POST /api/admin/payments/reminders. Returns the summary shown (null when cancelled / failed). */
export async function sendReminderEmails(confirm: ConfirmFn): Promise<string | null> {
  if (
    !(await confirm('Email a fee reminder now to every student (and linked parent) with an unpaid fee this month, even if they were already reminded?', {
      title: 'Send reminder emails',
      confirmLabel: 'Send now',
    }))
  ) {
    return null
  }
  try {
    const response = await fetch('/api/admin/payments/reminders', { method: 'POST' })
    const r = (await response.json().catch(() => ({}))) as Record<string, unknown>
    if (!response.ok) throw new Error(typeof r.error === 'string' && r.error ? r.error : 'Failed to send payment reminders')
    const s = reminderSummary(r)
    if (s.ok) toast.success('Reminder emails', { description: s.text })
    else toast.error(s.text)
    return s.text
  } catch (err) {
    toast.error(errorMessage(err, 'Failed to send payment reminders'))
    return null
  }
}

/** "Sat 3 Oct, 9:00 am" from a Date whose UTC fields hold the IST wall-clock time (see nextReminderRuns). */
function when(ist: Date): string {
  const wd = ist.toLocaleDateString('en-GB', { weekday: 'short', timeZone: 'UTC' })
  const dm = `${ist.getUTCDate()} ${ist.toLocaleDateString('en-GB', { month: 'short', timeZone: 'UTC' })}`
  const h = ist.getUTCHours()
  const h12 = h % 12 === 0 ? 12 : h % 12
  return `${wd} ${dm}, ${h12}:${String(ist.getUTCMinutes()).padStart(2, '0')} ${h < 12 ? 'am' : 'pm'}`
}

interface Props {
  dun: Dunning | null
  dunError: boolean
  onSave: (patch: Partial<Dunning>) => Promise<void>
  /** Overdue ageing from the payments the page already holds; null hides the preview. */
  ageing: AgeBucket[] | null
  nameOf: (studentId: string) => string
  /** Opens the transactions list filtered to one ageing bucket. */
  onOpenBucket: (bucket: number) => void
  confirm: ConfirmFn
}

/** "Automatic Fee Reminders": schedule, stage toggles, run-now actions and who is overdue right now. */
export function DunningCard({ dun: d, dunError, onSave, ageing, nameOf, onOpenBucket, confirm }: Props) {
  const [running, setRunning] = useState<'dunning' | 'emails' | null>(null)
  const [result, setResult] = useState<{ title: string; text: string } | null>(null)
  const [openBucket, setOpenBucket] = useState<number | null>(null)
  const next = nextReminderRuns(new Date(), d?.lastRunDate)

  async function runDunning() {
    if (!(await confirm('Send fee reminders now to every student whose fee is due within 3 days or overdue? Linked parents are included.', { title: 'Run dunning now', confirmLabel: 'Send now' }))) return
    setRunning('dunning')
    try {
      const response = await fetch('/api/admin/engagement', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ job: 'dunning' }) })
      const r = (await response.json().catch(() => ({}))) as Record<string, unknown>
      if (!response.ok || r.success === false) throw new Error(typeof r.error === 'string' && r.error ? r.error : 'Failed to send fee reminders')
      const text = dunningSummary(r)
      setResult({ title: 'Dunning run', text })
      toast.success('Fee reminders sent', { description: text.split('\n')[0] })
    } catch (err) {
      toast.error(errorMessage(err, 'Failed to send fee reminders'))
    } finally {
      setRunning(null)
    }
  }

  async function runEmails() {
    setRunning('emails')
    const text = await sendReminderEmails(confirm)
    setRunning(null)
    if (text) setResult({ title: 'Reminder emails', text })
  }

  const scheduleLine = (icon: React.ReactNode, title: string, detail: string, nextText: string) => (
    <div className="flex items-start gap-2">
      <span className="mt-0.5 text-muted-foreground">{icon}</span>
      <div className="min-w-0">
        <p className="text-sm font-bold">{title}</p>
        <p className="text-xs text-muted-foreground">{detail}</p>
        <p className="text-xs tabular-nums text-primary">{nextText}</p>
      </div>
    </div>
  )

  const shown = openBucket !== null && ageing ? ageing[openBucket] : null

  return (
    <div className="space-y-2 rounded-2xl border border-border bg-card p-4 text-card-foreground">
      <div className="flex items-start justify-between gap-3">
        <div>
          <h2 className="font-bold">Automatic Fee Reminders</h2>
          <p className="text-xs text-muted-foreground">Push + in-app alert with a 1-tap UPI pay link</p>
        </div>
        <Switch checked={d?.enabled ?? false} disabled={!d} onCheckedChange={(v) => onSave({ enabled: v })} aria-label="Automatic fee reminders" />
      </div>

      {scheduleLine(
        <BellRing className="h-4 w-4" aria-hidden="true" />,
        'Fee dunning · daily 9:00 am IST',
        'Push + in-app alert to students and linked parents at each enabled stage below',
        d?.enabled === false ? 'Paused — turn on to resume' : `Next: ${when(next.dunning)}`
      )}
      {scheduleLine(
        <Mail className="h-4 w-4" aria-hidden="true" />,
        'Reminder emails · 10th–12th, 8:30 am IST',
        'Monthly email for unpaid fees; the 11th and 12th only resume what the 10th could not send',
        `Next: ${when(next.emails)}`
      )}

      {DUNNING_STAGES.map((st) => (
        <div key={st.key} className="flex items-center gap-2">
          <span className={cn('flex-1 text-xs', d?.enabled ? 'text-foreground' : 'text-muted-foreground')}>{st.label}</span>
          <Switch checked={d?.[st.key] ?? false} disabled={d?.enabled !== true} onCheckedChange={(v) => onSave({ [st.key]: v })} aria-label={st.label} />
        </div>
      ))}

      {dunError && !d && <p className="text-sm text-destructive">Could not load reminder settings.</p>}
      <p className="text-sm text-muted-foreground">{d?.lastRunDate ? `Last automatic dunning run: ${d.lastRunDate}` : 'Automatic dunning has not run yet'}</p>

      <div className="flex flex-wrap gap-2">
        <Button type="button" size="sm" variant="outline" onClick={runDunning} disabled={running !== null}>
          <BellRing className="h-3.5 w-3.5" /> {running === 'dunning' ? 'Sending...' : 'Run dunning now'}
        </Button>
        <Button type="button" size="sm" variant="outline" onClick={runEmails} disabled={running !== null}>
          <SendHorizontal className="h-3.5 w-3.5" /> {running === 'emails' ? 'Sending...' : 'Send reminders now'}
        </Button>
      </div>

      {result && (
        <div className="rounded-xl border border-border bg-muted p-4">
          <p className="text-sm font-bold">{result.title}</p>
          <p className="whitespace-pre-wrap text-xs tabular-nums">{result.text}</p>
        </div>
      )}

      {ageing && (
        <div className="space-y-2 pt-1">
          <p className="text-sm font-bold">Overdue right now</p>
          {ageing.every((b) => b.count === 0) ? (
            <p className="text-sm text-muted-foreground">No pending fee is past its due date.</p>
          ) : (
            <>
              <div className="grid grid-cols-3 gap-2">
                {ageing.map((b, i) => (
                  <button
                    key={b.label}
                    type="button"
                    onClick={() => setOpenBucket(openBucket === i ? null : i)}
                    aria-pressed={openBucket === i}
                    className={cn(
                      'rounded-xl border p-2 text-left transition',
                      openBucket === i ? 'border-primary bg-primary/10' : 'border-border bg-background',
                      i === 2 && b.count > 0 ? 'text-red-600' : i === 1 && b.count > 0 ? 'text-amber-600' : ''
                    )}
                  >
                    <p className="text-[11px] text-muted-foreground">{b.label}</p>
                    <p className="text-sm font-bold tabular-nums">{rupees(b.amount)}</p>
                    <p className="text-[11px] tabular-nums text-muted-foreground">{b.count} payment{b.count === 1 ? '' : 's'}</p>
                  </button>
                ))}
              </div>
              {shown && (
                <div className="space-y-1">
                  {shown.students.slice(0, 8).map((s) => (
                    <div key={s.studentId} className="flex min-h-9 items-center gap-2 text-sm">
                      <span className="flex-1 truncate">{nameOf(s.studentId)}</span>
                      <span className="text-xs tabular-nums text-muted-foreground">{s.maxDays}d</span>
                      <span className="font-bold tabular-nums">{rupees(s.amount)}</span>
                    </div>
                  ))}
                  {shown.students.length === 0 && <p className="text-sm text-muted-foreground">Nobody in this bucket.</p>}
                  {shown.count > 0 && (
                    <Button type="button" size="sm" variant="ghost" onClick={() => onOpenBucket(openBucket as number)}>
                      {shown.students.length > 8 ? `View all ${shown.students.length} in transactions` : 'View in transactions'}
                    </Button>
                  )}
                </div>
              )}
            </>
          )}
        </div>
      )}
    </div>
  )
}
