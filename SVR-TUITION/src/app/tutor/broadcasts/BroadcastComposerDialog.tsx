'use client'

import { useEffect, useState } from 'react'
import { usePathname, useRouter } from 'next/navigation'
import { CheckCheck, CircleCheck, Loader2, Send, Sparkles } from 'lucide-react'
import { toast } from 'sonner'
import { DialogBase, DialogFooter, DialogSection } from '@/components/ui/DialogBase'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Textarea } from '@/components/ui/textarea'
import { SelectField } from '@/components/ui/select-field'
import { cn } from '@/lib/utils'

export interface BatchLite {
  id: string
  name: string
}

const TITLE_MAX = 100
const BODY_MAX = 1000

/** One tap fills title + body; the tutor edits before sending. */
const TEMPLATES: Array<{ label: string; title: string; body: string }> = [
  { label: 'Class cancelled today', title: 'Class cancelled today', body: "Today's class is cancelled. We will share the next class timing soon." },
  { label: 'Test tomorrow', title: 'Test tomorrow', body: "Reminder: there is a test in tomorrow's class. Please revise the recent chapters." },
  { label: 'Bring notebook', title: 'Bring your notebook', body: 'Please bring your notebook to the next class.' },
  { label: 'Fee reminder', title: 'Fee reminder', body: 'This is a gentle reminder to clear your pending tuition fee. Please ignore if already paid.' },
]

interface BroadcastComposerDialogProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  batches: BatchLite[]
  /** When set, the composer is locked to this batch (BatchMessageDialog on /tutor/batches). */
  fixedBatch?: BatchLite | null
  /** Called after a successful send (the history list refreshes). */
  onSent?: () => void
}

/**
 * Batch broadcast composer with batch picker, templates, confirm step and a "View read receipts" result
 * (port of the Flutter app's screens/tutor/components/batch_message_sheet.dart). Posts to the same
 * `/api/tutor/batches/[batchId]/message` route as `BatchMessageDialog`.
 */
