import React, { useState } from 'react'
import { View } from 'react-native'
import { AlertTriangle } from 'lucide-react-native'
import { spacing, useTheme } from '../../theme'
import { Input, Sheet, Button, Text, useToast } from '../ui'
import { useAuth } from '../../auth/AuthProvider'
import { Banner } from './AuthBits'

type Props = { visible: boolean; onClose: () => void; onDeleted?: () => void }

/** Port of web DeleteAccountModal. Confirmation = the user types their own email. */
export function DeleteAccountDialog({ visible, onClose, onDeleted }: Props) {
  const { colors } = useTheme()
  const toast = useToast()
  const { session, deleteAccount } = useAuth()
  const userEmail = session?.user.email ?? ''
  const [confirmText, setConfirmText] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const isConfirmed = userEmail.length > 0 && confirmText.trim().toLowerCase() === userEmail.toLowerCase()

  const close = () => { if (loading) return; setConfirmText(''); setError(null); onClose() }

  const handleDelete = async () => {
    if (!isConfirmed) return
    setLoading(true)
    setError(null)
    const r = await deleteAccount()
    setLoading(false)
    if (r.error) { setError(r.error || 'Failed to delete account. Please try again.'); return }
    toast.success('Account deleted', r.success)
    setConfirmText('')
    onClose()
    onDeleted?.()
  }

  return (
    <Sheet visible={visible} onClose={close} title="Delete Account" footer={(
      <>
        <Button title="Cancel" variant="outline" onPress={close} disabled={loading} style={{ flex: 1 }} />
        <Button title={loading ? 'Deleting...' : 'Delete Permanently'} variant="destructive" onPress={handleDelete} disabled={!isConfirmed} loading={loading} style={{ flex: 1 }} />
      </>
    )}>
      <View style={{ borderWidth: 1, borderColor: colors.destructive + '55', backgroundColor: colors.destructive + '1a', borderRadius: 14, padding: spacing.md, gap: 6 }}>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
          <AlertTriangle size={16} color={colors.destructive} />
          <Text variant="label" tone="destructive">Warning: This action is permanent</Text>
        </View>
        <Text variant="caption" tone="destructive">
          All your academic progress, homework submissions, marks, attendance records, and personal data linked to <Text variant="label" tone="destructive">{userEmail}</Text> will be permanently erased.
        </Text>
      </View>
      {error ? <Banner kind="error" message={error} /> : null}
      <Input
        label={`Type your email (${userEmail}) to confirm:`}
        placeholder={userEmail}
        value={confirmText}
        onChangeText={setConfirmText}
        autoCapitalize="none"
        autoCorrect={false}
        keyboardType="email-address"
        editable={!loading}
      />
    </Sheet>
  )
}
