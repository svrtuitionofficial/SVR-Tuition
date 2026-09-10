'use client'

import { useState } from 'react'
import { DialogBase, DialogFooter, DialogSection } from '@/components/ui/DialogBase'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Megaphone, Send, Loader2, ArrowRight } from 'lucide-react'
import { toast } from 'sonner'

interface Batch {
  id: string
  name: string
}

interface DashboardBatchMessageProps {
  batches: Batch[]
}

export function DashboardBatchMessage({ batches }: DashboardBatchMessageProps) {
  const [isOpen, setIsOpen] = useState(false)
  const [isSending, setIsSending] = useState(false)
  const [selectedBatchId, setSelectedBatchId] = useState<string>(batches[0]?.id || '')
  const [title, setTitle] = useState('')
  const [body, setBody] = useState('')

  // Update title when batch changes if it was empty or matched previous batch default
  const handleBatchChange = (id: string) => {
    setSelectedBatchId(id)
    const batchName = batches.find(b => b.id === id)?.name || ''
    if (!title || title.startsWith('Announcement:')) {
      setTitle(`Announcement: ${batchName}`)
    }
  }

  const handleOpen = () => {
    if (batches.length === 0) {
      toast.error('No active batches found')
      return
    }
    setIsOpen(true)
    const initialBatch = batches.find(b => b.id === selectedBatchId) || batches[0]
    if (initialBatch && (!title || title.startsWith('Announcement:'))) {
      setTitle(`Announcement: ${initialBatch.name}`)
    }
  }

  const handleSendMessage = async () => {
    if (!selectedBatchId) {
      toast.error('Please select a batch')
      return
    }
    if (!title.trim() || !body.trim()) {
      toast.error('Please enter both title and message')
      return
    }

    setIsSending(true)
    try {
      const response = await fetch(`/api/tutor/batches/${selectedBatchId}/message`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ title, body }),
      })

      const data = await response.json()

      if (response.ok) {
        toast.success(data.message || 'Message broadcasted successfully!')
        setIsOpen(false)
        setBody('')
      } else {
        toast.error(data.error || 'Failed to send message')
      }
    } catch (error) {
      console.error('Error sending message:', error)
      toast.error('An unexpected error occurred')
    } finally {
      setIsSending(false)
    }
  }

  return (
    <>
      <button
        onClick={handleOpen}
        className="group flex flex-col items-center rounded-2xl border border-slate-200/70 bg-white p-4 text-center transition-all duration-300 hover:-translate-y-0.5 hover:border-slate-300 hover:shadow-md dark:border-slate-700 dark:bg-slate-900 dark:hover:border-slate-600"
      >
        <div className="mx-auto mb-3 flex h-12 w-12 items-center justify-center rounded-xl bg-gradient-to-br from-pink-500 to-rose-600 transition-transform group-hover:scale-105 lg:h-14 lg:w-14 shadow-lg shadow-rose-500/20">
          <Megaphone className="h-6 w-6 text-white lg:h-7 lg:w-7" />
        </div>
        <span className="block text-sm font-medium text-slate-900 dark:text-slate-100 lg:text-base">Message Batch</span>
        <span className="text-xs text-slate-500 dark:text-slate-400">Batch broadcast</span>
        <ArrowRight className="mx-auto mt-2 h-4 w-4 text-slate-400 opacity-0 transition-opacity group-hover:opacity-100" />
      </button>

      <DialogBase
        open={isOpen}
        onOpenChange={setIsOpen}
        title="Broadcast to Batch"
        description="Select a batch and send a push notification to all enrolled students."
        size="md"
      >
        <DialogSection>
          <div className="grid gap-2">
            <Label htmlFor="batch" className="text-sm font-medium text-slate-700 dark:text-slate-300">Target Batch</Label>
            <select
              id="batch"
              value={selectedBatchId}
              onChange={(e) => handleBatchChange(e.target.value)}
              className="flex h-10 w-full rounded-xl border border-border/60 bg-background px-3 py-2 text-sm ring-offset-background focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50"
            >
              {batches.map((batch) => (
                <option key={batch.id} value={batch.id}>
                  {batch.name}
                </option>
              ))}
            </select>
          </div>
          
          <div className="grid gap-2">
            <Label htmlFor="title" className="text-sm font-medium text-slate-700 dark:text-slate-300">Subject / Title</Label>
            <Input
              id="title"
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              placeholder="e.g. Tomorrow's Class Update"
              className="rounded-xl border-slate-200 focus:border-rose-500 focus:ring-rose-500/20 dark:border-slate-800"
            />
          </div>

          <div className="grid gap-2">
            <Label htmlFor="body" className="text-sm font-medium text-slate-700 dark:text-slate-300">Message Body</Label>
            <textarea
              id="body"
              className="flex min-h-[120px] w-full rounded-xl border border-border/60 bg-background px-3 py-2 text-sm ring-offset-background placeholder:text-muted-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50 border-slate-200 focus:border-rose-500 focus:ring-rose-500/20 dark:border-slate-800"
              value={body}
              onChange={(e) => setBody(e.target.value)}
              placeholder="Type your message here..."
            />
          </div>
        </DialogSection>

        <DialogFooter>
          <Button
            variant="ghost"
            onClick={() => setIsOpen(false)}
            disabled={isSending}
            className="rounded-xl"
          >
            Cancel
          </Button>
          <Button
            onClick={handleSendMessage}
            disabled={isSending}
            className="rounded-xl bg-gradient-to-r from-pink-500 to-rose-600 text-white shadow-lg shadow-rose-500/25 hover:from-pink-600 hover:to-rose-700"
          >
            {isSending ? (
              <>
                <Loader2 className="mr-2 h-4 w-4 animate-spin" />
                Broadcasting...
              </>
            ) : (
              <>
                <Send className="mr-2 h-4 w-4" />
                Send Broadcast
              </>
            )}
          </Button>
        </DialogFooter>
      </DialogBase>
    </>
  )
}
