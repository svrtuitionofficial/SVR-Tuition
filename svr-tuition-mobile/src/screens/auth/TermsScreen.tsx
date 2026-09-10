import React from 'react'
import { View } from 'react-native'
import { useNavigation } from '@react-navigation/native'
import { AlertTriangle, Building2, Calendar, CheckCircle2, CreditCard, FileText, Mail, Shield, UserCheck } from 'lucide-react-native'
import { palette, spacing, useTheme } from '../../theme'
import { Button, Card, Divider, Screen, Text } from '../../components/ui'
import { Bullet, InsetBox, NumberedSection, Pill } from '../../components/auth/AuthBits'
import { mailto } from './ContactScreen'
import { Meta, Summary } from './PrivacyScreen'

const LAST_UPDATED = 'August 10, 2026'

/** Web: /terms (static). Registered in the auth stack and every role stack. */
export default function TermsScreen(_props: any) {
  const { colors, isDark } = useTheme()
  const navigation = useNavigation<any>()
  const blue = isDark ? palette.blue[400] : palette.blue[600]
  const emerald = isDark ? palette.emerald[400] : palette.emerald[600]
  const amber = isDark ? palette.amber[400] : palette.amber[600]

  return (
    <Screen keyboard={false} contentStyle={{ gap: spacing.lg }}>
      <Card style={{ gap: spacing.md }}>
        <Pill icon={<FileText size={14} color={colors.primary} />} label="User Agreement" />
        <Text variant="display">Terms of Service</Text>
        <Text tone="muted">These Terms of Service govern your access to and use of SVR Tuition's web platform, Progressive Web Application (PWA), and mobile services.</Text>
        <Divider />
        <Meta icon={<Calendar size={14} color={colors.mutedForeground} />} text={`Last Updated: ${LAST_UPDATED}`} />
        <Meta icon={<Building2 size={14} color={colors.mutedForeground} />} text="SVR Tuition Educational Services" />
        <Meta icon={<CheckCircle2 size={14} color={emerald} />} text="Applies to Students, Tutors & Parents" />
      </Card>

      <Summary icon={<UserCheck size={20} color={blue} />} color={blue} title="Academic Integrity" body="Users agree to maintain educational honesty in homework submissions, quiz completions, and test papers." />
      <Summary icon={<CreditCard size={20} color={emerald} />} color={emerald} title="Transparent Billing" body="Clear fee structures with instant electronic receipt generation and traceable UPI transaction logs." />
      <Summary icon={<Shield size={20} color={amber} />} color={amber} title="Account Security" body="Users are responsible for safeguarding login credentials and reporting unauthorized account activity." />

      <Card style={{ gap: spacing.xxl }}>
        <NumberedSection n={1} title="Acceptance of Terms">
          <Text variant="caption" tone="muted">By accessing, browsing, registering for, or using the SVR Tuition portal, you acknowledge that you have read, understood, and agree to be bound by these Terms of Service and our Privacy Policy. If you do not agree to these terms, please discontinue using the platform.</Text>
        </NumberedSection>

        <NumberedSection n={2} title="User Roles & Responsibilities">
          <Text variant="caption" tone="muted"><Text variant="label">Students:</Text> Must submit original work, attend scheduled batches punctually, and treat tutors and fellow students with respect in chat channels.</Text>
          <Text variant="caption" tone="muted"><Text variant="label">Tutors:</Text> Responsible for accurate attendance marking, timely grading, maintaining student confidentiality, and professional academic guidance.</Text>
          <Text variant="caption" tone="muted"><Text variant="label">Parents & Guardians:</Text> Authorized to monitor child progress, view fee schedules, and communicate with administration regarding student welfare.</Text>
        </NumberedSection>

        <NumberedSection n={3} title="Fee Payments & Electronic Receipts">
          <Text variant="caption" tone="muted">Tuition fees are billed periodically per assigned batch/course. Payments made via UPI or authorized gateways generate official electronic receipts with unique receipt identifiers for audit and record verification. Disputes regarding fee calculations should be raised with administration within 14 business days.</Text>
        </NumberedSection>

        <NumberedSection n={4} title="Prohibited Activities">
          <InsetBox borderColor={colors.destructive + '55'} style={{ backgroundColor: colors.destructive + '0d' }}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
              <AlertTriangle size={16} color={colors.destructive} />
              <Text variant="label">The following actions are strictly prohibited:</Text>
            </View>
            <Bullet>Sharing account credentials or attempting unauthorized access to other accounts or batches.</Bullet>
            <Bullet>Uploading malicious files, spam, or abusive messages via the chat system.</Bullet>
            <Bullet>Scraping, copying, or distributing proprietary tuition question papers and study materials.</Bullet>
            <Bullet>Attempting to bypass platform security measures or row-level access controls.</Bullet>
          </InsetBox>
        </NumberedSection>

        <NumberedSection n={5} title="Limitation of Liability & Termination">
          <Text variant="caption" tone="muted">SVR Tuition strives for 99.9% platform availability but is not liable for intermittent internet disruptions or third-party service outages. We reserve the right to suspend or terminate accounts that violate our code of conduct or terms of service.</Text>
        </NumberedSection>

        <Divider />
        <NumberedSection n={<Mail size={20} color={colors.primary} />} title="Contact & Inquiries">
          <Text variant="caption" tone="muted">For questions regarding these Terms of Service or administrative policies, contact us:</Text>
          <View style={{ flexDirection: 'row', gap: spacing.md }}>
            <Button title="Contact Administration" size="sm" onPress={() => mailto()} icon={<Mail size={14} color="#ffffff" />} style={{ flex: 1 }} />
            <Button title="Privacy Policy" variant="outline" size="sm" onPress={() => navigation.navigate('Privacy')} icon={<Shield size={14} color={colors.mutedForeground} />} style={{ flex: 1 }} />
          </View>
        </NumberedSection>
      </Card>

      <Text variant="small" tone="muted" style={{ textAlign: 'center' }}>© {new Date().getFullYear()} SVR Tuition. All rights reserved.</Text>
    </Screen>
  )
}
