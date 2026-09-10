import React, { useEffect, useState } from 'react'
import { View } from 'react-native'
import { CheckCircle2, Lock, ShieldCheck } from 'lucide-react-native'
import { palette, radius, spacing, useTheme } from '../../theme'
import { Button, Card, Input, Screen, Text } from '../../components/ui'
import { AuthFooter, Banner, IconTile, TextLink } from '../../components/auth/AuthBits'
import { useAuth } from '../../auth/AuthProvider'
import type { AuthScreenProps } from '../../navigation/types'

/** Reached after the recovery deep link has put a session in place. */
export default function ResetPasswordScreen({ navigation }: AuthScreenProps<'ResetPassword'>) {
  const { colors, isDark } = useTheme()
  const { updatePassword } = useAuth()
  const [password, setPassword] = useState('')
  const [confirm, setConfirm] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [success, setSuccess] = useState(false)

  const toLogin = () => navigation.navigate('Login', { message: 'password_updated' })

  useEffect(() => {
    if (!success) return
    const t = setTimeout(toLogin, 2500)
    return () => clearTimeout(t)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [success])

  const submit = async () => {
    setError(null)
    if (password.length < 8) { setError('Password must be at least 8 characters long.'); return }
    if (password !== confirm) { setError('Passwords do not match. Please re-enter.'); return }
    setLoading(true)
    const r = await updatePassword(password)
    setLoading(false)
    if (r.error) { setError(r.error || 'Failed to update password. Your reset session may have expired. Please request a new link.'); return }
    setSuccess(true)
  }

  return (
    <Screen contentStyle={{ gap: spacing.lg }}>
      <Card style={{ gap: spacing.md }}>
        <View style={{ alignItems: 'center', gap: spacing.sm, marginBottom: spacing.sm }}>
          <IconTile color={success ? colors.success : colors.primary} size={56}>
            {success ? <ShieldCheck size={26} color={colors.success} /> : <Lock size={26} color={colors.primary} />}
          </IconTile>
          <Text variant="title" style={{ textAlign: 'center' }}>{success ? 'Password Updated!' : 'Set New Password'}</Text>
          <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>
            {success ? 'Your password has been reset successfully. Redirecting you to login...' : 'Please enter and confirm your new secure account password.'}
          </Text>
        </View>

        {error ? <Banner kind="error" message={error} /> : null}

        {success ? (
          <>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.sm, borderWidth: 1, borderRadius: radius.lg, padding: spacing.md, borderColor: colors.success, backgroundColor: isDark ? 'rgba(52,211,153,0.12)' : palette.emerald[50] }}>
              <CheckCircle2 size={18} color={colors.success} />
              <Text variant="caption" tone="success" style={{ flex: 1 }}>Your account security credentials are updated.</Text>
            </View>
            <Button title="Sign in with new password" fullWidth onPress={toLogin} />
          </>
        ) : (
          <>
            <Input label="New Password" value={password} onChangeText={setPassword} secureTextEntry autoComplete="new-password" textContentType="newPassword" hint="Minimum 8 characters" editable={!loading} required />
            <Input label="Confirm New Password" value={confirm} onChangeText={setConfirm} secureTextEntry autoComplete="new-password" textContentType="newPassword" returnKeyType="go" onSubmitEditing={submit} editable={!loading} required />
            <Button title={loading ? 'Updating Password...' : 'Save New Password'} fullWidth loading={loading} disabled={!password || !confirm} onPress={submit} />
          </>
        )}

        <View style={{ alignItems: 'center' }}>
          <TextLink tone="primary" onPress={() => navigation.navigate('Login')}>Back to Sign in</TextLink>
        </View>
      </Card>
      <AuthFooter links={false} />
    </Screen>
  )
}
