import React, { useMemo, useState } from 'react'
import { FlatList, StyleSheet, View } from 'react-native'
import { listPerf } from '../../lib/device-tier'
import { Info, MessageSquare, Search, Users, X } from 'lucide-react-native'
import { Avatar, Badge, EmptyState, ErrorState, IconButton, Input, ListRow, Screen, SkeletonList, Text } from '../../components/ui'
import { StudentQuickSheet, type QuickStudent } from '../../components/students/StudentQuickSheet'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { usePullRefresh } from '../../hooks/usePullRefresh'
import { supabase } from '../../lib/supabase'
import { haptics } from '../../lib/haptics'
import type { TutorTabProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'

type StudentLite = { id: string; full_name: string | null; email: string; role: string }

export default function ChatListScreen({ navigation }: TutorTabProps<'TutorMessages'>) {
  const { colors, isDark } = useTheme()
  const { profile } = useAuth()
  const uid = profile!.id
  const [searchQuery, setSearchQuery] = useState('')
  const [quick, setQuick] = useState<QuickStudent | null>(null)

  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<StudentLite[]>(async () => {
    const { data: batchTutors, error: bErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
    if (bErr || !batchTutors?.length) return []
    const { data: enrollments, error: eErr } = await supabase.from('enrollments').select('student_id').in('batch_id', batchTutors.map((bt) => bt.batch_id)).eq('is_active', true)
    if (eErr || !enrollments?.length) return []
    const { data: profiles, error: pErr } = await supabase.from('profiles').select('id, full_name, email, role').in('id', [...new Set(enrollments.map((e) => e.student_id))]).eq('is_active', true).order('full_name')
    if (pErr) throw pErr
    return (profiles || []) as StudentLite[]
  }, { cacheKey: `tutor-chat-students:${uid}`, deps: [uid] })
  const pull = usePullRefresh(refresh, refreshing)

  const filtered = useMemo(() => {
    const q = searchQuery.toLowerCase().trim()
    if (!q) return data || []
    return (data || []).filter((s) => s.full_name?.toLowerCase().includes(q) || s.email.toLowerCase().includes(q))
  }, [data, searchQuery])

  const amber = isDark ? palette.amber[400] : palette.amber[600]

  return (
    <Screen scroll={false} padded={false}>
      <FlatList
        data={filtered}
        keyExtractor={(s) => s.id}
        contentContainerStyle={{ padding: spacing.lg, gap: spacing.sm }}
        {...listPerf}
        refreshing={pull.refreshing}
        onRefresh={pull.onRefresh}
        keyboardShouldPersistTaps="handled"
        ListHeaderComponent={
          <View style={{ gap: spacing.md, marginBottom: spacing.sm }}>
            <View style={styles.rowBetween}>
              <View style={styles.row}>
                <View style={[styles.iconBox, { backgroundColor: isDark ? 'rgba(245,158,11,0.2)' : 'rgba(217,119,6,0.1)' }]}><MessageSquare size={18} color={amber} /></View>
                <Text variant="title">Student Messages & Doubts</Text>
              </View>
              <Badge label="Realtime Active" tone="success" />
            </View>
            <View style={styles.rowBetween}>
              <View style={styles.row}><Users size={16} color={amber} /><Text variant="label">Enrolled Students</Text></View>
              <Badge label={String(filtered.length)} />
            </View>
            <Input placeholder="Search by student name or email..." value={searchQuery} onChangeText={setSearchQuery} left={<Search size={18} color={colors.mutedForeground} />} right={searchQuery ? <IconButton label="Clear search" onPress={() => setSearchQuery('')} size={32}><X size={16} color={colors.mutedForeground} /></IconButton> : undefined} />
          </View>
        }
        ListEmptyComponent={loading && !data ? <SkeletonList count={5} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : (
          <EmptyState title="No students found" description={searchQuery ? 'Try a different search keyword' : 'No active students enrolled in your assigned batches.'} icon={<Users size={26} color={colors.mutedForeground} />} />
        )}
        renderItem={({ item }) => (
          <ListRow
            title={item.full_name || 'Student'}
            subtitle={item.email}
            left={<Avatar name={item.full_name || 'Student'} email={item.email} size={40} />}
            right={<IconButton label={`Overview of ${item.full_name || 'student'}`} onPress={() => setQuick(item)} size={36}><Info size={18} color={colors.mutedForeground} /></IconButton>}
            onPress={() => { haptics.lightClick(); navigation.navigate('TutorChat', { studentId: item.id, studentName: item.full_name, studentEmail: item.email }) }}
          />
        )}
      />
      <StudentQuickSheet student={quick} onClose={() => setQuick(null)} onChat={(s) => navigation.navigate('TutorChat', { studentId: s.id, studentName: s.full_name, studentEmail: s.email })} onRecordFee={(s) => navigation.navigate('TutorFees', { studentId: s.id })} />
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, flexShrink: 1 },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  iconBox: { width: 32, height: 32, borderRadius: radius.md, alignItems: 'center', justifyContent: 'center' },
})
