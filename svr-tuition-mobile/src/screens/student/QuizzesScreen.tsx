import React, { useMemo } from 'react'
import { StyleSheet, View } from 'react-native'
import {
  ArrowRight,
  CheckCircle2,
  ChevronRight,
  Clock,
  ListChecks,
  Sparkles,
  Trophy,
} from 'lucide-react-native'
import {
  Badge,
  Card,
  CardHeader,
  EmptyState,
  ErrorState,
  Reveal,
  Screen,
  SkeletonList,
  Tap,
  Text,
} from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import type { StudentScreenProps } from '../../navigation/types'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import type { StudentQuiz } from '../../types/database'

export default function QuizzesScreen({ navigation }: StudentScreenProps<'StudentQuizzes'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<StudentQuiz[]>(
    async () => {
      const { data: rows, error: e } = await supabase.rpc('student_quizzes')
      if (e) throw e
      return rows || []
    },
    { cacheKey: `student-quizzes:${uid}`, deps: [uid] }
  )

  const { open, done } = useMemo(
    () => ({
      open: (data || []).filter((q) => !q.submitted_at),
      done: (data || []).filter((q) => q.submitted_at),
    }),
    [data]
  )

  const renderQuizCard = (q: StudentQuiz) => {
    const isDone = !!q.submitted_at
    const pct = isDone && q.max_score ? Math.round(((q.score ?? 0) / q.max_score) * 100) : null
    const accent = !isDone
      ? palette.violet[isDark ? 400 : 600]
      : (pct ?? 0) >= 40
      ? palette.emerald[600]
      : palette.rose[600]

    return (
      <Tap
        key={q.id}
        onPress={() => navigation.navigate('StudentQuizAttempt', { id: q.id })}
        accessibilityRole="button"
        accessibilityLabel={q.title}
        style={[
          styles.quizCard,
          shadow.card,
          {
            backgroundColor: colors.card,
            borderColor: colors.cardBorder,
          },
        ]}
      >
        {/* Left Icon Badge */}
        <View
          style={[
            styles.iconWrap,
            {
              backgroundColor: isDone
                ? (pct ?? 0) >= 40
                  ? isDark ? 'rgba(16, 185, 129, 0.15)' : '#ecfdf5'
                  : isDark ? 'rgba(244, 63, 94, 0.15)' : '#fff1f2'
                : isDark ? 'rgba(139, 92, 246, 0.15)' : '#f5f3ff',
            },
          ]}
        >
          {isDone ? (
            <Trophy size={19} color={accent} />
          ) : (
            <ListChecks size={19} color={accent} />
          )}
        </View>

        {/* Center Details */}
        <View style={{ flex: 1, gap: 5 }}>
          <Text variant="subheading" numberOfLines={1} style={{ fontWeight: '700', fontSize: 15 }}>
            {q.title}
          </Text>

          {/* Micro Chips */}
          <View style={styles.chipRow}>
            <View style={[styles.microChip, { backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100] }]}>
              <Text variant="caption" tone="muted" style={styles.microChipText}>
                {q.question_count} Qs
              </Text>
            </View>

            <View style={[styles.microChip, { backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100] }]}>
              <Clock size={10} color={colors.mutedForeground} />
              <Text variant="caption" tone="muted" style={styles.microChipText}>
                {q.duration_minutes}m
              </Text>
            </View>

            <View style={[styles.microChip, { backgroundColor: isDark ? 'rgba(255,255,255,0.06)' : palette.slate[100] }]}>
              <Text variant="caption" tone="muted" style={styles.microChipText}>
                {q.max_score} pts
              </Text>
            </View>
          </View>
        </View>

        {/* Right Action / Status */}
        <View style={{ alignItems: 'flex-end', justifyContent: 'center' }}>
          {isDone ? (
            <View style={{ alignItems: 'flex-end', gap: 2 }}>
              <View
                style={[
                  styles.scorePill,
                  {
                    backgroundColor:
                      (pct ?? 0) >= 40
                        ? isDark ? 'rgba(16, 185, 129, 0.2)' : '#ecfdf5'
                        : isDark ? 'rgba(244, 63, 94, 0.2)' : '#fff1f2',
                    borderColor:
                      (pct ?? 0) >= 40
                        ? isDark ? 'rgba(16, 185, 129, 0.4)' : '#a7f3d0'
                        : isDark ? 'rgba(244, 63, 94, 0.4)' : '#fecdd3',
                  },
                ]}
              >
                <Text
                  style={[
                    styles.scoreText,
                    { color: (pct ?? 0) >= 40 ? palette.emerald[600] : palette.rose[600] },
                  ]}
                >
                  {q.score}/{q.max_score} ({pct}%)
                </Text>
              </View>
              {q.timed_out ? <Text variant="small" style={{ color: palette.rose[600], fontWeight: '600' }}>Time ended</Text> : null}
            </View>
          ) : q.started_at ? (
            <View style={[styles.actionPill, { backgroundColor: palette.amber[600] }]}>
              <Text style={styles.actionText}>Resume</Text>
              <ArrowRight size={12} color={palette.white} />
            </View>
          ) : (
            <View style={[styles.actionPill, { backgroundColor: palette.violet[600] }]}>
              <Text style={styles.actionText}>Start</Text>
              <ArrowRight size={12} color={palette.white} />
            </View>
          )}
        </View>
      </Tap>
    )
  }

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      {/* Sleek Header with Stat Pills */}
      <Reveal delay={0}>
        <View style={styles.headerRow}>
          <Text variant="title" style={{ fontWeight: '800', fontSize: 22 }}>
            Quizzes
          </Text>
          <View style={styles.statPills}>
            <View style={[styles.statPill, { backgroundColor: isDark ? 'rgba(139,92,246,0.15)' : '#f5f3ff' }]}>
              <View style={[styles.dot, { backgroundColor: palette.violet[500] }]} />
              <Text style={[styles.statPillText, { color: palette.violet[isDark ? 300 : 700] }]}>
                {open.length} Pending
              </Text>
            </View>
            <View style={[styles.statPill, { backgroundColor: isDark ? 'rgba(16,185,129,0.15)' : '#ecfdf5' }]}>
              <View style={[styles.dot, { backgroundColor: palette.emerald[500] }]} />
              <Text style={[styles.statPillText, { color: palette.emerald[isDark ? 300 : 700] }]}>
                {done.length} Completed
              </Text>
            </View>
          </View>
        </View>
      </Reveal>

      {loading && !data ? (
        <SkeletonList count={3} />
      ) : error && !data ? (
        <ErrorState error={error} onRetry={refetch} />
      ) : !data?.length ? (
        <EmptyState
          title="No quizzes available"
          description="Batch quizzes will appear here when assigned by your tutor."
          icon={<ListChecks size={26} color={colors.mutedForeground} />}
        />
      ) : (
        <View style={{ gap: spacing.lg }}>
          {/* Section 1: To Attempt */}
          <Reveal delay={40}>
            <View style={{ gap: spacing.sm }}>
              <View style={styles.sectionHead}>
                <Text variant="label" style={styles.sectionTitle}>
                  TO ATTEMPT
                </Text>
                <Badge label={String(open.length)} tone={open.length ? 'violet' : 'success'} />
              </View>

              {open.length ? (
                open.map(renderQuizCard)
              ) : (
                <View
                  style={[
                    styles.allDoneCard,
                    {
                      backgroundColor: isDark ? 'rgba(16, 185, 129, 0.08)' : '#f0fdf4',
                      borderColor: isDark ? 'rgba(16, 185, 129, 0.3)' : palette.emerald[200],
                    },
                  ]}
                >
                  <CheckCircle2 size={18} color={palette.emerald[600]} />
                  <Text style={[styles.allDoneText, { color: palette.emerald[isDark ? 300 : 700] }]}>
                    All quizzes completed!
                  </Text>
                </View>
              )}
            </View>
          </Reveal>

          {/* Section 2: Completed */}
          {done.length ? (
            <Reveal delay={80}>
              <View style={{ gap: spacing.sm }}>
                <View style={styles.sectionHead}>
                  <Text variant="label" style={styles.sectionTitle}>
                    COMPLETED
                  </Text>
                  <Badge label={String(done.length)} tone="neutral" />
                </View>

                {done.map(renderQuizCard)}
              </View>
            </Reveal>
          ) : null}
        </View>
      )}
    </Screen>
  )
}

