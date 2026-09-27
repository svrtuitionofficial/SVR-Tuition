import React, { useMemo, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { AlertTriangle, BookOpen, Calendar, CheckCircle, Clock, CreditCard, Sparkles, TrendingDown, TrendingUp, Users, Wallet, XCircle } from 'lucide-react-native'
import { Button, Card, CardHeader, EmptyState, ErrorState, LoadingState, Screen, StatGrid, StatTile, Text, useToast } from '../../components/ui'
import { palette, radius, spacing, useTheme } from '../../theme'
import { ROLE_THEME } from '../../navigation/roleNav'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatRupees, getDaysAgoIST, getTodayIST } from '../../lib/date-utils'
import { buildGPayDeepLink, openUpiLink } from '../../lib/upi-payment'
import { computeStudentDues } from '../../lib/tuition-dues'
import { PaymentConfirmationModal } from '../../components/payments/PaymentConfirmationModal'
import { TodayTuitionScheduleWidget } from '../../components/timings/TodayTuitionScheduleWidget'
import { useLinkedStudents } from './hooks/useLinkedStudents'
import { StudentSelector } from './components/StudentSelector'
import type { ParentTabProps } from '../../navigation/types'
import type { Attendance, Marks, Payment, Profile, TuitionTiming } from '../../types/database'

type MarkWithExam = Marks & { exam?: { name: string; total_marks: number } | null }
type StudentData = { studentId: string; recentAttendance: Attendance[]; recentMarks: MarkWithExam[]; payments: Payment[]; attendanceRate: number }

async function loadDashboard(studentIds: string[]): Promise<{ students: StudentData[]; timing: TuitionTiming | null }> {
  const [att, mk, pay, timing] = await Promise.all([
    supabase.from('attendance').select('*').in('student_id', studentIds).gte('date', getDaysAgoIST(30)).order('date', { ascending: false }),
    supabase.from('marks').select('*, exam:exams(name, total_marks)').in('student_id', studentIds).order('created_at', { ascending: false }),
    supabase.from('payments').select('*').in('student_id', studentIds).order('created_at', { ascending: false }),
    supabase.from('tuition_timings').select('*').eq('date', getTodayIST()).is('batch_id', null).maybeSingle(),
  ])
  if (att.error) throw att.error
  if (mk.error) throw mk.error
  if (pay.error) throw pay.error
  const attendance = (att.data ?? []) as Attendance[]
  const marks = (mk.data ?? []) as unknown as MarkWithExam[]
  const payments = (pay.data ?? []) as Payment[]
  const students = studentIds.map((id) => {
    const rows = attendance.filter((a) => a.student_id === id)
    const present = rows.filter((a) => a.status === 'present').length
    return {
      studentId: id,
      recentAttendance: rows.slice(0, 10),
      recentMarks: marks.filter((m) => m.student_id === id).slice(0, 5),
      payments: payments.filter((p) => p.student_id === id),
      attendanceRate: rows.length ? (present / rows.length) * 100 : 0,
    }
  })
  return { students, timing: (timing.data ?? null) as TuitionTiming | null }
}

// Web dashboard label/note logic (differs from the payments page on purpose).
const paymentLabelOf = (p: Payment) => p.description || `Fee for ${p.month}/${p.year}`
const paymentNoteOf = (p: Payment) => (p.month ? `Fee payment - ${p.month}/${p.year || ''}` : `Fee payment - ${p.description || 'SVR Tuition'}`)
const scoreColor = (pct: number) => (pct >= 80 ? palette.green[600] : pct >= 60 ? palette.blue[600] : pct >= 40 ? palette.amber[600] : palette.red[600])
const ATT: Record<Attendance['status'], { color: string; Icon: typeof CheckCircle }> = {
  present: { color: palette.green[600], Icon: CheckCircle },
  absent: { color: palette.red[600], Icon: XCircle },
  late: { color: palette.amber[600], Icon: Clock },
}

