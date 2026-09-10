import React, { useMemo } from 'react'
import { StyleSheet, View } from 'react-native'
import { Calendar, Download, ExternalLink } from 'lucide-react-native'
import { Button, Card, EmptyState, ErrorState, SkeletonList, Text } from '../ui'
import { radius, spacing, useTheme } from '../../theme'
import { downloadIcs, getGoogleCalendarLink, type CalendarEventItem } from '../../lib/calendar-events'
import { formatDateIST } from '../../lib/date-utils'
import { openExternal } from '../../lib/files'

type Props = {
  title: string
  subtitle: string
  events: CalendarEventItem[]
  fileName: string
  loading?: boolean
  error?: unknown
  onRetry?: () => void
}

const time = (iso: string) => new Date(iso).toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: true })

export function CalendarAgenda({ title, subtitle, events, fileName, loading, error, onRetry }: Props) {
  const { colors } = useTheme()
  const grouped = useMemo(() => {
    const groups: Record<string, CalendarEventItem[]> = {}
    events.forEach((e) => { const k = formatDateIST(e.start); (groups[k] ??= []).push(e) })
    return Object.entries(groups)
      .sort(([a], [b]) => new Date(a).getTime() - new Date(b).getTime())
      .map(([date, items]) => ({ date, items: items.sort((a, b) => new Date(a.start).getTime() - new Date(b.start).getTime()) }))
  }, [events])

  return (
    <View style={{ gap: spacing.md }}>
      <View>
        <Text variant="title">{title}</Text>
        <Text variant="caption" tone="muted" style={{ marginTop: 2 }}>{subtitle}</Text>
      </View>
      <Button title="Download All (.ics)" variant="outline" disabled={events.length === 0} onPress={() => downloadIcs(events, fileName)} icon={<Download size={16} color={colors.foreground} />} />
      {loading && events.length === 0 ? <SkeletonList count={3} lines={2} /> : error && events.length === 0 ? <ErrorState error={error} onRetry={onRetry} /> : events.length === 0 ? (
        <EmptyState title="No upcoming events to display" icon={<Calendar size={26} color={colors.mutedForeground} />} />
      ) : grouped.map((g) => (
        <Card key={g.date}>
          <Text variant="heading" style={{ marginBottom: spacing.sm }}>{new Date(g.date).toLocaleDateString('en-IN', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })}</Text>
          <View style={{ gap: spacing.sm }}>
            {g.items.map((e) => (
              <View key={e.id} style={[styles.event, { borderColor: colors.cardBorder, backgroundColor: colors.surface }]}>
                <Text variant="subheading">{e.title}</Text>
                <Text variant="caption" tone="muted">{time(e.start)} - {time(e.end || e.start)}{e.category ? ` • ${e.category}` : ''}</Text>
                {e.description ? <Text variant="caption" tone="muted">{e.description}</Text> : null}
                <View style={styles.actions}>
                  <Button title="ICS" size="sm" variant="outline" onPress={() => downloadIcs([e], `${fileName}-${e.id}`)} icon={<Download size={14} color={colors.foreground} />} />
                  <Button title="Google" size="sm" variant="outline" onPress={() => openExternal(getGoogleCalendarLink(e))} icon={<ExternalLink size={14} color={colors.foreground} />} />
                </View>
              </View>
            ))}
          </View>
        </Card>
      ))}
    </View>
  )
}

const styles = StyleSheet.create({
  event: { padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, gap: 4 },
  actions: { flexDirection: 'row', gap: spacing.sm, marginTop: spacing.sm },
})
