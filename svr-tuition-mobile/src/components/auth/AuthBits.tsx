import React from 'react'
import { Pressable, StyleSheet, View, type StyleProp, type ViewStyle } from 'react-native'
import { useNavigation } from '@react-navigation/native'
import { AlertCircle, CheckCircle2, Info } from 'lucide-react-native'
import { palette, radius, spacing, useTheme } from '../../theme'
import { Text } from '../ui'

/** Small shared pieces for the auth + public screens. */

export function Banner({ kind, message }: { kind: 'error' | 'success' | 'info'; message: string }) {
  const { colors, isDark } = useTheme()
  const fg = kind === 'error' ? colors.destructive : kind === 'success' ? colors.success : colors.info
  const bg = kind === 'error' ? (isDark ? 'rgba(248,113,113,0.12)' : palette.red[50]) : kind === 'success' ? (isDark ? 'rgba(52,211,153,0.12)' : palette.emerald[50]) : (isDark ? 'rgba(34,211,238,0.12)' : palette.cyan[50])
  const Icon = kind === 'error' ? AlertCircle : kind === 'success' ? CheckCircle2 : Info
  return (
    <View accessibilityLiveRegion="polite" style={[styles.banner, { backgroundColor: bg, borderColor: fg }]}>
      <Icon size={18} color={fg} />
      <Text variant="caption" style={{ color: fg, flex: 1 }}>{message}</Text>
    </View>
  )
}

/** "Privacy Policy · Terms of Service" + copyright under the auth cards. */
export function AuthFooter({ links = true }: { links?: boolean }) {
  const navigation = useNavigation<any>()
  return (
    <View style={{ alignItems: 'center', gap: spacing.sm, marginTop: spacing.md }}>
      {links ? (
        <View style={{ flexDirection: 'row', gap: spacing.xl }}>
          <TextLink onPress={() => navigation.navigate('Privacy')}>Privacy Policy</TextLink>
          <TextLink onPress={() => navigation.navigate('Terms')}>Terms of Service</TextLink>
        </View>
      ) : null}
      <Text variant="small" tone="muted">© {new Date().getFullYear()} SVR Tuition · Excellence in Education</Text>
    </View>
  )
}

export function TextLink({ children, onPress, tone = 'muted', style }: { children: React.ReactNode; onPress: () => void; tone?: 'muted' | 'primary'; style?: StyleProp<ViewStyle> }) {
  return (
    <Pressable accessibilityRole="link" onPress={onPress} hitSlop={8} style={[{ minHeight: 44, justifyContent: 'center' }, style]}>
      <Text variant="label" tone={tone}>{children}</Text>
    </Pressable>
  )
}

export function OrDivider({ label = 'or' }: { label?: string }) {
  const { colors } = useTheme()
  return (
    <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.md, marginVertical: spacing.xs }}>
      <View style={{ flex: 1, height: StyleSheet.hairlineWidth, backgroundColor: colors.border }} />
      <Text variant="small" tone="muted">{label}</Text>
      <View style={{ flex: 1, height: StyleSheet.hairlineWidth, backgroundColor: colors.border }} />
    </View>
  )
}

/** Rounded pill with icon (web `inline-flex rounded-full border bg-primary/10`). */
export function Pill({ icon, label, color }: { icon?: React.ReactNode; label: string; color?: string }) {
  const { colors } = useTheme()
  const c = color ?? colors.primary
  return (
    <View style={[styles.pill, { borderColor: c + '55', backgroundColor: c + '1a' }]}>
      {icon}
      <Text variant="small" style={{ color: c, fontWeight: '600' }}>{label}</Text>
    </View>
  )
}

/** Square tinted icon container. */
export function IconTile({ children, color, size = 48, round }: { children: React.ReactNode; color: string; size?: number; round?: boolean }) {
  return <View style={{ width: size, height: size, borderRadius: round ? size / 2 : size / 3.5, backgroundColor: color + '1f', alignItems: 'center', justifyContent: 'center' }}>{children}</View>
}

/** Numbered legal section heading + body. */
export function NumberedSection({ n, title, children }: { n: number | React.ReactNode; title: string; children: React.ReactNode }) {
  const { colors } = useTheme()
  return (
    <View style={{ gap: spacing.sm }}>
      <View style={{ flexDirection: 'row', alignItems: 'center', gap: spacing.sm }}>
        {typeof n === 'number' ? (
          <View style={{ width: 28, height: 28, borderRadius: 8, backgroundColor: colors.primary + '1f', alignItems: 'center', justifyContent: 'center' }}>
            <Text variant="small" tone="primary" style={{ fontWeight: '700' }}>{n}</Text>
          </View>
        ) : n}
        <Text variant="heading" style={{ flex: 1 }}>{title}</Text>
      </View>
      {children}
    </View>
  )
}

export function Bullet({ children, icon }: { children: React.ReactNode; icon?: React.ReactNode }) {
  const { colors } = useTheme()
  return (
    <View style={{ flexDirection: 'row', gap: spacing.sm, alignItems: 'flex-start' }}>
      {icon ?? <Text variant="caption" style={{ color: colors.mutedForeground }}>•</Text>}
      <Text variant="caption" tone="muted" style={{ flex: 1 }}>{children}</Text>
    </View>
  )
}

/** Muted inset box (web `rounded-2xl border bg-muted/30 p-4`). */
export function InsetBox({ children, style, borderColor }: { children: React.ReactNode; style?: StyleProp<ViewStyle>; borderColor?: string }) {
  const { colors } = useTheme()
  return <View style={[styles.inset, { backgroundColor: colors.surface, borderColor: borderColor ?? colors.border }, style]}>{children}</View>
}

const styles = StyleSheet.create({
  banner: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 6, alignSelf: 'flex-start', paddingHorizontal: 12, paddingVertical: 5, borderRadius: radius.full, borderWidth: 1 },
  inset: { borderWidth: 1, borderRadius: radius.xl, padding: spacing.lg, gap: spacing.sm },
})
