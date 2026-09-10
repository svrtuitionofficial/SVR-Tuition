import React from 'react'
import { Linking, Pressable, View } from 'react-native'
import { useNavigation } from '@react-navigation/native'
import { HelpCircle, Mail, MapPin } from 'lucide-react-native'
import { spacing, useTheme } from '../../theme'
import { Button, Card, Screen, Text } from '../../components/ui'
import { IconTile, InsetBox, Pill } from '../../components/auth/AuthBits'
import { useAuth } from '../../auth/AuthProvider'

export const SUPPORT_EMAIL = 'svr.tuition.official@gmail.com'
export const mailto = (subject?: string) => Linking.openURL(`mailto:${SUPPORT_EMAIL}${subject ? `?subject=${encodeURIComponent(subject)}` : ''}`).catch(() => {})

/** Web: /contact. Registered in the auth stack and every role stack — no auth assumptions. */
export default function ContactScreen(_props: any) {
  const { colors } = useTheme()
  const navigation = useNavigation<any>()
  const { session } = useAuth()

  return (
    <Screen keyboard={false} contentStyle={{ gap: spacing.lg }}>
      <Card style={{ gap: spacing.lg }}>
        <Pill icon={<HelpCircle size={14} color={colors.primary} />} label="Official Support Channel" />
        <Text variant="display">Contact SVR Tuition</Text>
        <Text tone="muted">Need help with admissions, tuition schedules, fee payments, attendance, or technical account access? Reach out directly to our official support team.</Text>

        <InsetBox>
          <Pressable accessibilityRole="link" onPress={() => mailto()} style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.md, minHeight: 44 }}>
            <IconTile color={colors.primary} size={40}><Mail size={20} color={colors.primary} /></IconTile>
            <View style={{ flex: 1 }}>
              <Text variant="small" tone="muted">Official Support & Administration Email</Text>
              <Text variant="subheading" tone="primary">{SUPPORT_EMAIL}</Text>
            </View>
          </Pressable>
          <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.md, minHeight: 44 }}>
            <IconTile color={colors.primary} size={40}><MapPin size={20} color={colors.primary} /></IconTile>
            <View style={{ flex: 1 }}>
              <Text variant="small" tone="muted">Operational Address</Text>
              <Text variant="subheading">SVR Tuition Educational Centre, India</Text>
            </View>
          </View>
          <Text variant="small" tone="muted" style={{ borderTopWidth: 1, borderTopColor: colors.border, paddingTop: spacing.sm }}>
            We aim to respond to all student, parent, and tutor inquiries within 24 hours.
          </Text>
        </InsetBox>

        <View style={{ flexDirection: 'row', gap: spacing.md }}>
          <Button title="Send Email" onPress={() => mailto()} icon={<Mail size={16} color="#ffffff" />} style={{ flex: 1 }} />
          {!session ? <Button title="Go to Sign In" variant="outline" onPress={() => navigation.navigate('Login')} style={{ flex: 1 }} /> : null}
        </View>
      </Card>
    </Screen>
  )
}
