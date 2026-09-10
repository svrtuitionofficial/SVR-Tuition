import React, { useEffect, useMemo, useState } from 'react'
import { Pressable, StyleSheet, Switch, View } from 'react-native'
import { CalendarRange, Check, Clock, Moon, Palmtree, Sparkles, Sun, Trash2 } from 'lucide-react-native'
import { Button, DateField, Input, Select, Sheet, Text, useToast } from '../ui'
import { palette, radius, spacing, useTheme } from '../../theme'
import { confirm } from '../../lib/confirm'
import type { TuitionTiming, TuitionTimingInsert } from '../../types/database'
import { EVENING_PRESETS, MORNING_PRESETS, formatTimeDisplay, type BatchOption, type TimingPreset } from '../../types/timings'

export type BulkOption = 'single' | 'weekdays' | 'saturdays' | 'all-month'

type Props = {
  isOpen: boolean
  onClose: () => void
  date: string // YYYY-MM-DD
  batches: BatchOption[]
  selectedBatchId: string | null
  existingTiming?: TuitionTiming | null
  onSave: (timingData: Partial<TuitionTimingInsert>, bulkOption?: BulkOption) => Promise<void>
  onDelete?: (id: string) => Promise<void>
  canDelete?: boolean
}

const CENTER = '__center__'

