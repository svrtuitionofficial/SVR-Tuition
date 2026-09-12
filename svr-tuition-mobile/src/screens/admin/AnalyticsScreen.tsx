import React, { useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { ArrowDownRight, ArrowUpRight, BarChart3, Download, MessageCircleQuestionMark, RefreshCw, Send, ShieldAlert, TrendingDown, TrendingUp } from 'lucide-react-native'
import { Badge, Card, CardHeader, ErrorState, LoadingState, Screen, Text, useToast, Button } from '../../components/ui'
import { useAsyncData } from '../../hooks/useAsyncData'
import { api, ApiError } from '../../lib/api'
import { loadChurnRisk, type StudentRisk } from '../../lib/churn-risk'
import { confirm } from '../../lib/confirm'
import { formatRupees, getTodayIST } from '../../lib/date-utils'
import { supabase } from '../../lib/supabase'
import type { AdminScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import { exportData, type ExportType } from './lib/csv-export'

type Stats = { totalStudents: number; activeStudents: number; totalTutors: number; activeTutors: number; totalBatches: number; activeBatches: number; pendingPayments: number; totalPendingAmount: number; todayAttendanceRate: number; recentEnrollments: number; recentHomework: number; recentMessages: number }
type Trend = { date: string; active_students: number; attendance_rate: number | null; payments_collected: number; new_enrollments: number }
type Data = { stats: Stats; analytics: Trend[] }

const EXPORTS: { type: ExportType; label: string; color: string }[] = [
  { type: 'students', label: 'Students', color: palette.cyan[600] }, { type: 'tutors', label: 'Tutors', color: palette.emerald[600] }, { type: 'attendance', label: 'Attendance', color: palette.green[600] },
  { type: 'payments', label: 'Payments', color: palette.amber[600] }, { type: 'marks', label: 'Results', color: palette.indigo[600] }, { type: 'analytics', label: 'Analytics', color: palette.blue[600] },
]
const rateColor = (r: number) => (r >= 80 ? palette.green[600] : r >= 60 ? palette.amber[500] : palette.red[500])
const pct = (a: number, b: number) => (b > 0 ? Math.round((a / b) * 100) : 0)

async function loadAnalytics(): Promise<Data> {
  const head = { count: 'exact' as const, head: true }
  const [ts, as, tt, at, tb, ab, pend] = await Promise.all([
    supabase.from('profiles').select('*', head).eq('role', 'student'),
    supabase.from('profiles').select('*', head).eq('role', 'student').eq('is_active', true),
    supabase.from('profiles').select('*', head).eq('role', 'tutor'),
    supabase.from('profiles').select('*', head).eq('role', 'tutor').eq('is_active', true),
    supabase.from('batches').select('*', head),
    supabase.from('batches').select('*', head).eq('is_active', true),
    supabase.from('payments').select('amount').eq('status', 'pending'),
  ])
  const firstErr = [ts, as, tt, at, tb, ab, pend].find((r) => r.error)?.error
  if (firstErr) throw firstErr
  const { data: att } = await supabase.from('attendance').select('status').eq('date', getTodayIST())
  const total = att?.length || 0
  const present = (att || []).filter((a) => a.status === 'present').length
  const weekAgo = new Date(Date.now() - 7 * 86400000).toISOString()
  const [enr, hw, msg] = await Promise.all([
    supabase.from('enrollments').select('*', head).gte('enrolled_at', weekAgo),
    supabase.from('homework_submissions').select('*', head).gte('submitted_at', weekAgo),
    supabase.from('messages').select('*', head).gte('created_at', weekAgo),
  ])
  const { data: trend, error: trendErr } = await supabase.from('analytics_daily').select('date, active_students, attendance_rate, payments_collected, new_enrollments').order('date', { ascending: false }).limit(30)
  if (trendErr) throw trendErr
  return {
    stats: {
      totalStudents: ts.count || 0, activeStudents: as.count || 0, totalTutors: tt.count || 0, activeTutors: at.count || 0, totalBatches: tb.count || 0, activeBatches: ab.count || 0,
      pendingPayments: pend.data?.length || 0, totalPendingAmount: (pend.data || []).reduce((s, p) => s + (p.amount || 0), 0),
      todayAttendanceRate: total > 0 ? (present / total) * 100 : 0, recentEnrollments: enr.count || 0, recentHomework: hw.count || 0, recentMessages: msg.count || 0,
    },
    analytics: ((trend || []) as Trend[]).reverse(),
  }
}

async function loadRisk(): Promise<{ risks: StudentRisk[]; names: Record<string, string> }> {
  const risks = await loadChurnRisk()
  const ids = risks.map((r) => r.studentId)
  const names: Record<string, string> = {}
  for (let i = 0; i < ids.length; i += 200) {
    const { data } = await supabase.from('profiles').select('id, full_name, email').in('id', ids.slice(i, i + 200))
    for (const p of data || []) names[p.id] = p.full_name || p.email
  }
  return { risks, names }
}

export default function AnalyticsScreen({ navigation }: AdminScreenProps<'AdminAnalytics'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(loadAnalytics, { cacheKey: 'admin-analytics' })
  const risk = useAsyncData(loadRisk, { cacheKey: 'admin-churn-risk' })
  const [refreshingAnalytics, setRefreshingAnalytics] = useState(false)
  const [exporting, setExporting] = useState<ExportType | null>(null)
  const [showAllRisk, setShowAllRisk] = useState(false)
  const [sendingDigest, setSendingDigest] = useState(false)

  const sendDigest = async () => {
    if (!(await confirm('Send this week\'s progress digest (attendance, homework, tests, fees) to every student and linked parent now? It also goes out automatically every Sunday.', { title: 'Send weekly digest', confirmLabel: 'Send now' }))) return
    setSendingDigest(true)
    try {
      const r = await api<{ students?: number; notifications?: number; pushSent?: number }>('/api/admin/engagement', { body: { job: 'digest' } })
      toast.success(`Digest sent for ${r.students ?? 0} student(s): ${r.notifications ?? 0} alerts, ${r.pushSent ?? 0} push delivered`)
    } catch (e) {
      toast.error(e instanceof ApiError && e.message ? e.message : 'Failed to send weekly digest')
    } finally { setSendingDigest(false) }
  }

  const refreshAnalytics = async () => {
    setRefreshingAnalytics(true)
    try {
      const { error } = await supabase.rpc('update_daily_analytics')
      if (error) throw error
      await refetch()
      toast.success('Analytics refreshed successfully')
    } catch (e) { console.error(e); toast.error('Failed to refresh analytics') } finally { setRefreshingAnalytics(false) }
  }

  const runExport = async (type: ExportType) => {
    setExporting(type)
    try { await exportData(type); toast.success(`${type.charAt(0).toUpperCase() + type.slice(1)} exported successfully`) } catch (e) { console.error(e); toast.error('Failed to export data. Please try again.') } finally { setExporting(null) }
  }

  const s = data?.stats
  const rate = s?.todayAttendanceRate ?? 0
  const rc = rateColor(rate)
  const metric = (title: string, value: string, subtitle: string, badge: string, up: boolean, color: string) => (
    <View key={title} style={[styles.metric, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
      <View style={styles.rowBetween}>
        <Text variant="small" tone="muted">{title}</Text>
        <View style={[styles.badge, { backgroundColor: `${color}22` }]}>{up ? <ArrowUpRight size={12} color={color} /> : <ArrowDownRight size={12} color={color} />}<Text variant="small" style={{ color }}>{badge}</Text></View>
      </View>
      <Text variant="title" numberOfLines={1} adjustsFontSizeToFit>{value}</Text>
      <Text variant="small" tone="muted">{subtitle}</Text>
    </View>
  )
  const pulseTile = (label: string, value: number) => (
    <View key={label} style={[styles.pulse, { backgroundColor: colors.surface }]}>
      <Text variant="heading">{value}</Text>
      <Text variant="small" tone="muted" numberOfLines={2}>{label}</Text>
      <Text variant="small" tone="muted">Last 7 days</Text>
    </View>
  )

  return (
    <Screen refreshing={refreshing} onRefresh={() => { risk.refetch(); return refresh() }}>
      <View style={[styles.hero, { backgroundColor: palette.cyan[600] }]}>
        <Text variant="small" tone="inverse" style={{ letterSpacing: 1 }}>ADMIN INSIGHTS</Text>
        <View style={styles.rowGap}><BarChart3 size={22} color={palette.white} /><Text variant="title" tone="inverse">Analytics Dashboard</Text></View>
        <Text variant="caption" style={{ color: 'rgba(255,255,255,0.85)' }}>Live academic and payment performance snapshot with export-ready reports.</Text>
        <Button title={refreshingAnalytics ? 'Refreshing...' : 'Refresh Analytics'} variant="secondary" size="sm" onPress={refreshAnalytics} loading={refreshingAnalytics} icon={<RefreshCw size={14} color={colors.secondaryForeground} />} style={{ alignSelf: 'flex-start', marginTop: spacing.xs }} />
      </View>

      {loading && !data ? <LoadingState label="Loading analytics dashboard..." /> : error && !data ? <ErrorState error={error} onRetry={refetch} title="Unable to load analytics right now" /> : s ? (
        <>
          <View style={styles.grid}>
            {metric('Students', String(s.activeStudents), `of ${s.totalStudents} active`, `${pct(s.activeStudents, s.totalStudents)}%`, true, palette.cyan[600])}
            {metric('Tutors', String(s.activeTutors), `of ${s.totalTutors} active`, `${pct(s.activeTutors, s.totalTutors)}%`, true, palette.emerald[600])}
            {metric('Batches', String(s.activeBatches), `of ${s.totalBatches} active`, `${pct(s.activeBatches, s.totalBatches)}%`, true, palette.amber[600])}
            {metric('Pending Fees', formatRupees(s.totalPendingAmount), `${s.pendingPayments} payment(s)`, String(s.pendingPayments), false, palette.rose[600])}
          </View>

          <Card>
            <CardHeader title="Operations Pulse" />
            <Text variant="small" tone="muted">Today's Attendance</Text>
            <View style={styles.rowGap}>
              <Text variant="display" style={{ color: rc }}>{rate.toFixed(1)}%</Text>
              {rate >= 80 ? <TrendingUp size={22} color={rc} /> : <TrendingDown size={22} color={rc} />}
            </View>
            <View style={[styles.track, { backgroundColor: colors.muted }]}><View style={[styles.bar, { width: `${Math.min(100, Math.max(0, rate))}%`, backgroundColor: rc }]} /></View>
            <View style={[styles.grid, { marginTop: spacing.md }]}>
              {pulseTile('New Enrollments', s.recentEnrollments)}
              {pulseTile('Homework Submitted', s.recentHomework)}
              {pulseTile('Messages Sent', s.recentMessages)}
            </View>
          </Card>

          <Card>
            <CardHeader title="Fee Risk Snapshot" />
            <Text variant="small" tone="muted">Pending Amount</Text>
            <Text variant="title" style={{ color: isDark ? palette.rose[400] : palette.rose[600] }}>{formatRupees(s.totalPendingAmount)}</Text>
            <Text variant="small" tone="muted" style={{ marginTop: spacing.sm }}>Pending Payments</Text>
            <Text variant="heading">{s.pendingPayments}</Text>
            <View style={[styles.note, { borderColor: colors.border }]}><Text variant="small" tone="muted">Run reminders from the Payments page to follow up with students who still have unpaid fees.</Text></View>
          </Card>

          <Card>
            <CardHeader title="Dropout Risk Radar" subtitle="Attendance drop, missed homework, low scores, overdue fees" right={risk.data ? <Badge label={`${risk.data.risks.length} flagged`} tone={risk.data.risks.length ? 'warning' : 'success'} /> : undefined} />
            {risk.loading && !risk.data ? <LoadingState label="Scanning students..." /> : risk.error && !risk.data ? (
              <Text variant="small" tone="muted">Could not compute risk right now. Pull to refresh.</Text>
            ) : !risk.data?.risks.length ? (
              <Text variant="small" tone="muted">No students show warning signs. 🎉</Text>
            ) : (
              <View style={{ gap: spacing.sm }}>
                {(showAllRisk ? risk.data.risks : risk.data.risks.slice(0, 8)).map((r) => {
                  const high = r.flags.length >= 2
                  return (
                    <View key={r.studentId} style={[styles.riskRow, { borderColor: colors.border }]}>
                      <ShieldAlert size={18} color={high ? palette.rose[500] : palette.amber[500]} />
                      <View style={{ flex: 1 }}>
                        <Text variant="label" numberOfLines={1}>{risk.data!.names[r.studentId] || 'Student'}</Text>
                        <Text variant="small" tone="muted">{r.reasons.join(' · ')}</Text>
                      </View>
                      <Badge label={high ? 'High' : 'Watch'} tone={high ? 'destructive' : 'warning'} />
                    </View>
                  )
                })}
                {risk.data.risks.length > 8 ? <Button title={showAllRisk ? 'Show fewer' : `Show all ${risk.data.risks.length}`} size="sm" variant="ghost" onPress={() => setShowAllRisk((v) => !v)} /> : null}
              </View>
            )}
          </Card>

          <Card style={{ gap: spacing.sm }}>
            <CardHeader title="Parent Engagement" subtitle="Weekly digest goes out automatically every Sunday 9 AM" />
            <Button title={sendingDigest ? 'Sending...' : 'Send weekly digest now'} variant="outline" onPress={sendDigest} loading={sendingDigest} disabled={sendingDigest} icon={<Send size={16} color={colors.foreground} />} />
            <Button title="Doubt Desk & reply times" variant="outline" onPress={() => navigation.navigate('Doubts')} icon={<MessageCircleQuestionMark size={16} color={colors.foreground} />} />
          </Card>

          <Card>
            <CardHeader title="Export Reports" subtitle="Download CSV files for operations, finance, and academic reviews" />
            <View style={styles.grid}>
              {EXPORTS.map((e) => (
                <Pressable key={e.type} onPress={() => runExport(e.type)} disabled={exporting !== null} accessibilityRole="button" style={({ pressed }) => [styles.exportBtn, { borderColor: `${e.color}66`, backgroundColor: `${e.color}14`, opacity: exporting && exporting !== e.type ? 0.5 : pressed ? 0.8 : 1 }]}>
                  <Download size={16} color={e.color} />
                  <Text variant="label" style={{ color: e.color }}>{e.label}</Text>
                  <Text variant="small" tone="muted">{exporting === e.type ? 'Exporting...' : 'Download CSV'}</Text>
                </Pressable>
              ))}
            </View>
          </Card>

          {data && data.analytics.length > 0 ? (
            <Card>
              <CardHeader title="30-Day Trend Snapshot" />
              <View style={[styles.trendRow, { borderColor: colors.border }]}>
                {['Date', 'Students', 'Attend.', 'Collections', 'Enroll.'].map((h) => <Text key={h} variant="small" tone="muted" style={[styles.cell, h === 'Collections' && { flex: 1.4 }]}>{h}</Text>)}
              </View>
              {data.analytics.slice(-10).map((r) => {
                const ar = r.attendance_rate ?? 0
                return (
                  <View key={r.date} style={[styles.trendRow, { borderColor: colors.border }]}>
                    <Text variant="small" style={styles.cell}>{new Date(`${r.date}T12:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: '2-digit' })}</Text>
                    <Text variant="small" style={styles.cell}>{r.active_students}</Text>
                    <Text variant="small" style={[styles.cell, { color: rateColor(ar) }]}>{ar.toFixed(1)}%</Text>
                    <Text variant="small" style={[styles.cell, { flex: 1.4, color: isDark ? palette.emerald[400] : palette.emerald[700] }]}>{formatRupees(r.payments_collected)}</Text>
                    <Text variant="small" style={styles.cell}>{r.new_enrollments}</Text>
                  </View>
                )
              })}
            </Card>
          ) : null}
        </>
      ) : null}
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, padding: spacing.xl, gap: spacing.xs },
  rowGap: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  metric: { flexGrow: 1, flexBasis: '46%', padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: 2 },
  badge: { flexDirection: 'row', alignItems: 'center', gap: 2, paddingHorizontal: 6, paddingVertical: 2, borderRadius: radius.full },
  pulse: { flexGrow: 1, flexBasis: '30%', padding: spacing.md, borderRadius: radius.md, gap: 2 },
  track: { height: 8, borderRadius: 4, overflow: 'hidden', marginTop: spacing.sm },
  bar: { height: 8, borderRadius: 4 },
  note: { marginTop: spacing.md, padding: spacing.sm, borderRadius: radius.md, borderWidth: 1, borderStyle: 'dashed' },
  exportBtn: { flexGrow: 1, flexBasis: '30%', alignItems: 'center', padding: spacing.md, borderRadius: radius.md, borderWidth: 1, gap: 2, minHeight: 72 },
  trendRow: { flexDirection: 'row', alignItems: 'center', paddingVertical: 6, borderBottomWidth: StyleSheet.hairlineWidth },
  cell: { flex: 1 },
  riskRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingVertical: spacing.sm, borderBottomWidth: StyleSheet.hairlineWidth },
})
