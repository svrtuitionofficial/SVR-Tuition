import React from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { Activity, ArrowRight, BarChart3, Calendar, Clock, CreditCard, FileSpreadsheet, IndianRupee, Link2, UserCog, Users } from 'lucide-react-native'
import { Card, CardHeader, ErrorState, KeyValue, Screen, SkeletonList, StatGrid, StatTile, Text } from '../../components/ui'
import { TodayTuitionScheduleWidget } from '../../components/timings/TodayTuitionScheduleWidget'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRupees, getISTDateParts, getStartOfMonthIST, getTodayIST } from '../../lib/date-utils'
import { ROLE_THEME } from '../../navigation/roleNav'
import type { AdminTabProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { TuitionTiming } from '../../types/database'

type Dashboard = { students: number; tutors: number; batches: number; monthRevenue: number; todayTiming: TuitionTiming | null }

export default function DashboardScreen({ navigation }: AdminTabProps<'AdminDashboard'>) {
  const { colors, isDark } = useTheme()
  const admin = ROLE_THEME.admin

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Dashboard>(async () => {
    const { year, month } = getISTDateParts(new Date())
    const monthStart = `${getStartOfMonthIST()}T00:00:00+05:30`
    const nextY = month === 12 ? year + 1 : year
    const nextM = month === 12 ? 1 : month + 1
    const nextMonthStart = `${nextY}-${String(nextM).padStart(2, '0')}-01T00:00:00+05:30`
    const [students, tutors, batches, payments, timing] = await Promise.all([
      supabase.from('profiles').select('id', { count: 'exact', head: true }).eq('role', 'student'),
      supabase.from('profiles').select('id', { count: 'exact', head: true }).eq('role', 'tutor'),
      supabase.from('batches').select('id', { count: 'exact', head: true }).eq('is_active', true),
      supabase.from('payments').select('amount, month, year, paid_at, created_at').eq('status', 'paid'),
      supabase.from('tuition_timings').select('*').eq('date', getTodayIST()).is('batch_id', null).maybeSingle(),
    ])
    const firstError = students.error || tutors.error || batches.error || payments.error
    if (firstError) throw firstError
    const monthRevenue = (payments.data || [])
      .filter((p) => (p.month === month && p.year === year) || (p.paid_at && p.paid_at >= monthStart && p.paid_at < nextMonthStart))
      .reduce((sum, p) => sum + (p.amount || 0), 0)
    return {
      students: students.count || 0,
      tutors: tutors.count || 0,
      batches: batches.count || 0,
      monthRevenue,
      todayTiming: (timing.data as TuitionTiming | null) ?? null,
    }
  }, { cacheKey: 'admin-dashboard' })

  const utilities = [
    { label: 'Analytics', icon: BarChart3, onPress: () => navigation.navigate('AdminAnalytics') },
    { label: 'Exports', icon: FileSpreadsheet, onPress: () => navigation.navigate('AdminSheets') },
    { label: 'Link Audit', icon: Link2, onPress: () => navigation.navigate('AdminLinking') },
  ]
  const coreActions = [
    { title: 'Tuition Timings', description: 'Morning & Evening schedule', icon: Clock, color: palette.emerald[600], onPress: () => navigation.navigate('AdminTimings') },
    { title: 'Students', description: 'Admissions and profiles', icon: Users, color: palette.blue[600], onPress: () => navigation.navigate('AdminTabs', { screen: 'AdminStudents' }) },
    { title: 'Tutors', description: 'Availability and records', icon: UserCog, color: palette.teal[600], onPress: () => navigation.navigate('AdminTabs', { screen: 'AdminTutors' }) },
    { title: 'Batches', description: 'Timetable and roster', icon: Calendar, color: palette.indigo[600], onPress: () => navigation.navigate('AdminTabs', { screen: 'AdminBatches' }) },
    { title: 'Payments', description: 'Collections and dues', icon: CreditCard, color: palette.amber[600], onPress: () => navigation.navigate('AdminTabs', { screen: 'AdminPayments' }) },
  ]

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={[styles.hero, { backgroundColor: admin.primary }]}>
        <View style={styles.pill}><Text variant="small" tone="inverse" style={{ letterSpacing: 1 }}>ADMIN COMMAND CENTER</Text></View>
        <Text variant="title" tone="inverse">SVR Tuition Admin</Text>
        <Text variant="caption" style={{ color: 'rgba(255,255,255,0.85)' }}>Monitor admissions, tutoring capacity, batch activity, and collections in one streamlined mobile view.</Text>
        <View style={styles.utilRow}>
          {utilities.map((u) => (
            <Pressable key={u.label} onPress={u.onPress} accessibilityRole="button" style={({ pressed }) => [styles.util, { opacity: pressed ? 0.8 : 1 }]}>
              <u.icon size={18} color={palette.white} />
              <Text variant="small" tone="inverse">{u.label}</Text>
            </Pressable>
          ))}
        </View>
      </View>

      {loading && !data ? <SkeletonList count={4} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : data ? (
        <>
          <StatGrid>
            <StatTile label="Students" value={data.students} sub="Active admissions" color={palette.blue[600]} icon={<Users size={20} color={palette.blue[600]} />} onPress={() => navigation.navigate('AdminTabs', { screen: 'AdminStudents' })} />
            <StatTile label="Tutors" value={data.tutors} sub="Teaching workforce" color={palette.emerald[600]} icon={<UserCog size={20} color={palette.emerald[600]} />} onPress={() => navigation.navigate('AdminTabs', { screen: 'AdminTutors' })} />
            <StatTile label="Batches" value={data.batches} sub="Running currently" color={palette.indigo[600]} icon={<Calendar size={20} color={palette.indigo[600]} />} onPress={() => navigation.navigate('AdminTabs', { screen: 'AdminBatches' })} />
            <StatTile label="This Month" value={formatRupees(data.monthRevenue)} sub="Collected revenue" color={palette.amber[600]} icon={<IndianRupee size={20} color={palette.amber[600]} />} onPress={() => navigation.navigate('AdminTabs', { screen: 'AdminPayments' })} />
          </StatGrid>

          <TodayTuitionScheduleWidget timing={data.todayTiming} role="admin" onManage={() => navigation.navigate('AdminTimings')} />

          <Card>
            <CardHeader title="Core Actions" subtitle="High-frequency workflows optimized for mobile speed." right={<Activity size={18} color={colors.mutedForeground} />} />
            <View style={styles.actionGrid}>
              {coreActions.map((a) => (
                <Pressable key={a.title} onPress={a.onPress} accessibilityRole="button" style={({ pressed }) => [styles.action, { backgroundColor: colors.surface, borderColor: colors.cardBorder, opacity: pressed ? 0.85 : 1 }]}>
                  <View style={[styles.actionIcon, { backgroundColor: `${a.color}1f` }]}><a.icon size={20} color={a.color} /></View>
                  <Text variant="label" numberOfLines={2}>{a.title}</Text>
                  <Text variant="small" tone="muted" numberOfLines={2}>{a.description}</Text>
                </Pressable>
              ))}
            </View>
          </Card>

          <Card>
            <CardHeader title="Institution Snapshot" />
            <KeyValue label="Students managed" value={String(data.students)} />
            <KeyValue label="Tutors available" value={String(data.tutors)} />
            <KeyValue label="Active batches" value={String(data.batches)} />
            <Pressable onPress={() => navigation.navigate('AdminAnalytics')} accessibilityRole="link" style={styles.link}>
              <Text variant="label" tone="primary">Open detailed analytics</Text><ArrowRight size={14} color={colors.primary} />
            </Pressable>
          </Card>

          <Card>
            <CardHeader title="Collections Overview" />
            <View style={[styles.panel, { backgroundColor: isDark ? 'rgba(245,158,11,0.12)' : palette.amber[50], borderColor: isDark ? 'rgba(245,158,11,0.4)' : palette.amber[200] }]}>
              <Text variant="small" style={{ color: isDark ? palette.amber[400] : palette.amber[700], letterSpacing: 1 }}>MONTH TO DATE</Text>
              <Text variant="display" style={{ color: isDark ? palette.amber[400] : palette.amber[700] }}>{formatRupees(data.monthRevenue)}</Text>
              <Text variant="small" tone="muted">Based on payments marked as paid in the current month.</Text>
            </View>
            <Pressable onPress={() => navigation.navigate('AdminTabs', { screen: 'AdminPayments' })} accessibilityRole="link" style={styles.link}>
              <Text variant="label" tone="primary">Review payment records</Text><ArrowRight size={14} color={colors.primary} />
            </Pressable>
          </Card>
        </>
      ) : null}
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, padding: spacing.xl, gap: spacing.sm },
  pill: { alignSelf: 'flex-start', paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full, backgroundColor: 'rgba(255,255,255,0.2)' },
  utilRow: { flexDirection: 'row', gap: spacing.sm, marginTop: spacing.sm },
  util: { flex: 1, alignItems: 'center', gap: 4, paddingVertical: spacing.md, borderRadius: radius.lg, backgroundColor: 'rgba(255,255,255,0.16)', borderWidth: 1, borderColor: 'rgba(255,255,255,0.25)' },
  actionGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  action: { flexGrow: 1, flexBasis: '46%', padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: 2, minHeight: 100 },
  actionIcon: { width: 38, height: 38, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center', marginBottom: 4 },
  link: { flexDirection: 'row', alignItems: 'center', gap: 6, marginTop: spacing.sm, minHeight: 44 },
  panel: { padding: spacing.lg, borderRadius: radius.lg, borderWidth: 1, gap: 4 },
})
