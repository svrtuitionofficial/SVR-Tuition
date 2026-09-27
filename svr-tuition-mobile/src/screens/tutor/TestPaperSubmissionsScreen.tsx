import React, { useMemo, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { CheckCircle, Clock, Download, FileText, Search } from 'lucide-react-native'
import { Avatar, Badge, Button, Card, EmptyState, ErrorState, Input, Screen, SkeletonList, Text, useToast } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { openFile } from '../../lib/files'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Batch, Profile, TestPaper, TestSubmission } from '../../types/database'

type SubmissionWithStudent = TestSubmission & { student?: Profile }
type Data = { paper: (TestPaper & { batch?: Batch }) | null; submissions: SubmissionWithStudent[] }

export default function TestPaperSubmissionsScreen({ route, navigation }: TutorScreenProps<'TutorTestPaperSubmissions'>) {
  const { colors } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const testPaperId = route.params.id
  const [searchQuery, setSearchQuery] = useState('')
  const [grading, setGrading] = useState<string | null>(null)
  const [gradeInput, setGradeInput] = useState('')
  const [feedbackInput, setFeedbackInput] = useState('')
  const [saving, setSaving] = useState(false)

  const { data, loading, error, refetch, refreshing, refresh } = useAsyncData<Data>(async () => {
    const [{ data: paper }, { data: subs }] = await Promise.all([
      supabase.from('test_papers').select('*').eq('id', testPaperId).single(),
      supabase.from('test_submissions').select('*').eq('test_paper_id', testPaperId).order('submitted_at', { ascending: false }),
    ])
    let paperWithBatch: Data['paper'] = paper as TestPaper | null
    if (paper?.batch_id) {
      const { data: batch } = await supabase.from('batches').select('*').eq('id', paper.batch_id).single()
      paperWithBatch = { ...(paper as TestPaper), batch: (batch as Batch) || undefined }
    }
    let submissions: SubmissionWithStudent[] = []
    if (subs?.length) {
      const { data: profiles } = await supabase.from('profiles').select('*').in('id', [...new Set(subs.map((s) => s.student_id))])
      const map = new Map(((profiles || []) as Profile[]).map((p) => [p.id, p]))
      submissions = (subs as TestSubmission[]).map((s) => ({ ...s, student: map.get(s.student_id) }))
    }
    return { paper: paperWithBatch, submissions }
  }, { cacheKey: `tutor-test-submissions:${testPaperId}`, deps: [testPaperId] })

  const handleGrade = async (submissionId: string) => {
    if (!gradeInput.trim()) { toast.error('Please enter a grade'); return }
    setSaving(true)
    try {
      const { error } = await supabase.from('test_submissions').update({ grade: gradeInput, feedback: feedbackInput || null, graded_by: profile!.id, graded_at: new Date().toISOString() }).eq('id', submissionId)
      if (error) throw error
      toast.success('Submission graded successfully!')
      setGrading(null); setGradeInput(''); setFeedbackInput('')
      refetch()
    } catch (e) {
      console.error('Grade error:', e)
      toast.error('Failed to save grade')
    } finally {
      setSaving(false)
    }
  }

  const filtered = useMemo(() => {
    const q = searchQuery.toLowerCase()
    return (data?.submissions || []).filter((s) => s.student?.full_name?.toLowerCase().includes(q) || s.student?.email?.toLowerCase().includes(q))
  }, [data, searchQuery])
  const stats = useMemo(() => {
    const subs = data?.submissions || []
    return { total: subs.length, graded: subs.filter((s) => s.grade).length, pending: subs.filter((s) => !s.grade).length }
  }, [data])

  const view = (path: string) => openFile(path).catch((e) => toast.error(e?.message || 'Unable to open file'))

  if (loading && !data) return <Screen><SkeletonList count={3} /></Screen>
  if (error && !data) return <Screen><ErrorState error={error} onRetry={refetch} /></Screen>
  if (!data?.paper) return <Screen><EmptyState title="Test paper not found" action={() => navigation.goBack()} actionLabel="Go Back" /></Screen>
  const paper = data.paper

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View>
        <Text variant="title">{paper.title}</Text>
        <Text variant="caption" tone="muted">{[paper.batch?.name, new Date(paper.test_date).toLocaleDateString()].filter(Boolean).join(' • ')}</Text>
      </View>
      <View style={styles.statGrid}>
        <Card style={styles.stat}><Text variant="title">{stats.total}</Text><Text variant="small" tone="muted">Total Submissions</Text></Card>
        <Card style={styles.stat}><Text variant="title" style={{ color: palette.green[600] }}>{stats.graded}</Text><Text variant="small" tone="muted">Graded</Text></Card>
        <Card style={styles.stat}><Text variant="title" style={{ color: palette.amber[500] }}>{stats.pending}</Text><Text variant="small" tone="muted">Pending Review</Text></Card>
      </View>
      <Button title="View Paper" variant="outline" onPress={() => view(`/api/test-papers/${paper.id}/view`)} icon={<FileText size={16} color={colors.foreground} />} />
      <Input placeholder="Search students..." value={searchQuery} onChangeText={setSearchQuery} left={<Search size={18} color={colors.mutedForeground} />} />

      {filtered.length === 0 ? <EmptyState title={data.submissions.length === 0 ? 'No submissions yet' : 'No matching submissions found'} /> : filtered.map((sub) => {
        const isGrading = grading === sub.id
        return (
          <Card key={sub.id}>
            <View style={styles.row}>
              <Avatar name={sub.student?.full_name} email={sub.student?.email} size={40} />
              <View style={{ flex: 1 }}>
                <Text variant="subheading" numberOfLines={1}>{sub.student?.full_name || 'Unknown Student'}</Text>
                <Text variant="small" tone="muted">{sub.student?.email}</Text>
              </View>
              {sub.grade ? <Badge label={sub.grade} tone="success" icon={<CheckCircle size={12} color={palette.emerald[600]} />} /> : <Badge label="Pending" tone="warning" icon={<Clock size={12} color={palette.amber[600]} />} />}
            </View>
            <View style={[styles.row, { marginTop: spacing.sm, flexWrap: 'wrap' }]}>
              <View style={[styles.chip, { backgroundColor: colors.muted }]}><FileText size={12} color={colors.mutedForeground} /><Text variant="small" numberOfLines={1} style={{ flexShrink: 1 }}>{sub.file_name}</Text></View>
              <Text variant="small" tone="muted">{new Date(sub.submitted_at).toLocaleString('en-US', { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' })}</Text>
            </View>
            <View style={[styles.row, { marginTop: spacing.md }]}>
              <Button title="View" size="sm" variant="outline" onPress={() => view(`/api/test-submissions/${sub.id}/view`)} icon={<Download size={14} color={colors.foreground} />} style={{ flex: 1 }} />
              {!isGrading ? <Button title={sub.grade ? 'Edit' : 'Grade'} size="sm" onPress={() => { setGrading(sub.id); setGradeInput(sub.grade || ''); setFeedbackInput(sub.feedback || '') }} style={{ flex: 1 }} /> : null}
            </View>
            {isGrading ? (
              <View style={[styles.form, { borderColor: colors.border, backgroundColor: colors.surface }]}>
                <Input label="Grade" placeholder="e.g., A+, 95%, Pass" value={gradeInput} onChangeText={setGradeInput} />
                <Input label="Feedback (optional)" placeholder="Add feedback..." value={feedbackInput} onChangeText={setFeedbackInput} multiline />
                <View style={styles.row}>
                  <Button title="Save" size="sm" onPress={() => handleGrade(sub.id)} loading={saving} style={{ flex: 1 }} />
                  <Button title="Cancel" size="sm" variant="outline" onPress={() => setGrading(null)} style={{ flex: 1 }} />
                </View>
              </View>
            ) : sub.feedback ? <Text variant="caption" tone="muted" style={{ marginTop: spacing.sm }}><Text variant="label">Feedback:</Text> {sub.feedback}</Text> : null}
          </Card>
        )
      })}
    </Screen>
  )
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  statGrid: { flexDirection: 'row', gap: spacing.sm },
  stat: { flex: 1, alignItems: 'center', padding: spacing.md },
  chip: { flexDirection: 'row', alignItems: 'center', gap: 4, paddingHorizontal: 8, paddingVertical: 4, borderRadius: radius.sm, maxWidth: '70%' },
  form: { marginTop: spacing.md, padding: spacing.md, borderWidth: 1, borderRadius: radius.lg, gap: spacing.md },
})
