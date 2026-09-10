import React, { useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { BookOpen, ChevronDown, TrendingDown, TrendingUp, Trophy } from 'lucide-react-native'
import { EmptyState, ErrorState, LoadingState, Screen, SkeletonList, StatGrid, StatTile, Text } from '../../components/ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { useLinkedStudents } from './hooks/useLinkedStudents'
import { StudentSelector } from './components/StudentSelector'
import { NoStudentsLinked, ReadOnlyNotice } from './components/ReadOnlyNotice'
import type { ParentTabProps } from '../../navigation/types'
import type { Marks } from '../../types/database'

type MarkWithExam = Marks & { exam?: { name: string; description: string | null; total_marks: number; exam_date: string; batch?: { name: string } | null } | null }

async function loadMarks(studentId: string) {
  const { data, error } = await supabase.from('marks').select('*, exam:exams(name, description, total_marks, exam_date, batch:batches(name))').eq('student_id', studentId).order('created_at', { ascending: false })
  if (error) throw error
  return { key: studentId, marks: (data ?? []) as unknown as MarkWithExam[] }
}

const gradeColor = (p: number) => (p >= 90 ? palette.emerald[500] : p >= 80 ? palette.green[500] : p >= 70 ? palette.blue[500] : p >= 60 ? palette.amber[500] : p >= 40 ? palette.orange[500] : palette.red[500])
const barColor = (p: number) => (p >= 80 ? palette.green[500] : p >= 60 ? palette.blue[500] : p >= 40 ? palette.amber[500] : palette.red[500])
const letterGrade = (p: number) => (p >= 90 ? 'A+' : p >= 80 ? 'A' : p >= 70 ? 'B+' : p >= 60 ? 'B' : p >= 50 ? 'C' : p >= 40 ? 'D' : 'F')
const pctOf = (m: MarkWithExam) => (m.score / (m.exam?.total_marks || 100)) * 100

export default function ResultsScreen(_: ParentTabProps<'ParentResults'>) {
  const { colors, isDark } = useTheme()
  const ls = useLinkedStudents()
  const sid = ls.selectedId
  const q = useAsyncData(() => loadMarks(sid!), { cacheKey: `parent-results:${ls.uid}:${sid}`, deps: [sid], enabled: !!sid })
  const marks = q.data?.key === sid ? q.data.marks : null
  const [expanded, setExpanded] = useState<string | null>(null)
  const refresh = async () => { await Promise.all([ls.refresh(), q.refresh()]) }

  const pcts = (marks ?? []).map(pctOf)
  const avg = pcts.length ? pcts.reduce((a, b) => a + b, 0) / pcts.length : 0
  const highest = pcts.length ? Math.max(...pcts) : 0
  const lowest = pcts.length ? Math.min(...pcts) : 0

  const list = () => {
    if (!marks) return q.error ? <ErrorState error={q.error} onRetry={q.refetch} /> : <SkeletonList count={3} lines={2} />
    if (!marks.length) return <EmptyState title="No exam results available yet" icon={<BookOpen size={26} color={colors.mutedForeground} />} />
    return marks.map((m) => {
      const total = m.exam?.total_marks || 100
      const pct = pctOf(m)
      const c = gradeColor(pct)
      const open = expanded === m.id
      return (
        <View key={m.id} style={[styles.item, shadow.card, { backgroundColor: isDark ? `${c}1a` : `${c}14`, borderColor: `${c}4d` }]}>
          <Pressable onPress={() => setExpanded(open ? null : m.id)} accessibilityRole="button" accessibilityState={{ expanded: open }} style={styles.itemHead}>
            <View style={[styles.grade, { backgroundColor: colors.card }]}><Text variant="heading" style={{ color: c }}>{letterGrade(pct)}</Text></View>
            <View style={{ flex: 1 }}>
              <Text variant="subheading">{m.exam?.name || 'Exam'}</Text>
              <Text variant="small" tone="muted">{m.exam?.batch?.name || 'Batch'} • {m.exam?.exam_date ? new Date(m.exam.exam_date).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) : 'Date unknown'}</Text>
            </View>
            <View style={{ alignItems: 'flex-end' }}>
              <Text variant="heading" style={{ color: c }}>{m.score}/{total}</Text>
              <Text variant="small" tone="muted">{pct.toFixed(1)}%</Text>
            </View>
            <ChevronDown size={18} color={colors.mutedForeground} style={{ transform: [{ rotate: open ? '180deg' : '0deg' }] }} />
          </Pressable>
          {open ? (
            <View style={[styles.itemBody, { borderTopColor: colors.border }]}>
              <View>
                <View style={[styles.between, { marginBottom: 6 }]}>
                  <Text variant="small" tone="muted">Score</Text>
                  <Text variant="small" style={{ color: c }}>{pct.toFixed(1)}%</Text>
                </View>
                <View style={[styles.bar, { backgroundColor: colors.border }]}><View style={{ width: `${Math.min(100, Math.max(0, pct))}%`, height: '100%', borderRadius: radius.full, backgroundColor: barColor(pct) }} /></View>
              </View>
              {m.exam?.description ? (
                <View>
                  <Text variant="small" tone="muted">Description</Text>
                  <Text variant="body">{m.exam.description}</Text>
                </View>
              ) : null}
              {m.remarks ? (
                <View style={[styles.remarks, { backgroundColor: colors.card }]}>
                  <Text variant="small" tone="muted" style={{ marginBottom: 2 }}>Teacher's Remarks</Text>
                  <Text variant="body">{m.remarks}</Text>
                </View>
              ) : null}
            </View>
          ) : null}
        </View>
      )
    })
  }

  return (
    <Screen refreshing={ls.refreshing || q.refreshing} onRefresh={refresh}>
      <View style={styles.head}>
        <View style={[styles.iconTile, { backgroundColor: 'rgba(59,130,246,0.15)' }]}><BookOpen size={24} color={palette.blue[500]} /></View>
        <View style={{ flex: 1 }}>
          <Text variant="title">Exam Results</Text>
          <Text variant="caption" tone="muted">View your child's exam scores and progress</Text>
        </View>
      </View>
      <StudentSelector students={ls.students} value={ls.selectedId} onChange={ls.select} />
      {ls.loading && !ls.students.length ? <LoadingState /> : ls.error && !ls.students.length ? <ErrorState error={ls.error} onRetry={ls.refetch} /> : !sid ? <NoStudentsLinked /> : (
        <>
          <StatGrid>
            <StatTile label="Total Exams" value={marks?.length ?? 0} color={palette.blue[500]} icon={<BookOpen size={20} color={palette.blue[500]} />} />
            <StatTile label="Average" value={`${avg.toFixed(1)}%`} color={gradeColor(avg)} icon={<Trophy size={20} color={palette.amber[500]} />} />
            <StatTile label="Highest" value={`${highest.toFixed(1)}%`} color={palette.green[500]} icon={<TrendingUp size={20} color={palette.green[500]} />} />
            <StatTile label="Lowest" value={`${lowest.toFixed(1)}%`} color={palette.red[500]} icon={<TrendingDown size={20} color={palette.red[500]} />} />
          </StatGrid>
          {list()}
          <ReadOnlyNotice text="This is a read-only view. Contact the tuition center for any result queries." />
        </>
      )}
    </Screen>
  )
}

const styles = StyleSheet.create({
  head: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  iconTile: { width: 44, height: 44, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  item: { borderRadius: radius.xl, borderWidth: 1 },
  itemHead: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, minHeight: 64 },
  grade: { width: 48, height: 48, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  itemBody: { paddingHorizontal: spacing.md, paddingBottom: spacing.md, paddingTop: spacing.md, borderTopWidth: StyleSheet.hairlineWidth, gap: spacing.md },
  between: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  bar: { height: 10, borderRadius: radius.full, overflow: 'hidden' },
  remarks: { padding: spacing.md, borderRadius: radius.lg },
})
