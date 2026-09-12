import React, { useEffect, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { useNavigation } from '@react-navigation/native'
import { Image } from 'expo-image'
import {
  ArrowLeft,
  ChevronRight,
  GraduationCap,
  Loader2,
  LogOut,
  Moon,
  SendHorizontal,
  Sun,
  Trash2,
  X,
} from 'lucide-react-native'
import { useAuth } from '../../auth/AuthProvider'
import { useTheme, palette, radius, spacing } from '../../theme'
import { Avatar, Button, Segmented, Sheet, Tap, Text, useToast } from '../ui'
import { Icon } from '../ui/Icon'
import { ROLE_NAV, ROLE_THEME, type RoleNavItem } from '../../navigation/roleNav'
import { supabase } from '../../lib/supabase'
import { api } from '../../lib/api'
import { haptics } from '../../lib/haptics'
import type { ThemePreference } from '../../theme'
import type { UserRole } from '../../types/database'
import { DeleteAccountDialog } from '../auth/DeleteAccountDialog'

const ITEM_META: Record<string, { bg: string; color: string; desc?: string }> = {
  Dashboard: { bg: 'rgba(99, 102, 241, 0.12)', color: '#6366f1', desc: 'Overview & daily highlights' },
  Messages: { bg: 'rgba(14, 165, 233, 0.12)', color: '#0ea5e9', desc: 'Faculty & batch discussions' },
  Attendance: { bg: 'rgba(16, 185, 129, 0.12)', color: '#10b981', desc: 'Presence & streak records' },
  'Academic Papers': { bg: 'rgba(59, 130, 246, 0.12)', color: '#3b82f6', desc: 'Study notes & curriculum' },
  Homework: { bg: 'rgba(245, 158, 11, 0.12)', color: '#f59e0b', desc: 'Assignments & deadlines' },
  'Test Papers': { bg: 'rgba(249, 115, 22, 0.12)', color: '#f97316', desc: 'Practice & model tests' },
  'Question Papers': { bg: 'rgba(139, 92, 246, 0.12)', color: '#8b5cf6', desc: 'Past question archives' },
  'View Results': { bg: 'rgba(236, 72, 153, 0.12)', color: '#ec4899', desc: 'Scores & grade analysis' },
  'Exam Timetable': { bg: 'rgba(168, 85, 247, 0.12)', color: '#a855f7', desc: 'Schedules & hall dates' },
  Calendar: { bg: 'rgba(6, 182, 212, 0.12)', color: '#06b6d4', desc: 'Events & timetable planner' },
  'Fee Status': { bg: 'rgba(34, 197, 94, 0.12)', color: '#22c55e', desc: 'Fee ledger & payment history' },
  'Tuition Timings': { bg: 'rgba(234, 88, 12, 0.12)', color: '#ea580c', desc: 'Weekly schedule & class hours' },
  'My Batches': { bg: 'rgba(99, 102, 241, 0.12)', color: '#6366f1', desc: 'Enrolled student batches' },
  'Quiz Builder': { bg: 'rgba(168, 85, 247, 0.12)', color: '#a855f7', desc: 'Interactive online quizzes' },
  'Marks Entry': { bg: 'rgba(236, 72, 153, 0.12)', color: '#ec4899', desc: 'Grade evaluations input' },
  Students: { bg: 'rgba(59, 130, 246, 0.12)', color: '#3b82f6', desc: 'Student enrollment list' },
  Tutors: { bg: 'rgba(16, 185, 129, 0.12)', color: '#10b981', desc: 'Faculty management' },
  Batches: { bg: 'rgba(99, 102, 241, 0.12)', color: '#6366f1', desc: 'Batch schedules & capacity' },
  'Link Audit': { bg: 'rgba(245, 158, 11, 0.12)', color: '#f59e0b', desc: 'Parent-student linkages' },
  Exams: { bg: 'rgba(168, 85, 247, 0.12)', color: '#a855f7', desc: 'Exam schedules' },
  Payments: { bg: 'rgba(34, 197, 94, 0.12)', color: '#22c55e', desc: 'Fee transactions' },
  Analytics: { bg: 'rgba(14, 165, 233, 0.12)', color: '#0ea5e9', desc: 'Academic trends' },
  'Export Data': { bg: 'rgba(100, 116, 139, 0.12)', color: '#64748b', desc: 'CSV & sheet downloads' },
  'Class Materials': { bg: 'rgba(59, 130, 246, 0.12)', color: '#3b82f6', desc: 'Study notes & downloads' },
  Quizzes: { bg: 'rgba(168, 85, 247, 0.12)', color: '#a855f7', desc: 'Online tests & instant score' },
  'Doubt Desk': { bg: 'rgba(20, 184, 166, 0.12)', color: '#14b8a6', desc: 'Ask doubts & tutor replies' },
  'Fee Collection': { bg: 'rgba(34, 197, 94, 0.12)', color: '#22c55e', desc: 'Record & collect fees' },
}

interface NavGroup {
  title: string
  items: RoleNavItem[]
}

function getGroupedNav(role: UserRole): NavGroup[] {
  const all = ROLE_NAV[role] || []
  if (role === 'student') {
    const core = all.filter((i) => ['Dashboard', 'Messages', 'Attendance'].includes(i.label))
    const academic = all.filter((i) => ['Academic Papers', 'Homework', 'Quizzes', 'Doubt Desk', 'Test Papers', 'Question Papers', 'Class Materials'].includes(i.label))
    const performance = all.filter((i) => ['View Results', 'Exam Timetable', 'Calendar', 'Fee Status'].includes(i.label))
    return [
      { title: 'CORE HUB', items: core },
      { title: 'ACADEMICS & STUDY', items: academic },
      { title: 'PERFORMANCE & SCHEDULE', items: performance },
    ]
  }

  if (role === 'tutor') {
    const core = all.filter((i) => ['Dashboard', 'Messages', 'Doubt Desk'].includes(i.label))
    const classes = all.filter((i) => ['Tuition Timings', 'My Batches', 'Calendar', 'Attendance', 'Fee Collection', 'Class Materials'].includes(i.label))
    const evals = all.filter((i) => ['Test Papers', 'Quiz Builder', 'Marks Entry', 'Homework'].includes(i.label))
    return [
      { title: 'CORE', items: core },
      { title: 'CLASSES & TIMINGS', items: classes },
      { title: 'EVALUATIONS', items: evals },
    ]
  }

  if (role === 'parent') {
    const core = all.filter((i) => ['Dashboard', 'Results'].includes(i.label))
    const sched = all.filter((i) => ['Calendar', 'Attendance'].includes(i.label))
    const finance = all.filter((i) => ['Payments'].includes(i.label))
    return [
      { title: 'ACADEMIC OVERVIEW', items: core },
      { title: 'SCHEDULE & ATTENDANCE', items: sched },
      { title: 'FEES & PAYMENTS', items: finance },
    ]
  }

  // Admin
  const adminCore = all.filter((i) => ['Dashboard', 'Students', 'Tutors', 'Batches', 'Link Audit'].includes(i.label))
  const adminAcad = all.filter((i) => ['Tuition Timings', 'Exams', 'Question Papers', 'Doubt Desk'].includes(i.label))
  const adminFin = all.filter((i) => ['Payments', 'Analytics', 'Export Data'].includes(i.label))
  return [
    { title: 'MANAGEMENT', items: adminCore },
    { title: 'ACADEMICS', items: adminAcad },
    { title: 'FINANCE & INSIGHTS', items: adminFin },
  ]
}

export function MenuSheet({
  role,
  visible,
  onClose,
  themePreference,
}: {
  role: UserRole
  visible: boolean
  onClose: () => void
  themePreference: ThemePreference
}) {
  const navigation = useNavigation<any>()
  const { profile, signOut } = useAuth()
  const { colors, isDark, setPreference } = useTheme()
  const toast = useToast()
  const theme = ROLE_THEME[role]
  const [showDelete, setShowDelete] = useState(false)
  const [sendingReminders, setSendingReminders] = useState(false)

  const navGroups = getGroupedNav(role)

  const go = (screen: string, tab?: string) => {
    haptics.lightClick()
    onClose()
    setTimeout(() => {
      if (tab) navigation.navigate(screen, { screen: tab })
      else navigation.navigate(screen)
    }, 120)
  }

  const sendReminders = async () => {
    setSendingReminders(true)
    try {
      const data = await api<{
        skipped?: boolean
        reason?: string
        sentEmails?: number
        remindersMarked?: number
        failedEmails?: number
        failures?: { reason?: string }[]
      }>('/api/admin/payments/reminders', { method: 'POST' })
      if (data.skipped) toast.info(data.reason || 'No reminders were sent.')
      else if ((data.sentEmails ?? 0) <= 0) toast.error('No reminder emails were accepted by the mail server.', data.failures?.[0]?.reason)
      else if ((data.failedEmails ?? 0) > 0) toast.info(`Fee reminders partial: ${data.sentEmails} accepted, ${data.failedEmails} failed, ${data.remindersMarked ?? 0} student(s) covered.`)
      else toast.success(`Fee reminders sent: ${data.sentEmails} email(s), ${data.remindersMarked ?? 0} payment record(s) updated.`)
    } catch (e: any) {
      toast.error(e?.message || 'Failed to send payment reminders')
    } finally {
      setSendingReminders(false)
    }
  }

  // Pinned top header with Back button on left, brand in center, and Close button on right
  const HeaderBar = (
    <View style={[styles.headerBar, { borderBottomColor: colors.border }]}>
      <Tap
        accessibilityRole="button"
        accessibilityLabel="Go back"
        onPress={onClose}
        style={[styles.headerBackBtn, { backgroundColor: colors.muted, borderColor: colors.border }]}
      >
        <ArrowLeft size={16} color={colors.foreground} strokeWidth={2.4} />
        <Text style={[styles.headerBackText, { color: colors.foreground }]}>Back</Text>
      </Tap>

      <View style={styles.headerBrandCenter}>
        <Image
          source={require('../../../assets/svr-logo.jpeg')}
          style={[styles.headerLogo, { borderColor: isDark ? 'rgba(255,255,255,0.12)' : 'rgba(0,0,0,0.08)' }]}
          contentFit="contain"
        />
        <View style={{ alignItems: 'flex-start' }}>
          <Text style={styles.headerBrandTitle}>
            <Text style={{ fontWeight: '900', letterSpacing: -0.3 }}>SVR </Text>
            <Text style={{ color: theme.primary, fontWeight: '700' }}>Tuition</Text>
          </Text>
          <Text style={[styles.headerBrandSubtitle, { color: colors.mutedForeground }]}>
            {role.toUpperCase()} PORTAL
          </Text>
        </View>
      </View>

      <Tap
        accessibilityRole="button"
        accessibilityLabel="Close navigation menu"
        onPress={onClose}
        style={[styles.headerCloseBtn, { backgroundColor: colors.muted, borderColor: colors.border }]}
      >
        <X size={18} color={colors.foreground} strokeWidth={2.4} />
      </Tap>
    </View>
  )

  return (
    <>
      <Sheet
        visible={visible}
        onClose={onClose}
        maxHeight="94%"
        headerComponent={HeaderBar}
      >
        {/* Student / User Profile Hero Card at Top */}
        <Tap
          accessibilityRole="button"
          accessibilityLabel="View Profile"
          onPress={() => go('Profile')}
          style={[
            styles.profileHero,
            {
              backgroundColor: isDark ? 'rgba(30, 41, 59, 0.65)' : '#f8fafc',
              borderColor: isDark ? 'rgba(255,255,255,0.08)' : 'rgba(0,0,0,0.08)',
            },
          ]}
        >
          <View style={styles.profileAvatarWrap}>
            <Avatar name={profile?.full_name} email={profile?.email} uri={profile?.avatar_url} size={46} />
            <View style={[styles.roleBadgeDot, { backgroundColor: theme.primary }]} />
          </View>

          <View style={{ flex: 1, minWidth: 0, gap: 2 }}>
            <View style={{ flexDirection: 'row', alignItems: 'center', gap: 6 }}>
              <Text variant="subheading" numberOfLines={1} style={{ fontWeight: '700', textTransform: 'capitalize' }}>
                {profile?.full_name || 'Account'}
              </Text>
              <View style={[styles.roleChip, { backgroundColor: theme.soft }]}>
                <Text style={[styles.roleChipText, { color: theme.primary }]}>
                  {role.toUpperCase()}
                </Text>
              </View>
            </View>
            <Text variant="caption" tone="muted" numberOfLines={1}>
              {profile?.email || 'Logged in user'}
            </Text>
          </View>

          <View
            style={[
              styles.editProfileBtn,
              {
                backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : 'rgba(0,0,0,0.04)',
                borderColor: colors.border,
              },
            ]}
          >
            <Text style={[styles.editProfileText, { color: theme.primary }]}>Edit</Text>
            <ChevronRight size={14} color={theme.primary} />
          </View>
        </Tap>

        {/* Categorized Navigation Groups */}
        <View style={{ gap: spacing.lg }}>
          {navGroups.map((group) => {
            if (!group.items.length) return null
            return (
              <View key={group.title} style={{ gap: 6 }}>
                <Text variant="small" tone="muted" style={styles.sectionHeading}>
                  {group.title}
                </Text>
                <View
                  style={[
                    styles.navGroupCard,
                    {
                      backgroundColor: isDark ? 'rgba(15, 23, 42, 0.5)' : '#ffffff',
                      borderColor: colors.border,
                    },
                  ]}
                >
                  {group.items.map((item, idx) => {
                    const meta = ITEM_META[item.label] || {
                      bg: theme.soft,
                      color: theme.primary,
                      desc: item.description,
                    }
                    const isLast = idx === group.items.length - 1

                    return (
                      <Tap
                        key={item.label}
                        accessibilityRole="button"
                        accessibilityLabel={item.label}
                        onPress={() => go(item.screen, item.tab)}
                        style={[
                          styles.navItemRow,
                          !isLast && { borderBottomWidth: StyleSheet.hairlineWidth, borderBottomColor: colors.border },
                        ]}
                      >
                        <View style={[styles.navIconChip, { backgroundColor: meta.bg }]}>
                          <Icon name={item.icon} size={18} color={meta.color} />
                        </View>
                        <View style={{ flex: 1, gap: 1 }}>
                          <Text variant="subheading" style={{ fontWeight: '600', fontSize: 14 }}>
                            {item.label}
                          </Text>
                          {meta.desc ? (
                            <Text variant="caption" tone="muted" numberOfLines={1}>
                              {meta.desc}
                            </Text>
                          ) : null}
                        </View>
                        <ChevronRight size={16} color={colors.mutedForeground} opacity={0.6} />
                      </Tap>
                    )
                  })}
                </View>
              </View>
            )
          })}
        </View>

        {role === 'parent' ? <ParentExtras /> : null}

        {/* Appearance Settings Card */}
        <View style={{ gap: 6 }}>
          <Text variant="small" tone="muted" style={styles.sectionHeading}>
            PREFERENCES
          </Text>
          <View
            style={[
              styles.prefCard,
              {
                backgroundColor: isDark ? 'rgba(15, 23, 42, 0.5)' : '#ffffff',
                borderColor: colors.border,
              },
            ]}
          >
            <View style={styles.prefRow}>
              <View style={[styles.navIconChip, { backgroundColor: 'rgba(99, 102, 241, 0.12)' }]}>
                {isDark ? <Moon size={18} color="#818cf8" /> : <Sun size={18} color="#6366f1" />}
              </View>
              <View style={{ flex: 1 }}>
                <Text variant="subheading" style={{ fontWeight: '600', fontSize: 14 }}>Appearance</Text>
                <Text variant="caption" tone="muted">Light, dark, or follow device</Text>
              </View>
            </View>
            <Segmented
              value={themePreference}
              options={[
                { value: 'light', label: 'Light' },
                { value: 'dark', label: 'Dark' },
                { value: 'system', label: 'System' },
              ]}
              onChange={(v) => setPreference(v)}
            />
          </View>
        </View>

        {role === 'admin' ? (
          <Button
            title={sendingReminders ? 'Sending reminders…' : 'Send fee reminders now'}
            variant="outline"
            loading={sendingReminders}
            onPress={sendReminders}
            icon={sendingReminders ? <Loader2 size={16} color={colors.foreground} /> : <SendHorizontal size={16} color={colors.foreground} />}
          />
        ) : null}

        {/* Sign Out & Account Management */}
        <View style={{ gap: spacing.md, paddingTop: spacing.xs }}>
          <Button
            title="Sign Out"
            variant="secondary"
            onPress={async () => {
              onClose()
              await signOut()
            }}
            icon={<LogOut size={16} color={colors.secondaryForeground} />}
          />

          {role !== 'admin' ? (
            <Tap
              accessibilityRole="button"
              onPress={() => {
                onClose()
                setTimeout(() => setShowDelete(true), 150)
              }}
              style={styles.deleteRow}
            >
              <Trash2 size={14} color={palette.red[500]} />
              <Text variant="small" style={{ color: palette.red[500], fontWeight: '500' }}>
                Delete Account
              </Text>
            </Tap>
          ) : null}
        </View>
      </Sheet>

      <DeleteAccountDialog visible={showDelete} onClose={() => setShowDelete(false)} />
    </>
  )
}

function ParentExtras() {
  const { profile } = useAuth()
  const { colors, isDark } = useTheme()
  const [students, setStudents] = useState<{ id: string; full_name: string | null }[]>([])

  useEffect(() => {
    if (!profile) return
    ;(async () => {
      const { data: links } = await supabase.from('parent_student').select('student_id').eq('parent_id', profile.id)
      const ids = (links ?? []).map((l: any) => l.student_id)
      if (!ids.length) return
      const { data } = await supabase.from('profiles').select('id, full_name').in('id', ids)
      setStudents((data as any) ?? [])
    })()
  }, [profile])

  return (
    <View style={{ gap: spacing.sm }}>
      <Text variant="small" tone="muted" style={styles.sectionHeading}>
        LINKED STUDENTS
      </Text>
      <View
        style={[
          styles.navGroupCard,
          {
            backgroundColor: isDark ? 'rgba(15, 23, 42, 0.5)' : '#ffffff',
            borderColor: colors.border,
          },
        ]}
      >
        {students.map((s, idx) => (
          <View
            key={s.id}
            style={[
              styles.navItemRow,
              idx < students.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderBottomColor: colors.border },
            ]}
          >
            <View style={[styles.navIconChip, { backgroundColor: 'rgba(217,119,6,0.14)' }]}>
              <GraduationCap size={18} color={palette.amber[600]} />
            </View>
            <Text variant="subheading" style={{ fontWeight: '600', fontSize: 14 }}>{s.full_name}</Text>
          </View>
        ))}
      </View>
      <View style={[styles.notice, { backgroundColor: isDark ? 'rgba(217,119,6,0.15)' : palette.amber[50], borderColor: isDark ? palette.amber[700] : palette.amber[200] }]}>
        <Text variant="small" style={{ color: palette.amber[isDark ? 400 : 700], letterSpacing: 1 }}>VIEW-ONLY ACCESS</Text>
        <Text variant="caption" style={{ color: isDark ? palette.amber[200] : palette.amber[800] }}>Read-only access to child records. Contact admin for changes.</Text>
      </View>
    </View>
  )
}

