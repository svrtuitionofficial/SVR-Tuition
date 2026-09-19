import React, { useMemo } from 'react'
import { StyleSheet, View } from 'react-native'
import { Award, Bell, BookOpen, CalendarCheck2, CalendarDays, ChevronRight, ClipboardCheck, GraduationCap, ListChecks, MessageCircleQuestionMark, Moon, Palmtree, ReceiptText, Sun, TrendingUp, Users } from 'lucide-react-native'
import { Avatar, Badge, badgeColors, Card, ErrorState, Reveal, SkeletonList, Screen, Tap, Text, useCountUp, type BadgeTone } from '../../components/ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatDisplayDateIST, formatTimeRange, getISTDateParts, getTodayIST } from '../../lib/date-utils'
import type { StudentTabProps } from '../../navigation/types'
import type { TuitionTiming } from '../../types/database'
import { TodayTuitionScheduleWidget } from '../../components/timings/TodayTuitionScheduleWidget'
import { QuickNotificationsPanel, type QuickNotificationItem } from '../../components/notifications/QuickNotificationsPanel'

type EnrollmentRow = { batch_id: string; batch: { id: string; name: string; subject: string | null; schedule: { days?: string[]; time?: string } | null; batch_tutors: { tutor_id: string; profiles: { full_name: string | null } | null }[] | null } | null }
type HomeworkRow = { id: string; title: string; due_date: string | null; homework_type: 'study' | 'write' }
type TestRow = { id: string; title: string; test_date: string; batch_id: string | null; student_id: string | null }

const WEEKDAYS = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday']

function dueSortKey(date: string): number {
  const d = new Date(`${date}T00:00:00`)
  return Number.isNaN(d.getTime()) ? Number.MAX_SAFE_INTEGER : d.getTime()
}

async function loadDashboard(uid: string) {
  const todayIso = getTodayIST()
  const [enr, att, mk, notifs, msgs, timing] = await Promise.all([
    supabase.from('enrollments').select('batch_id, batch:batch_id(id, name, subject, schedule, batch_tutors(tutor_id, profiles(full_name)))').eq('student_id', uid).eq('is_active', true),
    supabase.from('attendance').select('status').eq('student_id', uid),
    supabase.from('marks').select('score, exam:exam_id(total_marks)').eq('student_id', uid),
    supabase.from('notifications').select('*').eq('user_id', uid).order('created_at', { ascending: false }).limit(50),
    supabase.from('messages').select('*, sender:profiles!sender_id(full_name)').eq('receiver_id', uid).order('created_at', { ascending: false }).limit(50),
    supabase.from('tuition_timings').select('*').eq('date', todayIso).is('batch_id', null).maybeSingle(),
  ])
  if (enr.error) throw enr.error
  const enrollments = (enr.data ?? []) as unknown as EnrollmentRow[]
  const batchIds = enrollments.map((e) => e.batch_id)

  let tests = supabase.from('test_papers').select('id, title, test_date, batch_id, student_id').gte('test_date', todayIso).order('test_date', { ascending: true }).limit(10)
  tests = batchIds.length ? tests.or(`student_id.eq.${uid},batch_id.in.(${batchIds.join(',')})`) : tests.eq('student_id', uid)

  let homework: HomeworkRow[] = []
  let submittedIds = new Set<string>()
  const [testRes] = await Promise.all([
    tests,
    batchIds.length ? Promise.all([
      supabase.from('homework').select('id, title, due_date, homework_type').in('batch_id', batchIds).order('due_date', { ascending: true }),
      supabase.from('homework_submissions').select('homework_id').eq('student_id', uid),
    ]).then(([hw, subs]) => {
      homework = (hw.data ?? []) as HomeworkRow[]
      submittedIds = new Set((subs.data ?? []).map((s) => s.homework_id))
    }) : null,
  ])
  const pendingHomework = homework.filter((h) => {
    if (submittedIds.has(h.id)) return false
    if (h.homework_type === 'study') return !h.due_date || h.due_date >= todayIso
    return true
  })

  const seen = new Set<string>()
  const upcomingTests = ((testRes.data ?? []) as TestRow[]).filter((t) => (seen.has(t.id) ? false : (seen.add(t.id), true))).slice(0, 5)

  const attendance = att.data ?? []
  const present = attendance.filter((a) => a.status === 'present' || a.status === 'late').length
  const marks = (mk.data ?? []) as unknown as { score: number; exam: { total_marks: number } | null }[]
  const totalScore = marks.reduce((s, m) => s + (m.score || 0), 0)
  const totalMax = marks.reduce((s, m) => s + (m.exam?.total_marks || 0), 0)

  const todayIdx = new Date().getDay()
  const todayClasses = enrollments
    .filter((e) => e.batch && Array.isArray(e.batch.schedule?.days) && e.batch.schedule!.days!.map((d) => String(d).toLowerCase()).includes(WEEKDAYS[todayIdx]))
    .map((e) => ({ ...e.batch!, schedule_time: e.batch!.schedule?.time || 'Time TBD', tutor: e.batch!.batch_tutors?.[0]?.profiles ?? null }))

  return {
    enrolledCount: enrollments.length,
    attendanceRate: attendance.length ? Math.round((present / attendance.length) * 100) : 0,
    present,
    attendanceTotal: attendance.length,
    avgScore: totalMax > 0 ? Math.round((totalScore / totalMax) * 100) : 0,
    marksCount: marks.length,
    pendingHomeworkCount: pendingHomework.length,
    pendingHomeworkRows: pendingHomework.slice(0, 10),
    upcomingTests,
    todayClasses,
    notifications: (notifs.data ?? []) as unknown as { id: string; title: string; message: string; link: string | null; created_at: string; read?: boolean; is_read?: boolean }[],
    messages: (msgs.data ?? []) as unknown as { id: string; text: string | null; created_at: string; is_read: boolean; sender: { full_name: string | null } | null }[],
    timing: (timing.data ?? null) as TuitionTiming | null,
  }
}

