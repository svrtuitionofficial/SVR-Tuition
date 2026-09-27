import React, { useMemo, useState } from 'react'
import { Pressable, SectionList, StyleSheet, View } from 'react-native'
import { listPerf } from '../../lib/device-tier'
import Svg, { Circle } from 'react-native-svg'
import { Check, Clock, Search, X } from 'lucide-react-native'
import { EmptyState, ErrorState, Input, Reveal, Screen, SkeletonAttendance, Tap, Text, useCountUp } from '../../components/ui'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { usePullRefresh } from '../../hooks/usePullRefresh'
import { supabase } from '../../lib/supabase'
import { haptics } from '../../lib/haptics'
import type { StudentScreenProps } from '../../navigation/types'

// Intl formatting is the slowest call on Hermes; each date is formatted once per process, not once per row per render.
const dateLabels = new Map<string, string>()
function dateLabel(date: string) {
  let l = dateLabels.get(date)
  if (!l) { l = new Date(date).toLocaleDateString('en-US', { weekday: 'short', month: 'short', day: 'numeric', year: 'numeric' }); dateLabels.set(date, l) }
  return l
}
import type { Attendance, AttendanceStatus, Batch } from '../../types/database'

type Row = Attendance & { batch?: Batch; batch_name: string }
type Stats = { total: number; present: number; absent: number; late: number }

async function loadAttendance(uid: string): Promise<{ attendance: Row[]; stats: Stats }> {
  const { data, error } = await supabase.from('attendance').select('*').eq('student_id', uid).order('date', { ascending: false }).limit(60)
  if (error) throw error
  const rows = data ?? []
  const ids = [...new Set(rows.map((r) => r.batch_id))]
  const batches = ids.length ? (await supabase.from('batches').select('*').in('id', ids)).data ?? [] : []
  const bm = new Map(batches.map((b) => [b.id, b]))
  const attendance: Row[] = rows.map((r) => ({ ...r, batch: bm.get(r.batch_id), batch_name: bm.get(r.batch_id)?.name || 'General Batch' }))
  const stats: Stats = { total: rows.length, present: rows.filter((r) => r.status === 'present').length, absent: rows.filter((r) => r.status === 'absent').length, late: rows.filter((r) => r.status === 'late').length }
  return { attendance, stats }
}

const STATUS: Record<AttendanceStatus, { color: string; Icon: typeof Check }> = {
  present: { color: palette.emerald[600], Icon: Check },
  late: { color: palette.amber[600], Icon: Clock },
  absent: { color: palette.rose[600], Icon: X },
}

function Donut({ rate, color }: { rate: number; color: string }) {
  const { colors } = useTheme()
  const displayRate = useCountUp(rate, 700)
  const size = 96; const stroke = 10; const r = (size - stroke) / 2; const c = 2 * Math.PI * r
  return (
    <View style={{ width: size, height: size, alignItems: 'center', justifyContent: 'center' }}>
      <Svg width={size} height={size} style={StyleSheet.absoluteFill}>
        <Circle cx={size / 2} cy={size / 2} r={r} stroke={colors.muted} strokeWidth={stroke} fill="none" />
        <Circle cx={size / 2} cy={size / 2} r={r} stroke={color} strokeWidth={stroke} fill="none" strokeLinecap="round" strokeDasharray={`${c} ${c}`} strokeDashoffset={c * (1 - Math.min(100, Math.max(0, displayRate)) / 100)} rotation={-90} origin={`${size / 2}, ${size / 2}`} />
      </Svg>
      <Text variant="heading" style={{ color, fontWeight: '800' }}>{displayRate}%</Text>
    </View>
  )
}

function AnimatedTile({ label, value, color, isDark, colors }: { label: string; value: number; color: string; isDark: boolean; colors: any }) {
  const animatedValue = useCountUp(value, 600)
  return (
    <View style={[styles.tile, { backgroundColor: isDark ? colors.card : `${color}14`, borderColor: `${color}44` }]}>
      <Text variant="title" style={{ color, fontWeight: '800' }}>{animatedValue}</Text>
      <Text variant="small" tone="muted">{label}</Text>
    </View>
  )
}

