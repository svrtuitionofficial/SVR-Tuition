import React, { useEffect, useMemo, useRef, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import * as Clipboard from 'expo-clipboard'
import { ClipboardCheck, Copy, Download, Plus, Send, Trash2 } from 'lucide-react-native'
import { Badge, Button, Card, CardHeader, IconButton, Input, Screen, Select, Sheet, Text, useToast } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { api } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { haptics } from '../../lib/haptics'
import { storage } from '../../lib/storage'
import { shareTextFile, toCsv } from '../../lib/share'
import { supabase } from '../../lib/supabase'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'

type QuizQuestion = { id: string; prompt: string; options: string[]; correctIndex: number; points: number; explanation?: string }
type GradeResult = { score: number; maxScore: number; percentage: number }
type BulkResult = GradeResult & { student: string }
type Published = { id: string; title: string; batch_id: string; max_score: number; created_at: string; duration_minutes: number }
type QuizSub = { quiz_id: string; student_id: string; score: number | null; submitted_at: string | null }
type PublishData = { ready: boolean; batches: { id: string; name: string; subject: string }[]; quizzes: Published[]; subs: QuizSub[]; names: Record<string, string> }

const errMsg = (e: unknown) => (e && typeof e === 'object' && 'message' in e ? String((e as { message: unknown }).message) : '')

const DRAFT_KEY = 'svr-quiz-builder-draft-v1'
const LETTERS = ['A', 'B', 'C', 'D', 'E', 'F']

const createDefaultQuestion = (index: number): QuizQuestion => ({ id: `${Date.now()}-${index}`, prompt: '', options: ['', '', '', ''], correctIndex: 0, points: 1 })
const normalizeAnswer = (v: string) => v.trim().toUpperCase()

export default function QuizBuilderScreen(_props: TutorScreenProps<'TutorQuizBuilder'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const [quizTitle, setQuizTitle] = useState('')
  const [quizDescription, setQuizDescription] = useState('')
  const [questions, setQuestions] = useState<QuizQuestion[]>([createDefaultQuestion(0)])
  const [singleAttempt, setSingleAttempt] = useState('')
  const [singleResult, setSingleResult] = useState<GradeResult | null>(null)
  const [bulkInput, setBulkInput] = useState('')
  const [bulkResults, setBulkResults] = useState<BulkResult[]>([])
  const hydrated = useRef(false)
  const { profile } = useAuth()
  const uid = profile!.id
  const [publishBatch, setPublishBatch] = useState('')
  const [duration, setDuration] = useState('15')
  const [publishing, setPublishing] = useState(false)
  const [resultsFor, setResultsFor] = useState<Published | null>(null)

  const pub = useAsyncData<PublishData>(async () => {
    const { data: links, error: lErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
    if (lErr) throw lErr
    const ids = (links || []).map((l) => l.batch_id)
    if (!ids.length) return { ready: true, batches: [], quizzes: [], subs: [], names: {} }
    const [{ data: batches }, { data: quizzes, error: qErr }] = await Promise.all([
      supabase.from('batches').select('id, name, subject').in('id', ids).eq('is_active', true).order('name'),
      supabase.from('quizzes').select('id, title, batch_id, max_score, created_at, duration_minutes').in('batch_id', ids).order('created_at', { ascending: false }).limit(30),
    ])
    // ponytail: quizzes table exists only after 20260912_quizzes_doubts.sql; until then the builder still works as an offline grader.
    if (qErr) return { ready: false, batches: batches || [], quizzes: [], subs: [], names: {} }
    const qIds = (quizzes || []).map((q) => q.id)
    const { data: subs } = qIds.length ? await supabase.from('quiz_submissions').select('quiz_id, student_id, score, submitted_at').in('quiz_id', qIds) : { data: [] as QuizSub[] }
    const sIds = [...new Set((subs || []).map((s) => s.student_id))]
    const { data: profs } = sIds.length ? await supabase.from('profiles').select('id, full_name, email').in('id', sIds) : { data: [] as { id: string; full_name: string | null; email: string }[] }
    return { ready: true, batches: batches || [], quizzes: (quizzes || []) as Published[], subs: (subs || []) as QuizSub[], names: Object.fromEntries((profs || []).map((p) => [p.id, p.full_name || p.email])) }
  }, { cacheKey: `tutor-quizzes:${uid}`, deps: [uid] })

  useEffect(() => { if (!publishBatch && pub.data?.batches[0]) setPublishBatch(pub.data.batches[0].id) }, [pub.data, publishBatch])
  const batchName = (id: string) => pub.data?.batches.find((b) => b.id === id)?.name || 'Batch'
  const resultRows = useMemo(() => (resultsFor ? (pub.data?.subs || []).filter((s) => s.quiz_id === resultsFor.id).sort((a, b) => (b.score ?? -1) - (a.score ?? -1)) : []), [resultsFor, pub.data])

  useEffect(() => {
    storage.getJSON<{ quizTitle?: string; quizDescription?: string; questions?: QuizQuestion[] } | null>(DRAFT_KEY, null).then((parsed) => {
      if (parsed && Array.isArray(parsed.questions)) {
        setQuizTitle(parsed.quizTitle || '')
        setQuizDescription(parsed.quizDescription || '')
        setQuestions(parsed.questions.length > 0 ? parsed.questions : [createDefaultQuestion(0)])
      }
      hydrated.current = true
    })
  }, [])

  useEffect(() => {
    if (!hydrated.current) return
    storage.setJSON(DRAFT_KEY, { quizTitle, quizDescription, questions, updatedAt: new Date().toISOString() })
  }, [quizTitle, quizDescription, questions])

  const maxScore = useMemo(() => questions.reduce((sum, q) => sum + (Number.isFinite(q.points) ? q.points : 0), 0), [questions])

  const removeQuestion = (id: string) => {
    if (questions.length === 1) { toast.error('Quiz must contain at least one question'); return }
    setQuestions((prev) => prev.filter((q) => q.id !== id))
  }
  const updateQuestion = (id: string, updater: (q: QuizQuestion) => QuizQuestion) => setQuestions((prev) => prev.map((q) => (q.id === id ? updater(q) : q)))

  const validateQuiz = (): boolean => {
    if (!quizTitle.trim()) { toast.error('Quiz title is required'); return false }
    for (let i = 0; i < questions.length; i++) {
      const q = questions[i]
      if (!q.prompt.trim()) { toast.error(`Question ${i + 1} is missing prompt`); return false }
      if (q.options.filter((o) => o.trim().length > 0).length < 2) { toast.error(`Question ${i + 1} must have at least 2 options`); return false }
      if (q.correctIndex >= q.options.length || !q.options[q.correctIndex].trim()) { toast.error(`Question ${i + 1} has an invalid correct option`); return false }
    }
    return true
  }

  const gradeAnswers = (answers: string[]): GradeResult => {
    let score = 0
    questions.forEach((q, i) => { if (LETTERS[q.correctIndex] === normalizeAnswer(answers[i] || '')) score += q.points })
    return { score, maxScore, percentage: maxScore > 0 ? Math.round((score / maxScore) * 100) : 0 }
  }

  const handleGradeSingleAttempt = () => {
    if (!validateQuiz()) return
    setSingleResult(gradeAnswers(singleAttempt.split(/[\s,;|]+/).map(normalizeAnswer).filter(Boolean)))
  }

  const handleBulkGrade = () => {
    if (!validateQuiz()) return
    const lines = bulkInput.split('\n').map((l) => l.trim()).filter(Boolean)
    if (lines.length === 0) { toast.error('Paste at least one student row'); return }
    const results: BulkResult[] = []
    for (const line of lines) {
      const parts = line.split(',').map((e) => e.trim())
      if (parts.length < 2) continue
      results.push({ student: parts[0] || 'Unknown', ...gradeAnswers(parts.slice(1)) })
    }
    setBulkResults(results)
    if (results.length === 0) toast.error('No valid rows found. Use format: Name,A,B,C,D')
  }

  const handleCopyQuizJson = async () => {
    if (!validateQuiz()) return
    const payload = {
      title: quizTitle, description: quizDescription, maxScore,
      questions: questions.map((q, i) => ({ number: i + 1, prompt: q.prompt, options: q.options, correctAnswer: LETTERS[q.correctIndex], points: q.points })),
      exportedAt: new Date().toISOString(),
    }
    await Clipboard.setStringAsync(JSON.stringify(payload, null, 2))
    toast.success('Quiz JSON copied to clipboard')
  }

  const publish = async () => {
    if (!validateQuiz()) return
    const batch = pub.data?.batches.find((b) => b.id === publishBatch)
    if (!batch) { toast.error('Select a batch to publish to'); return }
    const minutes = parseInt(duration, 10)
    if (!(minutes >= 1 && minutes <= 180)) { toast.error('Time limit must be 1 to 180 minutes'); return }
    const title = quizTitle.trim()
    if (!(await confirm(`Publish "${title}" (${questions.length} questions, ${minutes} min) to ${batch.name}? Students are notified and questions cannot be edited afterwards.`, { title: 'Publish quiz', confirmLabel: 'Publish' }))) return
    setPublishing(true)
    try {
      // Drop blank options and re-point correctIndex at the compacted list.
      const payload = questions.map((q) => {
        const kept = q.options.map((o, i) => ({ o: o.trim(), i })).filter((x) => x.o)
        return { prompt: q.prompt.trim(), options: kept.map((x) => x.o), correctIndex: kept.findIndex((x) => x.i === q.correctIndex), points: q.points, ...(q.explanation?.trim() ? { explanation: q.explanation.trim() } : {}) }
      })
      const { data: created, error } = await supabase.from('quizzes').insert({ batch_id: batch.id, title, description: quizDescription.trim() || null, questions: payload, duration_minutes: minutes, created_by: uid }).select('id').single()
      if (error) throw error
      api('/api/notifications/send', { body: { title: `New quiz: ${title}`, message: `${questions.length} questions · ${minutes} min · ${maxScore} marks. Attempt it in the SVR Tuition app.`, recipients: `batch:${batch.id}`, type: 'test', priority: 'high', relatedId: created.id, link: `/student/quizzes/${created.id}` } })
        .catch(() => toast.info('Quiz published, but the student notification could not be sent.'))
      haptics.successPattern()
      toast.success(`Published to ${batch.name}`)
      await pub.refetch()
    } catch (e) {
      toast.error(errMsg(e) || 'Failed to publish quiz')
    } finally {
      setPublishing(false)
    }
  }

  const removeQuiz = async (q: Published) => {
    if (!(await confirm(`Delete "${q.title}"? Students can no longer open it. Scores already saved to Marks are kept.`, { destructive: true, confirmLabel: 'Delete' }))) return
    const { error } = await supabase.from('quizzes').delete().eq('id', q.id)
    if (error) { toast.error(error.message); return }
    toast.success('Quiz deleted')
    await pub.refetch()
  }

  const shareResults = async () => {
    if (!resultsFor) return
    const csv = toCsv(['Student', 'Score', 'Max Score', 'Percentage', 'Status'], resultRows.map((s) => [pub.data?.names[s.student_id] || s.student_id, s.score ?? '', resultsFor.max_score, s.score !== null && resultsFor.max_score ? `${Math.round((s.score / resultsFor.max_score) * 100)}%` : '', s.submitted_at ? 'Submitted' : 'In progress']))
    await shareTextFile(csv, `${resultsFor.title}-results.csv`, 'text/csv')
  }

  const handleDownloadBulkCsv = async () => {
    if (bulkResults.length === 0) { toast.error('Grade bulk answers first'); return }
    const csv = 'Student,Score,Max Score,Percentage\n' + bulkResults.map((r) => `${r.student},${r.score},${r.maxScore},${r.percentage}%`).join('\n')
    await shareTextFile(csv, `${quizTitle || 'quiz'}-results.csv`, 'text/csv')
  }

  return (
    <Screen>
      <View style={[styles.hero, { backgroundColor: isDark ? colors.card : palette.indigo[50], borderColor: isDark ? colors.cardBorder : palette.indigo[100] }]}>
        <View style={[styles.pill, { backgroundColor: isDark ? colors.surface : palette.white, borderColor: colors.border }]}><ClipboardCheck size={12} color={colors.mutedForeground} /><Text variant="small" tone="muted">Quiz Studio</Text></View>
        <Text variant="title">Quiz Builder</Text>
        <Text variant="caption" tone="muted">Create objective quizzes and auto-grade answer keys instantly.</Text>
      </View>

      <Card style={{ gap: spacing.md }}>
        <CardHeader title="Quiz Details" />
        <Input placeholder="Quiz title (e.g., Algebra Weekly Test)" value={quizTitle} onChangeText={setQuizTitle} />
        <Input placeholder="Short description (optional)" value={quizDescription} onChangeText={setQuizDescription} />
        <Text variant="caption" tone="muted">Total marks: <Text variant="label">{maxScore}</Text> | Questions: <Text variant="label">{questions.length}</Text></Text>
      </Card>

      <Card style={{ gap: spacing.md }}>
        <CardHeader title="Questions" right={<Button title="Add Question" size="sm" variant="outline" onPress={() => setQuestions((p) => [...p, createDefaultQuestion(p.length + 1)])} icon={<Plus size={14} color={colors.foreground} />} />} />
        {questions.map((q, i) => (
          <View key={q.id} style={[styles.question, { borderColor: colors.border, backgroundColor: colors.surface }]}>
            <View style={styles.rowBetween}>
              <Text variant="subheading">Question {i + 1}</Text>
              <IconButton label="Remove question" onPress={() => removeQuestion(q.id)} size={40}><Trash2 size={18} color={colors.destructive} /></IconButton>
            </View>
            <Input placeholder="Question text" value={q.prompt} onChangeText={(v) => updateQuestion(q.id, (x) => ({ ...x, prompt: v }))} multiline />
            {q.options.map((opt, oi) => (
              <Input key={oi} left={<Text variant="label" tone="muted">{LETTERS[oi]}.</Text>} placeholder={`Option ${LETTERS[oi]}`} value={opt} onChangeText={(v) => updateQuestion(q.id, (x) => ({ ...x, options: x.options.map((o, idx) => (idx === oi ? v : o)) }))} />
            ))}
            <View style={styles.row}>
              <View style={{ flex: 1.4 }}>
                <Select label="Correct Option" value={String(q.correctIndex)} options={q.options.map((o, idx) => ({ value: String(idx), label: `${LETTERS[idx]}${o.trim() ? ` – ${o}` : ''}` }))} onChange={(v) => updateQuestion(q.id, (x) => ({ ...x, correctIndex: Number(v) }))} />
              </View>
              <View style={{ flex: 1 }}>
                <Input label="Points" keyboardType="number-pad" value={String(q.points)} onChangeText={(v) => updateQuestion(q.id, (x) => ({ ...x, points: Math.max(1, parseInt(v, 10) || 1) }))} />
              </View>
            </View>
            <Input placeholder="Explanation shown after submit (optional)" value={q.explanation || ''} onChangeText={(v) => updateQuestion(q.id, (x) => ({ ...x, explanation: v }))} multiline />
          </View>
        ))}
        <Button title="Copy Quiz JSON" variant="outline" onPress={handleCopyQuizJson} icon={<Copy size={16} color={colors.foreground} />} />
      </Card>

      <Card style={{ gap: spacing.md }}>
        <CardHeader title="Publish to Batch" subtitle="Students attempt it in the app with a countdown; scores auto-save to Marks." />
        {pub.data && !pub.data.ready ? <Text variant="small" style={{ color: palette.amber[600] }}>Online quizzes need the latest database update (20260912_quizzes_doubts.sql). Ask the admin to apply it.</Text> : null}
        <Select label="Batch" placeholder="Select a batch" value={publishBatch} options={(pub.data?.batches || []).map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}` }))} onChange={setPublishBatch} />
        <Input label="Time limit (minutes)" keyboardType="number-pad" value={duration} onChangeText={setDuration} />
        <Button title={publishing ? 'Publishing...' : 'Publish Quiz'} onPress={publish} loading={publishing} disabled={publishing || !pub.data?.ready || !pub.data?.batches.length} icon={<Send size={16} color={palette.white} />} />
      </Card>

      {pub.data?.quizzes.length ? (
        <Card style={{ gap: spacing.sm }}>
          <CardHeader title="Published Quizzes" subtitle="Tap a quiz to see scores" />
          {pub.data.quizzes.map((q) => {
            const done = pub.data!.subs.filter((s) => s.quiz_id === q.id && s.submitted_at)
            const avg = done.length && q.max_score ? Math.round((done.reduce((sum, s) => sum + (s.score || 0), 0) / done.length / q.max_score) * 100) : null
            return (
              <Pressable key={q.id} onPress={() => setResultsFor(q)} accessibilityRole="button" style={[styles.pubRow, { borderColor: colors.border, backgroundColor: colors.surface }]}>
                <View style={{ flex: 1 }}>
                  <Text variant="label" numberOfLines={1}>{q.title}</Text>
                  <Text variant="small" tone="muted" numberOfLines={1}>{batchName(q.batch_id)} · {new Date(q.created_at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })} · {q.duration_minutes} min</Text>
                </View>
                <Badge label={`${done.length} done${avg !== null ? ` · ${avg}%` : ''}`} tone={done.length ? 'success' : 'neutral'} />
                <IconButton label="Delete quiz" onPress={() => removeQuiz(q)} size={36}><Trash2 size={16} color={colors.destructive} /></IconButton>
              </Pressable>
            )
          })}
        </Card>
      ) : null}

      <Card style={{ gap: spacing.md }}>
        <CardHeader title="Single Attempt Auto-Grader" subtitle="Enter answers in order, separated by comma or space. Example: A,C,B,D" />
        <Input placeholder="A,C,B,D" value={singleAttempt} onChangeText={setSingleAttempt} autoCapitalize="characters" />
        <Button title="Grade Attempt" onPress={handleGradeSingleAttempt} />
        {singleResult ? <Text variant="subheading" tone="primary">Score: {singleResult.score} / {singleResult.maxScore} ({singleResult.percentage}%)</Text> : null}
      </Card>

      <Card style={{ gap: spacing.md }}>
        <CardHeader title="Bulk Auto-Grader" subtitle="One row per student: Name,A,B,C,D" />
        <Input placeholder={'Aarav,A,C,B,D\nNila,A,B,B,D\nRavi,C,C,B,D'} value={bulkInput} onChangeText={setBulkInput} multiline style={{ minHeight: 120 }} autoCapitalize="none" />
        <View style={styles.row}>
          <Button title="Grade All" onPress={handleBulkGrade} style={{ flex: 1 }} />
          <Button title="Download CSV" variant="outline" onPress={handleDownloadBulkCsv} icon={<Download size={16} color={colors.foreground} />} style={{ flex: 1 }} />
        </View>
        {bulkResults.length > 0 ? (
          <View style={[styles.table, { borderColor: colors.border }]}>
            <View style={[styles.tr, { backgroundColor: colors.muted }]}>
              <Text variant="small" style={{ flex: 2, fontWeight: '700' }}>Student</Text>
              <Text variant="small" style={{ flex: 1, fontWeight: '700' }}>Score</Text>
              <Text variant="small" style={{ flex: 1, fontWeight: '700' }}>Percentage</Text>
            </View>
            {bulkResults.map((r, i) => (
              <View key={`${r.student}-${i}`} style={[styles.tr, { borderTopColor: colors.border, borderTopWidth: 1 }]}>
                <Text variant="caption" style={{ flex: 2 }} numberOfLines={1}>{r.student}</Text>
                <Text variant="caption" style={{ flex: 1 }}>{r.score} / {r.maxScore}</Text>
                <Text variant="caption" style={{ flex: 1 }}>{r.percentage}%</Text>
              </View>
            ))}
          </View>
        ) : null}
      </Card>

      <Sheet visible={!!resultsFor} onClose={() => setResultsFor(null)} title={resultsFor?.title || 'Results'} subtitle={resultsFor ? `${batchName(resultsFor.batch_id)} · out of ${resultsFor.max_score}` : undefined}
        footer={<Button title="Share CSV" variant="outline" onPress={shareResults} disabled={resultRows.length === 0} icon={<Download size={16} color={colors.foreground} />} style={{ flex: 1 }} />}>
        {resultRows.length === 0 ? <Text variant="caption" tone="muted">No attempts yet.</Text> : resultRows.map((s) => (
          <View key={s.student_id} style={[styles.tr, { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
            <Text variant="label" style={{ flex: 1 }} numberOfLines={1}>{pub.data?.names[s.student_id] || 'Student'}</Text>
            {s.submitted_at ? <Text variant="subheading" style={{ color: resultsFor && s.score !== null && s.score / Math.max(1, resultsFor.max_score) >= 0.4 ? palette.green[600] : palette.red[600] }}>{s.score}/{resultsFor?.max_score}</Text> : <Badge label="In progress" tone="warning" />}
          </View>
        ))}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, borderWidth: 1, padding: spacing.xl, gap: spacing.sm },
  pill: { flexDirection: 'row', alignItems: 'center', gap: 6, alignSelf: 'flex-start', paddingHorizontal: 10, paddingVertical: 4, borderRadius: radius.full, borderWidth: 1 },
  row: { flexDirection: 'row', alignItems: 'flex-start', gap: spacing.sm },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  question: { borderWidth: 1, borderRadius: radius.lg, padding: spacing.md, gap: spacing.sm },
  table: { borderWidth: 1, borderRadius: radius.md, overflow: 'hidden' },
  tr: { flexDirection: 'row', alignItems: 'center', padding: spacing.sm, gap: spacing.sm },
  pubRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, borderWidth: 1, borderRadius: radius.lg, padding: spacing.sm },
})
