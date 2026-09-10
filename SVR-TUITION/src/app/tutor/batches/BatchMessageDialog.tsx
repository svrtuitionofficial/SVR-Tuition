'use client'

import { useState } from 'react'
import { DialogBase, DialogFooter, DialogSection } from '@/components/ui/DialogBase'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { MessageSquare, Send, Loader2 } from 'lucide-react'
import { toast } from 'sonner'

interface BatchMessageDialogProps {
  batchId: string
  batchName: string
}

export function BatchMessageDialog({ batchId, batchName }: BatchMessageDialogProps) {
  const [isOpen, setIsOpen] = useState(false)
  const [isSending, setIsSending] = useState(false)
  const [title, setTitle] = useState(`Announcement: ${batchName}`)
  const [body, setBody] = useState('')

  const handleSendMessage = async () => {
    if (!title.trim() || !body.trim()) {
      toast.error('Please enter both title and message')
      return
    }

    setIsSending(true)
    try {
      const response = await fetch(`/api/tutor/batches/${batchId}/message`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ title, body }),
      })

      const data = await response.json()

      if (response.ok) {
        toast.success(data.message || 'Message sent successfully!')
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
      <Button 
        variant="outline" 
        className="w-full justify-center gap-2"
        onClick={() => setIsOpen(true)}
      >
        <MessageSquare className="h-4 w-4" />
        Message Batch
      </Button>

      <DialogBase
        open={isOpen}
        onOpenChange={setIsOpen}
        title={`Message ${batchName}`}
        description="Broadcast a push notification to all students in this batch."
        size="md"
      >
        <DialogSection>
          <div className="grid gap-2">
            <Label htmlFor="title" className="text-sm font-medium">Subject / Title</Label>
            <Input
              id="title"
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              placeholder="e.g. Tomorrow's Class Update"
              className="rounded-xl"
            />
          </div>
          <div className="grid gap-2">
            <Label htmlFor="body" className="text-sm font-medium">Message Body</Label>
            <textarea
              id="body"
              className="flex min-h-[120px] w-full rounded-xl border border-border/60 bg-background px-3 py-2 text-sm ring-offset-background placeholder:text-muted-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50"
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
            className="rounded-xl bg-primary shadow-lg shadow-primary/20"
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