export default function AttendanceScreen(_: StudentScreenProps<'StudentAttendance'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData(() => loadAttendance(uid), { cacheKey: `student-attendance:${uid}`, deps: [uid] })
  const [search, setSearch] = useState('')
  const [status, setStatus] = useState<'all' | AttendanceStatus>('all')
  const stats = data?.stats ?? { total: 0, present: 0, absent: 0, late: 0 }
  const rate = stats.total ? Math.round(((stats.present + stats.late) / stats.total) * 100) : 100
  const good = rate >= 75
  const accent = good ? palette.emerald[600] : palette.amber[600]

  const sections = useMemo(() => {
    const q = search.trim().toLowerCase()
    const rows = (data?.attendance ?? []).filter((r) => (status === 'all' || r.status === status) && (!q || r.batch_name.toLowerCase().includes(q) || r.date.includes(q) || r.status.includes(q)))
    const groups: Record<string, Row[]> = {}
    for (const r of rows) (groups[r.batch_name] ??= []).push(r)
    return Object.entries(groups).map(([title, items]) => ({ title, data: items }))
  }, [data, search, status])

  const pills: { v: 'all' | AttendanceStatus; label: string; color: string }[] = [
    { v: 'all', label: `All (${stats.total})`, color: palette.slate[800] },
    { v: 'present', label: 'Present', color: palette.emerald[600] },
    ...(stats.late > 0 ? [{ v: 'late' as const, label: 'Late', color: palette.amber[600] }] : []),
    ...(stats.absent > 0 ? [{ v: 'absent' as const, label: 'Absent', color: palette.rose[600] }] : []),
  ]
  const tiles = [{ label: 'Total', value: stats.total, color: palette.slate[500] }, { label: 'Present', value: stats.present, color: palette.emerald[600] }, { label: 'Late', value: stats.late, color: palette.amber[600] }, { label: 'Absent', value: stats.absent, color: palette.rose[600] }]

  const pull = usePullRefresh(refresh, refreshing)
  return (
    <Screen scroll={false} padded={false}>
      <SectionList
        sections={sections}
        keyExtractor={(r) => r.id}
        stickySectionHeadersEnabled={false}
        {...listPerf}
        contentContainerStyle={{ padding: spacing.lg, gap: spacing.sm }}
        keyboardShouldPersistTaps="handled"
        refreshing={pull.refreshing}
        onRefresh={pull.onRefresh}
        renderSectionHeader={({ section }) => (
          <View style={[styles.row, { marginTop: spacing.md }]}>
            <View style={[styles.dot, { backgroundColor: colors.primary }]} />
            <Text variant="label" style={{ flex: 1, fontWeight: '700' }}>{section.title}</Text>
            <Text variant="small" tone="muted">{section.data.length} logs</Text>
          </View>
        )}
        renderItem={({ item }) => {
          const s = STATUS[item.status]
          return (
            <View style={[styles.card, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
              <View style={[styles.icon, { backgroundColor: `${s.color}22` }]}><s.Icon size={18} color={s.color} /></View>
              <View style={{ flex: 1 }}>
                <Text variant="subheading" style={{ fontWeight: '700' }}>{dateLabel(item.date)}</Text>
                <Text variant="small" tone="muted">{item.batch_name}</Text>
              </View>
              <View style={[styles.badge, { backgroundColor: `${s.color}22` }]}><Text variant="small" style={{ color: s.color, textTransform: 'uppercase', letterSpacing: 0.6, fontWeight: '700' }}>{item.status}</Text></View>
            </View>
          )
        }}
        ListHeaderComponent={
          <View style={{ gap: spacing.md }}>
            <Reveal delay={0}>
              <View style={[styles.banner, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }]}>
                <View style={styles.row}><View style={[styles.dot, { backgroundColor: accent }]} /><Text variant="small" tone="muted" style={{ letterSpacing: 1.5, fontWeight: '700' }}>ACADEMIC ATTENDANCE</Text></View>
                <Text variant="title" style={{ fontWeight: '800' }}>Attendance Records</Text>
                <View style={[styles.row, { marginTop: spacing.md, gap: spacing.lg }]}>
                  <Donut rate={rate} color={accent} />
                  <View style={{ flex: 1 }}>
                    <Text variant="heading" style={{ color: accent, fontWeight: '800' }}>{good ? 'Good Standing' : 'Needs Attention'}</Text>
                    <Text variant="caption" tone="muted" style={{ marginTop: 2 }}>{stats.present} of {stats.total} sessions recorded</Text>
                  </View>
                </View>
              </View>
            </Reveal>

            <Reveal delay={50}>
              <View style={styles.grid}>
                {tiles.map((t) => (
                  <AnimatedTile key={t.label} label={t.label} value={t.value} color={t.color} isDark={isDark} colors={colors} />
                ))}
              </View>
            </Reveal>

            <Reveal delay={100}>
              <Input placeholder="Search dates or subjects..." value={search} onChangeText={setSearch} left={<Search size={18} color={colors.mutedForeground} />} right={search ? <Pressable onPress={() => setSearch('')} hitSlop={8} accessibilityLabel="Clear search"><X size={16} color={colors.mutedForeground} /></Pressable> : undefined} />
            </Reveal>

            <Reveal delay={140}>
              <View style={[styles.row, { flexWrap: 'wrap' }]}>
                {pills.map((p) => (
                  <Tap
                    key={p.v}
                    onPress={() => {
                      haptics.lightClick()
                      setStatus(p.v)
                    }}
                    accessibilityRole="tab"
                    accessibilityState={{ selected: status === p.v }}
                    style={[styles.pill, { backgroundColor: status === p.v ? p.color : colors.muted }]}
                  >
                    <Text variant="small" style={{ color: status === p.v ? palette.white : colors.mutedForeground, fontWeight: '600' }}>{p.label}</Text>
                  </Tap>
                ))}
              </View>
            </Reveal>
          </View>
        }
        ListEmptyComponent={
          loading && !data ? (
            <SkeletonAttendance />
          ) : error && !data ? (
            <ErrorState error={error} onRetry={refetch} />
          ) : (
            <EmptyState title="No attendance logs found matching criteria." />
          )
        }
      />
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  dot: { width: 8, height: 8, borderRadius: 4 },
  banner: { padding: spacing.xl, borderRadius: radius.xxl, borderWidth: 1, gap: 4 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  tile: { flexGrow: 1, flexBasis: '22%', minWidth: 72, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1, alignItems: 'center' },
  pill: { paddingHorizontal: 12, minHeight: 36, borderRadius: radius.full, justifyContent: 'center' },
  card: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  icon: { width: 40, height: 40, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  badge: { paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full },
})

