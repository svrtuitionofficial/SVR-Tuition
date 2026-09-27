import React, { useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { AlertTriangle, ArrowRight, Bell, BookOpen, Calendar, CheckCircle2, ClipboardCheck, Clock, FileText, FolderUp, IndianRupee, ListChecks, Megaphone, MessageCircleQuestionMark, MessageSquare, Sparkles, TrendingUp, Users, Zap } from 'lucide-react-native'
import { Badge, Button, Card, CardHeader, ErrorState, IconButton, Screen, SkeletonList, StatGrid, StatTile, Text, useToast } from '../../components/ui'
import { TodayTuitionScheduleWidget } from '../../components/timings/TodayTuitionScheduleWidget'
import { BatchMessageSheet } from './components/BatchMessageSheet'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRupees, getDaysAgoIST, getISTDateParts, getStartOfWeekIST, getTodayIST } from '../../lib/date-utils'
import { isPaidLikePaymentStatus } from '../../lib/payment-status'
import { ROLE_THEME } from '../../navigation/roleNav'
import type { TutorTabProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { TuitionTiming } from '../../types/database'

type BatchSchedule = { days?: string[]; time?: string }
type BatchLite = { id: string; name: string; subject: string; schedule: BatchSchedule | null; is_active: boolean }
type LinkRaw = { batch_id: string; is_primary: boolean; batches: BatchLite | BatchLite[] | null }
type TodayBatch = { id: string; name: string; subject: string; scheduleTime: string; batchId: string }

type Dashboard = {
  activeBatches: BatchLite[]
  totalStudents: number
  pendingReviews: number
  weekAttendance: number
  todayTiming: TuitionTiming | null
  todayBatches: TodayBatch[]
  feeCollectedByMe: number
  feeDue: string[]
  absentStreaks: { name: string; days: number }[]
  openDoubts?: number
}

export default function DashboardScreen({ navigation }: TutorTabProps<'TutorDashboard'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const toast = useToast()
  const uid = profile!.id
  const [broadcastOpen, setBroadcastOpen] = useState(false)
  const tutor = ROLE_THEME.tutor

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Dashboard>(async () => {
    const { data: linksRaw, error: linkErr } = await supabase.from('batch_tutors').select('batch_id, is_primary, batches:batch_id(id, name, subject, schedule, is_active)').eq('tutor_id', uid)
    if (linkErr) throw linkErr
    const links = ((linksRaw || []) as unknown as LinkRaw[]).map((l) => ({ batch_id: l.batch_id, batches: Array.isArray(l.batches) ? l.batches[0] ?? null : l.batches }))
    const activeLinks = links.filter((l) => l.batches?.is_active)
    const batchIds = [...new Set(activeLinks.map((l) => l.batch_id))]
    let totalStudents = 0, pendingReviews = 0, weekAttendance = 0, feeCollectedByMe = 0
    let feeDue: string[] = []
    let absentStreaks: { name: string; days: number }[] = []
    if (batchIds.length > 0) {
      const { month, year } = getISTDateParts(new Date())
      const [enr, rev, att] = await Promise.all([
        supabase.from('enrollments').select('student_id').in('batch_id', batchIds).eq('is_active', true),
        supabase.from('homework_submissions').select('id, grade, homework:homework_id!inner(batch_id)', { count: 'exact' }).is('grade', null).in('homework.batch_id', batchIds),
        supabase.from('attendance').select('id', { count: 'exact' }).in('batch_id', batchIds).gte('date', getStartOfWeekIST()),
      ])
      const studentIds = [...new Set((enr.data || []).map((r) => r.student_id))]
      totalStudents = studentIds.length
      pendingReviews = rev.count || 0
      weekAttendance = att.count || 0
      if (studentIds.length > 0) {
        // Digest inputs: this month's fees (tutor RLS policy) and last 3 weeks of attendance for absentee streaks.
        const [pay, recent, names] = await Promise.all([
          supabase.from('payments').select('student_id, amount, status, paid_by').in('student_id', studentIds).eq('month', month).eq('year', year),
          supabase.from('attendance').select('student_id, date, status').in('batch_id', batchIds).gte('date', getDaysAgoIST(21)).order('date', { ascending: false }),
          supabase.from('profiles').select('id, full_name, email').in('id', studentIds),
        ])
        const nameOf = new Map((names.data || []).map((p) => [p.id, p.full_name || p.email]))
        const paidSet = new Set<string>()
        for (const p of pay.data || []) {
          if (!isPaidLikePaymentStatus(p.status)) continue
          paidSet.add(p.student_id)
          if (p.paid_by === uid) feeCollectedByMe += p.amount
        }
        feeDue = studentIds.filter((id) => !paidSet.has(id)).map((id) => nameOf.get(id) || 'Student').sort()
        // Leading run of 'absent' per student over their most recent class dates.
        const byStudent = new Map<string, { date: string; status: string }[]>()
        for (const a of recent.data || []) byStudent.set(a.student_id, [...(byStudent.get(a.student_id) || []), a])
        for (const [id, rows] of byStudent) {
          const seen = new Set<string>()
          let days = 0
          for (const r of rows) { if (seen.has(r.date)) continue; seen.add(r.date); if (r.status === 'absent') days++; else break }
          if (days >= 2) absentStreaks.push({ name: nameOf.get(id) || 'Student', days })
        }
        absentStreaks.sort((a, b) => b.days - a.days)
      }
    }
    const { data: todayTiming } = await supabase.from('tuition_timings').select('*').eq('date', getTodayIST()).is('batch_id', null).maybeSingle()
    const { day, month, year } = getISTDateParts(new Date())
    const todayName = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'][new Date(Date.UTC(year, month - 1, day, 12)).getUTCDay()]
    const todayBatches: TodayBatch[] = activeLinks.flatMap((l) => {
      if (!l.batches) return []
      const schedule = (l.batches.schedule || {}) as BatchSchedule
      if (!(schedule.days || []).map((d) => String(d).toLowerCase()).includes(todayName)) return []
      return [{ id: l.batches.id, name: l.batches.name, subject: l.batches.subject, scheduleTime: schedule.time || 'Time TBD', batchId: l.batch_id }]
    })
    // RLS scopes doubts to this tutor's batches; a missing table (migration not applied) just reads as 0.
    const { count: openDoubts } = await supabase.from('doubts').select('id', { count: 'exact', head: true }).eq('status', 'open')
    return { activeBatches: activeLinks.map((l) => l.batches!), totalStudents, pendingReviews, weekAttendance, todayTiming: (todayTiming as TuitionTiming | null) ?? null, todayBatches, feeCollectedByMe, feeDue, absentStreaks, openDoubts: openDoubts ?? 0 }
  }, { cacheKey: `tutor-dashboard:v3:${uid}`, deps: [uid] })

  const firstName = profile?.full_name?.split(' ')[0] || 'Tutor'

  const activeBatches = data?.activeBatches || []
  const todayBatches = data?.todayBatches || []
  const feeDue = data?.feeDue || []
  const absentStreaks = data?.absentStreaks || []
  const feeCollectedByMe = data?.feeCollectedByMe || 0
  const openDoubts = data?.openDoubts || 0
  const pendingReviews = data?.pendingReviews || 0
  const weekAttendance = data?.weekAttendance || 0
  const totalStudents = data?.totalStudents || 0
  const todayTiming = data?.todayTiming ?? null

  const quickActions = [
    { title: 'Tuition Timings', description: 'Daily Morning/Evening', icon: Clock, color: palette.emerald[600], onPress: () => navigation.navigate('TutorTimings') },
    { title: 'Attendance Register', description: 'Daily tracking', icon: ClipboardCheck, color: palette.blue[600], onPress: () => navigation.navigate('TutorAttendance') },
    { title: 'Collect Fees', description: 'Cash / GPay entry', icon: IndianRupee, color: palette.green[600], onPress: () => navigation.navigate('TutorFees') },
    { title: 'Class Materials', description: 'Share notes & PDFs', icon: FolderUp, color: palette.teal[600], onPress: () => navigation.navigate('TutorMaterials') },
    { title: 'Publish Test', description: 'Share assessments', icon: FileText, color: palette.cyan[600], onPress: () => navigation.navigate('TutorTestPaperUpload') },
    { title: 'Review Homework', description: 'Grade submissions', icon: BookOpen, color: palette.indigo[600], onPress: () => navigation.navigate('TutorTabs', { screen: 'TutorHomework' }) },
    { title: 'Student Messages', description: 'Communication', icon: MessageSquare, color: palette.amber[600], onPress: () => navigation.navigate('TutorTabs', { screen: 'TutorMessages' }) },
    { title: 'Quiz Builder', description: 'Publish timed quizzes', icon: ListChecks, color: palette.violet[600], onPress: () => navigation.navigate('TutorQuizBuilder') },
    { title: 'Doubt Desk', description: openDoubts ? `${openDoubts} open` : 'Answer doubts', icon: MessageCircleQuestionMark, color: palette.teal[600], onPress: () => navigation.navigate('Doubts') },
    { title: 'Message Batch', description: 'Batch broadcast', icon: Megaphone, color: palette.pink[600], onPress: () => { if (!activeBatches.length) { toast.error('No active batches found'); return } setBroadcastOpen(true) } },
  ]

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={[styles.hero, { backgroundColor: tutor.primary }]}>
        <View style={styles.rowBetween}>
          <View style={styles.pill}><Sparkles size={12} color={palette.white} /><Text variant="small" tone="inverse">Tutor Operations Console</Text></View>
          <IconButton label="Notifications" onPress={() => navigation.navigate('Notifications')} size={40}><Bell size={20} color={palette.white} /></IconButton>
        </View>
        <Text variant="title" tone="inverse">Welcome back, {firstName}</Text>
        <Text variant="caption" style={{ color: 'rgba(255,255,255,0.85)' }}>Monitor your assigned batches, student activity, attendance logs, and pending reviews from a single workspace.</Text>
      </View>

      {loading && !data ? <SkeletonList count={4} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : data ? (
        <>
          <StatGrid>
            <StatTile label="My Batches" value={activeBatches.length} icon={<Calendar size={20} color={palette.slate[600]} />} color={palette.slate[600]} sub={`${todayBatches.length} today`} />
            <StatTile label="Total Students" value={totalStudents} icon={<Users size={20} color={tutor.primary} />} color={tutor.primary} sub="Across assigned batches" />
            <StatTile label="Today's Classes" value={todayBatches.length} icon={<Clock size={20} color={todayBatches.length > 0 ? palette.indigo[600] : palette.slate[500]} />} color={todayBatches.length > 0 ? palette.indigo[600] : palette.slate[500]} sub={todayBatches.length > 0 ? 'Schedule in progress' : 'No classes scheduled'} />
            <StatTile label="Pending Reviews" value={pendingReviews} icon={<FileText size={20} color={pendingReviews > 0 ? palette.rose[600] : palette.emerald[600]} />} color={pendingReviews > 0 ? palette.rose[600] : palette.emerald[600]} sub={pendingReviews > 0 ? 'Needs attention' : 'All reviewed'} />
            <StatTile label="Fees Collected" value={formatRupees(feeCollectedByMe)} icon={<IndianRupee size={20} color={palette.green[600]} />} color={palette.green[600]} sub={`${feeDue.length} student${feeDue.length === 1 ? '' : 's'} due this month`} onPress={() => navigation.navigate('TutorFees')} />
            <StatTile label="Open Doubts" value={openDoubts} icon={<MessageCircleQuestionMark size={20} color={openDoubts ? palette.teal[600] : palette.slate[500]} />} color={openDoubts ? palette.teal[600] : palette.slate[500]} sub={openDoubts ? 'Students waiting' : 'Queue clear'} onPress={() => navigation.navigate('Doubts')} />
          </StatGrid>

          <TodayTuitionScheduleWidget timing={todayTiming} role="tutor" onManage={() => navigation.navigate('TutorTimings')} />

          {activeBatches.length === 0 ? (
            <Card style={{ borderColor: palette.amber[200], backgroundColor: isDark ? 'rgba(245,158,11,0.08)' : palette.amber[50] }}>
              <Text variant="subheading" style={{ color: isDark ? palette.amber[400] : palette.amber[700] }}>No active batches are linked to your tutor account.</Text>
              <Text variant="caption" tone="muted" style={{ marginTop: 4 }}>Ask an admin to assign you through the linking center so students and classes appear here.</Text>
            </Card>
          ) : todayBatches.length > 0 ? (
            <Card style={{ borderColor: isDark ? 'rgba(99,102,241,0.4)' : palette.indigo[200], backgroundColor: isDark ? 'rgba(99,102,241,0.08)' : palette.indigo[50] }}>
              <CardHeader title="Today's Classes" subtitle="Schedule in progress" />
              <View style={{ gap: spacing.sm }}>
                {todayBatches.map((b) => (
                  <View key={b.id} style={[styles.classTile, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
                    <View style={{ flex: 1 }}>
                      <Text variant="subheading" numberOfLines={1}>{b.name}</Text>
                      <Text variant="caption" tone="muted">{b.subject}</Text>
                      <Text variant="small" style={{ color: palette.indigo[600], marginTop: 2 }}>{b.scheduleTime}</Text>
                    </View>
                    <View style={{ gap: 6 }}>
                      <Button title="Quick mark" size="sm" onPress={() => navigation.navigate('TutorAttendance', { batchId: b.batchId, preset: 'present' })} icon={<Zap size={14} color={palette.white} />} style={{ backgroundColor: palette.indigo[600] }} />
                      <Button title="Open" size="sm" variant="outline" onPress={() => navigation.navigate('TutorAttendance', { batchId: b.batchId })} iconRight={<ArrowRight size={14} color={colors.foreground} />} />
                    </View>
                  </View>
                ))}
              </View>
            </Card>
          ) : (
            <Card><Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>No classes are scheduled for today in your assigned batches.</Text></Card>
          )}

          <Text variant="heading">Quick Actions</Text>
          <View style={styles.actionGrid}>
            {quickActions.map((a) => (
              <Pressable key={a.title} onPress={a.onPress} accessibilityRole="button" style={({ pressed }) => [styles.action, { backgroundColor: colors.card, borderColor: colors.cardBorder, opacity: pressed ? 0.85 : 1 }]}>
                <View style={[styles.actionIcon, { backgroundColor: `${a.color}1f` }]}><a.icon size={20} color={a.color} /></View>
                <Text variant="label" numberOfLines={2}>{a.title}</Text>
                <Text variant="small" tone="muted" numberOfLines={1}>{a.description}</Text>
              </Pressable>
            ))}
          </View>

          <Card>
            <CardHeader title="Pending Tasks" right={<Badge label={`${pendingReviews} pending`} tone={pendingReviews > 0 ? 'destructive' : 'success'} />} />
            {pendingReviews > 0 ? (
              <View style={[styles.classTile, { backgroundColor: isDark ? 'rgba(244,63,94,0.1)' : palette.rose[50], borderColor: isDark ? 'rgba(244,63,94,0.35)' : palette.rose[200] }]}>
                <View style={{ flex: 1 }}>
                  <Text variant="subheading">{pendingReviews} Homework Submissions</Text>
                  <Text variant="caption" tone="muted">Waiting for your review</Text>
                </View>
                <Button title="Review Now" size="sm" onPress={() => navigation.navigate('TutorTabs', { screen: 'TutorHomework' })} style={{ backgroundColor: palette.rose[600] }} />
              </View>
            ) : (
              <View style={styles.rowBetween}>
                <CheckCircle2 size={22} color={palette.emerald[600]} />
                <View style={{ flex: 1 }}>
                  <Text variant="subheading">All caught up!</Text>
                  <Text variant="caption" tone="muted">No pending reviews right now.</Text>
                </View>
              </View>
            )}
          </Card>

          <Card>
            <CardHeader title="This Week's Digest" subtitle="What needs a nudge" right={<AlertTriangle size={18} color={absentStreaks.length || feeDue.length || pendingReviews ? palette.amber[600] : colors.mutedForeground} />} />
            <View style={{ gap: spacing.sm }}>
              <Pressable onPress={() => navigation.navigate('TutorAttendance')} style={[styles.digestRow, { backgroundColor: colors.surface }]}>
                <View style={{ flex: 1 }}>
                  <Text variant="label">Absentee streaks</Text>
                  <Text variant="small" tone="muted" numberOfLines={2}>{absentStreaks.length === 0 ? 'No one absent 2+ classes in a row' : absentStreaks.slice(0, 4).map((s) => `${s.name} (${s.days})`).join(', ') + (absentStreaks.length > 4 ? ` +${absentStreaks.length - 4}` : '')}</Text>
                </View>
                <Badge label={String(absentStreaks.length)} tone={absentStreaks.length ? 'destructive' : 'success'} />
              </Pressable>
              <Pressable onPress={() => navigation.navigate('TutorFees')} style={[styles.digestRow, { backgroundColor: colors.surface }]}>
                <View style={{ flex: 1 }}>
                  <Text variant="label">Unpaid fees this month</Text>
                  <Text variant="small" tone="muted" numberOfLines={2}>{feeDue.length === 0 ? 'Everyone has paid' : feeDue.slice(0, 4).join(', ') + (feeDue.length > 4 ? ` +${feeDue.length - 4}` : '')}</Text>
                </View>
                <Badge label={String(feeDue.length)} tone={feeDue.length ? 'warning' : 'success'} />
              </Pressable>
              <Pressable onPress={() => navigation.navigate('TutorTabs', { screen: 'TutorHomework' })} style={[styles.digestRow, { backgroundColor: colors.surface }]}>
                <View style={{ flex: 1 }}>
                  <Text variant="label">Ungraded submissions</Text>
                  <Text variant="small" tone="muted">{pendingReviews === 0 ? 'Inbox zero' : `${pendingReviews} waiting for marks`}</Text>
                </View>
                <Badge label={String(pendingReviews)} tone={pendingReviews ? 'destructive' : 'success'} />
              </Pressable>
            </View>
          </Card>

          <Card>
            <CardHeader title="Weekly Activity" right={<TrendingUp size={18} color={colors.mutedForeground} />} />
            <View style={styles.rowBetween}>
              <View style={[styles.metric, { backgroundColor: colors.surface }]}>
                <Text variant="title">{weekAttendance}</Text>
                <Text variant="small" tone="muted">Attendance Entries</Text>
              </View>
              <View style={[styles.metric, { backgroundColor: colors.surface }]}>
                <Text variant="title">{totalStudents}</Text>
                <Text variant="small" tone="muted">Active Students</Text>
              </View>
            </View>
          </Card>

          <BatchMessageSheet visible={broadcastOpen} onClose={() => setBroadcastOpen(false)} batches={activeBatches.map((b) => ({ id: b.id, name: b.name }))} />
        </>
      ) : null}
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, padding: spacing.xl, gap: spacing.sm },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 6, alignSelf: 'flex-start', paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full, backgroundColor: 'rgba(255,255,255,0.2)' },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.md },
  classTile: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  actionGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.md },
  action: { flexGrow: 1, flexBasis: '46%', padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: 4, minHeight: 100 },
  actionIcon: { width: 40, height: 40, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center', marginBottom: 4 },
  metric: { flex: 1, padding: spacing.md, borderRadius: radius.lg, alignItems: 'center' },
  digestRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderRadius: radius.md },
})
