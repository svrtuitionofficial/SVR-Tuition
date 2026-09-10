import React, { useEffect, useState } from 'react'
import { View } from 'react-native'
import { KeyRound, Mail, RefreshCw, Send } from 'lucide-react-native'
import { palette, radius, spacing, useTheme } from '../../theme'
import { Button, Card, Input, Screen, Text } from '../../components/ui'
import { AuthFooter, Banner, IconTile, TextLink } from '../../components/auth/AuthBits'
import { useAuth } from '../../auth/AuthProvider'
import type { AuthScreenProps } from '../../navigation/types'

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

export default function ForgotPasswordScreen({ navigation }: AuthScreenProps<'ForgotPassword'>) {
  const { colors, isDark } = useTheme()
  const { forgotPassword } = useAuth()
  const [email, setEmail] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [submitted, setSubmitted] = useState(false)
  const [cooldown, setCooldown] = useState(0)

  useEffect(() => {
    if (cooldown <= 0) return
    const t = setTimeout(() => setCooldown((c) => c - 1), 1000)
    return () => clearTimeout(t)
  }, [cooldown])

  const submit = async () => {
    const value = email.trim()
    if (!value) { setError('Please enter your email address.'); return }
    if (!EMAIL_RE.test(value)) { setError('Please enter a valid email address (e.g. name@example.com).'); return }
    setLoading(true)
    setError(null)
    const r = await forgotPassword(value)
    setLoading(false)
    const msg = (r.error ?? '').toLowerCase()
    if (msg.includes('rate') || msg.includes('too many')) { setError('Too many password reset attempts. Please wait a few minutes before trying again.'); return }
    if (msg.includes('internet connection') || msg.includes('unavailable')) { setError(r.error!); return }
    // Every other outcome (including user-not-found) is treated as success — anti-enumeration, as on the web.
    setSubmitted(true)
    setCooldown(60)
  }

  const reset = () => { setSubmitted(false); setEmail(''); setError(null); setCooldown(0) }

  return (
    <Screen contentStyle={{ gap: spacing.lg }}>
      <Card style={{ gap: spacing.md }}>
        <View style={{ alignItems: 'center', gap: spacing.sm, marginBottom: spacing.sm }}>
          <IconTile color={colors.primary} size={56}>{submitted ? <Mail size={26} color={colors.primary} /> : <KeyRound size={26} color={colors.primary} />}</IconTile>
          <Text variant="title" style={{ textAlign: 'center' }}>{submitted ? 'Check your email' : 'Forgot your password?'}</Text>
          <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>
            {submitted
              ? `If an account exists for ${email.trim()}, you will receive a password reset link shortly.`
              : 'Enter your registered email address and we will send you a secure link to reset your password.'}
          </Text>
        </View>

        {error ? <Banner kind="error" message={error} /> : null}

        {submitted ? (
          <>
            <View style={{ borderWidth: 1, borderRadius: radius.lg, padding: spacing.md, gap: 4, borderColor: colors.success, backgroundColor: isDark ? 'rgba(52,211,153,0.12)' : palette.emerald[50] }}>
              <Text variant="label" tone="success">Password reset instructions dispatched</Text>
              <Text variant="caption" tone="success">Please check your email inbox and spam/junk folder. Click the secure link in the email to set a new password. The link will expire in 1 hour.</Text>
            </View>
            <Button
              title={cooldown > 0 ? `Resend email in ${cooldown}s` : 'Resend reset link'}
              variant="outline"
              fullWidth
              disabled={cooldown > 0}
              loading={loading}
              onPress={submit}
              icon={<RefreshCw size={16} color={colors.foreground} />}
            />
            <Button title="Try a different email address" variant="ghost" fullWidth onPress={reset} />
          </>
        ) : (
          <>
            <Input
              label="Email address"
              value={email}
              onChangeText={setEmail}
              placeholder="student@example.com"
              keyboardType="email-address"
              autoCapitalize="none"
              autoCorrect={false}
              autoComplete="email"
              textContentType="emailAddress"
              returnKeyType="send"
              onSubmitEditing={submit}
              editable={!loading}
              left={<Mail size={18} color={colors.mutedForeground} />}
              error={error ?? undefined}
              required
            />
            <Button title={loading ? 'Sending link...' : 'Send Reset Link'} fullWidth loading={loading} disabled={!email.trim()} onPress={submit} icon={<Send size={16} color="#ffffff" />} />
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
