import React, { useCallback, useEffect, useMemo, useState } from 'react'
import { ActivityIndicator, Pressable, StyleSheet, View } from 'react-native'
import { CalendarDays, CalendarRange, ChevronLeft, ChevronRight, Clock, Edit2, Moon, Palmtree, Plus, RefreshCw, Sparkles, Sun } from 'lucide-react-native'
import { Button, Card, IconButton, Segmented, Select, Text, useToast } from '../ui'
import { palette, radius, spacing, useTheme } from '../../theme'
import { supabase } from '../../lib/supabase'
import { confirm } from '../../lib/confirm'
import { getEndOfMonthIST, getStartOfMonthIST, getTodayIST, MONTH_NAMES } from '../../lib/date-utils'
import type { TuitionTiming, TuitionTimingInsert } from '../../types/database'
import { formatTimeRange, type BatchOption, type DayTimingData } from '../../types/timings'
import { TimingEntryDialog, type BulkOption } from './TimingEntryDialog'

type Props = {
  role: 'admin' | 'tutor'
  batches: BatchOption[]
  createdBy: string
  initialBatchId?: string | null
}

const WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
const CENTER = '__center__'

export function DailyTimingsWorkspace({ batches, createdBy, initialBatchId = null }: Props) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const [currentDate, setCurrentDate] = useState(() => new Date())
  const [selectedBatchId, setSelectedBatchId] = useState<string | null>(initialBatchId)
  const [viewMode, setViewMode] = useState<'calendar' | 'list'>('calendar')
  const [timings, setTimings] = useState<TuitionTiming[]>([])
  const [loading, setLoading] = useState(true)
  const [isDialogOpen, setIsDialogOpen] = useState(false)
  const [activeDialogDate, setActiveDialogDate] = useState('')
  const [activeTimingData, setActiveTimingData] = useState<TuitionTiming | null>(null)

  const selectedYear = currentDate.getFullYear()
  const selectedMonth = currentDate.getMonth()
  const monthStartIso = useMemo(() => getStartOfMonthIST(new Date(selectedYear, selectedMonth, 1)), [selectedYear, selectedMonth])
  const monthEndIso = useMemo(() => getEndOfMonthIST(new Date(selectedYear, selectedMonth, 1)), [selectedYear, selectedMonth])

  const fetchMonthlyTimings = useCallback(async () => {
    setLoading(true)
    try {
      let query = supabase.from('tuition_timings').select('*').gte('date', monthStartIso).lte('date', monthEndIso)
      query = selectedBatchId ? query.eq('batch_id', selectedBatchId) : query.is('batch_id', null)
      const { data, error } = await query.order('date', { ascending: true })
      if (error) {
        console.warn('Could not fetch tuition_timings:', error)
        setTimings([])
      } else {
        setTimings((data || []) as TuitionTiming[])
      }
    } catch (err) {
      console.error('Fetch error:', err)
      setTimings([])
    } finally {
      setLoading(false)
    }
  }, [monthStartIso, monthEndIso, selectedBatchId])

  useEffect(() => { fetchMonthlyTimings() }, [fetchMonthlyTimings])

  const timingsMap = useMemo(() => new Map(timings.map((t) => [t.date, t])), [timings])

  const monthDates = useCallback((filter?: (dayOfWeek: number) => boolean) => {
    const totalDays = new Date(selectedYear, selectedMonth + 1, 0).getDate()
    const out: { dateStr: string; dayOfWeek: number }[] = []
    for (let day = 1; day <= totalDays; day++) {
      const dayOfWeek = new Date(selectedYear, selectedMonth, day).getDay()
      if (filter && !filter(dayOfWeek)) continue
      out.push({ dateStr: `${selectedYear}-${String(selectedMonth + 1).padStart(2, '0')}-${String(day).padStart(2, '0')}`, dayOfWeek })
    }
    return out
  }, [selectedYear, selectedMonth])

  const calendarDays = useMemo<DayTimingData[]>(() => {
    const todayIso = getTodayIST()
    return monthDates().map(({ dateStr, dayOfWeek }, i) => ({
      date: dateStr,
      dayNumber: i + 1,
      dayName: WEEKDAYS[dayOfWeek],
      isToday: dateStr === todayIso,
      isPast: dateStr < todayIso,
      isWeekend: dayOfWeek === 0 || dayOfWeek === 6,
      timing: timingsMap.get(dateStr) || null,
    }))
  }, [monthDates, timingsMap])

  const firstDayWeekdayOffset = useMemo(() => new Date(selectedYear, selectedMonth, 1).getDay(), [selectedYear, selectedMonth])

  const stats = useMemo(() => {
    let morningCount = 0, eveningCount = 0, holidayCount = 0
    for (const day of calendarDays) {
      const t = day.timing
      if (!t) continue
      if (t.is_holiday) holidayCount++
      else {
        if (t.morning_active && t.morning_start_time) morningCount++
        if (t.evening_active && t.evening_start_time) eveningCount++
      }
    }
    return { morningCount, eveningCount, holidayCount, totalDays: calendarDays.length }
  }, [calendarDays])

  const handleOpenDayModal = (dateStr: string, existing?: TuitionTiming | null) => {
    setActiveDialogDate(dateStr)
    setActiveTimingData(existing || timingsMap.get(dateStr) || null)
    setIsDialogOpen(true)
  }

  /** Split rows into upsert-by-id (existing) and insert (new) for the given batch scope. */
  const persistRows = async (rows: TuitionTimingInsert[], batchId: string | null) => {
    let existingQuery = supabase.from('tuition_timings').select('id, date').in('date', rows.map((r) => r.date))
    existingQuery = batchId ? existingQuery.eq('batch_id', batchId) : existingQuery.is('batch_id', null)
    const { data: existingRecords, error: fetchErr } = await existingQuery
    if (fetchErr) throw fetchErr
    const existingMap = new Map((existingRecords || []).map((r) => [r.date, r.id]))
    const updates: TuitionTimingInsert[] = []
    const inserts: TuitionTimingInsert[] = []
    for (const row of rows) {
      const existingId = existingMap.get(row.date)
      if (existingId) updates.push({ ...row, id: existingId })
      else inserts.push(row)
    }
    if (updates.length > 0) {
      const { error } = await supabase.from('tuition_timings').upsert(updates, { onConflict: 'id' })
      if (error) throw error
    }
    if (inserts.length > 0) {
      const { error } = await supabase.from('tuition_timings').insert(inserts)
      if (error) throw error
    }
  }

  const handleSaveTiming = async (payload: Partial<TuitionTimingInsert>, bulkOption: BulkOption = 'single') => {
    const datesToUpdate = bulkOption === 'single'
      ? [payload.date || activeDialogDate]
      : monthDates((d) => bulkOption === 'weekdays' ? d >= 1 && d <= 5 : bulkOption === 'saturdays' ? d === 6 : true).map((x) => x.dateStr)
    const rows: TuitionTimingInsert[] = datesToUpdate.map((d) => ({ ...payload, date: d, created_by: createdBy, updated_by: createdBy, updated_at: new Date().toISOString() }))
    await persistRows(rows, payload.batch_id || null)
    toast.success(bulkOption === 'single' ? `Saved tuition timings for ${payload.date}` : `Applied tuition timings to ${datesToUpdate.length} days in ${MONTH_NAMES[selectedMonth]}`)
    await fetchMonthlyTimings()
  }

  const handleDeleteTiming = async (id: string) => {
    const { error } = await supabase.from('tuition_timings').delete().eq('id', id)
    if (error) throw error
    toast.success('Removed tuition timings for date')
    await fetchMonthlyTimings()
  }

  const handleApplyDefaultMonthTimings = async () => {
    const ok = await confirm(`Apply standard SVR tuition timings (Morning 06:00-08:00, Evening 17:30-20:30, Sunday Holidays) to all of ${MONTH_NAMES[selectedMonth]} ${selectedYear}?`, { confirmLabel: 'Apply' })
    if (!ok) return
    setLoading(true)
    try {
      const rows: TuitionTimingInsert[] = monthDates().map(({ dateStr, dayOfWeek }) => {
        const isSunday = dayOfWeek === 0
        return {
          batch_id: selectedBatchId || null,
          date: dateStr,
          is_holiday: isSunday,
          holiday_reason: isSunday ? 'Sunday Holiday' : null,
          morning_active: !isSunday,
          morning_start_time: !isSunday ? '06:00' : null,
          morning_end_time: !isSunday ? '08:00' : null,
          evening_active: !isSunday,
          evening_start_time: !isSunday ? '17:30' : null,
          evening_end_time: !isSunday ? '20:30' : null,
          created_by: createdBy,
          updated_by: createdBy,
          updated_at: new Date().toISOString(),
        }
      })
      await persistRows(rows, selectedBatchId || null)
      toast.success(`Standard timings configured for all ${rows.length} days of ${MONTH_NAMES[selectedMonth]}`)
      await fetchMonthlyTimings()
    } catch (err: any) {
      toast.error(err?.message || 'Failed to apply default month schedule')
    } finally {
      setLoading(false)
    }
  }

  const todayIso = getTodayIST()
  const emerald = isDark ? palette.emerald[400] : palette.emerald[600]
  const rose = isDark ? palette.rose[400] : palette.rose[600]
  const amberSoft = isDark ? 'rgba(245,158,11,0.18)' : palette.amber[100]
  const indigoSoft = isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[100]
  const roseSoft = isDark ? 'rgba(244,63,94,0.18)' : palette.rose[100]
  const emeraldSoft = isDark ? 'rgba(16,185,129,0.15)' : palette.emerald[50]

  const statCard = (label: string, value: number, unit: string, icon: React.ReactNode, accent: string) => (
    <View style={[styles.stat, { borderColor: `${accent}66`, backgroundColor: colors.card }]}>
      <View style={[styles.rowBetween]}>
        <Text variant="small" style={{ color: accent, textTransform: 'uppercase', letterSpacing: 0.6, fontWeight: '700', flex: 1 }}>{label}</Text>
        <View style={[styles.iconSm, { backgroundColor: accent }]}>{icon}</View>
      </View>
      <Text variant="title" style={{ marginTop: spacing.xs }}>{value} <Text variant="small" tone="muted">{unit}</Text></Text>
    </View>
  )

  const dayTile = (day: DayTimingData) => {
    const t = day.timing
    const hasHoliday = Boolean(t?.is_holiday)
    const hasMorning = Boolean(t && !hasHoliday && t.morning_active && t.morning_start_time)
    const hasEvening = Boolean(t && !hasHoliday && t.evening_active && t.evening_start_time)
    const isConfigured = Boolean(t)
    const borderColor = day.isToday ? palette.emerald[500] : hasHoliday ? (isDark ? 'rgba(244,63,94,0.4)' : palette.rose[200]) : colors.border
    const bg = day.isToday ? emeraldSoft : hasHoliday ? (isDark ? 'rgba(244,63,94,0.08)' : palette.rose[50]) : isConfigured ? colors.card : colors.surface
    return (
      <Pressable key={day.date} onPress={() => handleOpenDayModal(day.date, t)} accessibilityRole="button" accessibilityLabel={`${day.dayName} ${day.dayNumber}`} style={[styles.tile, { borderColor, backgroundColor: bg, borderStyle: isConfigured || day.isToday ? 'solid' : 'dashed' }]}>
        <View style={[styles.dayChip, day.isToday && { backgroundColor: palette.emerald[600] }]}>
          <Text variant="small" style={{ color: day.isToday ? palette.white : day.isWeekend ? rose : colors.foreground, fontWeight: '700' }}>{day.dayNumber}</Text>
        </View>
        <View style={{ gap: 2, flex: 1, justifyContent: 'center' }}>
          {hasHoliday ? (
            <View style={[styles.miniPill, { backgroundColor: roseSoft }]}><Text style={[styles.miniText, { color: rose }]} numberOfLines={2}>{t?.holiday_reason || 'Holiday'}</Text></View>
          ) : (
            <>
              {hasMorning ? <View style={[styles.miniPill, { backgroundColor: amberSoft }]}><Text style={[styles.miniText, { color: isDark ? palette.amber[400] : palette.amber[700] }]} numberOfLines={1}>☀ {formatTimeRange(t?.morning_start_time, t?.morning_end_time)}</Text></View>
                : isConfigured && t && !t.morning_active ? <Text style={[styles.miniText, { color: colors.mutedForeground, fontStyle: 'italic' }]}>☀️ M: Off</Text> : null}
              {hasEvening ? <View style={[styles.miniPill, { backgroundColor: indigoSoft }]}><Text style={[styles.miniText, { color: isDark ? palette.indigo[400] : palette.indigo[700] }]} numberOfLines={1}>☾ {formatTimeRange(t?.evening_start_time, t?.evening_end_time)}</Text></View>
                : isConfigured && t && !t.evening_active ? <Text style={[styles.miniText, { color: colors.mutedForeground, fontStyle: 'italic' }]}>🌙 E: Off</Text> : null}
              {!isConfigured ? <Text style={[styles.miniText, { color: colors.mutedForeground, fontStyle: 'italic', textAlign: 'center' }]}>+ Set time</Text> : null}
            </>
          )}
        </View>
      </Pressable>
    )
  }

  const listRow = (day: DayTimingData) => {
    const t = day.timing
    const hasHoliday = Boolean(t?.is_holiday)
    const hasMorning = Boolean(t && !hasHoliday && t.morning_active && t.morning_start_time)
    const hasEvening = Boolean(t && !hasHoliday && t.evening_active && t.evening_start_time)
    return (
      <View key={day.date} style={[styles.listRow, { borderColor: colors.border, backgroundColor: day.isToday ? emeraldSoft : 'transparent' }]}>
        <View style={styles.row}>
          <View style={[styles.dateChip, { backgroundColor: day.isToday ? palette.emerald[600] : day.isWeekend ? roseSoft : colors.muted }]}>
            <Text style={{ fontSize: 10, fontWeight: '600', textTransform: 'uppercase', color: day.isToday ? palette.white : day.isWeekend ? rose : colors.foreground }}>{day.dayName}</Text>
            <Text variant="subheading" style={{ color: day.isToday ? palette.white : day.isWeekend ? rose : colors.foreground }}>{day.dayNumber}</Text>
          </View>
          <View style={{ flex: 1 }}>
            <View style={styles.row}>
              <Text variant="label">{MONTH_NAMES[selectedMonth]} {day.dayNumber}, {selectedYear}</Text>
              {day.isToday ? <View style={[styles.miniPill, { backgroundColor: isDark ? 'rgba(16,185,129,0.25)' : palette.emerald[100] }]}><Text style={[styles.miniText, { color: emerald }]}>Today</Text></View> : null}
            </View>
            <Text variant="small" tone="muted">{day.dayName}</Text>
          </View>
          <Button title={t ? 'Edit' : 'Set Time'} variant="outline" size="sm" onPress={() => handleOpenDayModal(day.date, t)} icon={<Edit2 size={14} color={colors.foreground} />} />
        </View>
        {hasHoliday ? (
          <View style={[styles.sessionRow, { backgroundColor: isDark ? 'rgba(244,63,94,0.1)' : palette.rose[50], borderColor: isDark ? 'rgba(244,63,94,0.4)' : palette.rose[200] }]}>
            <Palmtree size={16} color={rose} />
            <Text variant="caption" style={{ color: rose, fontWeight: '600', flex: 1 }}>Holiday / Off: {t?.holiday_reason || 'Center Closed'}</Text>
          </View>
        ) : (
          <>
            <View style={[styles.sessionRow, { backgroundColor: isDark ? 'rgba(245,158,11,0.1)' : palette.amber[50], borderColor: isDark ? 'rgba(245,158,11,0.35)' : palette.amber[200] }]}>
              <Sun size={14} color={palette.amber[600]} />
              <View style={{ flex: 1 }}>
                <Text variant="caption" style={{ color: isDark ? palette.amber[400] : palette.amber[700] }}><Text variant="label" style={{ color: isDark ? palette.amber[400] : palette.amber[700] }}>Morning: </Text>{hasMorning ? formatTimeRange(t?.morning_start_time, t?.morning_end_time) : 'No morning session'}</Text>
                {t?.morning_notes ? <Text variant="small" style={{ color: isDark ? palette.amber[400] : palette.amber[700], opacity: 0.8 }} numberOfLines={1}>{t.morning_notes}</Text> : null}
              </View>
            </View>
            <View style={[styles.sessionRow, { backgroundColor: isDark ? 'rgba(99,102,241,0.1)' : palette.indigo[50], borderColor: isDark ? 'rgba(99,102,241,0.35)' : palette.indigo[200] }]}>
              <Moon size={14} color={palette.indigo[600]} />
              <View style={{ flex: 1 }}>
                <Text variant="caption" style={{ color: isDark ? palette.indigo[400] : palette.indigo[700] }}><Text variant="label" style={{ color: isDark ? palette.indigo[400] : palette.indigo[700] }}>Evening: </Text>{hasEvening ? formatTimeRange(t?.evening_start_time, t?.evening_end_time) : 'No evening session'}</Text>
                {t?.evening_notes ? <Text variant="small" style={{ color: isDark ? palette.indigo[400] : palette.indigo[700], opacity: 0.8 }} numberOfLines={1}>{t.evening_notes}</Text> : null}
              </View>
            </View>
          </>
        )}
      </View>
    )
  }

  const batchOptions = [{ value: CENTER, label: '🏫 Center-Wide (General Daily Schedule)' }, ...batches.map((b) => ({ value: b.id, label: `📚 ${b.name} - ${b.subject}` }))]

  return (
    <View style={{ gap: spacing.md }}>
      {/* Hero */}
      <View style={[styles.hero, { backgroundColor: isDark ? colors.card : palette.emerald[50], borderColor: isDark ? colors.cardBorder : palette.emerald[100] }]}>
        <View style={[styles.pill, { backgroundColor: isDark ? colors.surface : palette.white, borderColor: isDark ? 'rgba(16,185,129,0.4)' : palette.emerald[200] }]}>
          <Clock size={12} color={emerald} />
          <Text variant="small" style={{ color: emerald }}>Daily Tuition Timings Console</Text>
        </View>
        <Text variant="title">Morning & Evening Tuition Timings</Text>
        <Text variant="caption" tone="muted">Configure daily morning and evening session hours for any day of the month. Keep students, parents, and tutors informed with live schedules.</Text>
        <View style={{ gap: spacing.sm, marginTop: spacing.xs }}>
          <Button title="Set Today's Timing" variant="success" onPress={() => handleOpenDayModal(todayIso)} icon={<Plus size={18} color={isDark ? '#0b1220' : palette.white} />} fullWidth />
          <Button title="Auto-Fill Standard Month" variant="outline" onPress={handleApplyDefaultMonthTimings} icon={<Sparkles size={16} color={palette.amber[500]} />} fullWidth />
        </View>
      </View>

      {/* Toolbar */}
      <Card style={{ gap: spacing.md }}>
        <View style={styles.rowBetween}>
          <IconButton label="Previous Month" onPress={() => setCurrentDate((p) => new Date(p.getFullYear(), p.getMonth() - 1, 1))}><ChevronLeft size={20} color={colors.foreground} /></IconButton>
          <View style={[styles.row, { flex: 1, justifyContent: 'center' }]}>
            <Text variant="heading" style={{ textAlign: 'center' }}>{MONTH_NAMES[selectedMonth]} {selectedYear}</Text>
            <Button title="Today" variant="ghost" size="sm" onPress={() => setCurrentDate(new Date())} />
          </View>
          <IconButton label="Next Month" onPress={() => setCurrentDate((p) => new Date(p.getFullYear(), p.getMonth() + 1, 1))}><ChevronRight size={20} color={colors.foreground} /></IconButton>
        </View>
        <Select value={selectedBatchId || CENTER} options={batchOptions} onChange={(v) => setSelectedBatchId(v === CENTER ? null : v)} />
        <View style={styles.row}>
          <View style={{ flex: 1 }}>
            <Segmented value={viewMode} options={[{ value: 'calendar', label: 'Calendar' }, { value: 'list', label: 'List' }]} onChange={setViewMode} />
          </View>
          <IconButton label="Refresh" onPress={() => fetchMonthlyTimings()}>{loading ? <ActivityIndicator size="small" color={colors.primary} /> : <RefreshCw size={18} color={colors.foreground} />}</IconButton>
        </View>
      </Card>

      {/* Stats */}
      <View style={styles.statGrid}>
        {statCard('Morning Sessions', stats.morningCount, 'days scheduled', <Sun size={14} color={palette.white} />, palette.amber[500])}
        {statCard('Evening Sessions', stats.eveningCount, 'days scheduled', <Moon size={14} color={palette.white} />, palette.indigo[600])}
        {statCard('Holidays / Off', stats.holidayCount, 'holidays', <Palmtree size={14} color={palette.white} />, palette.rose[500])}
        {statCard('Month Days', stats.totalDays, 'total days', <CalendarRange size={14} color={palette.white} />, palette.slate[600])}
      </View>

      {viewMode === 'calendar' ? (
        <Card padded={false}>
          <View style={[styles.cardHead, { borderBottomColor: colors.border, backgroundColor: colors.surface }]}>
            <View style={styles.row}><CalendarDays size={16} color={emerald} /><Text variant="label">Monthly Schedule Grid • {MONTH_NAMES[selectedMonth]} {selectedYear}</Text></View>
            <Text variant="small" tone="muted">Click on any day tile to enter or edit timings</Text>
          </View>
          <View style={{ padding: spacing.sm }}>
            <View style={styles.grid}>
              {WEEKDAYS.map((wd, i) => (
                <View key={wd} style={[styles.weekday, { backgroundColor: i === 0 ? roseSoft : i === 6 ? (isDark ? 'rgba(2,132,199,0.2)' : '#e0f2fe') : colors.muted }]}>
                  <Text variant="small" style={{ fontWeight: '700', color: i === 0 ? rose : i === 6 ? '#0284c7' : colors.mutedForeground }}>{wd}</Text>
                </View>
              ))}
            </View>
            <View style={styles.grid}>
              {Array.from({ length: firstDayWeekdayOffset }).map((_, idx) => <View key={`pad-${idx}`} style={styles.tilePad} />)}
              {calendarDays.map(dayTile)}
            </View>
          </View>
        </Card>
      ) : (
        <Card padded={false}>
          <View style={[styles.cardHead, { borderBottomColor: colors.border, backgroundColor: colors.surface }]}>
            <Text variant="label">Day-by-Day Timings Schedule • {MONTH_NAMES[selectedMonth]} {selectedYear}</Text>
            <Text variant="small" tone="muted">{calendarDays.length} days total</Text>
          </View>
          {calendarDays.map(listRow)}
        </Card>
      )}

      <TimingEntryDialog
        isOpen={isDialogOpen}
        onClose={() => setIsDialogOpen(false)}
        date={activeDialogDate}
        batches={batches}
        selectedBatchId={selectedBatchId}
        existingTiming={activeTimingData}
        onSave={handleSaveTiming}
        onDelete={handleDeleteTiming}
      />
    </View>
  )
}

