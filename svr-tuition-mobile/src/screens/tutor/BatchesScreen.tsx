import React, { useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { Calendar, ClipboardCheck, Megaphone, Users } from 'lucide-react-native'
import { Button, Card, EmptyState, ErrorState, Screen, SkeletonList, Text } from '../../components/ui'
import { BatchMessageSheet } from './components/BatchMessageSheet'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Batch } from '../../types/database'

type BatchWithCount = Batch & { student_count: number }

function scheduleLabel(schedule: unknown): string {
  const s = (schedule || {}) as { days?: string[]; time?: string }
  const days = (s.days || []).map((d) => String(d).charAt(0).toUpperCase() + String(d).slice(1)).join(', ')
  return `${days || 'Days TBD'} • ${s.time || 'Time TBD'}`
}

export default function BatchesScreen({ navigation }: TutorScreenProps<'TutorBatches'>) {
  const { colors } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const [messageBatch, setMessageBatch] = useState<Batch | null>(null)

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<BatchWithCount[]>(async () => {
    const { data: links, error: linkErr } = await supabase.from('batch_tutors').select('batch_id, is_primary').eq('tutor_id', uid)
    if (linkErr) throw linkErr
    const ids = (links || []).map((l) => l.batch_id)
    if (ids.length === 0) return []
    const [{ data: batches, error: bErr }, { data: enr }] = await Promise.all([
      supabase.from('batches').select('*').in('id', ids).order('name'),
      supabase.from('enrollments').select('batch_id').in('batch_id', ids).eq('is_active', true),
    ])
    if (bErr) throw bErr
    const counts = new Map<string, number>()
    for (const e of enr || []) counts.set(e.batch_id, (counts.get(e.batch_id) || 0) + 1)
    return (batches || []).map((b) => ({ ...(b as Batch), student_count: counts.get(b.id) || 0 }))
  }, { cacheKey: `tutor-batches:${uid}`, deps: [uid] })

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View>
        <Text variant="title">My Batches</Text>
        <Text variant="caption" tone="muted">Batches assigned to you for teaching</Text>
      </View>
      {loading && !data ? <SkeletonList count={3} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : !data?.length ? (
        <EmptyState title="No batches assigned yet" description="Contact admin to get assigned to batches" icon={<Calendar size={26} color={colors.mutedForeground} />} />
      ) : data.map((b) => (
        <Card key={b.id}>
          <Text variant="heading">{b.name}</Text>
          <Text variant="caption" tone="primary">{b.subject}</Text>
          {b.description ? <Text variant="caption" tone="muted" style={{ marginTop: 4 }}>{b.description}</Text> : null}
          <View style={[styles.row, { marginTop: spacing.md }]}><Users size={16} color={colors.mutedForeground} /><Text variant="caption">{b.student_count} students</Text></View>
          <View style={styles.row}><Calendar size={16} color={colors.mutedForeground} /><Text variant="caption" style={{ flex: 1 }}>{scheduleLabel(b.schedule)}</Text></View>
          <View style={[styles.row, { marginTop: spacing.md, gap: spacing.sm }]}>
            <Button title="Mark Attendance" size="sm" onPress={() => navigation.navigate('TutorAttendance', { batchId: b.id })} icon={<ClipboardCheck size={16} color={palette.white} />} style={{ flex: 1 }} />
            <Button title="Message Batch" size="sm" variant="outline" onPress={() => setMessageBatch(b)} icon={<Megaphone size={16} color={colors.foreground} />} style={{ flex: 1 }} />
          </View>
          <Text variant="small" tone="muted" style={{ marginTop: spacing.sm }}>Batch ID: {b.id.slice(0, 8)}</Text>
        </Card>
      ))}
      <BatchMessageSheet visible={!!messageBatch} onClose={() => setMessageBatch(null)} batches={(data || []).map((b) => ({ id: b.id, name: b.name }))} fixedBatch={messageBatch ? { id: messageBatch.id, name: messageBatch.name } : null} />
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, marginTop: 4 },
})
