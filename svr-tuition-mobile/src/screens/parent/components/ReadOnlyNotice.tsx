import React from 'react'
import { StyleSheet, View } from 'react-native'
import { Eye } from 'lucide-react-native'
import { EmptyState, Text } from '../../../components/ui'
import { palette, radius, spacing, useTheme } from '../../../theme'

/** Amber "read-only" strip used at the bottom of attendance / results / payments. */
export function ReadOnlyNotice({ text }: { text: string }) {
  const { isDark } = useTheme()
  return (
    <View style={[styles.notice, { backgroundColor: isDark ? 'rgba(245,158,11,0.12)' : palette.amber[50], borderColor: isDark ? 'rgba(245,158,11,0.3)' : palette.amber[200] }]}>
      <Eye size={20} color={palette.amber[600]} />
      <Text variant="caption" tone="muted" style={{ flex: 1 }}>{text}</Text>
    </View>
  )
}

/** Web: Eye icon + "No Students Linked" (attendance/results/payments copy). */
export function NoStudentsLinked({ description = 'Contact the administrator to link your account.' }: { description?: string }) {
  const { colors } = useTheme()
  return <EmptyState title="No Students Linked" description={description} icon={<Eye size={26} color={colors.mutedForeground} />} />
}

const styles = StyleSheet.create({
  notice: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.lg, borderRadius: radius.lg, borderWidth: 1 },
})