export default function DashboardScreen({ navigation }: StudentTabProps<'StudentDashboard'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData(() => loadDashboard(uid), { cacheKey: `student-dashboard:${uid}`, deps: [uid] })

  const derived = useMemo(() => {
    if (!data) return null
    const startOfToday = new Date(); startOfToday.setHours(0, 0, 0, 0)
    const getDueLabel = (v: string) => {
      const diffDays = Math.round((dueSortKey(v) - startOfToday.getTime()) / 86400000)
      return diffDays <= 0 ? 'today' : diffDays === 1 ? 'tomorrow' : `in ${diffDays} days`
    }
    const pendingHomeworkRows = data.pendingHomeworkRows || []
    const upcomingTests = data.upcomingTests || []
    const notifications = data.notifications || []
    const messages = data.messages || []
    const upcomingHw = pendingHomeworkRows.filter((h) => h.due_date && dueSortKey(h.due_date) >= startOfToday.getTime()).sort((a, b) => dueSortKey(a.due_date!) - dueSortKey(b.due_date!))
    const due: QuickNotificationItem[] = [
      ...upcomingHw.map((h) => { const l = getDueLabel(h.due_date!); return { id: `due-homework-${h.id}`, title: l === 'tomorrow' ? 'Tomorrow homework due' : 'Homework due soon', message: `${h.title || 'Homework'} is due ${l}`, created_at: h.due_date!, link: '/student/homework', kind: 'homework-due' } }),
      ...upcomingTests.slice(0, 3).map((t) => { const l = getDueLabel(t.test_date); return { id: `due-test-${t.id}`, title: l === 'tomorrow' ? 'Tomorrow test' : 'Upcoming test', message: `${t.title || 'Test paper'} is scheduled ${l}`, created_at: t.test_date, link: '/student/test-papers', kind: 'test-due' } }),
    ]
    const notifs: QuickNotificationItem[] = notifications.map((n) => ({ id: n.id, title: n.title, message: n.message, created_at: n.created_at, link: n.link, kind: 'announcement', is_read: n.read ?? n.is_read }))
    const msgs: QuickNotificationItem[] = messages.map((m) => ({ id: `msg-${m.id}`, title: `Message from ${m.sender?.full_name || 'Tutor'}`, message: m.text, created_at: m.created_at, link: '/student/chat', kind: 'message', is_read: m.is_read }))
    const quick = [...due, ...notifs, ...msgs].sort((a, b) => new Date(b.created_at).getTime() - new Date(a.created_at).getTime())
    const nextHw = upcomingHw[0]
    const nextTest = upcomingTests[0]
    let upcomingTask: { title: string; dueLabel: string; kind: 'homework' | 'test' } | null = null
    if (nextHw && (!nextTest || dueSortKey(nextHw.due_date!) <= dueSortKey(nextTest.test_date))) upcomingTask = { title: nextHw.title || 'Homework', dueLabel: getDueLabel(nextHw.due_date!), kind: 'homework' }
    else if (nextTest) upcomingTask = { title: nextTest.title || 'Test paper', dueLabel: getDueLabel(nextTest.test_date), kind: 'test' }
    const unread = notifications.filter((n) => !(n.read ?? n.is_read)).length + messages.filter((m) => !m.is_read).length
    return { quick, upcomingTask, unread }
  }, [data])

  const hour = getISTDateParts(new Date()).hour
  const greeting = hour < 12 ? 'Good morning' : hour < 17 ? 'Good afternoon' : 'Good evening'
  const firstName = (profile?.full_name || 'Student').split(' ')[0]

  const timingPill = (() => {
    const t = data?.timing
    if (!t) return { label: 'Tuition Schedule', badge: 'Regular Batch', text: 'Standard Hours', Icon: Moon, color: palette.indigo[500], soft: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50] }
    if (t.is_holiday) return { label: 'Holiday Today', badge: 'No Class', text: t.holiday_reason || 'Tuition Closed', Icon: Palmtree, color: palette.rose[500], soft: isDark ? 'rgba(244,63,94,0.2)' : palette.rose[50] }
    if (t.morning_start_time) return { label: 'Morning Tuition', badge: 'Morning', text: formatTimeRange(t.morning_start_time, t.morning_end_time), Icon: Sun, color: palette.amber[500], soft: isDark ? 'rgba(245,158,11,0.2)' : palette.amber[50] }
    if (t.evening_start_time) return { label: 'Evening Tuition', badge: 'Evening', text: formatTimeRange(t.evening_start_time, t.evening_end_time), Icon: Moon, color: palette.indigo[500], soft: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50] }
    return { label: 'Tuition Hours', badge: 'Regular', text: formatTimeRange(t.morning_start_time, t.evening_end_time), Icon: Moon, color: palette.indigo[500], soft: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50] }
  })()

  const taskPill = (() => {
    const u = derived?.upcomingTask
    if (u) return { label: u.kind === 'test' ? 'Upcoming Exam' : 'Due Homework', badge: u.kind === 'test' ? 'Exam' : 'Assignment', text: `${u.title} (${u.dueLabel})`, screen: u.kind === 'test' ? 'StudentTestPapers' : 'StudentHomework', badgeTone: (u.kind === 'test' ? 'indigo' : 'warning') as BadgeTone }
    if ((data?.pendingHomeworkCount ?? 0) > 0) return { label: 'Pending Tasks', badge: 'Action Needed', text: `${data!.pendingHomeworkCount} homework task${data!.pendingHomeworkCount === 1 ? '' : 's'} pending`, screen: 'StudentHomework', badgeTone: 'warning' as BadgeTone }
    return { label: 'Scheduled Tasks', badge: 'All clear', text: 'All caught up! 🎉', screen: 'StudentHomework', badgeTone: 'success' as BadgeTone }
  })()

  const goTask = () => taskPill.screen === 'StudentHomework' ? navigation.navigate('StudentHomework') : navigation.getParent()?.navigate('StudentTestPapers')
  const go = (screen: 'StudentAttendance' | 'StudentPayments' | 'StudentCalendar' | 'Notifications' | 'StudentQuizzes' | 'Doubts') => navigation.getParent()?.navigate(screen)

  const rate = data?.attendanceRate ?? 0
  const avg = data?.avgScore ?? 0
  const indigo = palette.indigo[isDark ? 400 : 600]
  const emerald = palette.emerald[isDark ? 400 : 600]
  const unreadCount = derived?.unread ?? 0

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      {/* Hero Card with ambient lighting and refined typography */}
      <Reveal>
        <Card padded={false} style={[styles.heroCard, shadow.card, { borderRadius: radius.xxl, borderColor: colors.cardBorder }]}>
          {/* Subtle ambient lighting orbs */}
          <View style={[styles.ambientOrb, styles.heroOrbRight, { backgroundColor: palette.indigo[500], opacity: isDark ? 0.14 : 0.08 }]} pointerEvents="none" />
          <View style={[styles.ambientOrb, styles.heroOrbLeft, { backgroundColor: palette.blue[500], opacity: isDark ? 0.12 : 0.06 }]} pointerEvents="none" />

          <View style={{ padding: spacing.lg }}>
            {/* Top bar: Date pill + Live Notification Button */}
            <View style={styles.between}>
              <View style={[styles.datePill, { borderColor: colors.border, backgroundColor: isDark ? 'rgba(15,23,42,0.6)' : 'rgba(255,255,255,0.85)' }]}>
                <CalendarDays size={13} color={indigo} />
                <Text variant="small" style={{ fontWeight: '700', fontSize: 12 }}>
                  {formatDisplayDateIST(new Date(), { weekday: 'short', day: 'numeric', month: 'short' })}
                </Text>
              </View>

              <Tap
                onPress={() => go('Notifications')}
                accessibilityRole="button"
                accessibilityLabel="Notifications"
                containerStyle={{ alignSelf: 'flex-start' }}
                style={[
                  styles.notifPill,
                  unreadCount > 0
                    ? {
                        borderColor: isDark ? 'rgba(99,102,241,0.4)' : palette.indigo[200],
                        backgroundColor: isDark ? 'rgba(99,102,241,0.15)' : palette.indigo[50],
                      }
                    : {
                        borderColor: isDark ? 'rgba(16,185,129,0.35)' : palette.emerald[200],
                        backgroundColor: isDark ? 'rgba(16,185,129,0.12)' : palette.emerald[50],
                      },
                ]}
              >
                <View style={[styles.dot, { backgroundColor: unreadCount > 0 ? palette.indigo[500] : palette.emerald[500] }]} />
                <Bell size={13} color={unreadCount > 0 ? indigo : emerald} />
                <Text
                  variant="small"
                  style={{
                    color: unreadCount > 0 ? indigo : emerald,
                    fontWeight: '700',
                    fontSize: 11,
                  }}
                >
                  {unreadCount > 0 ? `${unreadCount} New Alerts` : 'Alerts Active'}
                </Text>
              </Tap>
            </View>

            {/* Profile Identity & Welcome Greeting */}
            <View style={[styles.row, { marginTop: spacing.md, gap: spacing.md }]}>
              <Tap onPress={() => navigation.getParent()?.navigate('Profile')} accessibilityRole="button" accessibilityLabel="Profile" containerStyle={{ flexShrink: 0 }}>
                <View style={styles.avatarWrap}>
                  <Avatar name={profile?.full_name} email={profile?.email} uri={profile?.avatar_url} size={56} />
                  <View style={[styles.onlineDot, { borderColor: colors.card }]} />
                </View>
              </Tap>

              <View style={{ flex: 1 }}>
                <Text variant="small" style={{ color: indigo, letterSpacing: 1.2, textTransform: 'uppercase', fontWeight: '800', fontSize: 11 }}>
                  {greeting},
                </Text>
                <Text style={[styles.heroHeading, { color: colors.foreground }]}>
                  Welcome back,{' '}
                  <Text style={{ color: indigo, fontWeight: '900' }}>{firstName}</Text>! 👋
                </Text>
              </View>
            </View>

            {/* Dual Status Hero Pills */}
            <View style={[styles.row, { marginTop: spacing.lg, gap: spacing.sm }]}>
              <HeroPill
                onPress={() => go('StudentCalendar')}
                Icon={timingPill.Icon}
                accent={timingPill.color}
                soft={timingPill.soft}
                label={timingPill.label}
                badge={timingPill.badge}
                badgeTone="indigo"
                text={timingPill.text}
              />
              <HeroPill
                onPress={goTask}
                Icon={BookOpen}
                accent={palette.violet[isDark ? 400 : 600]}
                soft={isDark ? 'rgba(139,92,246,0.18)' : palette.violet[50]}
                label={taskPill.label}
                badge={taskPill.badge}
                badgeTone={taskPill.badgeTone}
                text={taskPill.text}
              />
            </View>
          </View>
        </Card>
      </Reveal>

      {loading && !data ? (
        <SkeletonList count={4} />
      ) : error && !data ? (
        <ErrorState error={error} onRetry={refetch} />
      ) : data ? (
        <>
          {/* Stat Tiles: 4-card grid with squircle gradient icons */}
          <Reveal delay={60}>
            <View style={styles.grid}>
              <Tile
                title="Enrolled Batches"
                value={data.enrolledCount}
                trend={`+${data.enrolledCount} active`}
                color={palette.blue[500]}
                Icon={Users}
              />
              <Tile
                title="Attendance Rate"
                value={rate}
                suffix="%"
                trend={`${data.present}/${data.attendanceTotal} days`}
                color={rate >= 75 ? palette.emerald[500] : palette.amber[500]}
                Icon={ClipboardCheck}
                onPress={() => go('StudentAttendance')}
              />
              <Tile
                title="Pending Homework"
                value={data.pendingHomeworkCount}
                trend={data.pendingHomeworkCount > 0 ? 'Submit soon!' : 'All done! 🎉'}
                color={data.pendingHomeworkCount > 0 ? palette.amber[500] : palette.emerald[500]}
                Icon={BookOpen}
              />
              <Tile
                title="Average Score"
                value={avg}
                suffix="%"
                trend={data.marksCount ? `${data.marksCount} tests` : 'No tests yet'}
                color={avg >= 60 ? palette.blue[500] : palette.rose[500]}
                Icon={TrendingUp}
              />
            </View>
          </Reveal>

          {/* Today's Tuition Schedule Widget */}
          <Reveal delay={120}>
            <TodayTuitionScheduleWidget timing={data.timing} role="student" onManage={() => go('StudentCalendar')} />
          </Reveal>

          {/* Quick Actions with Ring Halo and Pulse Badges */}
          <Reveal delay={180}>
            <SectionCard title="Quick Actions" accent={indigo} right={<Badge label="Direct Shortcuts" tone="indigo" />}>
              <View style={[styles.row, { gap: spacing.md }]}>
                <Action
                  onPress={() => go('StudentAttendance')}
                  label="View Attendance"
                  Icon={CalendarCheck2}
                  color={palette.emerald[500]}
                  soft={isDark ? 'rgba(16,185,129,0.08)' : '#f6fcf8'}
                  border={isDark ? 'rgba(16,185,129,0.25)' : palette.emerald[200]}
                  ringColor={isDark ? 'rgba(16,185,129,0.18)' : palette.emerald[100]}
                  badge={`${rate}%`}
                  badgeTone={rate >= 75 ? 'success' : 'warning'}
                />
                <Action
                  onPress={() => go('StudentPayments')}
                  label="Fee Status"
                  Icon={ReceiptText}
                  color={palette.indigo[600]}
                  soft={isDark ? 'rgba(99,102,241,0.08)' : '#f8f9ff'}
                  border={isDark ? 'rgba(99,102,241,0.25)' : palette.indigo[200]}
                  ringColor={isDark ? 'rgba(99,102,241,0.18)' : palette.indigo[100]}
                  badge="Receipts"
                  badgeTone="violet"
                />
              </View>
              <View style={[styles.row, { gap: spacing.md, marginTop: spacing.md }]}>
                <Action
                  onPress={() => go('StudentQuizzes')}
                  label="Quizzes"
                  Icon={ListChecks}
                  color={palette.violet[600]}
                  soft={isDark ? 'rgba(139,92,246,0.08)' : '#faf8ff'}
                  border={isDark ? 'rgba(139,92,246,0.25)' : palette.violet[200]}
                  ringColor={isDark ? 'rgba(139,92,246,0.18)' : palette.violet[100]}
                  badge="Timed MCQ"
                  badgeTone="violet"
                />
                <Action
                  onPress={() => go('Doubts')}
                  label="Ask a Doubt"
                  Icon={MessageCircleQuestionMark}
                  color={palette.teal[600]}
                  soft={isDark ? 'rgba(20,184,166,0.08)' : '#f5fdfb'}
                  border={isDark ? 'rgba(20,184,166,0.25)' : palette.teal[200]}
                  ringColor={isDark ? 'rgba(20,184,166,0.18)' : palette.teal[100]}
                  badge="Tutor replies"
                  badgeTone="info"
                />
              </View>
            </SectionCard>
          </Reveal>

          {/* Today's Classes */}
          <Reveal delay={240}>
            <SectionCard
              title={data.todayClasses.length ? `Today's Classes (${data.todayClasses.length})` : "Today's Classes"}
              accent={palette.emerald[500]}
            >
              {data.todayClasses.length > 0 ? (
                <View style={{ gap: spacing.sm }}>
                  {data.todayClasses.map((c) => (
                    <View
                      key={c.id}
                      style={[
                        styles.classRow,
                        shadow.card,
                        {
                          backgroundColor: isDark ? 'rgba(16,185,129,0.06)' : '#f7fcf9',
                          borderColor: isDark ? 'rgba(16,185,129,0.25)' : palette.emerald[200],
                        },
                      ]}
                    >
                      <View style={[styles.classIcon, shadow.card, { backgroundColor: isDark ? 'rgba(16,185,129,0.2)' : palette.emerald[100] }]}>
                        <GraduationCap size={20} color={emerald} />
                      </View>
                      <View style={{ flex: 1, gap: 2 }}>
                        <Text variant="subheading" style={{ fontWeight: '800' }}>{c.name}</Text>
                        <Text variant="small" tone="muted">
                          {c.schedule_time} • {c.subject}
                        </Text>
                        {c.tutor?.full_name ? (
                          <Text variant="small" style={{ color: emerald, fontWeight: '600' }}>
                            with {c.tutor.full_name}
                          </Text>
                        ) : null}
                      </View>
                    </View>
                  ))}
                </View>
              ) : (
                <View style={styles.emptyClassBox}>
                  <View style={[styles.emptyIcon, shadow.card, { backgroundColor: isDark ? 'rgba(16,185,129,0.15)' : palette.emerald[50] }]}>
                    <CalendarDays size={26} color={emerald} />
                  </View>
                  <Text variant="heading" style={{ marginTop: spacing.sm, textAlign: 'center', fontSize: 16, fontWeight: '800' }}>
                    No classes scheduled for today
                  </Text>
                  <Text variant="caption" tone="muted" style={{ textAlign: 'center', marginTop: 3 }}>
                    Enjoy your study break or review past assignments! 🎉
                  </Text>
                </View>
              )}
            </SectionCard>
          </Reveal>

          {/* Quick Notifications Panel */}
          <Reveal delay={300}>
            <SectionCard
              title="Quick Notifications"
              accent={indigo}
              right={<Badge label={`${derived?.quick.length ?? 0} items`} tone="indigo" />}
            >
              <QuickNotificationsPanel items={derived?.quick ?? []} />
            </SectionCard>
          </Reveal>

          {/* Performance Summary */}
          {(data.attendanceTotal > 0 || data.marksCount > 0) ? (
            <Reveal delay={360}>
              <SectionCard title="Performance Summary" accent={palette.purple[500]}>
                <View style={{ gap: spacing.md }}>
                  <Progress label="Attendance" value={rate} color={rate >= 75 ? palette.emerald[500] : palette.amber[500]} />
                  <Progress label="Average Score" value={avg} color={avg >= 60 ? palette.blue[500] : palette.rose[500]} />
                  <View
                    style={[
                      styles.verdict,
                      {
                        backgroundColor: rate >= 75 && avg >= 60
                          ? (isDark ? 'rgba(16,185,129,0.15)' : palette.emerald[50])
                          : (isDark ? 'rgba(245,158,11,0.15)' : palette.amber[50]),
                        borderColor: rate >= 75 && avg >= 60
                          ? (isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200])
                          : (isDark ? 'rgba(245,158,11,0.3)' : palette.amber[200]),
                      },
                    ]}
                  >
                    {rate >= 75 && avg >= 60 ? (
                      <Award size={18} color={palette.emerald[600]} />
                    ) : (
                      <TrendingUp size={18} color={palette.amber[600]} />
                    )}
                    <Text
                      variant="label"
                      style={{
                        color: rate >= 75 && avg >= 60 ? (isDark ? palette.emerald[300] : palette.emerald[800]) : (isDark ? palette.amber[300] : palette.amber[800]),
                        fontWeight: '700',
                        flex: 1,
                      }}
                    >
                      {rate >= 75 && avg >= 60 ? 'Great performance! Keep it up! 🌟' : 'Room for improvement. You can do it! 💪'}
                    </Text>
                  </View>
                </View>
              </SectionCard>
            </Reveal>
          ) : null}
        </>
      ) : null}
    </Screen>
  )
}