const TILE = `${100 / 7}%`

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  hero: { borderRadius: radius.xxl, borderWidth: 1, padding: spacing.xl, gap: spacing.sm },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 6, alignSelf: 'flex-start', paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full, borderWidth: 1 },
  statGrid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.sm },
  stat: { flexGrow: 1, flexBasis: '46%', borderWidth: 1, borderRadius: radius.lg, padding: spacing.md },
  iconSm: { width: 26, height: 26, borderRadius: 8, alignItems: 'center', justifyContent: 'center' },
  cardHead: { padding: spacing.md, borderBottomWidth: 1, gap: 2, borderTopLeftRadius: radius.xl, borderTopRightRadius: radius.xl },
  grid: { flexDirection: 'row', flexWrap: 'wrap' },
  weekday: { width: TILE, paddingVertical: 6, alignItems: 'center', borderRadius: radius.sm, marginBottom: 4 },
  tilePad: { width: TILE },
  tile: { width: TILE, minHeight: 84, padding: 3, borderWidth: 1, borderRadius: radius.sm, marginBottom: 3, gap: 2 },
  dayChip: { width: 22, height: 22, borderRadius: 11, alignItems: 'center', justifyContent: 'center' },
  miniPill: { paddingHorizontal: 4, paddingVertical: 2, borderRadius: 5 },
  miniText: { fontSize: 9, fontWeight: '600', lineHeight: 12 },
  listRow: { padding: spacing.md, borderBottomWidth: StyleSheet.hairlineWidth, gap: spacing.sm },
  dateChip: { width: 44, height: 44, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  sessionRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderRadius: radius.md, borderWidth: 1 },
})
