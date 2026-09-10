import React, { useEffect, useState } from 'react'
import { View } from 'react-native'
import { ArrowRight } from 'lucide-react-native'
import { spacing } from '../../theme'
import { Button, Card, Input, Screen, Text } from '../../components/ui'
import { Logo } from '../../components/brand/Logo'
import { GoogleButton } from '../../components/auth/GoogleButton'
import { AuthFooter, Banner, OrDivider, TextLink } from '../../components/auth/AuthBits'
import { useAuth } from '../../auth/AuthProvider'
import type { AuthScreenProps } from '../../navigation/types'

// Web: src/app/login/page.tsx error-code banner mapping.
function errorMessage(code: string): string {
  switch (code) {
    case 'account_disabled': return 'Your account is disabled. Please contact support.'
    case 'profile_unavailable': return 'Unable to load your profile right now. Please try again in a moment.'
    case 'configuration': return 'Authentication is not configured correctly. Please contact support.'
    default: return 'Unable to sign in right now. Please try again.' // session_expired, authentication_failed, ...
  }
}

// `message` codes pushed by other screens (web never rendered them; surfaced here).
function infoMessage(m: string): string {
  if (m === 'password_updated') return 'Your password has been updated. Please sign in with your new password.'
  if (m === 'account_deleted') return 'Your account and personal records have been permanently deleted.'
  return m
}

export default function LoginScreen({ navigation, route }: AuthScreenProps<'Login'>) {
  const { login } = useAuth()
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [info, setInfo] = useState<string | null>(null)

  useEffect(() => {
    if (route.params?.error) setError(errorMessage(route.params.error))
    if (route.params?.message) setInfo(infoMessage(route.params.message))
  }, [route.params?.error, route.params?.message])

  const submit = async () => {
    setLoading(true)
    setError(null)
    setInfo(null)
    const r = await login(email, password)
    if (r.error) setError(r.error)
    setLoading(false)
    // On success AuthProvider updates the session and the root navigator switches stacks.
  }

  return (
    <Screen contentStyle={{ gap: spacing.lg }}>
      <Card style={{ gap: spacing.md }}>
        <View style={{ alignItems: 'center', gap: spacing.sm, marginBottom: spacing.sm }}>
          <Logo size="lg" showText={false} />
          <Text variant="title" style={{ textAlign: 'center' }}>Welcome back!</Text>
          <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>Sign in to continue your learning journey</Text>
        </View>

        {error ? <Banner kind="error" message={error} /> : null}
        {info ? <Banner kind="success" message={info} /> : null}

        <Input
          label="Email address"
          value={email}
          onChangeText={setEmail}
          placeholder="you@example.com"
          keyboardType="email-address"
          autoCapitalize="none"
          autoCorrect={false}
          autoComplete="email"
          textContentType="emailAddress"
          returnKeyType="next"
          editable={!loading}
          required
        />
        <Input
          label="Password"
          value={password}
          onChangeText={setPassword}
          placeholder="••••••••"
          secureTextEntry
          autoComplete="current-password"
          textContentType="password"
          returnKeyType="go"
          onSubmitEditing={submit}
          editable={!loading}
          required
        />
        <TextLink tone="primary" style={{ alignSelf: 'flex-end' }} onPress={() => navigation.navigate('ForgotPassword')}>Forgot password?</TextLink>

        <Button title={loading ? 'Signing in...' : 'Sign in'} fullWidth loading={loading} onPress={submit} iconRight={<ArrowRight size={18} color="#ffffff" />} />

        <OrDivider />
        <GoogleButton label="Sign in with Google" disabled={loading} />

        <View style={{ flexDirection: 'row', justifyContent: 'center', alignItems: 'center', gap: 4 }}>
          <Text variant="caption" tone="muted">New to SVR Tuition?</Text>
          <TextLink tone="primary" onPress={() => navigation.navigate('Signup')}>Create an account</TextLink>
        </View>
      </Card>
      <AuthFooter />
    </Screen>
  )
}
