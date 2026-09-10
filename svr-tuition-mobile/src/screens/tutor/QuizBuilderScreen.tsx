import React, { useEffect, useMemo, useRef, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import * as Clipboard from 'expo-clipboard'
import { ClipboardCheck, Copy, Download, Plus, Trash2 } from 'lucide-react-native'
import { Button, Card, CardHeader, IconButton, Input, Screen, Select, Text, useToast } from '../../components/ui'
import { storage } from '../../lib/storage'
import { shareTextFile } from '../../lib/share'
import type { TutorScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'

type QuizQuestion = { id: string; prompt: string; options: string[]; correctIndex: number; points: number }
type GradeResult = { score: number; maxScore: number; percentage: number }
type BulkResult = GradeResult & { student: string }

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
          </View>
        ))}
        <Button title="Copy Quiz JSON" variant="outline" onPress={handleCopyQuizJson} icon={<Copy size={16} color={colors.foreground} />} />
      </Card>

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
})
