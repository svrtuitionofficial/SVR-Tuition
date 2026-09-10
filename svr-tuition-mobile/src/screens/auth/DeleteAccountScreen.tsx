import React, { useState } from 'react'
import { View } from 'react-native'
import { AlertTriangle, CheckCircle2, Clock, FileText, HelpCircle, LogIn, ShieldAlert, Trash2, UserX } from 'lucide-react-native'
import { palette, spacing, useTheme } from '../../theme'
import { Button, Card, Input, LoadingState, Screen, Text } from '../../components/ui'
import { Bullet, IconTile, Pill } from '../../components/auth/AuthBits'
import { DeleteAccountDialog } from '../../components/auth/DeleteAccountDialog'
import { useAuth } from '../../auth/AuthProvider'
import { mailto, SUPPORT_EMAIL } from './ContactScreen'
import type { AuthScreenProps } from '../../navigation/types'

/** Web: /delete-account (public page; the destructive action requires a session). */
export default function DeleteAccountScreen({ navigation }: AuthScreenProps<'DeleteAccount'>) {
  const { colors, isDark } = useTheme()
  const { session, initializing } = useAuth()
  const [dialogOpen, setDialogOpen] = useState(false)
  const [deletedEmail, setDeletedEmail] = useState<string | null>(null)
  const email = session?.user.email ?? ''
  const amber = isDark ? palette.amber[400] : palette.amber[600]
  const emerald = isDark ? palette.emerald[400] : palette.emerald[600]

  return (
    <Screen keyboard={false} contentStyle={{ gap: spacing.lg }}>
      <Card style={{ gap: spacing.md, borderColor: colors.destructive + '55' }}>
        <Pill icon={<UserX size={14} color={colors.destructive} />} label="Google Play Account Deletion Portal" color={colors.destructive} />
        <Text variant="display">Request Account & Data Deletion</Text>
        <Text tone="muted">In accordance with Google Play Store policies and global data privacy standards (DPDPA 2023 & GDPR), you can request permanent deletion of your SVR Tuition account and all associated personal records.</Text>
      </Card>

      <Card style={{ gap: spacing.sm }}>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
          <Trash2 size={16} color={colors.destructive} />
          <Text variant="label">What will be permanently deleted:</Text>
        </View>
        <Bullet icon={<CheckCircle2 size={14} color={emerald} style={{ marginTop: 3 }} />}>Profile info (name, email, phone numbers, standard, DOB, address).</Bullet>
        <Bullet icon={<CheckCircle2 size={14} color={emerald} style={{ marginTop: 3 }} />}>Uploaded homework answers, test paper submissions, and avatars.</Bullet>
        <Bullet icon={<CheckCircle2 size={14} color={emerald} style={{ marginTop: 3 }} />}>In-app chat messages, announcements, and push notification tokens.</Bullet>
        <Bullet icon={<CheckCircle2 size={14} color={emerald} style={{ marginTop: 3 }} />}>Authentication login credentials and OAuth linkage.</Bullet>
      </Card>

      <Card style={{ gap: spacing.sm }}>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
          <AlertTriangle size={16} color={amber} />
          <Text variant="label">What is retained & Timeline:</Text>
        </View>
        <Bullet icon={<Clock size={14} color={amber} style={{ marginTop: 3 }} />}><Text variant="label" tone="muted">Timeline:</Text> Account access and personal records are permanently erased upon confirmation.</Bullet>
        <Bullet icon={<FileText size={14} color={amber} style={{ marginTop: 3 }} />}><Text variant="label" tone="muted">Legal Compliance:</Text> Payment receipts and tax records may be retained for statutory audit compliance.</Bullet>
        <Bullet icon={<ShieldAlert size={14} color={colors.destructive} style={{ marginTop: 3 }} />}><Text variant="label" tone="muted">Irreversible:</Text> Once deleted, your account and academic progress cannot be restored.</Bullet>
      </Card>

      <Card style={{ gap: spacing.md }}>
        {initializing ? (
          <LoadingState label="Verifying authentication status..." />
        ) : deletedEmail ? (
          <View style={{ alignItems: 'center', gap: spacing.md, paddingVertical: spacing.lg }}>
            <IconTile color={emerald} size={56} round><CheckCircle2 size={30} color={emerald} /></IconTile>
            <Text variant="title" style={{ textAlign: 'center' }}>Account Deleted Successfully</Text>
            <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>Your account and all associated personal data for <Text variant="label">{deletedEmail}</Text> have been permanently deleted from our records.</Text>
            <Button title="Return to Home" variant="outline" onPress={() => navigation.navigate('Landing')} />
          </View>
        ) : !session ? (
          <View style={{ alignItems: 'center', gap: spacing.md, paddingVertical: spacing.md }}>
            <IconTile color={amber} size={48} round><ShieldAlert size={24} color={amber} /></IconTile>
            <Text variant="heading" style={{ textAlign: 'center' }}>Identity Verification Required</Text>
            <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>To protect our students, parents, and tutors from unauthorized account deletion, you must be signed in to verify ownership before submitting a deletion request.</Text>
            <Button title="Sign In to Continue" fullWidth onPress={() => navigation.navigate('Login', { redirect: '/delete-account' })} icon={<LogIn size={16} color="#ffffff" />} />
            <Button title="Contact Privacy Team" variant="outline" fullWidth onPress={() => mailto()} />
          </View>
        ) : (
          <>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
              <Trash2 size={20} color={colors.destructive} />
              <Text variant="heading">Confirm Account Deletion</Text>
            </View>
            <Text variant="small" tone="muted">You are currently signed in as <Text variant="small">{email}</Text>. Deleting your account will immediately revoke access and erase your student/parent/tutor profile.</Text>
            <Input label="Authenticated Account Email" value={email} editable={false} autoCapitalize="none" keyboardType="email-address" />
            <Button title="Permanently Delete My Account" variant="destructive" fullWidth onPress={() => setDialogOpen(true)} />
          </>
        )}
      </Card>

      <View style={{ alignItems: 'center', gap: spacing.sm }}>
        <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6, flexWrap: 'wrap', justifyContent: 'center' }}>
          <HelpCircle size={14} color={colors.mutedForeground} />
          <Text variant="small" tone="muted" style={{ textAlign: 'center' }}>
            Questions regarding data privacy? Contact our Data Protection Officer at <Text variant="small" tone="primary" onPress={() => mailto()}>{SUPPORT_EMAIL}</Text>
          </Text>
        </View>
        <Text variant="small" tone="muted">© {new Date().getFullYear()} SVR Tuition. All rights reserved.</Text>
      </View>

      <DeleteAccountDialog visible={dialogOpen} onClose={() => setDialogOpen(false)} onDeleted={() => setDeletedEmail(email)} />
    </Screen>
  )
}
