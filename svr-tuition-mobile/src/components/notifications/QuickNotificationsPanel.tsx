import React, { useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { useNavigation } from '@react-navigation/native'
import { Bell, BookOpen, ChevronRight, FileText, MessageSquare, Sparkles } from 'lucide-react-native'
import { Tap, Text } from '../ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { roleTarget } from '../../navigation/roleNav'
import { useAuth } from '../../auth/AuthProvider'

export type QuickNotificationItem = {
  id: string
  title: string
  message: string | null
  created_at: string
  link?: string | null
  kind?: string | null
  is_read?: boolean
}

const PAGE_SIZE = 4

export function formatNotificationTime(value: string | null | undefined): string {
  if (!value) return 'Date unavailable'
  const date = new Date(value)
  if (Number.isNaN(date.getTime())) return 'Date unavailable'
  const now = new Date()
  const sameDay = (a: Date, b: Date) => a.getDate() === b.getDate() && a.getMonth() === b.getMonth() && a.getFullYear() === b.getFullYear()
  const yesterday = new Date(now)
  yesterday.setDate(yesterday.getDate() - 1)
  const timeStr = date.toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit', hour12: true })
  if (sameDay(date, now)) return `Today, ${timeStr}`
  if (sameDay(date, yesterday)) return `Yesterday, ${timeStr}`
  return `${date.toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })} • ${timeStr}`
}

function kindStyle(kind?: string | null) {
  switch (kind) {
    case 'message': return { Icon: MessageSquare, color: palette.rose[500], soft: 'rgba(244,63,94,0.15)' }
    case 'homework-due': return { Icon: BookOpen, color: palette.amber[500], soft: 'rgba(245,158,11,0.15)' }
    case 'test-due': return { Icon: FileText, color: palette.blue[500], soft: 'rgba(59,130,246,0.15)' }
    default: return { Icon: Bell, color: palette.indigo[600], soft: 'rgba(79,70,229,0.15)' }
  }
}

export function QuickNotificationsPanel({ items }: { items: QuickNotificationItem[] }) {
  const { colors, isDark } = useTheme()
  const navigation = useNavigation<any>()
  const { role } = useAuth()
  const [visible, setVisible] = useState(PAGE_SIZE)

  if (items.length === 0) {
    return (
      <View style={styles.empty}>
        <View style={[styles.emptyIcon, shadow.card, { backgroundColor: isDark ? 'rgba(99,102,241,0.15)' : palette.indigo[50] }]}>
          <Bell size={24} color={palette.indigo[isDark ? 400 : 600]} />
          <Sparkles size={14} color={palette.amber[500]} style={styles.sparkle} />
        </View>
        <Text variant="subheading" style={{ textAlign: 'center', fontWeight: '700' }}>No notifications right now</Text>
        <Text variant="caption" tone="muted" style={{ textAlign: 'center', maxWidth: 280, marginTop: 2 }}>
          New tutor messages, homework reminders, and exam schedules will appear here.
        </Text>
      </View>
    )
  }

  const shown = items.slice(0, visible)
  const remaining = items.length - shown.length

  return (
    <View style={{ gap: spacing.sm }}>
      {shown.map((n) => {
        const { Icon, color } = kindStyle(n.kind)
        const target = roleTarget(n.link, role)
        const isUnread = n.is_read === false

        const handlePress = () => {
          if (target) {
            navigation.navigate(target.screen as never, target.params as never)
          }
        }

        const itemContent = (
          <View
            style={[
              styles.item,
              shadow.card,
              {
                borderColor: isUnread
                  ? (isDark ? 'rgba(99,102,241,0.35)' : palette.indigo[200])
                  : colors.cardBorder,
                backgroundColor: isUnread
                  ? (isDark ? 'rgba(99,102,241,0.1)' : '#f6f8ff')
                  : colors.surface,
              },
            ]}
          >
            {/* Unread indicator dot */}
            {isUnread ? (
              <View style={[styles.unreadDot, { backgroundColor: palette.indigo[500] }]} />
            ) : null}

            {/* Squircle icon */}
            <View style={[styles.itemIcon, shadow.card, { backgroundColor: color }]}>
              <Icon size={18} color={palette.white} />
            </View>

            {/* Content Details */}
            <View style={{ flex: 1, minWidth: 0, gap: 2 }}>
              <View style={styles.titleRow}>
                <Text variant="label" numberOfLines={1} style={{ flexShrink: 1, fontWeight: '700' }}>
                  {n.title}
                </Text>
                <Text variant="small" tone="muted" style={{ fontWeight: '500', fontSize: 11 }}>
                  {formatNotificationTime(n.created_at)}
                </Text>
              </View>
              <Text variant="caption" tone="muted" numberOfLines={2} style={{ lineHeight: 17 }}>
                {n.message || 'No description provided.'}
              </Text>
            </View>

            {/* Action pill if link is available */}
            {n.link && target ? (
              <View
                style={[
                  styles.viewPill,
                  {
                    backgroundColor: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50],
                    borderColor: isDark ? palette.indigo[700] : palette.indigo[200],
                  },
                ]}
              >
                <Text variant="small" style={{ color: isDark ? palette.indigo[300] : palette.indigo[700], fontWeight: '700', fontSize: 11 }}>
                  View
                </Text>
                <ChevronRight size={12} color={isDark ? palette.indigo[300] : palette.indigo[700]} />
              </View>
            ) : null}
          </View>
        )

        if (target) {
          return (
            <Tap key={n.id} onPress={handlePress} accessibilityRole="button" accessibilityLabel={`View ${n.title}`}>
              {itemContent}
            </Tap>
          )
        }

        return <View key={n.id}>{itemContent}</View>
      })}

      {remaining > 0 ? (
        <Tap
          onPress={() => setVisible((v) => v + PAGE_SIZE)}
          accessibilityRole="button"
          containerStyle={{ marginTop: spacing.xs }}
          style={[styles.more, { borderColor: colors.border, backgroundColor: colors.surface }]}
        >
          <Text variant="label" style={{ fontWeight: '700' }}>Show more notifications</Text>
          <View style={[styles.count, { backgroundColor: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[100] }]}>
            <Text variant="small" style={{ color: palette.indigo[isDark ? 300 : 700], fontWeight: '700' }}>+{remaining}</Text>
          </View>
        </Tap>
      ) : null}
    </View>
  )
}

const styles = StyleSheet.create({
  empty: { alignItems: 'center', paddingVertical: spacing.xxl, gap: 6 },
  emptyIcon: { width: 56, height: 56, borderRadius: 18, alignItems: 'center', justifyContent: 'center', marginBottom: spacing.xs },
  sparkle: { position: 'absolute', top: 8, right: 8 },
  item: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: spacing.md,
    padding: spacing.md,
    borderRadius: radius.xl,
    borderWidth: 1,
    overflow: 'hidden',
  },
  unreadDot: {
    position: 'absolute',
    top: 6,
    left: 6,
    width: 6,
    height: 6,
    borderRadius: 3,
  },
  itemIcon: {
    width: 38,
    height: 38,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
  },
  titleRow: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.xs },
  viewPill: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 2,
    paddingHorizontal: 9,
    paddingVertical: 5,
    borderRadius: radius.full,
    borderWidth: 1,
    alignSelf: 'center',
  },
  more: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'center',
    gap: spacing.sm,
    minHeight: 46,
    borderRadius: radius.full,
    borderWidth: 1,
  },
  count: { paddingHorizontal: 8, paddingVertical: 2, borderRadius: radius.full },
})
