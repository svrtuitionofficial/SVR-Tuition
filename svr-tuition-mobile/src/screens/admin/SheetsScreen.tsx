import React, { useState } from 'react'
import { ActivityIndicator, Pressable, StyleSheet, View } from 'react-native'
import { BarChart3, CheckCircle, ClipboardCheck, CreditCard, Download, FileSpreadsheet, GraduationCap, UserCog, Users } from 'lucide-react-native'
import { Button, Screen, Text, useToast } from '../../components/ui'
import type { AdminScreenProps } from '../../navigation/types'
import { palette, radius, shadow, spacing, useTheme } from '../../theme'
import { exportData, type ExportType } from './lib/csv-export'

const EXPORTS: { type: ExportType; label: string; description: string; color: string; icon: React.ComponentType<{ size?: number; color?: string }> }[] = [
  { type: 'students', label: 'Students', description: 'All students with batch info', color: palette.blue[600], icon: Users },
  { type: 'tutors', label: 'Tutors', description: 'All tutors with batch assignments', color: palette.emerald[600], icon: UserCog },
  { type: 'attendance', label: 'Attendance', description: 'Full attendance records', color: palette.teal[600], icon: ClipboardCheck },
  { type: 'payments', label: 'Payments', description: 'All fee payment records', color: palette.orange[600], icon: CreditCard },
  { type: 'marks', label: 'Results', description: 'Exam scores and percentages', color: palette.indigo[600], icon: GraduationCap },
  { type: 'analytics', label: 'Analytics', description: 'Daily performance metrics', color: palette.indigo[500], icon: BarChart3 },
]

const cap = (s: string) => s.charAt(0).toUpperCase() + s.slice(1)
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms))

export default function SheetsScreen(_props: AdminScreenProps<'AdminSheets'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const [exporting, setExporting] = useState<ExportType | null>(null)
  const [exportingAll, setExportingAll] = useState(false)
  const [exported, setExported] = useState<Set<ExportType>>(new Set())

  const runExport = async (type: ExportType) => {
    setExporting(type)
    try {
      await exportData(type)
      setExported((prev) => new Set(prev).add(type))
      toast.success(`${cap(type)} exported successfully`)
    } catch (err) {
      console.error(err)
      toast.error('Export failed. Please try again.')
    } finally {
      setExporting(null)
    }
  }

  const exportAll = async () => {
    setExportingAll(true)
    for (const item of EXPORTS) {
      try {
        setExporting(item.type)
        await exportData(item.type)
        setExported((prev) => new Set(prev).add(item.type))
      } catch {
        toast.error(`Failed to export ${item.type}`)
      }
      await sleep(600)
    }
    setExporting(null)
    setExportingAll(false)
    toast.success('All data exported')
  }

  const busy = exporting !== null || exportingAll

  return (
    <Screen>
      <View style={styles.header}>
        <View style={[styles.chip, { backgroundColor: palette.green[600] }]}><FileSpreadsheet size={22} color={palette.white} /></View>
        <View style={{ flex: 1 }}>
          <Text variant="title">Export Data</Text>
          <Text variant="caption" tone="muted">Download your data as CSV — open in Excel or Google Sheets</Text>
        </View>
      </View>
      <Button title={exportingAll ? 'Exporting…' : 'Export All'} onPress={exportAll} disabled={busy} loading={exportingAll} icon={<Download size={16} color={palette.white} />} style={{ backgroundColor: palette.green[600] }} fullWidth />

      <View style={styles.grid}>
        {EXPORTS.map((item) => {
          const isExporting = exporting === item.type
          const done = exported.has(item.type)
          return (
            <Pressable key={item.type} onPress={() => runExport(item.type)} disabled={busy} accessibilityRole="button" style={({ pressed }) => [styles.card, shadow.card, { backgroundColor: colors.card, borderColor: colors.cardBorder, opacity: busy && !isExporting ? 0.6 : pressed ? 0.85 : 1 }]}>
              <View style={styles.cardTop}>
                <View style={[styles.icon, { backgroundColor: item.color }]}><item.icon size={22} color={palette.white} /></View>
                {done ? <CheckCircle size={20} color={palette.green[600]} /> : null}
              </View>
              <Text variant="subheading">{item.label}</Text>
              <Text variant="small" tone="muted">{item.description}</Text>
              <View style={[styles.footer, { borderColor: colors.border }]}>
                {isExporting ? (
                  <><ActivityIndicator size="small" color={item.color} /><Text variant="small" tone="muted">Exporting…</Text></>
                ) : done ? (
                  <><CheckCircle size={14} color={palette.green[600]} /><Text variant="small" style={{ color: isDark ? palette.emerald[400] : palette.green[700] }}>Downloaded</Text></>
                ) : (
                  <><Download size={14} color={colors.mutedForeground} /><Text variant="small" tone="muted">Download CSV</Text></>
                )}
              </View>
            </Pressable>
          )
        })}
      </View>
    </Screen>
  )
}

const styles = StyleSheet.create({
  header: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  chip: { width: 44, height: 44, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: spacing.md },
  card: { flexGrow: 1, flexBasis: '46%', minWidth: 150, padding: spacing.lg, borderRadius: radius.xl, borderWidth: 1, gap: 4 },
  cardTop: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: spacing.sm },
  icon: { width: 44, height: 44, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
  footer: { flexDirection: 'row', alignItems: 'center', gap: 6, marginTop: spacing.sm, paddingTop: spacing.sm, borderTopWidth: StyleSheet.hairlineWidth },
})
