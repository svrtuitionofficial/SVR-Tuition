import React, { useState } from 'react'
import { Platform, Pressable, StyleSheet, View } from 'react-native'
import DateTimePicker, { type DateTimePickerEvent } from '@react-native-community/datetimepicker'
import { Calendar, Clock } from 'lucide-react-native'
import { radius, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { Text } from './Text'
import { formatDateISO, formatDisplayDate } from '../../lib/date-utils'

type Props = {
  label?: string
  /** ISO date string YYYY-MM-DD (or HH:mm for mode="time"). */
  value: string | null | undefined
  onChange: (iso: string) => void
  mode?: 'date' | 'time'
  minimumDate?: Date
  maximumDate?: Date
  error?: string
  required?: boolean
  placeholder?: string
  disabled?: boolean
}

function parse(value: string | null | undefined, mode: 'date' | 'time'): Date {
  if (!value) return new Date()
  if (mode === 'time') {
    const [h, m] = value.split(':').map(Number)
    const d = new Date()
    d.setHours(h || 0, m || 0, 0, 0)
    return d
  }
  const d = new Date(`${value}T00:00:00`)
  return Number.isNaN(d.getTime()) ? new Date() : d
}

/** Native replacement for `<input type="date|time">`. */
export function DateField({ label, value, onChange, mode = 'date', minimumDate, maximumDate, error, required, placeholder, disabled }: Props) {
  const { colors, isDark } = useTheme()
  const [open, setOpen] = useState(false)
  const display = value ? (mode === 'time' ? value : formatDisplayDate(value)) : (placeholder ?? (mode === 'time' ? 'Select time' : 'Select date'))
  const onPick = (e: DateTimePickerEvent, d?: Date) => {
    if (Platform.OS === 'android') setOpen(false)
    if (e.type === 'dismissed' || !d) return
    if (mode === 'time') onChange(`${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`)
    else onChange(formatDateISO(d))
  }
  return (
    <View style={{ gap: 6 }}>
      {label ? <Text variant="label">{label}{required ? <Text tone="destructive"> *</Text> : null}</Text> : null}
      <Pressable accessibilityRole="button" accessibilityLabel={label ?? display} disabled={disabled} onPress={() => setOpen(true)} style={[styles.trigger, { borderColor: error ? colors.destructive : colors.inputBorder, backgroundColor: colors.input, opacity: disabled ? 0.6 : 1 }]}>
        {mode === 'time' ? <Clock size={18} color={colors.mutedForeground} /> : <Calendar size={18} color={colors.mutedForeground} />}
        <Text tone={value ? 'default' : 'muted'} style={{ flex: 1 }}>{display}</Text>
      </Pressable>
      {error ? <Text variant="small" tone="destructive">{error}</Text> : null}
      {open ? (
        <DateTimePicker
          value={parse(value, mode)}
          mode={mode}
          display={Platform.OS === 'ios' ? 'spinner' : 'default'}
          minimumDate={minimumDate}
          maximumDate={maximumDate}
          onChange={onPick}
          themeVariant={isDark ? 'dark' : 'light'}
        />
      ) : null}
    </View>
  )
}

const styles = StyleSheet.create({
  trigger: { minHeight: TOUCH_TARGET, borderWidth: 1, borderRadius: radius.lg, paddingHorizontal: spacing.md, flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
})
