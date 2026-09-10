import React, { useMemo } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { FileText, FolderDown } from 'lucide-react-native'
import { Card, CardHeader, EmptyState, ErrorState, Screen, SkeletonList, Text, useToast } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { formatRelativeTime } from '../../lib/date-utils'
import { openFile } from '../../lib/files'
import { supabase } from '../../lib/supabase'
import type { StudentScreenProps } from '../../navigation/types'
import { radius, spacing, useTheme } from '../../theme'
import type { BatchMaterial } from '../../types/database'

type Data = { batches: Record<string, string>; materials: BatchMaterial[] }

export default function MaterialsScreen(_: StudentScreenProps<'StudentMaterials'>) {
  const { colors } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Data>(async () => {
    const { data: enr, error: eErr } = await supabase.from('enrollments').select('batch_id, batches:batch_id(name)').eq('student_id', uid).eq('is_active', true)
    if (eErr) throw eErr
    const rows = (enr || []) as unknown as { batch_id: string; batches: { name: string } | { name: string }[] | null }[]
    const batches: Record<string, string> = {}
    for (const r of rows) { const b = Array.isArray(r.batches) ? r.batches[0] : r.batches; batches[r.batch_id] = b?.name || 'Batch' }
    const ids = Object.keys(batches)
    if (!ids.length) return { batches, materials: [] }
    const { data: materials, error: mErr } = await supabase.from('batch_materials').select('*').in('batch_id', ids).order('created_at', { ascending: false }).limit(200)
    if (mErr) throw mErr
    return { batches, materials: (materials || []) as BatchMaterial[] }
  }, { cacheKey: `student-materials:${uid}`, deps: [uid] })

  const grouped = useMemo(() => {
    const g = new Map<string, BatchMaterial[]>()
    for (const m of data?.materials || []) g.set(m.batch_id, [...(g.get(m.batch_id) || []), m])
    return [...g.entries()]
  }, [data])

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View>
        <Text variant="title">Class Materials</Text>
        <Text variant="caption" tone="muted">Notes and worksheets shared by your tutors</Text>
      </View>
      {loading && !data ? <SkeletonList count={4} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : grouped.length === 0 ? (
        <EmptyState title="No materials yet" description="Files your tutor shares with your batch will appear here." icon={<FolderDown size={26} color={colors.mutedForeground} />} />
      ) : grouped.map(([batchId, items]) => (
        <Card key={batchId}>
          <CardHeader title={data?.batches[batchId] || 'Batch'} subtitle={`${items.length} file${items.length === 1 ? '' : 's'}`} />
          {items.map((m, i) => (
            <Pressable key={m.id} onPress={() => openFile(m.file_url).catch(() => toast.error('Could not open file'))} accessibilityRole="button" style={[styles.row, i < items.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
              <View style={[styles.icon, { backgroundColor: colors.surface }]}><FileText size={18} color={colors.primary} /></View>
              <View style={{ flex: 1 }}>
                <Text variant="label" numberOfLines={1}>{m.title}</Text>
                <Text variant="small" tone="muted" numberOfLines={2}>{formatRelativeTime(m.created_at)}{m.description ? ` · ${m.description}` : ''}</Text>
              </View>
            </Pressable>
          ))}
        </Card>
      ))}
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingVertical: spacing.sm },
  icon: { width: 36, height: 36, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
})