export default function DashboardScreen({ navigation }: ParentTabProps<'ParentDashboard'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const accent = ROLE_THEME.parent
  const ls = useLinkedStudents()
  const ids = ls.students.map((s) => s.id)
  const idsKey = ids.join(',')
  const dash = useAsyncData(() => loadDashboard(ids), { cacheKey: `parent-dashboard:${ls.uid}`, deps: [idsKey], enabled: ids.length > 0 })
  const [confirmFor, setConfirmFor] = useState<{ payment: Payment; student: Profile } | null>(null)

  const student = ls.selected
  const cur = dash.data?.students.find((d) => d.studentId === student?.id)
  const currentYear = new Date().getFullYear()

  const dues = useMemo(() => {
    return computeStudentDues(student?.created_at, cur?.payments ?? [], currentYear)
  }, [student?.created_at, cur?.payments, currentYear])

  const refreshing = ls.refreshing || dash.refreshing
  const refresh = async () => { await Promise.all([ls.refresh(), dash.refresh()]) }

  const payNow = async (payment: Payment, s: Profile) => {
    setConfirmFor({ payment, student: s })
    toast.info('Opening UPI app for payment. Submit UTR details here after completion.')
    const ok = await openUpiLink(buildGPayDeepLink({ amountRupees: payment.amount / 100, transactionNote: paymentNoteOf(payment) }))
    if (!ok) toast.info('Please pay using the UPI details below and enter the transaction UTR number.')
  }

  const body = () => {
    if (ls.loading && !ls.students.length) return <LoadingState label="Loading your children's data..." />
    if (ls.error && !ls.students.length) return <ErrorState error={ls.error} onRetry={ls.refetch} />
    if (!ls.students.length) return <EmptyState title="No Students Linked" description="Contact the administrator to link your account with your child's profile." icon={<Users size={26} color={palette.amber[600]} />} actionLabel="Contact Admin" action={() => navigation.navigate('Contact')} />
    if (!student) return null
    if (dash.loading && !dash.data) return <LoadingState label="Loading your children's data..." />
    if (dash.error && !dash.data) return <ErrorState error={dash.error} onRetry={dash.refetch} />
    if (!cur) return null
    const avg = cur.recentMarks.length ? cur.recentMarks.reduce((a, m) => a + (m.score / (m.exam?.total_marks || 100)) * 100, 0) / cur.recentMarks.length : null
    const goodAtt = cur.attendanceRate >= 75
    const pendingCount = dues.unpaidMonths.length
    const totalDue = dues.totalDuePaise
    const now = Date.now()
    return (
      <>
        <View style={[styles.studentCard, { borderColor: colors.cardBorder, borderLeftColor: palette.amber[500], backgroundColor: isDark ? 'rgba(245,158,11,0.08)' : palette.amber[50] }]}>
          <View style={[styles.avatar, { backgroundColor: accent.primary }]}><Text variant="title" tone="inverse">{student.full_name?.[0]?.toUpperCase() || 'S'}</Text></View>
          <View style={{ flex: 1 }}>
            <Text variant="heading" numberOfLines={1}>{student.full_name}</Text>
            <Text variant="caption" tone="muted">{student.email}</Text>
          </View>
        </View>

        <TodayTuitionScheduleWidget timing={dash.data?.timing} role="parent" onManage={() => navigation.navigate('ParentCalendar')} />

        <StatGrid>
          <StatTile label="Attendance (30 days)" value={`${cur.attendanceRate.toFixed(0)}%`} color={goodAtt ? palette.green[600] : palette.red[600]} icon={<Calendar size={20} color={goodAtt ? palette.green[600] : palette.red[600]} />} sub={goodAtt ? undefined : 'Needs attention'} />
          <StatTile label="Average Score" value={avg === null ? 'N/A' : `${avg.toFixed(0)}%`} color={palette.blue[600]} icon={<BookOpen size={20} color={palette.blue[600]} />} />
          <StatTile label="Pending Payments" value={pendingCount} color={pendingCount > 0 ? palette.amber[600] : palette.emerald[600]} icon={<CreditCard size={20} color={pendingCount > 0 ? palette.amber[600] : palette.emerald[600]} />} sub={pendingCount > 0 ? `${pendingCount} month(s) due` : undefined} />
          <StatTile label="Total Due" value={formatRupees(totalDue)} color={totalDue > 0 ? palette.rose[600] : palette.emerald[600]} icon={<Wallet size={20} color={totalDue > 0 ? palette.rose[600] : palette.emerald[600]} />} sub={totalDue > 0 ? 'Clear arrears' : 'Zero dues'} />
        </StatGrid>

        <Card>
          <CardHeader title="Recent Attendance" right={goodAtt ? <TrendingUp size={18} color={palette.green[500]} /> : <TrendingDown size={18} color={palette.red[500]} />} />
          {cur.recentAttendance.length ? (
            <View style={{ gap: spacing.sm }}>
              {cur.recentAttendance.slice(0, 5).map((a) => {
                const s = ATT[a.status]
                return (
                  <View key={a.id} style={[styles.row, { backgroundColor: colors.muted }]}>
                    <Text variant="body" style={{ flex: 1 }}>{new Date(a.date).toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short' })}</Text>
                    <View style={[styles.pill, { backgroundColor: `${s.color}22` }]}>
                      <s.Icon size={14} color={s.color} />
                      <Text variant="small" style={{ color: s.color }}>{a.status.charAt(0).toUpperCase() + a.status.slice(1)}</Text>
                    </View>
                  </View>
                )
              })}
            </View>
          ) : <EmptyState title="No recent attendance records" icon={<Calendar size={26} color={colors.mutedForeground} />} />}
        </Card>

        <Card>
          <CardHeader title="Recent Results" />
          {cur.recentMarks.length ? (
            <View style={{ gap: spacing.sm }}>
              {cur.recentMarks.map((m) => {
                const total = m.exam?.total_marks || 100
                const pct = (m.score / total) * 100
                const c = scoreColor(pct)
                return (
                  <View key={m.id} style={[styles.result, { backgroundColor: colors.muted }]}>
                    <View style={[styles.between, { marginBottom: 6 }]}>
                      <Text variant="label" style={{ flex: 1 }} numberOfLines={1}>{m.exam?.name || 'Exam'}</Text>
                      <Text variant="label" style={{ color: c }}>{m.score}/{total}</Text>
                    </View>
                    <View style={[styles.bar, { backgroundColor: colors.border }]}><View style={{ width: `${Math.min(100, Math.max(0, pct))}%`, height: '100%', borderRadius: radius.full, backgroundColor: c }} /></View>
                  </View>
                )
              })}
            </View>
          ) : <EmptyState title="No recent results" icon={<BookOpen size={26} color={colors.mutedForeground} />} />}
        </Card>

        {dues.totalDuePaise > 0 ? (
          <Card style={{ borderLeftWidth: 4, borderLeftColor: palette.rose[500] }}>
            <View style={[styles.between, { gap: spacing.sm, marginBottom: spacing.md }]}>
              <AlertTriangle size={18} color={palette.rose[600]} />
              <Text variant="heading" style={{ flex: 1, color: isDark ? palette.rose[200] : palette.rose[800] }}>
                Pending Tuition Dues ({dues.unpaidMonths.length} Months)
              </Text>
              <Button
                title="View & Pay"
                size="sm"
                onPress={() => navigation.navigate('ParentPayments')}
                icon={<CreditCard size={14} color={palette.white} />}
                style={{ backgroundColor: palette.rose[600], borderRadius: radius.full }}
              />
            </View>
            <View style={{ gap: spacing.sm }}>
              {dues.unpaidMonths.slice(0, 3).map((m) => (
                <View
                  key={`${m.year}-${m.month}`}
                  style={[
                    styles.payRow,
                    {
                      borderColor: isDark ? 'rgba(244,63,94,0.3)' : '#fecdd3',
                      backgroundColor: isDark ? 'rgba(244,63,94,0.08)' : '#fff1f2',
                    },
                  ]}
                >
                  <View style={{ flex: 1 }}>
                    <Text variant="label" style={{ fontWeight: '700' }}>{m.monthName} {m.year}</Text>
                    <Text variant="caption" tone="muted">
                      {m.status === 'overdue' ? 'Past Due' : 'Current Month Fee'}
                    </Text>
                  </View>
                  <View style={{ alignItems: 'flex-end', gap: 4 }}>
                    <Text variant="heading" style={{ color: palette.rose[600], fontWeight: '800' }}>
                      {formatRupees(m.amountPaise)}
                    </Text>
                  </View>
                </View>
              ))}
              {dues.unpaidMonths.length > 3 ? (
                <Text variant="caption" tone="muted" style={{ textAlign: 'center', marginTop: 2 }}>
                  + {dues.unpaidMonths.length - 3} more unpaid months • Total {formatRupees(dues.totalDuePaise)}
                </Text>
              ) : null}
            </View>
          </Card>
        ) : null}
      </>
    )
  }

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View>
        <View style={[styles.between, { gap: spacing.xs, alignSelf: 'flex-start', marginBottom: 4 }]}>
          <Sparkles size={14} color={palette.amber[500]} />
          <Text variant="small" style={{ color: palette.amber[600] }}>Parent Dashboard</Text>
        </View>
        <Text variant="title">Monitor <Text variant="title" style={{ color: accent.primary }}>Progress</Text> 👁️</Text>
        <Text variant="caption" tone="muted" style={{ marginTop: 2 }}>Track your child's academic journey</Text>
      </View>
      <StudentSelector students={ls.students} value={ls.selectedId} onChange={ls.select} />
      {body()}
      <PaymentConfirmationModal
        visible={!!confirmFor}
        paymentId={confirmFor?.payment.id ?? null}
        studentId={confirmFor?.student.id}
        month={confirmFor?.payment.month ?? undefined}
        year={confirmFor?.payment.year ?? undefined}
        paymentLabel={confirmFor ? paymentLabelOf(confirmFor.payment) : 'Fee Payment'}
        dueAmountPaise={confirmFor?.payment.amount ?? 0}
        studentLabel={confirmFor ? confirmFor.student.full_name || confirmFor.student.email : undefined}
        onClose={() => setConfirmFor(null)}
        onOpenGPayAgain={() => confirmFor && openUpiLink(buildGPayDeepLink({ amountRupees: confirmFor.payment.amount / 100, transactionNote: paymentNoteOf(confirmFor.payment) }))}
        onSaved={dash.refetch}
      />
    </Screen>
  )
}

const styles = StyleSheet.create({
  studentCard: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.lg, borderRadius: radius.xl, borderWidth: 1, borderLeftWidth: 4 },
  avatar: { width: 56, height: 56, borderRadius: radius.lg, alignItems: 'center', justifyContent: 'center' },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.md, borderRadius: radius.lg },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 4, paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full },
  result: { padding: spacing.md, borderRadius: radius.lg },
  between: { flexDirection: 'row', alignItems: 'center' },
  bar: { height: 8, borderRadius: radius.full, overflow: 'hidden' },
  payRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
})
