import React, { useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { Calendar, CheckCircle, ChevronLeft, ChevronRight, Clock, XCircle } from 'lucide-react-native'
import { Card, ErrorState, IconButton, LoadingState, Screen, SkeletonCard, StatGrid, StatTile, Text } from '../../components/ui'
import { palette, radius, spacing, useTheme } from '../../theme'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { getEndOfMonthIST, getStartOfMonthIST } from '../../lib/date-utils'
import { useLinkedStudents } from './hooks/useLinkedStudents'
import { StudentSelector } from './components/StudentSelector'
import { NoStudentsLinked, ReadOnlyNotice } from './components/ReadOnlyNotice'
import type { ParentTabProps } from '../../navigation/types'
import type { Attendance, AttendanceStatus } from '../../types/database'

type Row = Attendance & { batch?: { name: string } | null }

const monthKeyOf = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`

async function loadMonth(studentId: string, month: Date) {
  const { data, error } = await supabase.from('attendance').select('*, batch:batches(name)').eq('student_id', studentId).gte('date', getStartOfMonthIST(month)).lte('date', getEndOfMonthIST(month)).order('date', { ascending: true })
  if (error) throw error
  return { key: `${studentId}:${monthKeyOf(month)}`, rows: (data ?? []) as unknown as Row[] }
}

const STATUS: Record<AttendanceStatus, { color: string; Icon: typeof CheckCircle; label: string }> = {
  present: { color: palette.green[500], Icon: CheckCircle, label: 'Present' },
  absent: { color: palette.red[500], Icon: XCircle, label: 'Absent' },
  late: { color: palette.amber[500], Icon: Clock, label: 'Late' },
}
const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']

export default function AttendanceScreen(_: ParentTabProps<'ParentAttendance'>) {
  const { colors } = useTheme()
  const ls = useLinkedStudents()
  const [month, setMonth] = useState(() => new Date())
  const sid = ls.selectedId
  const key = `${sid}:${monthKeyOf(month)}`
  const q = useAsyncData(() => loadMonth(sid!, month), { cacheKey: `parent-attendance:${ls.uid}:${key}`, deps: [key], enabled: !!sid })
  const rows = q.data?.key === key ? q.data.rows : null
  const refresh = async () => { await Promise.all([ls.refresh(), q.refresh()]) }

  const stepMonth = (delta: number) => setMonth(new Date(month.getFullYear(), month.getMonth() + delta, 1))

  const grid = () => {
    if (!rows) return q.error ? <ErrorState error={q.error} onRetry={q.refetch} /> : <SkeletonCard lines={6} />
    const year = month.getFullYear(); const m = month.getMonth()
    const daysInMonth = new Date(year, m + 1, 0).getDate()
    const lead = new Date(year, m, 1).getDay()
    const cells: ({ day: number; status: AttendanceStatus | null } | null)[] = [...Array<null>(lead).fill(null)]
    for (let day = 1; day <= daysInMonth; day++) {
      const dateStr = `${year}-${String(m + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`
      cells.push({ day, status: rows.find((a) => a.date === dateStr)?.status ?? null })
    }
    return (
      <View style={styles.grid}>
        {cells.map((c, i) => {
          if (!c) return <View key={`b${i}`} style={styles.cell} />
          const s = c.status ? STATUS[c.status] : null
          return (
            <View key={c.day} style={[styles.cell, styles.day, { backgroundColor: s ? `${s.color}33` : colors.muted, borderColor: s ? `${s.color}4d` : colors.border }]}>
              <Text variant="small">{c.day}</Text>
              {s ? <s.Icon size={14} color={s.color} /> : null}
            </View>
          )
        })}
      </View>
    )
  }

  const present = rows?.filter((a) => a.status === 'present').length ?? 0
  const absent = rows?.filter((a) => a.status === 'absent').length ?? 0
  const late = rows?.filter((a) => a.status === 'late').length ?? 0
  const total = rows?.length ?? 0
  const rate = total > 0 ? (present / total) * 100 : 0

  return (
    <Screen refreshing={ls.refreshing || q.refreshing} onRefresh={refresh}>
      <View style={styles.head}>
        <View style={[styles.iconTile, { backgroundColor: 'rgba(34,197,94,0.15)' }]}><Calendar size={24} color={palette.green[500]} /></View>
        <View style={{ flex: 1 }}>
          <Text variant="title">Attendance Records</Text>
          <Text variant="caption" tone="muted">View your child's attendance history</Text>
        </View>
      </View>
      <StudentSelector students={ls.students} value={ls.selectedId} onChange={ls.select} />
      {ls.loading && !ls.students.length ? <LoadingState /> : ls.error && !ls.students.length ? <ErrorState error={ls.error} onRetry={ls.refetch} /> : !sid ? <NoStudentsLinked /> : (
        <>
          <StatGrid>
            <StatTile label="Present" value={present} color={palette.green[500]} icon={<CheckCircle size={20} color={palette.green[500]} />} />
            <StatTile label="Absent" value={absent} color={palette.red[500]} icon={<XCircle size={20} color={palette.red[500]} />} />
            <StatTile label="Late" value={late} color={palette.amber[500]} icon={<Clock size={20} color={palette.amber[500]} />} />
            <StatTile label="Rate" value={`${rate.toFixed(1)}%`} color={palette.blue[500]} icon={<Calendar size={20} color={palette.blue[500]} />} />
          </StatGrid>
          <Card>
            <View style={[styles.monthNav, { marginBottom: spacing.md }]}>
              <IconButton label="Previous month" onPress={() => stepMonth(-1)}><ChevronLeft size={20} color={colors.foreground} /></IconButton>
              <Text variant="heading">{month.toLocaleDateString('en-IN', { month: 'long', year: 'numeric' })}</Text>
              <IconButton label="Next month" onPress={() => stepMonth(1)}><ChevronRight size={20} color={colors.foreground} /></IconButton>
            </View>
            <View style={[styles.grid, { marginBottom: spacing.xs }]}>
              {WEEKDAYS.map((d) => <View key={d} style={styles.cell}><Text variant="small" tone="muted" style={{ textAlign: 'center' }}>{d}</Text></View>)}
            </View>
            {grid()}
            <View style={[styles.legend, { borderTopColor: colors.border }]}>
              {(Object.keys(STATUS) as AttendanceStatus[]).map((k) => {
                const s = STATUS[k]
                return <View key={k} style={styles.legendItem}><s.Icon size={14} color={s.color} /><Text variant="small" tone="muted">{s.label}</Text></View>
              })}
            </View>
          </Card>
          <ReadOnlyNotice text="This is a read-only view. Contact the tuition center for any attendance corrections." />
        </>
      )}
    </Screen>
  )
}

const styles = StyleSheet.create({
  head: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  iconTile: { width: 44, height: 44, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  monthNav: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  grid: { flexDirection: 'row', flexWrap: 'wrap', rowGap: 4 },
  cell: { width: `${100 / 7}%`, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 2 },
  day: { aspectRatio: 1, borderRadius: radius.sm, borderWidth: 1, gap: 2 },
  legend: { flexDirection: 'row', justifyContent: 'center', gap: spacing.lg, marginTop: spacing.md, paddingTop: spacing.md, borderTopWidth: StyleSheet.hairlineWidth },
  legendItem: { flexDirection: 'row', alignItems: 'center', gap: 6 },
})
