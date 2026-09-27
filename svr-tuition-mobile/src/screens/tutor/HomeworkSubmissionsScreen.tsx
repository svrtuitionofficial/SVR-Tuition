import React, { useEffect, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { Clock, Download, FileText, Save } from 'lucide-react-native'
import { Avatar, Button, Card, EmptyState, ErrorState, Input, Screen, SkeletonList, Text, useToast } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { openFile } from '../../lib/files'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, spacing, useTheme } from '../../theme'
import type { Homework, HomeworkSubmission, Profile } from '../../types/database'

type Submission = HomeworkSubmission & { student?: Profile }
type Data = { homework: Homework | null; submissions: Submission[] }

const SCORE_FORMAT_REGEX = /^\d{1,3}\/\d{1,3}$/
const SIMPLE_PERCENT_REGEX = /^\d{1,3}$/

/** "80" -> "80/100", "45/50" validated, "" -> "", invalid -> null */
export function normalizeScoreFormat(value: string): string | null {
  const trimmed = value.trim()
  if (!trimmed) return ''
  if (SCORE_FORMAT_REGEX.test(trimmed)) {
    const [earned, total] = trimmed.split('/').map(Number)
    if (!Number.isFinite(earned) || !Number.isFinite(total) || total <= 0 || earned < 0 || earned > total) return null
    return `${earned}/${total}`
  }
  if (SIMPLE_PERCENT_REGEX.test(trimmed)) {
    const score = Number(trimmed)
    return score < 0 || score > 100 ? null : `${score}/100`
  }
  return null
}

export default function HomeworkSubmissionsScreen({ route }: TutorScreenProps<'TutorHomeworkSubmissions'>) {
  const { colors } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const homeworkId = route.params.id
  const [saving, setSaving] = useState<string | null>(null)
  const [grades, setGrades] = useState<Record<string, { grade: string; feedback: string }>>({})

  const { data, loading, error, refetch, refreshing, refresh } = useAsyncData<Data>(async () => {
    const [{ data: hw }, { data: subs }] = await Promise.all([
      supabase.from('homework').select('*').eq('id', homeworkId).single(),
      supabase.from('homework_submissions').select('*').eq('homework_id', homeworkId).order('submitted_at', { ascending: false }),
    ])
    let submissions: Submission[] = []
    if (subs?.length) {
      const { data: profiles } = await supabase.from('profiles').select('*').in('id', subs.map((s) => s.student_id))
      const map = new Map(((profiles || []) as Profile[]).map((p) => [p.id, p]))
      submissions = (subs as HomeworkSubmission[]).map((s) => ({ ...s, student: map.get(s.student_id) }))
    }
    return { homework: (hw as Homework | null) ?? null, submissions }
  }, { cacheKey: `tutor-homework-submissions:${homeworkId}`, deps: [homeworkId] })

  useEffect(() => {
    if (!data) return
    setGrades(Object.fromEntries(data.submissions.map((s) => [s.id, { grade: s.grade || '', feedback: s.feedback || '' }])))
  }, [data])

  const saveGrade = async (submissionId: string) => {
    setSaving(submissionId)
    try {
      const g = grades[submissionId] || { grade: '', feedback: '' }
      const normalized = normalizeScoreFormat(g.grade)
      if (normalized === null) { toast.error('Enter grade as 80 or 80/100'); return }
      const { error } = await supabase.from('homework_submissions').update({ grade: normalized || null, feedback: g.feedback || null, graded_by: profile!.id, graded_at: new Date().toISOString() }).eq('id', submissionId)
      if (error) throw error
      toast.success('Grade saved')
      refetch()
    } catch (e) {
      console.error('Save error:', e)
      toast.error('Failed to save grade')
    } finally {
      setSaving(null)
    }
  }

  const view = (path: string) => openFile(path).catch((e) => toast.error(e?.message || 'Unable to open file'))

  if (loading && !data) return <Screen><SkeletonList count={3} /></Screen>
  if (error && !data) return <Screen><ErrorState error={error} onRetry={refetch} /></Screen>
  if (!data?.homework) return <Screen><EmptyState title="Homework not found" /></Screen>
  const homework = data.homework

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View>
        <Text variant="title">{homework.title}</Text>
        <Text variant="caption" tone="muted">{data.submissions.length} submissions received</Text>
      </View>
      <Card style={{ gap: spacing.sm }}>
        {homework.description ? <Text variant="caption">{homework.description}</Text> : null}
        {homework.due_date ? <View style={styles.row}><Clock size={14} color={colors.mutedForeground} /><Text variant="caption" tone="muted">Due: {new Date(homework.due_date).toLocaleDateString()}</Text></View> : null}
        {homework.file_url ? <Button title="View Assignment File" variant="outline" size="sm" onPress={() => view(`/api/tutor/homework/${homework.id}/material`)} icon={<FileText size={14} color={colors.foreground} />} /> : null}
      </Card>

      {data.submissions.length === 0 ? <EmptyState title="No submissions yet" icon={<FileText size={26} color={colors.mutedForeground} />} /> : data.submissions.map((sub) => (
        <Card key={sub.id} style={{ gap: spacing.sm }}>
          <View style={styles.row}>
            <Avatar name={sub.student?.full_name} email={sub.student?.email} size={40} />
            <View style={{ flex: 1 }}>
              <Text variant="subheading" numberOfLines={1}>{sub.student?.full_name || 'Unknown'}</Text>
              <Text variant="small" tone="muted">{sub.student?.email}</Text>
              <Text variant="small" tone="muted">Submitted: {new Date(sub.submitted_at).toLocaleString()}</Text>
            </View>
          </View>
          {sub.file_url ? <Button title="Download Submission" variant="outline" size="sm" onPress={() => view(`/api/tutor/homework/submissions/${sub.id}/view`)} icon={<Download size={14} color={colors.foreground} />} /> : <Text variant="caption" tone="muted">No file submitted</Text>}
          <Input label="Grade" placeholder="80 or 80/100" value={grades[sub.id]?.grade || ''} onChangeText={(v) => setGrades((p) => ({ ...p, [sub.id]: { ...(p[sub.id] || { feedback: '' }), grade: v } }))} />
          <Input label="Feedback" placeholder="Optional feedback..." value={grades[sub.id]?.feedback || ''} onChangeText={(v) => setGrades((p) => ({ ...p, [sub.id]: { ...(p[sub.id] || { grade: '' }), feedback: v } }))} multiline />
          <Button title={saving === sub.id ? 'Saving...' : 'Save'} size="sm" onPress={() => saveGrade(sub.id)} loading={saving === sub.id} icon={<Save size={14} color={palette.white} />} />
          {sub.graded_at ? <Text variant="small" tone="muted">Graded on {new Date(sub.graded_at).toLocaleDateString()}</Text> : null}
        </Card>
      ))}
    </Screen>
  )
}

const styles = StyleSheet.create({ row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm } })
