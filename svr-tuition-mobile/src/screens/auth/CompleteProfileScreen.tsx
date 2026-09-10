import React, { useState } from 'react'
import { View } from 'react-native'
import type { NativeStackScreenProps } from '@react-navigation/native-stack'
import { LogOut, UserCheck } from 'lucide-react-native'
import { spacing, useTheme } from '../../theme'
import { Avatar, Button, Card, Input, Screen, Text } from '../../components/ui'
import { Banner, Pill } from '../../components/auth/AuthBits'
import { EMPTY_DETAILS, StudentDetailsFields } from '../../components/auth/StudentDetailsFields'
import { useAuth, type StudentDetails } from '../../auth/AuthProvider'
import { validateStudentDetails } from '../../auth/roles'
import type { RootStackParamList } from '../../navigation/types'

type Props = NativeStackScreenProps<RootStackParamList, 'CompleteProfile'>

/** Web: /auth/complete-profile — Google users with an incomplete student profile. */
export default function CompleteProfileScreen(_props: Props) {
  const { colors } = useTheme()
  const { session, profile, completeProfile, signOut } = useAuth()
  const email = session?.user.email ?? ''
  const meta = session?.user.user_metadata ?? {}
  const [details, setDetails] = useState<StudentDetails>({
    ...EMPTY_DETAILS,
    fullName: profile?.full_name || (meta.full_name as string | undefined) || (meta.name as string | undefined) || '',
    phone: profile?.phone ?? '',
    fatherName: profile?.father_name ?? '',
    fatherPhone: profile?.father_phone ?? '',
    motherName: profile?.mother_name ?? '',
    motherPhone: profile?.mother_phone ?? '',
    address: profile?.address ?? '',
    dateOfBirth: profile?.date_of_birth ?? '',
  })
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const submit = async () => {
    setError(null)
    const invalid = validateStudentDetails(details)
    if (invalid) { setError(invalid); return }
    setLoading(true)
    const r = await completeProfile(details)
    setLoading(false)
    if (r.error) setError(r.error)
    // On success AuthProvider refreshes the profile; the root navigator moves to the role dashboard.
  }

  return (
    <Screen contentStyle={{ gap: spacing.lg }}>
      <Card style={{ gap: spacing.md }}>
        <View style={{ alignItems: 'center', gap: spacing.sm, marginBottom: spacing.sm }}>
          <Avatar name={details.fullName} email={email} size={88} />
          <Text variant="small" tone="muted">Your Animated Student Persona</Text>
          <Pill label={`Signed in with Google (${email})`} />
          <Text variant="title" style={{ textAlign: 'center' }}>Complete Your Profile Details</Text>
          <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>Please provide your student and parent contact details to complete your enrollment with SVR Tuition.</Text>
        </View>

        {error ? <Banner kind="error" message={error} /> : null}

        <Input label="Full Name" value={details.fullName} onChangeText={(v) => setDetails({ ...details, fullName: v })} placeholder="John Doe" autoCapitalize="words" autoComplete="name" textContentType="name" editable={!loading} required />
        <StudentDetailsFields value={details} onChange={setDetails} disabled={loading} addressLabel="Residential Address" />

        <Button title={loading ? 'Saving Details...' : 'Complete Registration'} fullWidth loading={loading} onPress={submit} icon={<UserCheck size={18} color="#ffffff" />} />
        <Button title="Sign out" variant="ghost" fullWidth disabled={loading} onPress={signOut} icon={<LogOut size={16} color={colors.primary} />} />
      </Card>
    </Screen>
  )
}
