import { useWindowDimensions } from 'react-native'
import { listPerf } from '../../lib/device-tier'
import React, { useMemo, useState } from 'react'
import { FlatList, Pressable, ScrollView, StyleSheet, View } from 'react-native'
import { Check, ChevronDown, Search } from 'lucide-react-native'
import { radius, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { Input } from './Input'
import { Sheet } from './Sheet'
import { Text } from './Text'

export type SelectOption<V extends string = string> = { value: V; label: string; description?: string }

type Props<V extends string> = {
  label?: string
  placeholder?: string
  value: V | null | undefined
  options: SelectOption<V>[]
  onChange: (v: V) => void
  error?: string
  required?: boolean
  searchable?: boolean
  disabled?: boolean
  hint?: string
}

/** Native replacement for Radix Select: opens a bottom sheet list. */
export function Select<V extends string = string>({ label, placeholder = 'Select…', value, options, onChange, error, required, searchable, disabled, hint }: Props<V>) {
  const { colors } = useTheme()
  const { height } = useWindowDimensions()
  const [open, setOpen] = useState(false)
  const [q, setQ] = useState('')
  const selected = options.find((o) => o.value === value)
  const filtered = useMemo(() => q ? options.filter((o) => o.label.toLowerCase().includes(q.toLowerCase())) : options, [q, options])
  return (
    <View style={{ gap: 6 }}>
      {label ? <Text variant="label">{label}{required ? <Text tone="destructive"> *</Text> : null}</Text> : null}
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={label ?? placeholder}
        disabled={disabled}
        onPress={() => setOpen(true)}
        style={[styles.trigger, { borderColor: error ? colors.destructive : colors.inputBorder, backgroundColor: colors.input, opacity: disabled ? 0.6 : 1 }]}
      >
        <Text variant="body" tone={selected ? 'default' : 'muted'} numberOfLines={1} style={{ flex: 1 }}>{selected?.label ?? placeholder}</Text>
        <ChevronDown size={18} color={colors.mutedForeground} />
      </Pressable>
      {error ? <Text variant="small" tone="destructive">{error}</Text> : hint ? <Text variant="small" tone="muted">{hint}</Text> : null}
      <Sheet visible={open} onClose={() => { setOpen(false); setQ('') }} title={label ?? 'Select'} scroll={false} maxHeight="75%">
        {searchable ? <Input placeholder="Search…" value={q} onChangeText={setQ} left={<Search size={18} color={colors.mutedForeground} />} autoFocus /> : null}
        <FlatList
          data={filtered}
          keyExtractor={(o) => o.value}
          keyboardShouldPersistTaps="handled"
          style={{ maxHeight: Math.round(height * 0.55) }}
          {...listPerf}
          ListEmptyComponent={<Text tone="muted" style={{ textAlign: 'center', padding: spacing.lg }}>No options</Text>}
          renderItem={({ item }) => {
            const active = item.value === value
            return (
              <Pressable onPress={() => { onChange(item.value); setOpen(false); setQ('') }} style={({ pressed }) => [styles.option, { backgroundColor: active ? colors.secondary : pressed ? colors.muted : 'transparent' }]} accessibilityRole="menuitem" accessibilityState={{ selected: active }}>
                <View style={{ flex: 1 }}>
                  <Text variant={active ? 'label' : 'body'}>{item.label}</Text>
                  {item.description ? <Text variant="small" tone="muted">{item.description}</Text> : null}
                </View>
                {active ? <Check size={18} color={colors.primary} /> : null}
              </Pressable>
            )
          }}
        />
      </Sheet>
    </View>
  )
}

/** Horizontal segmented control (replaces Radix Tabs triggers / pill filters). */
export function Segmented<V extends string>({ value, options, onChange, scrollable }: { value: V; options: { value: V; label: string; count?: number }[]; onChange: (v: V) => void; scrollable?: boolean }) {
  const { colors } = useTheme()
  const content = (
    <View style={[styles.seg, { backgroundColor: colors.muted }]}>
      {options.map((o) => {
        const active = o.value === value
        return (
          <Pressable key={o.value} onPress={() => onChange(o.value)} accessibilityRole="tab" accessibilityState={{ selected: active }} style={[styles.segItem, active && { backgroundColor: colors.card }, active && { shadowColor: '#000', shadowOpacity: 0.08, shadowRadius: 4, elevation: 1 }]}>
            <Text variant="label" tone={active ? 'default' : 'muted'} numberOfLines={1}>{o.label}{typeof o.count === 'number' ? ` (${o.count})` : ''}</Text>
          </Pressable>
        )
      })}
    </View>
  )
  if (!scrollable) return content
  return <ScrollView horizontal showsHorizontalScrollIndicator={false}>{content}</ScrollView>
}

const styles = StyleSheet.create({
  trigger: { minHeight: TOUCH_TARGET, borderWidth: 1, borderRadius: radius.lg, paddingHorizontal: spacing.md, flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  option: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, minHeight: TOUCH_TARGET + 4, paddingHorizontal: spacing.md, borderRadius: radius.md },
  seg: { flexDirection: 'row', padding: 4, borderRadius: radius.lg, gap: 4 },
  segItem: { flex: 1, minHeight: 40, paddingHorizontal: spacing.md, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
})
