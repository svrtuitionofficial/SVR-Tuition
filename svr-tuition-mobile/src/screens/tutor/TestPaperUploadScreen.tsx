import React, { useMemo, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { CheckCircle2, FileText, FileUp, Send, UserPlus, Users } from 'lucide-react-native'
import { Avatar, Button, Card, CardHeader, DateField, ErrorState, Input, KeyValue, Screen, Segmented, Select, SkeletonList, Text, useToast } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { api } from '../../lib/api'
import { supabase } from '../../lib/supabase'
import { pickDocument, uploadFile } from '../../lib/upload'
import type { PickedFile } from '../../lib/file-validation'
import { getTodayIST } from '../../lib/date-utils'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'
import type { Profile } from '../../types/database'

type TestType = 'hometest' | 'tuition'
type Target = 'student' | 'batch'
type BatchLite = { id: string; name: string; subject: string }
type Data = { students: Profile[]; batches: BatchLite[] }
const STEPS = ['Choose Target', 'Upload File', 'Review & Send']

export default function TestPaperUploadScreen({ navigation }: TutorScreenProps<'TutorTestPaperUpload'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const [step, setStep] = useState(1)
  const [searchQuery, setSearchQuery] = useState('')
  const [target, setTarget] = useState<Target>('student')
  const [selectedStudent, setSelectedStudent] = useState('')
  const [selectedBatch, setSelectedBatch] = useState('')
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const [testDate, setTestDate] = useState(getTodayIST())
  const [testType, setTestType] = useState<TestType>('hometest')
  const [file, setFile] = useState<PickedFile | null>(null)
  const [uploading, setUploading] = useState(false)

  const { data, loading, error, refetch, refreshing, refresh } = useAsyncData<Data>(async () => {
    const [{ data: students, error: sErr }, { data: links, error: lErr }] = await Promise.all([
      supabase.from('profiles').select('*').eq('role', 'student').order('full_name'),
      supabase.from('batch_tutors').select('batches:batch_id(id, name, subject, is_active)').eq('tutor_id', uid),
    ])
    if (sErr) { toast.error('Failed to load students'); throw sErr }
    if (lErr) throw lErr
    const batches = ((links || []) as unknown as { batches: (BatchLite & { is_active: boolean }) | null }[]).map((l) => l.batches).filter((b): b is BatchLite & { is_active: boolean } => !!b && b.is_active)
    return { students: (students || []) as Profile[], batches }
  }, { cacheKey: `tutor-upload-targets:${uid}`, deps: [uid] })
  const students = data?.students

  const filtered = useMemo(() => {
    const q = searchQuery.toLowerCase()
    return (students || []).filter((s) => s.full_name?.toLowerCase().includes(q) || s.email?.toLowerCase().includes(q))
  }, [students, searchQuery])
  const student = students?.find((s) => s.id === selectedStudent)
  const batch = data?.batches.find((b) => b.id === selectedBatch)

  const handlePick = async () => {
    const picked = await pickDocument(['pdf', 'doc', 'docx', 'png', 'jpg', 'jpeg'])
    if (!picked) return
    setFile(picked)
    if (!title) setTitle(picked.name.replace(/\.[^.]+$/, ''))
  }

  const handleSend = async () => {
    const targetId = target === 'batch' ? selectedBatch : selectedStudent
    if (!targetId || !title) { toast.error('Please complete all steps'); return }
    setUploading(true)
    try {
      let fileUrl: string | null = null
      if (file) fileUrl = (await uploadFile(file, 'test_paper', target === 'batch' ? 'batch' : 'individual', target === 'batch' ? { batchId: selectedBatch } : {})).url
      const { error: paperError } = await supabase.from('test_papers').insert({ student_id: target === 'batch' ? null : selectedStudent, batch_id: target === 'batch' ? selectedBatch : null, title, description: description || null, file_url: fileUrl as unknown as string, test_type: testType, test_date: testDate, uploaded_by: uid }).select().single()
      if (paperError) throw paperError
      // Backend route inserts in-app notifications AND sends push to every recipient.
      const notified = await api('/api/notifications/send', { method: 'POST', body: { title: 'New Test Assigned', message: `Tutor has assigned a new test: ${title}`, recipients: `${target}:${targetId}`, type: 'test' } }).then(() => true).catch(() => false)
      if (!notified) toast.info('Test assigned, but the notification could not be sent.')
      else toast.success(target === 'batch' ? 'Test assigned to the whole batch!' : 'Test assigned and notification sent!')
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
        <Text variant="caption" tone="muted" style={{ textAlign: 'center' }}>Send a question paper to one student or a whole batch.</Text>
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

      {loading && !data ? <SkeletonList count={4} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : null}

      {data && step === 1 ? (
        <Card>
          <CardHeader title="Step 1: Choose Target" />
          <Segmented<Target> value={target} onChange={setTarget} options={[{ value: 'student', label: 'One Student' }, { value: 'batch', label: 'Whole Batch', count: data.batches.length }]} />
          {target === 'batch' ? (
            <View style={{ gap: spacing.sm, marginTop: spacing.md }}>
              {data.batches.length === 0 ? <Text variant="caption" tone="muted" style={{ textAlign: 'center', paddingVertical: spacing.lg }}>No active batches assigned to you.</Text> : data.batches.map((b) => {
                const sel = selectedBatch === b.id
                return (
                  <Pressable key={b.id} onPress={() => { setSelectedBatch(b.id); setStep(2) }} accessibilityRole="button" style={[styles.student, { borderColor: sel ? palette.cyan[600] : 'transparent', backgroundColor: sel ? (isDark ? 'rgba(6,182,212,0.15)' : palette.cyan[50]) : colors.surface }]}>
                    <Users size={22} color={palette.cyan[600]} />
                    <View style={{ flex: 1 }}>
                      <Text variant="label">{b.name}</Text>
                      <Text variant="small" tone="muted">{b.subject}</Text>
                    </View>
                    {sel ? <CheckCircle2 size={20} color={palette.cyan[600]} /> : null}
                  </Pressable>
                )
              })}
            </View>
          ) : null}
          {target === 'student' ? <Input placeholder="Search by name or email..." value={searchQuery} onChangeText={setSearchQuery} left={<UserPlus size={18} color={colors.mutedForeground} />} containerStyle={{ marginTop: spacing.md }} /> : null}
          {target === 'student' ? <View style={{ gap: spacing.sm, marginTop: spacing.md }}>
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
          </View> : null}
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
          <DateField label="Test Date" value={testDate} onChange={setTestDate} minimumDate={new Date()} />
          <Select label="Test Type" value={testType} options={[{ value: 'hometest', label: 'Home Test (student submits answer)' }, { value: 'tuition', label: 'Tuition Test (in-class, no submit)' }]} onChange={setTestType} />
          <Button title="Next Step" onPress={() => setStep(3)} disabled={!title} style={{ backgroundColor: palette.cyan[600] }} />
          <Button title="Back to Target Selection" variant="ghost" onPress={() => setStep(1)} />
        </Card>
      ) : null}

      {step === 3 ? (
        <Card>
          <CardHeader title="Step 3: Review & Send" />
          <KeyValue label={target === 'batch' ? 'Batch' : 'Student'} value={target === 'batch' ? `${batch?.name || '—'} (all students)` : student?.full_name || student?.email || '—'} />
          <KeyValue label="Test Title" value={title} />
          <KeyValue label="File" value={file?.name || 'No file attached'} valueTone={file ? 'default' : 'muted'} />
          <KeyValue label="Date" value={testDate} />
          <KeyValue label="Type" value={testType === 'tuition' ? 'Tuition Test' : 'Home Test'} />
          <View style={[styles.row, { marginTop: spacing.md }]}>
            <Button title="Back" variant="outline" onPress={() => setStep(2)} style={{ flex: 1 }} />
            <Button title={uploading ? 'Sending...' : 'Send Now'} onPress={handleSend} loading={uploading} icon={<Send size={16} color={palette.white} />} style={{ flex: 1, backgroundColor: palette.cyan[600] }} />
          </View>
          <Text variant="small" tone="muted" style={{ textAlign: 'center', marginTop: spacing.md }}>{target === 'batch' ? 'Every student in the batch' : 'The student'} will receive an immediate notification about this test.</Text>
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
