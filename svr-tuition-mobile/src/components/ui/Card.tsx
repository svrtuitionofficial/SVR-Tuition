import React from 'react'
import { StyleSheet, View, type StyleProp, type ViewProps, type ViewStyle } from 'react-native'
import { radius, shadow, spacing, useTheme } from '../../theme'
import { Text } from './Text'

export function Card({ style, padded = true, ...rest }: ViewProps & { padded?: boolean }) {
  const { colors } = useTheme()
  return <View {...rest} style={[styles.card, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder }, padded && { padding: spacing.lg }, style]} />
}

export function CardHeader({ title, subtitle, right }: { title: string; subtitle?: string; right?: React.ReactNode }) {
  return (
    <View style={styles.header}>
      <View style={{ flex: 1 }}>
        <Text variant="heading">{title}</Text>
        {subtitle ? <Text variant="caption" tone="muted" style={{ marginTop: 2 }}>{subtitle}</Text> : null}
      </View>
      {right}
    </View>
  )
}

export function SectionHeader({ title, subtitle, right, style }: { title: string; subtitle?: string; right?: React.ReactNode; style?: StyleProp<ViewStyle> }) {
  return (
    <View style={[styles.section, style]}>
      <View style={{ flex: 1 }}>
        <Text variant="subheading">{title}</Text>
        {subtitle ? <Text variant="caption" tone="muted">{subtitle}</Text> : null}
      </View>
      {right}
    </View>
  )
}

export function Divider({ style }: { style?: StyleProp<ViewStyle> }) {
  const { colors } = useTheme()
  return <View style={[{ height: StyleSheet.hairlineWidth, backgroundColor: colors.border, marginVertical: spacing.md }, style]} />
}

export function Row({ style, ...rest }: ViewProps) {
  return <View {...rest} style={[{ flexDirection: 'row', alignItems: 'center', gap: spacing.sm }, style]} />
}

/** Label/value line used in detail lists. */
export function KeyValue({ label, value, valueTone }: { label: string; value: React.ReactNode; valueTone?: 'default' | 'muted' | 'primary' | 'destructive' | 'success' | 'warning' }) {
  return (
    <View style={styles.kv}>
      <Text variant="caption" tone="muted" style={{ flex: 1 }}>{label}</Text>
      {typeof value === 'string' || typeof value === 'number' ? <Text variant="label" tone={valueTone} style={{ flex: 1.4, textAlign: 'right' }}>{value}</Text> : value}
    </View>
  )
}

const styles = StyleSheet.create({
  card: { borderRadius: radius.xl, borderWidth: 1 },
  header: { flexDirection: 'row', alignItems: 'flex-start', gap: spacing.md, marginBottom: spacing.md },
  section: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, marginBottom: spacing.sm, marginTop: spacing.sm },
  kv: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.md, paddingVertical: 6 },
})
