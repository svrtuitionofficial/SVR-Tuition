import React from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { ArrowRight, Clock, Moon, Palmtree, Sun } from 'lucide-react-native'
import { Card, Text } from '../ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import type { TuitionTiming, UserRole } from '../../types/database'
import { formatTimeRange } from '../../types/timings'
import { formatDisplayDateIST } from '../../lib/date-utils'

type Props = { timing: TuitionTiming | null | undefined; role: UserRole; onManage?: () => void }

export function TodayTuitionScheduleWidget({ timing, role, onManage }: Props) {
  const { colors, isDark } = useTheme()
  const isHoliday = Boolean(timing?.is_holiday)
  const holidayReason = timing?.holiday_reason || 'Center Closed'
  const hasMorning = Boolean(timing && !isHoliday && timing.morning_active && timing.morning_start_time)
  const hasEvening = Boolean(timing && !isHoliday && timing.evening_active && timing.evening_start_time)
  const canManage = role === 'admin' || role === 'tutor'
  const todayFormatted = formatDisplayDateIST(new Date(), { weekday: 'short', month: 'short', day: 'numeric' })

  const session = (opts: {
    icon: React.ReactNode
    title: string
    scheduled: boolean
    time: string
    notes: string | null | undefined
    fallback: string
    accent: string
    soft: string
    border: string
    bg: string
  }) => (
    <View style={[styles.session, { borderColor: opts.border, backgroundColor: opts.bg }]}>
      {/* Session Header: Left Icon + Title, Right Status Badge */}
      <View style={styles.sessionHead}>
        <View style={styles.sessionTitleGroup}>
          <View style={[styles.sessionIcon, { backgroundColor: opts.accent }]}>
            {opts.icon}
          </View>
          <Text style={[styles.sessionTitle, { color: colors.foreground }]} numberOfLines={1}>
            {opts.title}
          </Text>
        </View>

        <View
          style={[
            styles.sessionStatusPill,
            {
              backgroundColor: opts.scheduled
                ? opts.soft
                : (isDark ? 'rgba(148,163,184,0.15)' : palette.slate[100]),
            },
          ]}
        >
          <Text
            style={[
              styles.sessionStatusText,
              { color: opts.scheduled ? opts.accent : colors.mutedForeground },
            ]}
            numberOfLines={1}
          >
            {opts.scheduled ? 'Scheduled' : 'Not Scheduled'}
          </Text>
        </View>
      </View>

      {/* Time display */}
      <Text style={[styles.sessionTime, { color: colors.foreground }]} numberOfLines={1}>
        {opts.time}
      </Text>

      {/* Notes or fallback subtitle */}
      {opts.notes ? (
        <Text style={[styles.sessionNotes, { color: opts.accent }]} numberOfLines={1}>
          📝 {opts.notes}
        </Text>
      ) : (
        <Text style={[styles.sessionFallback, { color: colors.mutedForeground }]} numberOfLines={1}>
          {opts.fallback}
        </Text>
      )}
    </View>
  )

  return (
    <Card style={[shadow.card, { borderRadius: radius.xxl, borderColor: colors.cardBorder }]}>
      {/* Top Header Row: Left Clock + Title + Date; Right "Calendar" Button */}
      <View style={styles.headerRow}>
        <View style={styles.headerLeft}>
          <View style={[styles.clockIcon, { backgroundColor: palette.emerald[600] }]}>
            <Clock size={18} color={palette.white} />
          </View>

          <View style={styles.headerTitleCol}>
            <Text style={[styles.headerTitle, { color: colors.foreground }]} numberOfLines={1}>
              Today's Tuition Schedule
            </Text>

            <View style={styles.headerSubRow}>
              <View
                style={[
                  styles.dateBadge,
                  {
                    backgroundColor: isDark ? 'rgba(16,185,129,0.18)' : palette.emerald[50],
                    borderColor: isDark ? 'rgba(16,185,129,0.3)' : palette.emerald[200],
                  },
                ]}
              >
                <Text
                  style={[
                    styles.dateBadgeText,
                    { color: isDark ? palette.emerald[300] : palette.emerald[700] },
                  ]}
                >
                  {todayFormatted}
                </Text>
              </View>
              <Text style={[styles.headerSubText, { color: colors.mutedForeground }]} numberOfLines={1}>
                • Daily timings
              </Text>
            </View>
          </View>
        </View>

        {onManage ? (
          <Pressable
            onPress={onManage}
            accessibilityRole="button"
            accessibilityLabel={canManage ? 'Manage Timings' : 'View Calendar'}
            style={({ pressed }) => [
              styles.calButton,
              {
                backgroundColor: canManage
                  ? (isDark ? 'rgba(16,185,129,0.15)' : palette.emerald[50])
                  : (isDark ? 'rgba(255,255,255,0.06)' : colors.surface),
                borderColor: canManage
                  ? (isDark ? palette.emerald[800] : palette.emerald[200])
                  : colors.border,
                opacity: pressed ? 0.75 : 1,
              },
            ]}
          >
            <Text
              style={[
                styles.calButtonText,
                {
                  color: canManage
                    ? (isDark ? palette.emerald[300] : palette.emerald[700])
                    : colors.foreground,
                },
              ]}
            >
              {canManage ? 'Manage' : 'Calendar'}
            </Text>
            <ArrowRight
              size={12}
              color={
                canManage
                  ? (isDark ? palette.emerald[300] : palette.emerald[700])
                  : colors.mutedForeground
              }
            />
          </Pressable>
        ) : null}
      </View>

      {/* Content: Holiday Alert or Morning & Evening Sessions */}
      {isHoliday ? (
        <View
          style={[
            styles.holiday,
            {
              borderColor: isDark ? 'rgba(244,63,94,0.35)' : palette.rose[200],
              backgroundColor: isDark ? 'rgba(244,63,94,0.12)' : palette.rose[50],
            },
          ]}
        >
          <View style={[styles.holidayIcon, { backgroundColor: palette.rose[500] }]}>
            <Palmtree size={20} color={palette.white} />
          </View>
          <View style={{ flex: 1, gap: 2 }}>
            <Text style={[styles.holidayTitle, { color: isDark ? palette.rose[200] : palette.rose[800] }]}>
              Holiday / Tuition Closed Today
            </Text>
            <Text style={[styles.holidayReason, { color: isDark ? palette.rose[300] : palette.rose[700] }]}>
              Reason: {holidayReason}
            </Text>
          </View>
        </View>
      ) : (
        <View style={{ gap: spacing.md, marginTop: spacing.md }}>
          {session({
            icon: <Sun size={15} color={palette.white} />,
            title: 'Morning Tuition',
            scheduled: hasMorning,
            time: hasMorning
              ? formatTimeRange(timing?.morning_start_time, timing?.morning_end_time)
              : '06:00 AM – 08:00 AM (Default)',
            notes: timing?.morning_notes,
            fallback: 'Morning academic session',
            accent: palette.amber[500],
            soft: isDark ? 'rgba(245,158,11,0.2)' : palette.amber[100],
            border: isDark ? 'rgba(245,158,11,0.25)' : palette.amber[200],
            bg: isDark ? 'rgba(245,158,11,0.06)' : '#fffdf8',
          })}
          {session({
            icon: <Moon size={15} color={palette.white} />,
            title: 'Evening Tuition',
            scheduled: hasEvening,
            time: hasEvening
              ? formatTimeRange(timing?.evening_start_time, timing?.evening_end_time)
              : '05:30 PM – 08:30 PM (Default)',
            notes: timing?.evening_notes,
            fallback: 'Evening academic session',
            accent: palette.indigo[600],
            soft: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[100],
            border: isDark ? 'rgba(99,102,241,0.25)' : palette.indigo[200],
            bg: isDark ? 'rgba(99,102,241,0.06)' : '#fafbff',
          })}
        </View>
      )}
    </Card>
  )
}

