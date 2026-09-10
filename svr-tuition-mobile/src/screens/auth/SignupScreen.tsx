import React, { useMemo, useState } from 'react'
import { View } from 'react-native'
import { Check, X } from 'lucide-react-native'
import { palette, radius, spacing, useTheme } from '../../theme'
import { Button, Card, Input, Screen, Text } from '../../components/ui'
import { Logo } from '../../components/brand/Logo'
import { GoogleButton } from '../../components/auth/GoogleButton'
import { AuthFooter, Banner, OrDivider, TextLink } from '../../components/auth/AuthBits'
import { EMPTY_DETAILS, StudentDetailsFields } from '../../components/auth/StudentDetailsFields'
import { useAuth, type StudentDetails } from '../../auth/AuthProvider'
import { validateStudentDetails } from '../../auth/roles'
import type { AuthScreenProps } from '../../navigation/types'

// Port of web src/lib/sanitize.ts validatePasswordStrength (messages verbatim).
const COMMON_PASSWORDS = ['password', '12345678', 'qwerty123', 'admin123', 'letmein', 'welcome', 'monkey123', 'dragon123']
const RULES: { label: string; test: (p: string) => boolean; error: string }[] = [
  { label: '8+ characters', test: (p) => p.length >= 8, error: 'Password must be at least 8 characters' },
  { label: 'Uppercase', test: (p) => /[A-Z]/.test(p), error: 'Password must contain an uppercase letter' },
  { label: 'Lowercase', test: (p) => /[a-z]/.test(p), error: 'Password must contain a lowercase letter' },
  { label: 'Number', test: (p) => /[0-9]/.test(p), error: 'Password must contain a number' },
  { label: 'Special char', test: (p) => /[^A-Za-z0-9]/.test(p), error: 'Password must contain a special character' },
]
export function validatePasswordStrength(p: string): { valid: boolean; errors: string[]; strength: 'weak' | 'medium' | 'strong' } {
  const errors = RULES.filter((r) => !r.test(p)).map((r) => r.error)
  if (COMMON_PASSWORDS.includes(p.toLowerCase())) errors.push('Password is too common')
  const strength = errors.length === 0 ? (p.length >= 12 ? 'strong' : 'medium') : errors.length <= 2 ? 'medium' : 'weak'
  return { valid: errors.length === 0, errors, strength }
}

export default function SignupScreen({ navigation }: AuthScreenProps<'Signup'>) {
  const { colors } = useTheme()
  const { signup } = useAuth()
  const [details, setDetails] = useState<StudentDetails>(EMPTY_DETAILS)
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const pw = useMemo(() => validatePasswordStrength(password), [password])

  const submit = async () => {
    setError(null)
    if (!email.trim() || !password) { setError('All fields are required.'); return }
    const invalid = validateStudentDetails(details)
    if (invalid) { setError(invalid); return }
    setLoading(true)
    const r = await signup({ ...details, email, password })
    setLoading(false)
    if (r.error) { setError(r.error); return }
    navigation.navigate('Login', { message: r.success })
  }

  const strengthColor = pw.strength === 'strong' ? palette.green[500] : pw.strength === 'medium' ? palette.amber[400] : palette.red[500]
  const strengthWidth = pw.strength === 'strong' ? '100%' : pw.strength === 'medium' ? '66%' : '33%'

  return (
    <Screen contentStyle={{ gap: spacing.lg }}>
      <Card style={{ gap: spacing.md }}>
        <View style={{ alignItems: 'center', gap: spacing.sm, marginBottom: spacing.sm }}>
          <Logo size="lg" showText={false} />
          <Text variant="title" style={{ textAlign: 'center' }}>Create your account</Text>
          <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>Join SVR Tuition and start learning with confidence</Text>
        </View>

        <GoogleButton label="Sign up with Google" disabled={loading} />
        <OrDivider label="or fill details manually" />

        {error ? <Banner kind="error" message={error} /> : null}

        <Input label="Full Name" value={details.fullName} onChangeText={(v) => setDetails({ ...details, fullName: v })} placeholder="John Doe" autoCapitalize="words" autoComplete="name" textContentType="name" editable={!loading} required />
        <Input label="Email Address" value={email} onChangeText={setEmail} placeholder="you@example.com" keyboardType="email-address" autoCapitalize="none" autoCorrect={false} autoComplete="email" textContentType="emailAddress" editable={!loading} required />
        <StudentDetailsFields value={details} onChange={setDetails} disabled={loading} />

        <Input label="Password" value={password} onChangeText={setPassword} placeholder="Create a strong password" secureTextEntry autoComplete="new-password" textContentType="newPassword" editable={!loading} required />
        {password.length > 0 ? (
          <View style={{ gap: spacing.sm }}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.sm }}>
              <View style={{ flex: 1, height: 6, borderRadius: 3, backgroundColor: colors.muted, overflow: 'hidden' }}>
                <View style={{ width: strengthWidth, height: '100%', borderRadius: 3, backgroundColor: strengthColor }} />
              </View>
              <Text variant="small" style={{ color: strengthColor, textTransform: 'uppercase' }}>{pw.strength}</Text>
            </View>
            <View style={{ flexDirection: 'row', flexWrap: 'wrap' }}>
              {RULES.map((r) => {
                const ok = r.test(password)
                return (
                  <View key={r.label} style={{ width: '50%', flexDirection: 'row', alignItems: 'center', gap: 6, paddingVertical: 2 }}>
                    {ok ? <Check size={14} color={colors.success} /> : <X size={14} color={colors.mutedForeground} />}
                    <Text variant="small" tone={ok ? 'success' : 'muted'}>{r.label}</Text>
                  </View>
                )
              })}
            </View>
          </View>
        ) : null}

        <Button title={loading ? 'Creating account...' : 'Create Account'} fullWidth loading={loading} disabled={!pw.valid} onPress={submit} style={{ borderRadius: radius.lg }} />

        <OrDivider />
        <View style={{ flexDirection: 'row', justifyContent: 'center', alignItems: 'center', gap: 4 }}>
          <Text variant="caption" tone="muted">Already have an account?</Text>
          <TextLink tone="primary" onPress={() => navigation.navigate('Login')}>Sign in</TextLink>
        </View>
      </Card>

      <View style={{ alignItems: 'center', gap: 2 }}>
        <Text variant="label" style={{ textAlign: 'center' }}>Join 1000+ students learning with SVR Tuition</Text>
        <Text variant="small" tone="muted" style={{ textAlign: 'center' }}>Structured batches, dedicated tutors, and measurable progress</Text>
      </View>
      <AuthFooter links={false} />
    </Screen>
  )
}
