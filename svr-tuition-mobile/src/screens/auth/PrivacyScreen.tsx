import React from 'react'
import { View } from 'react-native'
import { useNavigation } from '@react-navigation/native'
import { Bell, Building2, Calendar, CheckCircle2, Database, FileText, Lock, Mail, ShieldCheck, Trash2, UserCheck, Users } from 'lucide-react-native'
import { palette, radius, spacing, useTheme } from '../../theme'
import { Button, Card, Divider, Screen, Text } from '../../components/ui'
import { Bullet, IconTile, InsetBox, NumberedSection, Pill } from '../../components/auth/AuthBits'
import { openExternal } from '../../lib/files'
import { ENV } from '../../lib/env'
import { mailto, SUPPORT_EMAIL } from './ContactScreen'

const LAST_UPDATED = 'August 10, 2026'

/** Web: /privacy (static). Registered in the auth stack and every role stack. */
export default function PrivacyScreen(_props: any) {
  const { colors, isDark } = useTheme()
  const navigation = useNavigation<any>()
  const blue = isDark ? palette.blue[400] : palette.blue[600]
  const emerald = isDark ? palette.emerald[400] : palette.emerald[600]
  const amber = isDark ? palette.amber[400] : palette.amber[600]
  // DeleteAccount only exists in the auth stack; from a role stack fall back to the web portal.
  const openDeletePortal = () => {
    const names: string[] = navigation.getState?.()?.routeNames ?? []
    if (names.includes('DeleteAccount')) navigation.navigate('DeleteAccount')
    else openExternal(`${ENV.apiUrl}/delete-account`)
  }

  return (
    <Screen keyboard={false} contentStyle={{ gap: spacing.lg }}>
      <Card style={{ gap: spacing.md }}>
        <Pill icon={<ShieldCheck size={14} color={colors.primary} />} label="Official Legal Document" />
        <Text variant="display">Privacy Policy</Text>
        <Text tone="muted">SVR Tuition ("we", "our", or "us") is committed to protecting the privacy, confidentiality, and security of students, parents, tutors, and administrators utilizing our educational platform.</Text>
        <Divider />
        <Meta icon={<Calendar size={14} color={colors.mutedForeground} />} text={`Last Updated: ${LAST_UPDATED}`} />
        <Meta icon={<Building2 size={14} color={colors.mutedForeground} />} text="Entity: SVR Tuition" />
        <Meta icon={<CheckCircle2 size={14} color={emerald} />} text="Compliant with DPDPA 2023 & Google Play Families Policy" />
      </Card>

      <Summary icon={<Lock size={20} color={blue} />} color={blue} title="End-to-End Protection" body="All communications, grades, and attendance data are protected by strict Row-Level Security and encryption in transit." />
      <Summary icon={<UserCheck size={20} color={emerald} />} color={emerald} title="Zero Data Selling" body="We never sell student, tutor, or parent personal information or engage in targeted behavioral advertising." />
      <Summary icon={<Trash2 size={20} color={amber} />} color={amber} title="Complete Data Control" body="Users can request account deletion, data correction, or export of their educational records at any time." />

      <Card style={{ gap: spacing.xxl }}>
        <NumberedSection n={1} title="Introduction & Scope">
          <Text variant="caption" tone="muted">This Privacy Policy applies to the SVR Tuition web platform, Progressive Web Application (PWA), and Android Application (distributed via Google Play and Trusted Web Activity). It describes our policies on the collection, storage, use, processing, and disclosure of your personal data when accessing our educational management services.</Text>
        </NumberedSection>

        <NumberedSection n={2} title="Data Controller Information">
          <Text variant="caption" tone="muted">The data controller responsible for the processing of your personal data is:</Text>
          <InsetBox style={{ gap: 4 }}>
            <Text variant="label">SVR Tuition Administration</Text>
            <Text variant="caption" tone="muted">Email: <Text variant="caption" tone="primary" onPress={() => mailto()}>{SUPPORT_EMAIL}</Text></Text>
            <Text variant="caption" tone="muted">Operational Address: SVR Tuition Educational Centre, India</Text>
            <Text variant="caption" tone="muted">Grievance & Data Inquiries: <Text variant="caption" tone="primary" onPress={() => mailto()}>{SUPPORT_EMAIL}</Text></Text>
          </InsetBox>
        </NumberedSection>

        <NumberedSection n={3} title="Information We Collect">
          <Text variant="caption" tone="muted">We collect information solely to provide academic tracking, tuition administration, and communication. Categories of data collected include:</Text>
          <SubCard icon={<Users size={16} color={colors.primary} />} title="A. Account & Profile Information" body="Full name, email address, phone number, account role (Student, Parent, Tutor, Admin), assigned tuition batch, academic grade/standard, and optional profile pictures." />
          <SubCard icon={<FileText size={16} color={colors.primary} />} title="B. Academic & Performance Records" body="Daily attendance logs, homework assignment submissions, test paper answer files, marks and grading assessments, tutor evaluations, and academic feedback." />
          <SubCard icon={<Database size={16} color={colors.primary} />} title="C. Financial & Fee Management Records" body="Tuition fee payment statuses, UPI transaction reference IDs, payment month/year, generated electronic receipts, and transaction timestamps. We do not collect or store raw debit/credit card numbers or banking passwords." />
          <SubCard icon={<Bell size={16} color={colors.primary} />} title="D. Technical, Device & Push Notification Data" body="Browser type, device operating system, PWA installation metrics, service worker caching state for offline access, and Web Push Notification subscription tokens (VAPID endpoint URLs)." />
        </NumberedSection>

        <NumberedSection n={4} title="How We Use Your Information">
          <Bullet>To manage student enrollment, batch scheduling, and classroom operations.</Bullet>
          <Bullet>To record attendance, publish tests, evaluate homework, and compute performance analytics.</Bullet>
          <Bullet>To allow tutors to provide feedback and facilitate academic messaging between tutors and students.</Bullet>
          <Bullet>To provide parents with direct visibility into their child's academic progress and fee payment records.</Bullet>
          <Bullet>To deliver real-time push notifications regarding assignments, test announcements, and payment reminders.</Bullet>
          <Bullet>To enable offline access through Progressive Web App local storage and background synchronization.</Bullet>
        </NumberedSection>

        <NumberedSection n={5} title="Children & Student Data Protection">
          <InsetBox borderColor={colors.primary + '55'} style={{ backgroundColor: colors.primary + '0d' }}>
            <Text variant="label">Commitment to Young Learners & Google Play Families Policy:</Text>
            <Text variant="caption" tone="muted">SVR Tuition is designed for educational coaching. When student accounts belong to minors (under 18), they are enrolled with parent or institutional guardian consent.</Text>
            <Text variant="caption" tone="muted">We do not serve third-party ads, behavioral tracking pixels, or commercial promotions to students. Student data is restricted to authorized faculty and linked guardians.</Text>
          </InsetBox>
        </NumberedSection>

        <NumberedSection n={6} title="Third-Party Sub-Processors">
          <Text variant="caption" tone="muted">We partner only with vetted cloud infrastructure providers subject to strict data protection standards:</Text>
          <SubCard title="Supabase Inc." body="PostgreSQL database, Row-Level Security, and cloud storage." />
          <SubCard title="Vercel Inc." body="Application hosting, CDN edge delivery, and TLS encryption." />
          <SubCard title="Google Identity Services" body="Secure OAuth 2.0 single sign-on authentication." />
          <SubCard title="Web Push (VAPID)" body="Push notification delivery to supported browsers and mobile devices." />
        </NumberedSection>

        <NumberedSection n={7} title="Data Retention & Account Deletion Policy">
          <Text variant="caption" tone="muted">We retain educational records for the duration of a student's enrollment and for up to 3 years following course completion for academic transcript and tax/receipt auditing compliance.</Text>
          <InsetBox>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
              <Trash2 size={16} color={colors.destructive} />
              <Text variant="label">How to Request Account & Data Deletion:</Text>
            </View>
            <Text variant="small" tone="muted">In compliance with Google Play Store data safety requirements and privacy regulations, users may request complete deletion of their account and associated personal data at any time either via our dedicated online portal or by emailing our privacy team.</Text>
            <Button title="Account Deletion Request Portal" variant="outline" size="sm" onPress={openDeletePortal} icon={<Trash2 size={14} color={colors.destructive} />} style={{ borderColor: colors.destructive + '66' }} />
            <Button title={SUPPORT_EMAIL} variant="outline" size="sm" onPress={() => mailto('Account and Data Deletion Request')} icon={<Mail size={14} color={colors.mutedForeground} />} />
            <Text variant="small" tone="muted">All requests are verified and permanently fulfilled within 30 days.</Text>
          </InsetBox>
        </NumberedSection>

        <NumberedSection n={8} title="User Rights (DPDPA 2023 & GDPR)">
          <Text variant="caption" tone="muted">Under applicable data protection laws, you possess the right to:</Text>
          {['Access your personal and academic records', 'Request rectification of incorrect details', 'Request permanent data erasure', 'Withdraw push notification consent anytime'].map((r) => (
            <View key={r} style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderRadius: radius.md, borderWidth: 1, borderColor: colors.border, backgroundColor: colors.surface }}>
              <CheckCircle2 size={14} color={colors.primary} />
              <Text variant="small" tone="muted" style={{ flex: 1 }}>{r}</Text>
            </View>
          ))}
        </NumberedSection>

        <Divider />
        <NumberedSection n={<Mail size={20} color={colors.primary} />} title="Contact Us">
          <Text variant="caption" tone="muted">If you have any questions, concerns, or requests regarding this Privacy Policy or our data handling practices, please reach out to us:</Text>
          <View style={{ flexDirection: 'row', gap: spacing.md }}>
            <Button title="Contact Privacy Team" size="sm" onPress={() => mailto()} icon={<Mail size={14} color="#ffffff" />} style={{ flex: 1 }} />
            <Button title="Terms of Service" variant="outline" size="sm" onPress={() => navigation.navigate('Terms')} icon={<FileText size={14} color={colors.mutedForeground} />} style={{ flex: 1 }} />
          </View>
        </NumberedSection>
      </Card>

      <Text variant="small" tone="muted" style={{ textAlign: 'center' }}>© {new Date().getFullYear()} SVR Tuition. All rights reserved.</Text>
    </Screen>
  )
}

export function Meta({ icon, text }: { icon: React.ReactNode; text: string }) {
  return (
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
      {icon}
      <Text variant="small" tone="muted" style={{ flex: 1 }}>{text}</Text>
    </View>
  )
}

export function Summary({ icon, color, title, body }: { icon: React.ReactNode; color: string; title: string; body: string }) {
  return (
    <Card style={{ gap: spacing.sm }}>
      <IconTile color={color} size={36}>{icon}</IconTile>
      <Text variant="label">{title}</Text>
      <Text variant="small" tone="muted">{body}</Text>
    </Card>
  )
}

export function SubCard({ icon, title, body }: { icon?: React.ReactNode; title: string; body: string }) {
  const { colors } = useTheme()
  return (
    <View style={{ borderWidth: 1, borderColor: colors.border, borderRadius: radius.lg, padding: spacing.md, gap: 4 }}>
      <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
        {icon}
        <Text variant="label" style={{ flex: 1 }}>{title}</Text>
      </View>
      <Text variant="small" tone="muted">{body}</Text>
    </View>
  )
}
