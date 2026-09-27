import React, { useMemo, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { AlertTriangle, Calendar, ChevronRight, ClipboardCheck, Megaphone, Users } from 'lucide-react-native'
import { Badge, Button, Card, EmptyState, ErrorState, Screen, SkeletonList, Text } from '../../components/ui'
import { BatchMessageSheet } from './components/BatchMessageSheet'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { loadChurnRisk, type StudentRisk } from '../../lib/churn-risk'
import { supabase } from '../../lib/supabase'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Batch } from '../../types/database'

type BatchWithCount = Batch & { student_count: number; student_ids?: string[] }
type RiskRow = StudentRisk & { name: string }

function scheduleLabel(schedule: unknown): string {
  const s = (schedule || {}) as { days?: string[]; time?: string }
  const days = (s.days || []).map((d) => String(d).charAt(0).toUpperCase() + String(d).slice(1)).join(', ')
  return `${days || 'Days TBD'} • ${s.time || 'Time TBD'}`
}

export default function BatchesScreen({ navigation }: TutorScreenProps<'TutorBatches'>) {
  const { colors, isDark } = useTheme()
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
      supabase.from('enrollments').select('batch_id, student_id').in('batch_id', ids).eq('is_active', true),
    ])
    if (bErr) throw bErr
    const roster = new Map<string, string[]>()
    for (const e of enr || []) roster.set(e.batch_id, [...(roster.get(e.batch_id) || []), e.student_id])
    return (batches || []).map((b) => ({ ...(b as Batch), student_count: roster.get(b.id)?.length || 0, student_ids: roster.get(b.id) || [] }))
  }, { cacheKey: `tutor-batches:${uid}`, deps: [uid] })

  // Dropout radar for this tutor's students; loads after the roster so batch cards paint first.
  const allIds = useMemo(() => [...new Set((data || []).flatMap((b) => b.student_ids || []))].sort(), [data])
  const risk = useAsyncData<RiskRow[]>(async () => {
    const risks = await loadChurnRisk(allIds)
    const ids = risks.map((r) => r.studentId)
    const { data: profs } = ids.length ? await supabase.from('profiles').select('id, full_name, email').in('id', ids) : { data: [] as { id: string; full_name: string | null; email: string }[] }
    const names = new Map((profs || []).map((p) => [p.id, p.full_name || p.email]))
    return risks.map((r) => ({ ...r, name: names.get(r.studentId) || 'Student' }))
  }, { cacheKey: `tutor-risk:${uid}`, deps: [allIds.join(',')], enabled: allIds.length > 0 })

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View>
        <Text variant="title">My Batches</Text>
        <Text variant="caption" tone="muted">Batches assigned to you for teaching</Text>
      </View>
      {loading && !data ? <SkeletonList count={3} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : !data?.length ? (
        <EmptyState title="No batches assigned yet" description="Contact admin to get assigned to batches" icon={<Calendar size={26} color={colors.mutedForeground} />} action={() => navigation.navigate('Contact' as never)} actionLabel="Contact admin" />
      ) : data.map((b) => (
        <Card key={b.id}>
          <Text variant="heading" numberOfLines={1}>{b.name}</Text>
          <Text variant="caption" tone="primary">{b.subject}</Text>
          {b.description ? <Text variant="caption" tone="muted" style={{ marginTop: 4 }}>{b.description}</Text> : null}
          <View style={[styles.row, { marginTop: spacing.md }]}><Users size={16} color={colors.mutedForeground} /><Text variant="caption">{b.student_count} students</Text></View>
          <View style={styles.row}><Calendar size={16} color={colors.mutedForeground} /><Text variant="caption" style={{ flex: 1 }}>{scheduleLabel(b.schedule)}</Text></View>
          {(() => {
            const atRisk = (risk.data || []).filter((r) => b.student_ids?.includes(r.studentId))
            if (!atRisk.length) return null
            return (
              <View style={[styles.risk, { backgroundColor: isDark ? 'rgba(245,158,11,0.1)' : palette.amber[50], borderColor: isDark ? 'rgba(245,158,11,0.35)' : palette.amber[200] }]}>
                <View style={styles.row}><AlertTriangle size={14} color={palette.amber[600]} /><Text variant="label" style={{ color: isDark ? palette.amber[400] : palette.amber[700] }}>{atRisk.length} student{atRisk.length === 1 ? '' : 's'} may need mentoring</Text></View>
                {atRisk.slice(0, 5).map((r) => (
                  <Pressable key={r.studentId} onPress={() => navigation.navigate('TutorChat', { studentId: r.studentId, studentName: r.name })} accessibilityRole="button" accessibilityLabel={`Message ${r.name}`} style={styles.riskRow}>
                    <Badge label={r.name} tone={r.flags.length >= 2 ? 'destructive' : 'warning'} style={{ maxWidth: '45%' }} />
                    <Text variant="small" tone="muted" style={{ flex: 1 }} numberOfLines={2}>{r.reasons.join(' · ')}</Text>
                    <ChevronRight size={14} color={colors.mutedForeground} />
                  </Pressable>
                ))}
              </View>
            )
          })()}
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
  risk: { marginTop: spacing.md, padding: spacing.sm, borderRadius: radius.md, borderWidth: 1, gap: 4 },
  riskRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingVertical: 4 },
})