type IconType = React.ComponentType<{ size?: number; color?: string }>

/** Card with left accent bar heading + full-width divider (web dashboard section style). */
function SectionCard({ title, accent, right, children }: { title: string; accent: string; right?: React.ReactNode; children: React.ReactNode }) {
  const { colors } = useTheme()
  return (
    <Card padded={false} style={[shadow.card, { borderRadius: radius.xxl, borderColor: colors.cardBorder }]}>
      <View style={[styles.secHead, { borderBottomColor: colors.border }]}>
        <View style={[styles.accentBar, { backgroundColor: accent }]} />
        <Text variant="heading" style={{ flex: 1, fontWeight: '800', letterSpacing: -0.2 }} numberOfLines={1}>
          {title}
        </Text>
        {right}
      </View>
      <View style={{ padding: spacing.lg }}>{children}</View>
    </Card>
  )
}

function HeroPill({
  onPress,
  Icon,
  accent,
  soft,
  label,
  badge,
  badgeTone,
  text,
}: {
  onPress: () => void
  Icon: IconType
  accent: string
  soft: string
  label: string
  badge: string
  badgeTone: BadgeTone
  text: string
}) {
  const { colors, isDark } = useTheme()
  const b = badgeColors(badgeTone, isDark)
  return (
    <Tap
      onPress={onPress}
      accessibilityRole="button"
      containerStyle={{ flex: 1 }}
      style={[styles.heroPill, shadow.card, { borderColor: colors.cardBorder, backgroundColor: isDark ? colors.surface : colors.card }]}
    >
      <View style={[styles.pillIcon, shadow.card, { backgroundColor: soft }]}>
        <Icon size={16} color={accent} />
      </View>
      <View style={{ flex: 1, minWidth: 0, gap: 1 }}>
        <View style={[styles.row, { gap: 4 }]}>
          <Text variant="small" tone="muted" numberOfLines={1} style={{ flexShrink: 1, textTransform: 'uppercase', letterSpacing: 0.5, fontSize: 10, fontWeight: '700' }}>
            {label}
          </Text>
          <Text numberOfLines={1} style={[styles.pillBadge, { backgroundColor: b.bg, color: b.fg }]}>
            {badge}
          </Text>
        </View>
        <Text variant="label" numberOfLines={1} style={{ fontWeight: '800', fontSize: 13 }}>
          {text}
        </Text>
      </View>
      <ChevronRight size={14} color={colors.mutedForeground} />
    </Tap>
  )
}

