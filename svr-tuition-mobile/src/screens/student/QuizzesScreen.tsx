import React, { useMemo } from 'react'
import { StyleSheet, View } from 'react-native'
import { CheckCircle2, ChevronRight, ListChecks, Timer, Trophy } from 'lucide-react-native'
import { Badge, Card, CardHeader, EmptyState, ErrorState, Screen, SkeletonList, Tap, Text } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import type { StudentScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { StudentQuiz } from '../../types/database'

export default function QuizzesScreen({ navigation }: StudentScreenProps<'StudentQuizzes'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<StudentQuiz[]>(async () => {
    const { data: rows, error: e } = await supabase.rpc('student_quizzes')
    if (e) throw e
    return rows || []
  }, { cacheKey: `student-quizzes:${uid}`, deps: [uid] })

  const { open, done } = useMemo(() => ({
    open: (data || []).filter((q) => !q.submitted_at),
    done: (data || []).filter((q) => q.submitted_at),
  }), [data])

  const row = (q: StudentQuiz) => {
    const pct = q.submitted_at && q.max_score ? Math.round(((q.score ?? 0) / q.max_score) * 100) : null
    const accent = pct === null ? palette.violet[isDark ? 400 : 600] : pct >= 40 ? palette.emerald[600] : palette.rose[600]
    return (
      <Tap key={q.id} onPress={() => navigation.navigate('StudentQuizAttempt', { id: q.id })} accessibilityRole="button" style={[styles.row, { borderColor: colors.border, backgroundColor: colors.surface }]}>
        <View style={[styles.icon, { backgroundColor: `${accent}1f` }]}>{pct === null ? <ListChecks size={18} color={accent} /> : <Trophy size={18} color={accent} />}</View>
        <View style={{ flex: 1, gap: 2 }}>
          <Text variant="label" numberOfLines={1}>{q.title}</Text>
          <Text variant="small" tone="muted" numberOfLines={1}>{q.batch_name} · {q.question_count} questions · {q.max_score} marks</Text>
          <View style={styles.meta}>
            {pct === null ? (
              <>
                <Timer size={12} color={colors.mutedForeground} />
                <Text variant="small" tone="muted">{q.duration_minutes} min</Text>
                {q.started_at ? <Badge label="In progress" tone="warning" /> : <Badge label="New" tone="violet" />}
              </>
            ) : (
              <Text variant="small" style={{ color: accent, fontWeight: '700' }}>Scored {q.score}/{q.max_score} ({pct}%)</Text>
            )}
          </View>
        </View>
        <ChevronRight size={16} color={colors.mutedForeground} />
      </Tap>
    )
  }

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={[styles.hero, { backgroundColor: isDark ? colors.card : palette.violet[50], borderColor: isDark ? colors.cardBorder : palette.violet[100] }]}>
        <Text variant="title">Online Quizzes</Text>
        <Text variant="caption" tone="muted">Timed MCQ tests from your tutors. Scores and answer explanations appear right after you submit.</Text>
      </View>
      {loading && !data ? <SkeletonList count={3} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : !data?.length ? (
        <EmptyState title="No quizzes yet" description="When your tutor publishes a quiz for your batch it shows up here." icon={<ListChecks size={26} color={colors.mutedForeground} />} />
      ) : (
        <>
          <Card style={{ gap: spacing.sm }}>
            <CardHeader title="To attempt" right={<Badge label={String(open.length)} tone={open.length ? 'violet' : 'success'} />} />
            {open.length ? open.map(row) : <View style={styles.meta}><CheckCircle2 size={16} color={palette.emerald[600]} /><Text variant="caption" tone="muted">All quizzes completed</Text></View>}
          </Card>
          {done.length ? (
            <Card style={{ gap: spacing.sm }}>
              <CardHeader title="Completed" subtitle="Tap to review answers" />
              {done.map(row)}
            </Card>
          ) : null}
        </>
      )}
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, borderWidth: 1, padding: spacing.xl, gap: spacing.sm },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  icon: { width: 40, height: 40, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 6, flexWrap: 'wrap' },
})