const styles = StyleSheet.create({
  headerBar: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: spacing.lg,
    paddingVertical: spacing.sm,
    borderBottomWidth: StyleSheet.hairlineWidth,
    minHeight: 52,
  },
  headerBackBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    paddingHorizontal: 12,
    paddingVertical: 7,
    borderRadius: radius.full,
    borderWidth: StyleSheet.hairlineWidth,
    gap: 4,
  },
  headerBackText: {
    fontSize: 13,
    fontWeight: '700',
  },
  headerBrandCenter: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
  },
  headerLogo: {
    width: 24,
    height: 24,
    borderRadius: 6,
    borderWidth: 1,
  },
  headerBrandTitle: {
    fontSize: 15,
  },
  headerBrandSubtitle: {
    fontSize: 9,
    fontWeight: '700',
    letterSpacing: 1,
  },
  headerCloseBtn: {
    width: 34,
    height: 34,
    borderRadius: radius.full,
    borderWidth: StyleSheet.hairlineWidth,
    alignItems: 'center',
    justifyContent: 'center',
  },
  profileHero: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
  },
  profileAvatarWrap: {
    position: 'relative',
  },
  roleBadgeDot: {
    position: 'absolute',
    bottom: -1,
    right: -1,
    width: 12,
    height: 12,
    borderRadius: 6,
    borderWidth: 2,
    borderColor: '#ffffff',
  },
  roleChip: {
    paddingHorizontal: 7,
    paddingVertical: 2,
    borderRadius: radius.full,
  },
  roleChipText: {
    fontSize: 10,
    fontWeight: '800',
    letterSpacing: 0.5,
  },
  editProfileBtn: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 10,
    paddingVertical: 6,
    borderRadius: radius.full,
    borderWidth: StyleSheet.hairlineWidth,
  },
  editProfileText: {
    fontSize: 12,
    fontWeight: '700',
  },
  sectionHeading: {
    fontSize: 11,
    fontWeight: '800',
    letterSpacing: 1.4,
    paddingHorizontal: 4,
  },
  navGroupCard: {
    borderRadius: radius.xl,
    borderWidth: StyleSheet.hairlineWidth,
    overflow: 'hidden',
  },
  navItemRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    paddingHorizontal: spacing.md,
    paddingVertical: 12,
  },
  navIconChip: {
    width: 36,
    height: 36,
    borderRadius: radius.md,
    alignItems: 'center',
    justifyContent: 'center',
  },
  prefCard: {
    borderRadius: radius.xl,
    borderWidth: StyleSheet.hairlineWidth,
    padding: spacing.md,
    gap: spacing.md,
  },
  prefRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
  },
  deleteRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
    paddingVertical: 8,
  },
  notice: {
    padding: spacing.md,
    borderRadius: radius.lg,
    borderWidth: 1,
    gap: 4,
  },
})