function Tile({
  title,
  value,
  suffix = '',
  trend,
  color,
  Icon,
  onPress,
}: {
  title: string
  value: number
  suffix?: string
  trend: string
  color: string
  Icon: IconType
  onPress?: () => void
}) {
  const { colors, isDark } = useTheme()
  const n = useCountUp(value)
  const inner = (
    <>
      <View style={[styles.tileGlow, { backgroundColor: color, opacity: isDark ? 0.14 : 0.08 }]} pointerEvents="none" />
      <View style={styles.tileHead}>
        <Text variant="caption" tone="muted" style={{ flex: 1, fontWeight: '600' }} numberOfLines={1}>
          {title}
        </Text>
        <View style={[styles.tileIcon, shadow.card, { backgroundColor: color }]}>
          <Icon size={16} color={palette.white} />
        </View>
      </View>
      <Text style={[styles.tileNumber, { color: colors.foreground }]}>
        {n}{suffix}
      </Text>
      <View style={[styles.row, { gap: 4, marginTop: 4 }]}>
        <TrendingUp size={13} color={palette.indigo[500]} />
        <Text variant="small" style={{ color: palette.indigo[isDark ? 400 : 600], fontWeight: '600', fontSize: 11 }}>
          {trend}
        </Text>
      </View>
    </>
  )

  const base = [styles.tile, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]
  return onPress ? (
    <Tap onPress={onPress} accessibilityRole="button" containerStyle={styles.tileSlot} style={base}>
      {inner}
    </Tap>
  ) : (
    <View style={[styles.tileSlot, base]}>{inner}</View>
  )
}