const styles = StyleSheet.create({
  headerRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.sm,
    marginBottom: spacing.xs,
  },
  statPills: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  statPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    paddingHorizontal: 10,
    paddingVertical: 5,
    borderRadius: radius.full,
  },
  statPillText: {
    fontSize: 11,
    fontWeight: '700',
    letterSpacing: 0.2,
  },
  dot: {
    width: 6,
    height: 6,
    borderRadius: 3,
  },
  sectionHead: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 2,
  },
  sectionTitle: {
    fontSize: 11,
    fontWeight: '800',
    letterSpacing: 1.2,
  },
  quizCard: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
  },
  iconWrap: {
    width: 42,
    height: 42,
    borderRadius: radius.lg,
    alignItems: 'center',
    justifyContent: 'center',
  },
  chipRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  microChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 7,
    paddingVertical: 2,
    borderRadius: radius.sm,
  },
  microChipText: {
    fontSize: 11,
    fontWeight: '600',
  },
  actionPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 12,
    paddingVertical: 7,
    borderRadius: radius.full,
  },
  actionText: {
    color: palette.white,
    fontWeight: '700',
    fontSize: 12,
  },
  scorePill: {
    paddingHorizontal: 10,
    paddingVertical: 5,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  scoreText: {
    fontSize: 11,
    fontWeight: '800',
  },
  allDoneCard: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.sm,
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
  },
  allDoneText: {
    fontWeight: '700',
    fontSize: 13,
  },
})
