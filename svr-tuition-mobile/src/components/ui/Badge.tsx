import React from 'react'
import { StyleSheet, View, type StyleProp, type ViewStyle } from 'react-native'
import { palette, radius, useTheme } from '../../theme'
import { Text } from './Text'
import { Tap } from './Motion'

export type BadgeTone = 'neutral' | 'primary' | 'success' | 'warning' | 'destructive' | 'info' | 'violet' | 'indigo'

export function badgeColors(tone: BadgeTone, isDark: boolean): { bg: string; fg: string } {
  const map: Record<BadgeTone, { bg: string; fg: string }> = isDark ? {
    neutral: { bg: palette.slate[800], fg: palette.slate[200] },
    primary: { bg: 'rgba(59,130,246,0.2)', fg: palette.blue[300] },
    success: { bg: 'rgba(16,185,129,0.2)', fg: palette.emerald[400] },
    warning: { bg: 'rgba(245,158,11,0.2)', fg: palette.amber[400] },
    destructive: { bg: 'rgba(244,63,94,0.2)', fg: palette.rose[400] },
    info: { bg: 'rgba(6,182,212,0.2)', fg: palette.cyan[300] },
    violet: { bg: 'rgba(139,92,246,0.2)', fg: '#c4b5fd' },
    indigo: { bg: 'rgba(99,102,241,0.2)', fg: palette.indigo[200] },
  } : {
    neutral: { bg: palette.slate[100], fg: palette.slate[700] },
    primary: { bg: palette.blue[50], fg: palette.blue[700] },
    success: { bg: palette.emerald[50], fg: palette.emerald[700] },
    warning: { bg: palette.amber[50], fg: palette.amber[700] },
    destructive: { bg: palette.rose[50], fg: palette.rose[700] },
    info: { bg: palette.cyan[50], fg: palette.cyan[700] },
    violet: { bg: palette.violet[50], fg: palette.violet[600] },
    indigo: { bg: palette.indigo[50], fg: palette.indigo[700] },
  }
  return map[tone]
}

export function Badge({ label, tone = 'neutral', icon, style }: { label: string; tone?: BadgeTone; icon?: React.ReactNode; style?: StyleProp<ViewStyle> }) {
  const { isDark } = useTheme()
  const c = badgeColors(tone, isDark)
  return (
    <View style={[styles.badge, { backgroundColor: c.bg }, style]}>
      {icon}
      <Text variant="small" style={{ color: c.fg }}>{label}</Text>
    </View>
  )
}

/** Selectable filter pill (Homework tabs, Results categories). */
export function Chip({ label, selected, onPress, color, Icon, outline, style }: { label: string; selected: boolean; onPress: () => void; color?: string; Icon?: React.ComponentType<{ size?: number; color?: string }>; outline?: boolean; style?: StyleProp<ViewStyle> }) {
  const { colors } = useTheme()
  const active = color ?? colors.primary
  const fg = selected ? palette.white : outline ? colors.foreground : colors.mutedForeground
  return (
    <Tap onPress={onPress} scale={0.94} accessibilityRole="tab" accessibilityState={{ selected }} style={[styles.chip, { backgroundColor: selected ? active : outline ? colors.card : colors.muted }, outline && { borderWidth: 1, borderColor: selected ? active : colors.cardBorder }, style]}>
      {Icon ? <Icon size={16} color={fg} /> : null}
      <Text variant={outline ? 'label' : 'small'} style={{ color: fg }}>{label}</Text>
    </Tap>
  )
}

const styles = StyleSheet.create({
  chip: { flexDirection: 'row', alignItems: 'center', gap: 6, paddingHorizontal: 16, minHeight: 40, borderRadius: radius.full, justifyContent: 'center' },
  badge: { flexDirection: 'row', alignItems: 'center', gap: 4, paddingHorizontal: 12, paddingVertical: 5, borderRadius: radius.full, alignSelf: 'flex-start' },
})