function Action({
  onPress,
  label,
  Icon,
  color,
  soft,
  border,
  ringColor,
  badge,
  badgeTone,
}: {
  onPress: () => void
  label: string
  Icon: IconType
  color: string
  soft: string
  border: string
  ringColor: string
  badge: string
  badgeTone: BadgeTone
}) {
  const { isDark } = useTheme()
  const b = badgeColors(badgeTone, isDark)
  return (
    <Tap
      onPress={onPress}
      accessibilityRole="button"
      accessibilityLabel={`${label}, ${badge}`}
      containerStyle={{ flex: 1 }}
      style={[styles.action, shadow.card, { backgroundColor: soft, borderColor: border }]}
    >
      {/* Corner ambient glow */}
      <View style={[styles.actionGlow, { backgroundColor: color, opacity: isDark ? 0.16 : 0.08 }]} pointerEvents="none" />

      {/* Top row with right-aligned live badge (zero overlap with icon or label) */}
      <View style={styles.actionTopRow}>
        <View style={[styles.actionBadge, { backgroundColor: b.bg, borderColor: b.fg + '33' }]}>
          <View style={[styles.actionDot, { backgroundColor: b.fg }]} />
          <Text style={{ color: b.fg, fontSize: 10, fontWeight: '800' }} numberOfLines={1}>
            {badge}
          </Text>
        </View>
      </View>

      {/* Halo ring + squircle icon */}
      <View style={[styles.haloRing, { backgroundColor: ringColor, borderColor: border }]}>
        <View style={[styles.actionIcon, shadow.raised, { backgroundColor: color }]}>
          <Icon size={22} color={palette.white} />
        </View>
      </View>

      <Text
        variant="label"
        style={[styles.actionLabel, { color: isDark ? palette.slate[100] : palette.slate[900] }]}
        numberOfLines={1}
        adjustsFontSizeToFit
        minimumFontScale={0.85}
      >
        {label}
      </Text>
    </Tap>
  )
}

