'use client'

import { useState } from 'react'
import { useRouter } from 'next/navigation'
import { Trash2, AlertTriangle, X } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'

interface DeleteAccountModalProps {
  isOpen: boolean
  onClose: () => void
  userEmail: string
}

export function DeleteAccountModal({ isOpen, onClose, userEmail }: DeleteAccountModalProps) {
  const router = useRouter()
  const [confirmText, setConfirmText] = useState('')
  const [reason, setReason] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)

  if (!isOpen) return null

  const isConfirmed = confirmText.trim().toLowerCase() === 'delete my account'

  const handleDelete = async () => {
    if (!isConfirmed) return

    setLoading(true)
    setError(null)

    try {
      const res = await fetch('/api/account/delete', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email: userEmail, reason }),
      })

      const data = await res.json()

      if (!res.ok) {
        throw new Error(data.error || 'Failed to delete account')
      }

      onClose()
      router.push('/login?message=account_deleted')
      router.refresh()
    } catch (err: any) {
      setError(err?.message || 'Failed to delete account. Please try again.')
    } finally {
      setLoading(false)
    }
  }

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 backdrop-blur-xs p-4">
      <div className="w-full max-w-md rounded-2xl border border-destructive/30 bg-card p-6 shadow-xl space-y-5 animate-in fade-in zoom-in-95">
        <div className="flex items-center justify-between">
          <div className="flex items-center gap-2 text-destructive font-bold text-lg">
            <Trash2 className="h-5 w-5" />
            Delete Account
          </div>
          <button
            onClick={onClose}
            className="rounded-lg p-1 text-muted-foreground hover:bg-muted transition-colors"
            disabled={loading}
          >
            <X className="h-5 w-5" />
          </button>
        </div>

        <div className="rounded-xl border border-destructive/20 bg-destructive/10 p-3.5 text-xs text-destructive space-y-1.5">
          <div className="flex items-center gap-1.5 font-semibold">
            <AlertTriangle className="h-4 w-4 shrink-0" />
            Warning: This action is permanent
          </div>
          <p className="leading-relaxed">
            All your academic progress, homework submissions, marks, attendance records, and personal data linked to{' '}
            <strong>{userEmail}</strong> will be permanently erased.
          </p>
        </div>

        {error && (
          <p className="text-xs text-destructive font-medium bg-destructive/10 p-2.5 rounded-lg border border-destructive/20">
            {error}
          </p>
        )}

        <div className="space-y-4">
          <div className="space-y-1.5">
            <Label htmlFor="reason" className="text-xs font-medium">
              Reason for leaving (Optional)
            </Label>
            <Input
              id="reason"
              placeholder="e.g. Completed course, no longer enrolled"
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              className="text-xs rounded-xl"
              disabled={loading}
            />
          </div>

          <div className="space-y-1.5">
            <Label htmlFor="confirm" className="text-xs font-semibold text-foreground">
              Type <span className="text-destructive font-mono font-bold">&quot;delete my account&quot;</span> to confirm:
            </Label>
            <Input
              id="confirm"
              placeholder="delete my account"
              value={confirmText}
              onChange={(e) => setConfirmText(e.target.value)}
              className="text-xs font-mono rounded-xl"
              disabled={loading}
            />
          </div>
        </div>

        <div className="flex gap-2.5 pt-2">
          <Button
            type="button"
            variant="outline"
            onClick={onClose}
            disabled={loading}
            className="flex-1 rounded-xl"
          >
            Cancel
          </Button>
          <Button
            type="button"
            variant="destructive"
            onClick={handleDelete}
            disabled={!isConfirmed || loading}
            className="flex-1 rounded-xl font-semibold"
          >
            {loading ? 'Deleting...' : 'Delete Permanently'}
          </Button>
        </div>
      </div>
    </div>
  )
}
