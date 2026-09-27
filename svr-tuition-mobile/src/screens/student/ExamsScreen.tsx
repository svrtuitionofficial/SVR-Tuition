import React, { useMemo, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { BookOpen, CalendarDays, Clock, School } from 'lucide-react-native'
import { Badge, Card, EmptyState, ErrorState, Reveal, Screen, SectionHeader, Segmented, SkeletonList, Text } from '../../components/ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { formatTime12h, getTodayIST } from '../../lib/date-utils'
import type { StudentScreenProps } from '../../navigation/types'
import type { Batch, Exam } from '../../types/database'

type ExamItem = Exam & { batch?: Batch }

async function loadExams(uid: string): Promise<ExamItem[]> {
  const { data: enr, error } = await supabase.from('enrollments').select('batch_id').eq('student_id', uid).eq('is_active', true)
  if (error) throw error
  const ids = (enr ?? []).map((e) => e.batch_id)
  if (!ids.length) return []
  const [b, e] = await Promise.all([supabase.from('batches').select('*').in('id', ids), supabase.from('exams').select('*').in('batch_id', ids).order('exam_date', { ascending: true })])
  if (e.error) throw e.error
  const bm = new Map((b.data ?? []).map((x) => [x.id, x]))
  return (e.data ?? []).map((x) => ({ ...x, batch: bm.get(x.batch_id) }))
}

function countdown(date: string, today: string): { label: string; color: string } {
  const diff = Math.round((new Date(date).getTime() - new Date(today).getTime()) / 86400000)
  if (diff <= 0) return { label: 'Today!', color: palette.orange[600] }
  if (diff === 1) return { label: 'Tomorrow', color: palette.amber[600] }
  return { label: `${diff} days left`, color: diff <= 3 ? palette.red[600] : palette.slate[500] }
}

export default function ExamsScreen(_: StudentScreenProps<'StudentExams'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData(() => loadExams(uid), { cacheKey: `student-exams:${uid}`, deps: [uid] })
  const [filter, setFilter] = useState<'all' | 'tuition' | 'school'>('all')
  const today = getTodayIST()
  const { upcoming, past } = useMemo(() => {
    const list = (data ?? []).filter((e) => filter === 'all' || (e.category ?? 'tuition') === filter)
    return { upcoming: list.filter((e) => e.exam_date >= today), past: list.filter((e) => e.exam_date < today).sort((a, b) => b.exam_date.localeCompare(a.exam_date)).slice(0, 10) }
  }, [data, filter, today])

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <Reveal delay={0}>
        <View>
          <Text variant="title" style={{ fontWeight: '800' }}>Exam Timetable</Text>
          <Text variant="caption" tone="muted">View upcoming and past exams for your enrolled batches</Text>
        </View>
      </Reveal>

      <Reveal delay={40}>
        <Segmented value={filter} onChange={setFilter} options={[{ value: 'all', label: 'All Exams' }, { value: 'tuition', label: 'Tuition Exams' }, { value: 'school', label: 'School Exams' }]} />
      </Reveal>

      {loading && !data ? (
        <SkeletonList count={3} />
      ) : error && !data ? (
        <ErrorState error={error} onRetry={refetch} />
      ) : (data ?? []).length === 0 ? (
        <EmptyState title="No exams scheduled for your batches" icon={<CalendarDays size={26} color={colors.mutedForeground} />} />
      ) : (
        <>
          <Reveal delay={80}>
            <SectionHeader title={`Upcoming Exams (${upcoming.length})`} />
          </Reveal>
          {upcoming.length === 0 ? (
            <EmptyState title="No upcoming exams" />
          ) : (
            upcoming.map((e, idx) => {
              const school = e.category === 'school'
              const cd = countdown(e.exam_date, today)
              const isToday = e.exam_date === today
              return (
                <Reveal key={e.id} delay={100 + idx * 40}>
                  <View style={[styles.card, shadow.card, { backgroundColor: colors.card, borderColor: isToday ? palette.orange[500] : colors.cardBorder, borderWidth: isToday ? 2 : 1 }]}>
                    <View style={[styles.icon, { backgroundColor: school ? (isDark ? 'rgba(34,197,94,0.2)' : palette.green[50]) : (isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50]) }]}>
                      {school ? <School size={20} color={palette.green[600]} /> : <BookOpen size={20} color={palette.indigo[600]} />}
                    </View>
                    <View style={{ flex: 1, gap: 2 }}>
                      <Text variant="subheading" style={{ fontWeight: '700' }} numberOfLines={2}>{e.name}</Text>
                      <Text variant="small" tone="muted">{e.batch?.name} - {e.batch?.subject}</Text>
                      <Text variant="small" tone="muted">{new Date(e.exam_date).toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric', year: 'numeric' })}</Text>
                      {e.start_time ? <View style={styles.row}><Clock size={12} color={colors.mutedForeground} /><Text variant="small" tone="muted">{formatTime12h(e.start_time)} - {formatTime12h(e.end_time)}</Text></View> : null}
                      <Text variant="small" tone="muted">Total Marks: {e.total_marks}</Text>
                      <View style={[styles.row, { marginTop: 4 }]}>
                        <Badge label={school ? 'School' : 'Tuition'} tone={school ? 'success' : 'violet'} />
                        <Text variant="label" style={{ color: cd.color, fontWeight: '700' }}>{cd.label}</Text>
                      </View>
                    </View>
                  </View>
                </Reveal>
              )
            })
          )}

          <Reveal delay={160}>
            <SectionHeader title={`Past Exams (${past.length})`} />
          </Reveal>
          {past.length === 0 ? (
            <Text variant="caption" tone="muted">No past exams</Text>
          ) : (
            <Reveal delay={200}>
              <Card padded={false}>
                {past.map((e, i) => (
                  <View key={e.id} style={[styles.past, i < past.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
                    <View style={{ flex: 1 }}>
                      <Text variant="label" style={{ fontWeight: '700' }}>{e.name}</Text>
                      <Text variant="small" tone="muted">{e.batch?.name} • {new Date(e.exam_date).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })}</Text>
                    </View>
                    <Text variant="small" tone="muted" style={{ fontWeight: '600' }}>{e.total_marks} marks</Text>
                  </View>
                ))}
              </Card>
            </Reveal>
          )}
        </>
      )}
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  card: { flexDirection: 'row', gap: spacing.md, padding: spacing.lg, borderRadius: radius.xl },
  icon: { width: 44, height: 44, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  past: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md },
})