function Progress({ label, value, color }: { label: string; value: number; color: string }) {
  const { colors } = useTheme()
  return (
    <View style={{ gap: 4 }}>
      <View style={{ flexDirection: 'row', justifyContent: 'space-between' }}>
        <Text variant="caption" style={{ fontWeight: '600' }}>{label}</Text>
        <Text variant="label" style={{ fontWeight: '800' }}>{value}%</Text>
      </View>
      <View style={[styles.track, { backgroundColor: colors.muted }]}>
        <View style={{ width: `${Math.min(100, Math.max(0, value))}%`, height: '100%', backgroundColor: color, borderRadius: 4 }} />
      </View>
    </View>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center' },
  between: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  heroCard: { overflow: 'hidden' },
  ambientOrb: { position: 'absolute', borderRadius: 999 },
  heroOrbRight: { top: -40, right: -40, width: 160, height: 160 },
  heroOrbLeft: { bottom: -40, left: -40, width: 140, height: 140 },
  datePill: { flexDirection: 'row', alignItems: 'center', gap: 6, borderWidth: 1, paddingHorizontal: 12, paddingVertical: 6, borderRadius: radius.full },
  notifPill: { flexDirection: 'row', alignItems: 'center', gap: 6, borderWidth: 1, paddingHorizontal: 12, paddingVertical: 6, borderRadius: radius.full },
  dot: { width: 7, height: 7, borderRadius: 4 },
  avatarWrap: { position: 'relative' },
  onlineDot: { position: 'absolute', right: -1, bottom: -1, width: 15, height: 15, borderRadius: 8, borderWidth: 2.5, backgroundColor: palette.emerald[500] },
  heroHeading: { fontSize: 21, fontWeight: '800', letterSpacing: -0.3, marginTop: 2 },
  heroPill: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, borderWidth: 1, borderRadius: radius.xl, padding: spacing.md, minHeight: 64 },
  pillIcon: { width: 34, height: 34, borderRadius: 11, alignItems: 'center', justifyContent: 'center' },
  pillBadge: { fontSize: 9, fontWeight: '800', paddingHorizontal: 6, paddingVertical: 2, borderRadius: radius.full, overflow: 'hidden', flexShrink: 0 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.md },
  tileSlot: { flexGrow: 1, flexBasis: '46%', minWidth: 140 },
  tile: { padding: spacing.lg, borderRadius: radius.xxl, borderWidth: 1, overflow: 'hidden' },
  tileGlow: { position: 'absolute', top: -30, right: -30, width: 90, height: 90, borderRadius: 45 },
  tileHead: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  tileIcon: { width: 34, height: 34, borderRadius: 11, alignItems: 'center', justifyContent: 'center' },
  tileNumber: { fontSize: 28, fontWeight: '900', letterSpacing: -0.5, marginTop: spacing.md },
  secHead: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, paddingHorizontal: spacing.lg, paddingVertical: spacing.lg, borderBottomWidth: StyleSheet.hairlineWidth },
  accentBar: { width: 5, height: 22, borderRadius: 3 },
  classRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.xl, borderWidth: 1 },
  classIcon: { width: 42, height: 42, borderRadius: 13, alignItems: 'center', justifyContent: 'center' },
  emptyClassBox: { alignItems: 'center', paddingVertical: spacing.xl },
  emptyIcon: { width: 56, height: 56, borderRadius: 18, alignItems: 'center', justifyContent: 'center' },
  action: { alignItems: 'center', paddingTop: spacing.sm, paddingBottom: spacing.lg, paddingHorizontal: spacing.sm, borderRadius: radius.xxl, borderWidth: 1, minHeight: 138, overflow: 'hidden' },
  actionGlow: { position: 'absolute', top: -20, right: -20, width: 80, height: 80, borderRadius: 40 },
  actionTopRow: { width: '100%', flexDirection: 'row', justifyContent: 'flex-end', minHeight: 22, marginBottom: 2 },
  actionBadge: { flexDirection: 'row', alignItems: 'center', gap: 4, paddingHorizontal: 7, paddingVertical: 2.5, borderRadius: radius.full, borderWidth: 1 },
  actionDot: { width: 5, height: 5, borderRadius: 2.5 },
  haloRing: { padding: 3, borderRadius: 18, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
  actionIcon: { width: 44, height: 44, borderRadius: 13, alignItems: 'center', justifyContent: 'center' },
  actionLabel: { marginTop: spacing.sm, textAlign: 'center', fontSize: 13, fontWeight: '800', letterSpacing: -0.2 },
  track: { height: 8, borderRadius: 4, overflow: 'hidden' },
  verdict: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.md, borderRadius: radius.xl, borderWidth: 1 },
})