export function TimingEntryDialog({ isOpen, onClose, date, batches, selectedBatchId, existingTiming, onSave, onDelete, canDelete = true }: Props) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const [batchId, setBatchId] = useState<string | null>(selectedBatchId)
  const [isHoliday, setIsHoliday] = useState(false)
  const [holidayReason, setHolidayReason] = useState('')
  const [morningActive, setMorningActive] = useState(true)
  const [morningStart, setMorningStart] = useState('06:00')
  const [morningEnd, setMorningEnd] = useState('08:00')
  const [morningNotes, setMorningNotes] = useState('')
  const [eveningActive, setEveningActive] = useState(true)
  const [eveningStart, setEveningStart] = useState('17:30')
  const [eveningEnd, setEveningEnd] = useState('20:30')
  const [eveningNotes, setEveningNotes] = useState('')
  const [bulkMode, setBulkMode] = useState<BulkOption>('single')
  const [isSaving, setIsSaving] = useState(false)
  const [isDeleting, setIsDeleting] = useState(false)

  useEffect(() => {
    setBatchId(selectedBatchId)
    if (existingTiming) {
      setIsHoliday(existingTiming.is_holiday || false)
      setHolidayReason(existingTiming.holiday_reason || '')
      setMorningActive(existingTiming.morning_active !== false)
      setMorningStart(existingTiming.morning_start_time || '06:00')
      setMorningEnd(existingTiming.morning_end_time || '08:00')
      setMorningNotes(existingTiming.morning_notes || '')
      setEveningActive(existingTiming.evening_active !== false)
      setEveningStart(existingTiming.evening_start_time || '17:30')
      setEveningEnd(existingTiming.evening_end_time || '20:30')
      setEveningNotes(existingTiming.evening_notes || '')
    } else {
      const isSunday = new Date(date + 'T00:00:00').getDay() === 0
      setIsHoliday(isSunday)
      setHolidayReason(isSunday ? 'Sunday Holiday' : '')
      setMorningActive(!isSunday)
      setMorningStart('06:00')
      setMorningEnd('08:00')
      setMorningNotes('')
      setEveningActive(!isSunday)
      setEveningStart('17:30')
      setEveningEnd('20:30')
      setEveningNotes('')
    }
    setBulkMode('single')
  }, [existingTiming, date, selectedBatchId, isOpen])

  const formattedDateString = useMemo(() => {
    try {
      return new Date(date + 'T00:00:00').toLocaleDateString('en-IN', { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' })
    } catch {
      return date
    }
  }, [date])

  const handleSubmit = async () => {
    setIsSaving(true)
    try {
      const payload: Partial<TuitionTimingInsert> = {
        batch_id: batchId || null,
        date,
        is_holiday: isHoliday,
        holiday_reason: isHoliday ? holidayReason.trim() : null,
        morning_active: !isHoliday && morningActive,
        morning_start_time: !isHoliday && morningActive ? morningStart : null,
        morning_end_time: !isHoliday && morningActive ? morningEnd : null,
        morning_notes: !isHoliday && morningActive ? morningNotes.trim() || null : null,
        evening_active: !isHoliday && eveningActive,
        evening_start_time: !isHoliday && eveningActive ? eveningStart : null,
        evening_end_time: !isHoliday && eveningActive ? eveningEnd : null,
        evening_notes: !isHoliday && eveningActive ? eveningNotes.trim() || null : null,
      }
      await onSave(payload, bulkMode)
      onClose()
    } catch (err: any) {
      toast.error(err?.message || 'Failed to save tuition timings')
    } finally {
      setIsSaving(false)
    }
  }

  const handleDelete = async () => {
    if (!existingTiming?.id || !onDelete) return
    if (!(await confirm('Are you sure you want to remove tuition timings for this date?', { destructive: true, confirmLabel: 'Remove' }))) return
    setIsDeleting(true)
    try {
      await onDelete(existingTiming.id)
      onClose()
    } catch (err: any) {
      toast.error(err?.message || 'Failed to delete tuition timings')
    } finally {
      setIsDeleting(false)
    }
  }

  const handleApplyDefaultPreset = () => {
    setIsHoliday(false)
    setMorningActive(true)
    setMorningStart('06:00')
    setMorningEnd('08:00')
    setEveningActive(true)
    setEveningStart('17:30')
    setEveningEnd('20:30')
    toast.success('Applied standard SVR tuition default timings')
  }

  const batchOptions = [{ value: CENTER, label: '🏫 Center-Wide (General Daily Timing)' }, ...batches.map((b) => ({ value: b.id, label: `📚 ${b.name} (${b.subject})` }))]

  const sessionCard = (opts: {
    title: string
    icon: React.ReactNode
    accent: string
    active: boolean
    setActive: (v: boolean) => void
    start: string
    setStart: (v: string) => void
    end: string
    setEnd: (v: string) => void
    notes: string
    setNotes: (v: string) => void
    presets: TimingPreset[]
    presetLabel: string
    notesPlaceholder: string
    offLabel: string
  }) => (
    <View style={[styles.sessionCard, { borderColor: `${opts.accent}55`, backgroundColor: isDark ? colors.surface : palette.white }]}>
      <View style={styles.sessionHead}>
        <View style={[styles.row, { flex: 1 }]}>
          <View style={[styles.iconBox, { backgroundColor: opts.accent }]}>{opts.icon}</View>
          <View style={{ flex: 1 }}>
            <Text variant="subheading">{opts.title}</Text>
            <Text variant="small" tone="muted">{opts.active ? `${formatTimeDisplay(opts.start)} – ${formatTimeDisplay(opts.end)}` : opts.offLabel}</Text>
          </View>
        </View>
        <View style={styles.row}>
          <Text variant="small" tone="muted">{opts.active ? 'Active' : 'Off'}</Text>
          <Switch value={opts.active} onValueChange={opts.setActive} trackColor={{ true: opts.accent }} />
        </View>
      </View>
      {opts.active ? (
        <View style={{ gap: spacing.md }}>
          <View style={[styles.row, { alignItems: 'flex-start' }]}>
            <View style={{ flex: 1 }}><DateField label="Start Time" mode="time" value={opts.start} onChange={opts.setStart} required /></View>
            <View style={{ flex: 1 }}><DateField label="End Time" mode="time" value={opts.end} onChange={opts.setEnd} required /></View>
          </View>
          <View style={{ gap: 6 }}>
            <Text variant="small" tone="muted">{opts.presetLabel}</Text>
            <View style={styles.chips}>
              {opts.presets.map((preset) => {
                const selected = opts.start === preset.startTime && opts.end === preset.endTime
                return (
                  <Pressable key={preset.label} onPress={() => { opts.setStart(preset.startTime); opts.setEnd(preset.endTime) }} style={[styles.chip, { backgroundColor: selected ? opts.accent : `${opts.accent}22` }]} accessibilityRole="button" accessibilityState={{ selected }}>
                    <Text variant="small" style={{ color: selected ? palette.white : opts.accent }}>{preset.label}</Text>
                  </Pressable>
                )
              })}
            </View>
          </View>
          <Input label={`${opts.title === 'Morning Tuition' ? 'Morning' : 'Evening'} Session Topic / Notes (Optional)`} placeholder={opts.notesPlaceholder} value={opts.notes} onChangeText={opts.setNotes} />
        </View>
      ) : null}
    </View>
  )

  const radio = (value: BulkOption, label: string) => {
    const active = bulkMode === value
    return (
      <Pressable key={value} onPress={() => setBulkMode(value)} accessibilityRole="radio" accessibilityState={{ selected: active }} style={[styles.radio, { borderColor: active ? palette.emerald[500] : colors.border, backgroundColor: active ? (isDark ? 'rgba(16,185,129,0.15)' : palette.emerald[50]) : colors.card }]}>
        <View style={[styles.radioDot, { borderColor: active ? palette.emerald[600] : colors.mutedForeground }]}>{active ? <View style={[styles.radioInner, { backgroundColor: palette.emerald[600] }]} /> : null}</View>
        <Text variant={active ? 'label' : 'caption'}>{label}</Text>
      </Pressable>
    )
  }

  return (
    <Sheet
      visible={isOpen}
      onClose={onClose}
      title={formattedDateString}
      subtitle="Set or adjust morning tuition and evening tuition timings for this day."
      footer={
        <View style={{ flex: 1, gap: spacing.sm }}>
          {existingTiming?.id && canDelete ? (
            <Button title={isDeleting ? 'Deleting...' : 'Remove Entry'} variant="destructive" size="sm" onPress={handleDelete} disabled={isDeleting || isSaving} icon={<Trash2 size={16} color={palette.white} />} fullWidth />
          ) : null}
          <View style={[styles.row, { gap: spacing.md }]}>
            <Button title="Cancel" variant="outline" onPress={onClose} disabled={isSaving || isDeleting} style={{ flex: 1 }} />
            <Button title={isSaving ? 'Saving...' : 'Save Timings'} variant="success" onPress={handleSubmit} disabled={isSaving || isDeleting} loading={isSaving} icon={<Check size={18} color={isDark ? '#0b1220' : palette.white} />} style={{ flex: 1.4 }} />
          </View>
        </View>
      }
    >
      <View style={styles.row}>
        <View style={[styles.pill, { backgroundColor: isDark ? 'rgba(16,185,129,0.2)' : palette.emerald[100] }]}>
          <Clock size={12} color={isDark ? palette.emerald[400] : palette.emerald[700]} />
          <Text variant="small" style={{ color: isDark ? palette.emerald[400] : palette.emerald[700] }}>Tuition Schedule</Text>
        </View>
        <Text variant="small" tone="muted">{batchId ? '• Batch Specific' : '• Center-Wide General'}</Text>
      </View>

      <View style={[styles.box, { borderColor: colors.border, backgroundColor: colors.surface }]}>
        <Select label="Apply To Batch" value={batchId || CENTER} options={batchOptions} onChange={(v) => setBatchId(v === CENTER ? null : v)} />
        <Button title="Standard SVR Timings" variant="outline" size="sm" onPress={handleApplyDefaultPreset} icon={<Sparkles size={14} color={palette.amber[500]} />} />
      </View>

      <View style={[styles.box, { borderColor: isDark ? 'rgba(245,158,11,0.35)' : palette.amber[200], backgroundColor: isDark ? 'rgba(245,158,11,0.08)' : palette.amber[50] }]}>
        <View style={[styles.row, { justifyContent: 'space-between' }]}>
          <View style={{ flex: 1, gap: 2 }}>
            <View style={styles.row}>
              <Palmtree size={16} color={isDark ? palette.amber[400] : palette.amber[600]} />
              <Text variant="label">Mark as Holiday / Off Day</Text>
            </View>
            <Text variant="small" tone="muted">Tuition will be closed for morning and evening on this day.</Text>
          </View>
          <Switch value={isHoliday} onValueChange={setIsHoliday} trackColor={{ true: palette.amber[500] }} />
        </View>
        {isHoliday ? <Input placeholder="Holiday Reason (e.g. Sunday, Diwali, Study Holiday)" value={holidayReason} onChangeText={setHolidayReason} /> : null}
      </View>

      {!isHoliday ? (
        <>
          {sessionCard({
            title: 'Morning Tuition', icon: <Sun size={16} color={palette.white} />, accent: palette.amber[500],
            active: morningActive, setActive: setMorningActive, start: morningStart, setStart: setMorningStart, end: morningEnd, setEnd: setMorningEnd,
            notes: morningNotes, setNotes: setMorningNotes, presets: MORNING_PRESETS, presetLabel: 'Quick Morning Presets:',
            notesPlaceholder: 'e.g., Mathematics Formula Test & Problem Solving', offLabel: 'No Morning Tuition',
          })}
          {sessionCard({
            title: 'Evening Tuition', icon: <Moon size={16} color={palette.white} />, accent: palette.indigo[600],
            active: eveningActive, setActive: setEveningActive, start: eveningStart, setStart: setEveningStart, end: eveningEnd, setEnd: setEveningEnd,
            notes: eveningNotes, setNotes: setEveningNotes, presets: EVENING_PRESETS, presetLabel: 'Quick Evening Presets:',
            notesPlaceholder: 'e.g., Science Chapter 4 Revision & Doubt Clearing', offLabel: 'No Evening Tuition',
          })}
        </>
      ) : null}

      <View style={[styles.box, { borderColor: colors.border, backgroundColor: colors.surface }]}>
        <View style={styles.row}>
          <CalendarRange size={16} color={isDark ? palette.emerald[400] : palette.emerald[600]} />
          <Text variant="small" style={{ textTransform: 'uppercase', letterSpacing: 0.5, fontWeight: '700' }}>Apply Frequency / Repeat for Month</Text>
        </View>
        {radio('single', 'Only this single day')}
        {radio('weekdays', 'All Mon–Fri weekdays')}
        {radio('saturdays', 'All Saturdays this month')}
      </View>
    </Sheet>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 4, paddingHorizontal: 10, paddingVertical: 3, borderRadius: radius.full },
  box: { borderWidth: 1, borderRadius: radius.lg, padding: spacing.md, gap: spacing.md },
  sessionCard: { borderWidth: 1, borderRadius: radius.xl, padding: spacing.lg, gap: spacing.md },
  sessionHead: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  iconBox: { width: 34, height: 34, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { paddingHorizontal: 10, paddingVertical: 8, borderRadius: radius.sm, minHeight: 36, justifyContent: 'center' },
  radio: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, borderWidth: 1, borderRadius: radius.md, padding: spacing.md, minHeight: 44 },
  radioDot: { width: 18, height: 18, borderRadius: 9, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
  radioInner: { width: 9, height: 9, borderRadius: 5 },
})
