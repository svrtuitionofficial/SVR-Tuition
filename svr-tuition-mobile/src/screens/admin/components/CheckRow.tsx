import React from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { Check } from 'lucide-react-native'
import { Text } from '../../../components/ui'
import { palette, radius, spacing, TOUCH_TARGET, useTheme } from '../../../theme'

/** Native replacement for the web `<input type="checkbox">` list rows. */
export function CheckRow({ checked, onToggle, title, subtitle, disabled, right, compact }: { checked: boolean; onToggle: () => void; title: string; subtitle?: string | null; disabled?: boolean; right?: React.ReactNode; compact?: boolean }) {
  const { colors } = useTheme()
  return (
    <Pressable
      onPress={onToggle}
      disabled={disabled}
      accessibilityRole="checkbox"
      accessibilityState={{ checked, disabled: !!disabled }}
      style={({ pressed }) => [styles.row, compact && { minHeight: 40, paddingVertical: 4, borderWidth: 0 }, { borderColor: colors.cardBorder, backgroundColor: pressed ? colors.muted : checked && !compact ? colors.secondary : 'transparent', opacity: disabled ? 0.6 : 1 }]}
    >
      <View style={[styles.box, { borderColor: checked ? colors.primary : colors.inputBorder, backgroundColor: checked ? colors.primary : 'transparent' }]}>
        {checked ? <Check size={14} color={palette.white} strokeWidth={3} /> : null}
      </View>
      <View style={{ flex: 1 }}>
        <Text variant="label" numberOfLines={2}>{title}</Text>
        {subtitle ? <Text variant="small" tone="muted" numberOfLines={1}>{subtitle}</Text> : null}
      </View>
      {right}
    </Pressable>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, minHeight: TOUCH_TARGET, paddingHorizontal: spacing.sm, paddingVertical: spacing.xs, borderRadius: radius.md, borderWidth: 1 },
  box: { width: 22, height: 22, borderRadius: 6, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
})