const styles = StyleSheet.create({
  headerRow: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.sm,
  },
  headerLeft: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    minWidth: 0,
  },
  clockIcon: {
    width: 36,
    height: 36,
    borderRadius: 11,
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
  },
  headerTitleCol: {
    flex: 1,
    minWidth: 0,
    gap: 3,
  },
  headerTitle: {
    fontSize: 15,
    fontWeight: '800',
    letterSpacing: -0.3,
  },
  headerSubRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  dateBadge: {
    paddingHorizontal: 7,
    paddingVertical: 1.5,
    borderRadius: radius.full,
    borderWidth: 1,
    flexShrink: 0,
  },
  dateBadgeText: {
    fontSize: 10,
    fontWeight: '700',
  },
  headerSubText: {
    fontSize: 11,
    flexShrink: 1,
  },
  calButton: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 10,
    paddingVertical: 6,
    borderRadius: radius.full,
    borderWidth: 1,
    flexShrink: 0,
  },
  calButtonText: {
    fontSize: 11,
    fontWeight: '700',
  },
  session: {
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
    gap: 4,
  },
  sessionHead: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    gap: spacing.xs,
  },
  sessionTitleGroup: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    minWidth: 0,
  },
  sessionIcon: {
    width: 26,
    height: 26,
    borderRadius: 8,
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
  },
  sessionTitle: {
    fontSize: 14,
    fontWeight: '700',
    flexShrink: 1,
  },
  sessionStatusPill: {
    paddingHorizontal: 7,
    paddingVertical: 2.5,
    borderRadius: radius.full,
    flexShrink: 0,
  },
  sessionStatusText: {
    fontSize: 10,
    fontWeight: '700',
  },
  sessionTime: {
    fontSize: 16,
    fontWeight: '800',
    letterSpacing: -0.3,
    marginTop: 2,
  },
  sessionNotes: {
    fontSize: 11,
    fontWeight: '600',
    marginTop: 1,
  },
  sessionFallback: {
    fontSize: 11,
    marginTop: 1,
  },
  holiday: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
    marginTop: spacing.md,
  },
  holidayIcon: {
    width: 38,
    height: 38,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
    flexShrink: 0,
  },
  holidayTitle: {
    fontSize: 13,
    fontWeight: '700',
  },
  holidayReason: {
    fontSize: 11,
  },
})
