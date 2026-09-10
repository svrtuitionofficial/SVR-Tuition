import React, { useEffect, useState } from 'react'
import { View } from 'react-native'
import { Send } from 'lucide-react-native'
import { Button, Input, Select, Sheet, useToast } from '../../../components/ui'
import { palette, spacing } from '../../../theme'
import { api, ApiError } from '../../../lib/api'

type BatchLite = { id: string; name: string }

type Props = {
  visible: boolean
  onClose: () => void
  batches: BatchLite[]
  /** When set, the sheet is locked to this batch (BatchMessageDialog on /tutor/batches). */
  fixedBatch?: BatchLite | null
}

/** Ports DashboardBatchMessage (batch picker) and BatchMessageDialog (fixed batch). */
export function BatchMessageSheet({ visible, onClose, batches, fixedBatch }: Props) {
  const toast = useToast()
  const [selectedBatchId, setSelectedBatchId] = useState<string>(fixedBatch?.id || batches[0]?.id || '')
  const [title, setTitle] = useState('')
  const [body, setBody] = useState('')
  const [isSending, setIsSending] = useState(false)

  useEffect(() => {
    if (!visible) return
    const initial = fixedBatch || batches.find((b) => b.id === selectedBatchId) || batches[0]
    if (initial) {
      setSelectedBatchId(initial.id)
      if (!title || title.startsWith('Announcement:')) setTitle(`Announcement: ${initial.name}`)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [visible, fixedBatch, batches])

  const handleBatchChange = (id: string) => {
    setSelectedBatchId(id)
    const batchName = batches.find((b) => b.id === id)?.name || ''
    if (!title || title.startsWith('Announcement:')) setTitle(`Announcement: ${batchName}`)
  }

  const handleSend = async () => {
    if (!selectedBatchId) { toast.error('Please select a batch'); return }
    if (!title.trim() || !body.trim()) { toast.error('Please enter both title and message'); return }
    setIsSending(true)
    try {
      const data = await api<{ message?: string }>(`/api/tutor/batches/${selectedBatchId}/message`, { method: 'POST', body: { title, body } })
      toast.success(data?.message || 'Message broadcasted successfully!')
      onClose()
      setBody('')
    } catch (e) {
      if (e instanceof ApiError) toast.error(((e.body as any)?.error as string) || e.message || 'Failed to send message')
      else toast.error('An unexpected error occurred')
    } finally {
      setIsSending(false)
    }
  }

  return (
    <Sheet
      visible={visible}
      onClose={onClose}
      title={fixedBatch ? `Message ${fixedBatch.name}` : 'Broadcast to Batch'}
      subtitle={fixedBatch ? 'Broadcast a push notification to all students in this batch.' : 'Select a batch and send a push notification to all enrolled students.'}
      footer={
        <>
          <Button title="Cancel" variant="outline" onPress={onClose} disabled={isSending} style={{ flex: 1 }} />
          <Button title={isSending ? 'Broadcasting...' : fixedBatch ? 'Send Message' : 'Send Broadcast'} onPress={handleSend} loading={isSending} icon={<Send size={16} color={palette.white} />} style={{ flex: 1.4, backgroundColor: palette.pink[600] }} />
        </>
      }
    >
      <View style={{ gap: spacing.md }}>
        {!fixedBatch ? <Select label="Target Batch" value={selectedBatchId} options={batches.map((b) => ({ value: b.id, label: b.name }))} onChange={handleBatchChange} /> : null}
        <Input label="Subject / Title" placeholder="e.g. Tomorrow's Class Update" value={title} onChangeText={setTitle} />
        <Input label="Message Body" placeholder="Type your announcement here..." value={body} onChangeText={setBody} multiline />
      </View>
    </Sheet>
  )
}
