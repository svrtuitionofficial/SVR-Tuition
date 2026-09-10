import React from 'react'
import { Pressable, StyleSheet, View, type StyleProp, type ViewStyle } from 'react-native'
import { ChevronRight } from 'lucide-react-native'
import { radius, shadow, spacing, TOUCH_TARGET, useTheme } from '../../theme'
import { Text } from './Text'

/** Dashboard stat tile (icon + value + label). */
export function StatTile({ label, value, icon, color, sub, onPress, style }: { label: string; value: string | number; icon?: React.ReactNode; color?: string; sub?: string; onPress?: () => void; style?: StyleProp<ViewStyle> }) {
  const { colors } = useTheme()
  const tint = color ?? colors.primary
  const inner = (
    <>
      {icon ? <View style={[styles.icon, { backgroundColor: `${tint}1f` }]}>{icon}</View> : null}
      <Text variant="title" style={{ marginTop: icon ? spacing.sm : 0 }} numberOfLines={1} adjustsFontSizeToFit>{String(value)}</Text>
      <Text variant="small" tone="muted" numberOfLines={2}>{label}</Text>
      {sub ? <Text variant="small" style={{ color: tint, marginTop: 2 }} numberOfLines={1}>{sub}</Text> : null}
    </>
  )
  const base = [styles.tile, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }, style]
  if (onPress) return <Pressable onPress={onPress} accessibilityRole="button" style={({ pressed }) => [base, pressed && { opacity: 0.85 }]}>{inner}</Pressable>
  return <View style={base}>{inner}</View>
}

export function StatGrid({ children }: { children: React.ReactNode }) {
  return <View style={styles.grid}>{children}</View>
}

/** Tappable list row with optional leading icon, trailing chevron. */
export function ListRow({ title, subtitle, left, right, onPress, chevron = !!onPress, style, badge }: { title: string; subtitle?: string; left?: React.ReactNode; right?: React.ReactNode; onPress?: () => void; chevron?: boolean; style?: StyleProp<ViewStyle>; badge?: React.ReactNode }) {
  const { colors } = useTheme()
  const content = (
    <>
      {left ? <View style={styles.rowLeft}>{left}</View> : null}
      <View style={{ flex: 1, gap: 2 }}>
        <Text variant="subheading" numberOfLines={2}>{title}</Text>
        {subtitle ? <Text variant="caption" tone="muted" numberOfLines={2}>{subtitle}</Text> : null}
        {badge ? <View style={{ marginTop: 4 }}>{badge}</View> : null}
      </View>
      {right}
      {chevron ? <ChevronRight size={18} color={colors.mutedForeground} /> : null}
    </>
  )
  const base = [styles.row, { borderColor: colors.cardBorder, backgroundColor: colors.card }, style]
  if (onPress) return <Pressable onPress={onPress} accessibilityRole="button" android_ripple={{ color: colors.muted }} style={({ pressed }) => [base, pressed && { backgroundColor: colors.muted }]}>{content}</Pressable>
  return <View style={base}>{content}</View>
}

const styles = StyleSheet.create({
  tile: { flexGrow: 1, flexBasis: '46%', minWidth: 140, padding: spacing.lg, borderRadius: radius.xl, borderWidth: 1 },
  icon: { width: 40, height: 40, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.md },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, minHeight: TOUCH_TARGET + 12, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  rowLeft: { width: 40, height: 40, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
})
