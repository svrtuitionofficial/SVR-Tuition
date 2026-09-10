import React from 'react'
import { StyleSheet, View } from 'react-native'
import { useSafeAreaInsets } from 'react-native-safe-area-context'
import { UploadCloud, X } from 'lucide-react-native'
import { useUploadJobs, uploadPercent } from '../../lib/upload-progress'
import { formatFileSize } from '../../lib/file-validation'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { IconButton, Text } from '../ui'

/**
 * Global "Uploading… 65%" banner fed by uploadFile(). Shows real multipart byte progress
 * so large PDFs / camera scans on slow networks don't look frozen. Cancel aborts the task.
 */
export function UploadProgressBanner() {
  const jobs = useUploadJobs()
  const insets = useSafeAreaInsets()
  const { colors, isDark } = useTheme()
  if (!jobs.length) return null
  return (
    <View pointerEvents="box-none" style={[styles.host, { top: insets.top + 64 }]}>
      {jobs.map((j) => {
        const pct = uploadPercent(j)
        const indeterminate = !j.totalBytes
        return (
          <View key={j.id} style={[styles.card, shadow.raised, { backgroundColor: colors.card, borderColor: isDark ? palette.indigo[800] : palette.indigo[200] }]} accessibilityLiveRegion="polite" accessibilityRole="progressbar" accessibilityValue={{ min: 0, max: 100, now: pct }}>
            <View style={styles.row}>
              <View style={[styles.chip, { backgroundColor: isDark ? 'rgba(99,102,241,0.2)' : palette.indigo[50] }]}><UploadCloud size={18} color={palette.indigo[isDark ? 400 : 600]} /></View>
              <View style={{ flex: 1 }}>
                <Text variant="label" numberOfLines={1}>Uploading {j.name}… {indeterminate ? '' : `${pct}%`}</Text>
                <Text variant="small" tone="muted">{indeterminate ? 'Preparing…' : `${formatFileSize(j.bytesSent)} of ${formatFileSize(j.totalBytes)}`}{pct >= 100 ? ' · Waiting for server' : ''}</Text>
              </View>
              {j.cancel ? <IconButton label="Cancel upload" size={32} onPress={j.cancel}><X size={16} color={colors.mutedForeground} /></IconButton> : null}
            </View>
            <View style={[styles.track, { backgroundColor: colors.muted }]}>
              <View style={[styles.fill, { width: `${indeterminate ? 30 : Math.max(pct, 2)}%`, backgroundColor: palette.indigo[isDark ? 400 : 600] }]} />
            </View>
          </View>
        )
      })}
    </View>
  )
}

const styles = StyleSheet.create({
  host: { position: 'absolute', left: spacing.lg, right: spacing.lg, zIndex: 950, gap: spacing.sm },
  card: { borderRadius: radius.lg, borderWidth: 1, padding: spacing.md, gap: spacing.sm },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  chip: { width: 36, height: 36, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  track: { height: 6, borderRadius: 3, overflow: 'hidden' },
  fill: { height: '100%', borderRadius: 3 },
})