export function BroadcastComposerDialog({ open, onOpenChange, batches, fixedBatch = null, onSent }: BroadcastComposerDialogProps) {
  const router = useRouter()
  const pathname = usePathname()
  const initial = fixedBatch ?? batches[0] ?? null
  const [selectedBatchId, setSelectedBatchId] = useState(initial?.id ?? '')
  const [title, setTitle] = useState(initial ? `Announcement: ${initial.name}` : '')
  const [body, setBody] = useState('')
  const [isSending, setIsSending] = useState(false)
  // The route's status line once sent; the form gives way to the result.
  const [sent, setSent] = useState<string | null>(null)

  useEffect(() => {
    if (!open) return
    const first = fixedBatch ?? batches[0] ?? null
    setSelectedBatchId(first?.id ?? '')
    setTitle(first ? `Announcement: ${first.name}` : '')
    setBody('')
    setIsSending(false)
    setSent(null)
  }, [open, fixedBatch, batches])

  const batchName = (id: string) => fixedBatch?.name ?? batches.find((b) => b.id === id)?.name ?? ''

  const handleBatchChange = (id: string) => {
    setSelectedBatchId(id)
    if (!title || title.startsWith('Announcement:')) setTitle(`Announcement: ${batchName(id)}`)
  }

  const close = () => onOpenChange(false)

  const viewReceipts = () => {
    // Opened from the Broadcasts page itself: closing the sheet already shows the receipts.
    const alreadyThere = pathname === '/tutor/broadcasts'
    close()
    if (!alreadyThere) router.push('/tutor/broadcasts')
  }

  const handleSend = async () => {
    if (!selectedBatchId) {
      toast.error('Please select a batch')
      return
    }
    if (!title.trim() || !body.trim()) {
      toast.error('Please enter both title and message')
      return
    }
    const name = batchName(selectedBatchId)
    if (!window.confirm(`Send to ${name}?\n\nEvery active student in ${name} gets "${title.trim()}" as a chat message and a push notification.`)) return
    setIsSending(true)
    try {
      const res = await fetch(`/api/tutor/batches/${selectedBatchId}/message`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ title, body }),
      })
      const data = await res.json().catch(() => ({}))
      if (!res.ok) {
        toast.error(typeof data?.error === 'string' && data.error ? data.error : 'Failed to send message')
        return
      }
      // The route answers 200 with `success:false` ("No active students to message"): not a send.
      if (data?.success === false) {
        toast.error(typeof data?.message === 'string' ? data.message : 'Message was not sent')
        return
      }
      setSent(typeof data?.message === 'string' ? data.message : 'Message broadcasted successfully!')
      onSent?.()
    } catch {
      toast.error('An unexpected error occurred')
    } finally {
      setIsSending(false)
    }
  }

  const counter = (len: number, max: number) => <p className={cn('text-right text-xs tabular-nums text-muted-foreground', len >= max * 0.9 && 'text-amber-600')}>{`${len} / ${max}`}</p>

  return (
    <DialogBase
      open={open}
      onOpenChange={(v) => (!v && isSending ? undefined : onOpenChange(v))}
      title={fixedBatch ? `Message ${fixedBatch.name}` : 'Broadcast to Batch'}
      description={fixedBatch ? 'Broadcast a push notification to all students in this batch.' : 'Select a batch and send a push notification to all enrolled students.'}
      size="md"
    >
      {sent ? (
        <div className="space-y-4 text-center">
          <CircleCheck className="mx-auto h-10 w-10 text-emerald-600" />
          <p className="text-lg font-semibold text-foreground">Sent to {batchName(selectedBatchId)}</p>
          <p className="text-sm text-muted-foreground">{sent}</p>
          <div className="flex gap-3">
            <Button type="button" variant="outline" className="flex-1 rounded-xl" onClick={close}>
              Done
            </Button>
            <Button type="button" className="flex-[2] rounded-xl" onClick={viewReceipts}>
              <CheckCheck className="h-4 w-4" /> View read receipts
            </Button>
          </div>
        </div>
      ) : (
        <>
          <DialogSection>
            {!fixedBatch && (
              <div className="grid gap-2">
                <Label htmlFor="broadcast-batch">Target Batch</Label>
                <SelectField id="broadcast-batch" value={selectedBatchId} onChange={(e) => handleBatchChange(e.target.value)}>
                  {batches.map((b) => (
                    <option key={b.id} value={b.id}>
                      {b.name}
                    </option>
                  ))}
                </SelectField>
              </div>
            )}
            <div className="-mx-1 flex gap-2 overflow-x-auto px-1 pb-1">
              {TEMPLATES.map((t) => {
                const selected = title === t.title && body === t.body
                return (
                  <button
                    key={t.label}
                    type="button"
                    onClick={() => {
                      setTitle(t.title)
                      setBody(t.body)
                    }}
                    className={cn(
                      'inline-flex shrink-0 items-center gap-1 rounded-full border px-3 py-1 text-xs font-medium transition',
                      selected ? 'border-primary bg-primary/10 text-primary' : 'border-border/60 text-muted-foreground hover:text-foreground'
                    )}
                  >
                    <Sparkles className="h-3 w-3" /> {t.label}
                  </button>
                )
              })}
            </div>
            <div className="grid gap-1">
              <Label htmlFor="broadcast-title">Subject / Title</Label>
              <Input id="broadcast-title" value={title} maxLength={TITLE_MAX} onChange={(e) => setTitle(e.target.value)} placeholder="e.g. Tomorrow's Class Update" className="rounded-xl" />
              {counter(title.length, TITLE_MAX)}
            </div>
            <div className="grid gap-1">
              <Label htmlFor="broadcast-body">Message Body</Label>
              <Textarea id="broadcast-body" value={body} maxLength={BODY_MAX} onChange={(e) => setBody(e.target.value)} placeholder="Type your announcement here..." className="min-h-[120px] rounded-xl" />
              {counter(body.length, BODY_MAX)}
            </div>
          </DialogSection>
          <DialogFooter>
            <Button type="button" variant="outline" className="rounded-xl" onClick={close} disabled={isSending}>
              Cancel
            </Button>
            <Button type="button" className="rounded-xl bg-pink-600 text-white hover:bg-pink-600/90" onClick={handleSend} disabled={isSending}>
              {isSending ? <Loader2 className="h-4 w-4 animate-spin" /> : <Send className="h-4 w-4" />}
              {isSending ? 'Broadcasting...' : fixedBatch ? 'Send Message' : 'Send Broadcast'}
            </Button>
          </DialogFooter>
        </>
      )}
    </DialogBase>
  )
}
