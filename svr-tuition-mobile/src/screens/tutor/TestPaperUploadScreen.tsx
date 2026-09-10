import React, { useMemo, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { CheckCircle2, FileText, FileUp, Send, UserPlus } from 'lucide-react-native'
import { Avatar, Button, Card, CardHeader, DateField, ErrorState, Input, KeyValue, Screen, Select, SkeletonList, Text, useToast } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import { pickDocument, uploadFile } from '../../lib/upload'
import type { PickedFile } from '../../lib/file-validation'
import { getTodayIST } from '../../lib/date-utils'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Profile } from '../../types/database'

type TestType = 'hometest' | 'tuition'
const STEPS = ['Select Student', 'Upload File', 'Review & Send']

export default function TestPaperUploadScreen({ navigation }: TutorScreenProps<'TutorTestPaperUpload'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const [step, setStep] = useState(1)
  const [searchQuery, setSearchQuery] = useState('')
  const [selectedStudent, setSelectedStudent] = useState('')
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const [testDate, setTestDate] = useState(getTodayIST())
  const [testType, setTestType] = useState<TestType>('hometest')
  const [file, setFile] = useState<PickedFile | null>(null)
  const [uploading, setUploading] = useState(false)

  const { data: students, loading, error, refetch, refreshing, refresh } = useAsyncData<Profile[]>(async () => {
    const { data, error } = await supabase.from('profiles').select('*').eq('role', 'student').order('full_name')
    if (error) { toast.error('Failed to load students'); throw error }
    return (data || []) as Profile[]
  }, { cacheKey: 'tutor-upload-students', deps: [] })

  const filtered = useMemo(() => {
    const q = searchQuery.toLowerCase()
    return (students || []).filter((s) => s.full_name?.toLowerCase().includes(q) || s.email?.toLowerCase().includes(q))
  }, [students, searchQuery])
  const student = students?.find((s) => s.id === selectedStudent)

  const handlePick = async () => {
    const picked = await pickDocument(['pdf', 'doc', 'docx', 'png', 'jpg', 'jpeg'])
    if (!picked) return
    setFile(picked)
    if (!title) setTitle(picked.name.replace(/\.[^.]+$/, ''))
  }

  const handleSend = async () => {
    if (!selectedStudent || !title) { toast.error('Please complete all steps'); return }
    setUploading(true)
    try {
      let fileUrl: string | null = null
      if (file) fileUrl = (await uploadFile(file, 'test_paper', 'individual')).url
      const { error: paperError } = await supabase.from('test_papers').insert({ student_id: selectedStudent, title, description: description || null, file_url: fileUrl as unknown as string, test_type: testType, test_date: testDate, uploaded_by: uid }).select().single()
      if (paperError) throw paperError
      const { error: notifError } = await supabase.from('notifications').insert({ user_id: selectedStudent, title: 'New Test Assigned', message: `Tutor has assigned a new test: ${title}`, type: 'test_paper', link: '/student/test-papers' })
      if (notifError) console.error('Notification error detail:', JSON.stringify(notifError, null, 2))
      toast.success('Test assigned and notification sent!')
      navigation.navigate('TutorTabs', { screen: 'TutorTestPapers' })
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Failed to send test paper')
    } finally {
      setUploading(false)
    }
  }

  const cyan = isDark ? palette.cyan[300] : palette.cyan[700]

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={[styles.hero, { backgroundColor: isDark ? colors.card : palette.cyan[50], borderColor: isDark ? colors.cardBorder : palette.cyan[100] }]}>
        <Text variant="title" style={{ textAlign: 'center' }}>Assign New Test</Text>
        <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>Follow the guided steps to send a question paper to a student.</Text>
      </View>

      <View style={styles.steps}>
        {STEPS.map((label, i) => {
          const n = i + 1
          const active = step >= n
          return (
            <View key={label} style={styles.step}>
              <View style={[styles.stepDot, { borderColor: active ? palette.cyan[600] : colors.border, backgroundColor: active ? (isDark ? 'rgba(6,182,212,0.2)' : palette.cyan[50]) : 'transparent' }]}>
                <Text variant="small" style={{ color: active ? cyan : colors.mutedForeground }}>{n}</Text>
              </View>
              <Text variant="small" style={{ color: active ? cyan : colors.mutedForeground, textAlign: 'center' }}>{label}</Text>
            </View>
          )
        })}
      </View>

      {loading && !students ? <SkeletonList count={4} /> : error && !students ? <ErrorState error={error} onRetry={refetch} /> : null}

      {students && step === 1 ? (
        <Card>
          <CardHeader title="Step 1: Choose Your Student" />
          <Input placeholder="Search by name or email..." value={searchQuery} onChangeText={setSearchQuery} left={<UserPlus size={18} color={colors.mutedForeground} />} />
          <View style={{ gap: spacing.sm, marginTop: spacing.md }}>
            {filtered.length === 0 ? <Text variant="caption" tone="muted" style={{ textAlign: 'center', paddingVertical: spacing.lg }}>No students found matching "{searchQuery}"</Text> : filtered.map((s) => {
              const sel = selectedStudent === s.id
              return (
                <Pressable key={s.id} onPress={() => { setSelectedStudent(s.id); setStep(2) }} accessibilityRole="button" style={[styles.student, { borderColor: sel ? palette.cyan[600] : 'transparent', backgroundColor: sel ? (isDark ? 'rgba(6,182,212,0.15)' : palette.cyan[50]) : colors.surface }]}>
                  <Avatar name={s.full_name} email={s.email} size={40} />
                  <View style={{ flex: 1 }}>
                    <Text variant="label">{s.full_name}</Text>
                    <Text variant="small" tone="muted">{s.email}</Text>
                  </View>
                  {sel ? <CheckCircle2 size={20} color={palette.cyan[600]} /> : null}
                </Pressable>
              )
            })}
          </View>
        </Card>
      ) : null}

      {step === 2 ? (
        <Card style={{ gap: spacing.md }}>
          <CardHeader title="Step 2: Upload Question Paper" />
          <View style={{ gap: 6 }}>
            <Text variant="label">Select File (PDF, Word, or Image) - Optional</Text>
            <Pressable onPress={handlePick} accessibilityRole="button" style={[styles.dropzone, { borderColor: colors.border, backgroundColor: colors.surface }]}>
              {file ? <FileText size={28} color={palette.cyan[600]} /> : <FileUp size={28} color={colors.mutedForeground} />}
              <Text variant="label" style={{ textAlign: 'center' }}>{file ? file.name : 'Click to upload'}</Text>
              <Text variant="small" tone="muted">PDF, DOC, DOCX, PNG, JPG (Max 5MB)</Text>
            </Pressable>
          </View>
          <Input label="Test Title" placeholder="e.g. Mathematics Chapter 1 Test" value={title} onChangeText={setTitle} required />
          <Input label="Description" placeholder="Optional instructions" value={description} onChangeText={setDescription} multiline />
          <DateField label="Test Date" value={testDate} onChange={setTestDate} />
          <Select label="Test Type" value={testType} options={[{ value: 'hometest', label: 'Home Test (student submits answer)' }, { value: 'tuition', label: 'Tuition Test (in-class, no submit)' }]} onChange={setTestType} />
          <Button title="Next Step" onPress={() => setStep(3)} disabled={!title} style={{ backgroundColor: palette.cyan[600] }} />
          <Button title="Back to Student Selection" variant="ghost" onPress={() => setStep(1)} />
        </Card>
      ) : null}

      {step === 3 ? (
        <Card>
          <CardHeader title="Step 3: Review & Send" />
          <KeyValue label="Student" value={student?.full_name || student?.email || '—'} />
          <KeyValue label="Test Title" value={title} />
          <KeyValue label="File" value={file?.name || 'No file attached'} valueTone={file ? 'default' : 'muted'} />
          <KeyValue label="Date" value={testDate} />
          <KeyValue label="Type" value={testType === 'tuition' ? 'Tuition Test' : 'Home Test'} />
          <View style={[styles.row, { marginTop: spacing.md }]}>
            <Button title="Back" variant="outline" onPress={() => setStep(2)} style={{ flex: 1 }} />
            <Button title={uploading ? 'Sending...' : 'Send Now'} onPress={handleSend} loading={uploading} icon={<Send size={16} color={palette.white} />} style={{ flex: 1, backgroundColor: palette.cyan[600] }} />
          </View>
          <Text variant="small" tone="muted" style={{ textAlign: 'center', marginTop: spacing.md }}>The student will receive an immediate notification about this test.</Text>
        </Card>
      ) : null}
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, borderWidth: 1, padding: spacing.xl, gap: spacing.xs },
  steps: { flexDirection: 'row', justifyContent: 'space-between', gap: spacing.sm },
  step: { flex: 1, alignItems: 'center', gap: 4 },
  stepDot: { width: 32, height: 32, borderRadius: 16, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
  student: { flexDirection: 'row', alignItems: 'center', gap: spacing.md, padding: spacing.md, borderRadius: radius.lg, borderWidth: 2, minHeight: 56 },
  dropzone: { borderWidth: 2, borderStyle: 'dashed', borderRadius: radius.lg, padding: spacing.xl, alignItems: 'center', gap: 6 },
  row: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
})
