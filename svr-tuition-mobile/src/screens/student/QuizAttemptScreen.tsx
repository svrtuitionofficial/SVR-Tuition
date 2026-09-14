import React, { useCallback, useEffect, useRef, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { CheckCircle2, ChevronLeft, ChevronRight, Flag, Send, Timer, TimerOff, Trophy, XCircle } from 'lucide-react-native'
import { Button, Card, ErrorState, LoadingState, Screen, Text, useToast } from '../../components/ui'
import { supabase } from '../../lib/supabase'
import { storage } from '../../lib/storage'
import { confirm } from '../../lib/confirm'
import { haptics } from '../../lib/haptics'
import type { StudentScreenProps } from '../../navigation/types'
import { palette, radius, spacing, useTheme } from '../../theme'

type Question = { prompt: string; options: string[]; points?: number; correctIndex?: number; explanation?: string }
type Answer = number | null
type OpenQuiz = {
  id: string; title: string; description: string | null; duration_minutes: number; max_score: number
  started_at: string; submitted_at: string | null; score: number | null; answers: Answer[] | null; server_now: string; questions: Question[]; timed_out?: boolean
}

const LETTERS = 'ABCDEF'
const draftKey = (id: string) => `svr-quiz-attempt:${id}`
const mmss = (ms: number) => { const s = Math.max(0, Math.ceil(ms / 1000)); return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}` }
const errMsg = (e: unknown) => (e && typeof e === 'object' && 'message' in e ? String((e as { message: unknown }).message) : '')

export default function QuizAttemptScreen({ route, navigation }: StudentScreenProps<'StudentQuizAttempt'>) {
  const { id } = route.params
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const [quiz, setQuiz] = useState<OpenQuiz | null>(null)
  const [error, setError] = useState<unknown>(null)
  const [answers, setAnswers] = useState<Answer[]>([])
  const [flagged, setFlagged] = useState<number[]>([])
  const [index, setIndex] = useState(0)
  const [remaining, setRemaining] = useState<number | null>(null)
  const [submitting, setSubmitting] = useState(false)
  const skew = useRef(0) // server clock minus device clock, so a wrong phone clock can't extend the timer
  const submittingRef = useRef(false)
  const autoFired = useRef(false)

  const load = useCallback(async () => {
    setError(null)
    const { data, error: e } = await supabase.rpc('student_quiz_open', { p_quiz_id: id })
    if (e) { setError(e); return }
    const q = data as unknown as OpenQuiz
    skew.current = new Date(q.server_now).getTime() - Date.now()
    navigation.setOptions({ title: q.title })
    if (q.submitted_at) { setAnswers(q.answers || []); setQuiz(q); return }
    const draft = await storage.getJSON<{ answers: Answer[]; flagged: number[] } | null>(draftKey(id), null)
    setAnswers(draft?.answers?.length === q.questions.length ? draft.answers : q.questions.map(() => null))
    setFlagged(draft?.flagged || [])
    setQuiz(q)
  }, [id, navigation])
  useEffect(() => { load() }, [load])

  const attempting = !!quiz && !quiz.submitted_at

  // Answers survive app kills; the server-side started_at keeps the clock honest.
  useEffect(() => { if (attempting) storage.setJSON(draftKey(id), { answers, flagged }) }, [attempting, answers, flagged, id])

  // Mirror answers to the server (debounced) so the tutor's "time ended" auto-submit grades what was picked so far.
  const dirty = useRef(false)
  useEffect(() => {
    if (!attempting) return
    if (!dirty.current) { dirty.current = true; return } // skip the initial hydrate
    const t = setTimeout(() => { supabase.rpc('student_quiz_save', { p_quiz_id: id, p_answers: answers }).then(() => {}, () => {}) }, 1500)
    return () => clearTimeout(t)
  }, [attempting, answers, id])

  useEffect(() => {
    if (!attempting || !quiz) return
    const deadline = new Date(quiz.started_at).getTime() + quiz.duration_minutes * 60000
    const tick = () => setRemaining(deadline - (Date.now() + skew.current))
    tick()
    const timer = setInterval(tick, 1000)
    return () => clearInterval(timer)
  }, [attempting, quiz])

  const submit = useCallback(async (auto: boolean) => {
    if (!quiz || submittingRef.current) return
    submittingRef.current = true
    setSubmitting(true)
    try {
      const { data, error: e } = await supabase.rpc('student_quiz_submit', { p_quiz_id: quiz.id, p_answers: answers })
      if (e) throw e
      const q = data as unknown as OpenQuiz
      setAnswers(q.answers || answers)
      setQuiz(q)
      await storage.remove(draftKey(quiz.id))
      haptics.successPattern()
      if (auto) toast.info("Time's up! Your answers were submitted.")
    } catch (e) {
      submittingRef.current = false
      toast.error(errMsg(e) || 'Could not submit. Check your connection and tap Submit again.')
    } finally {
      setSubmitting(false)
    }
  }, [quiz, answers, toast])

  useEffect(() => {
    if (attempting && remaining !== null && remaining <= 0 && !autoFired.current) { autoFired.current = true; submit(true) }
  }, [attempting, remaining, submit])

  useEffect(() => navigation.addListener('beforeRemove', (e) => {
    if (!attempting || submittingRef.current) return
    e.preventDefault()
    confirm('The timer keeps running and your answers stay saved on this phone.', { title: 'Leave quiz?', confirmLabel: 'Leave', destructive: true })
      .then((ok) => { if (ok) navigation.dispatch(e.data.action) })
  }), [navigation, attempting])

  const choose = (qi: number, oi: number) => { haptics.selection(); setAnswers((prev) => prev.map((a, i) => (i === qi ? oi : a))) }
  const toggleFlag = (qi: number) => setFlagged((prev) => (prev.includes(qi) ? prev.filter((x) => x !== qi) : [...prev, qi]))

  const onSubmit = async () => {
    const unanswered = answers.filter((a) => a === null).length
    const ok = await confirm(unanswered ? `${unanswered} question${unanswered === 1 ? '' : 's'} unanswered. Submit anyway?` : 'You cannot change answers after submitting.', { title: 'Submit quiz?', confirmLabel: 'Submit' })
    if (ok) submit(false)
  }

  if (error) return <Screen><ErrorState error={error} onRetry={load} title="Could not open this quiz" /></Screen>
  if (!quiz) return <Screen><LoadingState label="Opening quiz…" /></Screen>

  // ---------------- Result ----------------
  if (quiz.submitted_at) {
    const pct = quiz.max_score ? Math.round(((quiz.score ?? 0) / quiz.max_score) * 100) : 0
    const tone = pct >= 75 ? palette.emerald[600] : pct >= 40 ? palette.amber[600] : palette.rose[600]
    const correct = quiz.questions.filter((q, i) => answers[i] === q.correctIndex).length
    return (
      <Screen>
        {quiz.timed_out ? (
          <View style={[styles.timerBar, { backgroundColor: isDark ? 'rgba(244,63,94,0.18)' : palette.rose[50], borderColor: palette.rose[400] }]}>
            <TimerOff size={18} color={palette.rose[600]} />
            <Text variant="caption" style={{ flex: 1, color: palette.rose[600], fontWeight: '600' }}>Time ended — the answers you had picked were submitted automatically.</Text>
          </View>
        ) : null}
        <Card style={{ alignItems: 'center', gap: 6 }}>
          <Trophy size={36} color={tone} />
          <Text variant="heading" style={{ textAlign: 'center' }}>{quiz.title}</Text>
          <Text variant="display" style={{ color: tone }}>{quiz.score ?? 0}/{quiz.max_score}</Text>
          <Text variant="caption" tone="muted" style={{ fontWeight: '600' }}>{correct} of {quiz.questions.length} correct · {pct}% Score</Text>
        </Card>
        {quiz.questions.map((q, qi) => {
          const chosen = answers[qi] ?? null
          const right = chosen === q.correctIndex
          return (
            <Card key={qi} style={{ gap: spacing.sm }}>
              <View style={styles.rowBetween}>
                <Text variant="label" tone="muted">Q{qi + 1} · {q.points ?? 1} pt{(q.points ?? 1) === 1 ? '' : 's'}</Text>
                {right ? <CheckCircle2 size={18} color={palette.emerald[600]} /> : <XCircle size={18} color={palette.rose[600]} />}
              </View>
              <Text variant="subheading">{q.prompt}</Text>
              {q.options.map((opt, oi) => {
                const isCorrect = oi === q.correctIndex
                const isWrongPick = oi === chosen && !isCorrect
                const bg = isCorrect ? (isDark ? 'rgba(16,185,129,0.18)' : palette.emerald[50]) : isWrongPick ? (isDark ? 'rgba(244,63,94,0.18)' : palette.rose[50]) : 'transparent'
                const border = isCorrect ? palette.emerald[500] : isWrongPick ? palette.rose[500] : colors.border
                return (
                  <View key={oi} style={[styles.option, { backgroundColor: bg, borderColor: border }]}>
                    <Text variant="label" style={{ width: 20 }}>{LETTERS[oi]}.</Text>
                    <Text variant="body" style={{ flex: 1 }}>{opt}</Text>
                    {oi === chosen ? <Text variant="small" tone="muted">Your answer</Text> : null}
                  </View>
                )
              })}
              {chosen === null ? <Text variant="small" style={{ color: palette.amber[600] }}>Not answered</Text> : null}
              {q.explanation ? <View style={[styles.explain, { backgroundColor: colors.surface }]}><Text variant="small" tone="muted">{q.explanation}</Text></View> : null}
            </Card>
          )
        })}
        <Button title="Back to quizzes" variant="outline" onPress={() => navigation.goBack()} />
      </Screen>
    )
  }

  // ---------------- Attempt ----------------
  const q = quiz.questions[index]
  const low = remaining !== null && remaining < 60000
  const answeredCount = answers.filter((a) => a !== null).length
  const last = index === quiz.questions.length - 1
  return (
    <Screen>
      <View style={[styles.timerBar, { backgroundColor: low ? (isDark ? 'rgba(244,63,94,0.18)' : palette.rose[50]) : colors.card, borderColor: low ? palette.rose[400] : colors.cardBorder }]}>
        <Timer size={18} color={low ? palette.rose[600] : colors.foreground} />
        <Text variant="heading" style={{ color: low ? palette.rose[600] : colors.foreground, fontVariant: ['tabular-nums'] }}>{remaining === null ? '--:--' : mmss(remaining)}</Text>
        <Text variant="small" tone="muted" style={{ marginLeft: 'auto' }}>{answeredCount}/{quiz.questions.length} answered</Text>
      </View>

      <View style={styles.grid}>
        {quiz.questions.map((_, i) => {
          const current = i === index
          const answered = answers[i] !== null
          const isFlagged = flagged.includes(i)
          return (
            <Pressable key={i} onPress={() => setIndex(i)} accessibilityRole="button" accessibilityLabel={`Question ${i + 1}${answered ? ', answered' : ''}${isFlagged ? ', flagged' : ''}`}
              style={[styles.cell, { borderColor: current ? palette.violet[600] : isFlagged ? palette.amber[500] : colors.border, backgroundColor: answered ? (isDark ? 'rgba(139,92,246,0.25)' : palette.violet[100]) : colors.surface, borderWidth: current ? 2 : 1 }]}>
              <Text variant="small" style={{ fontWeight: '700' }}>{i + 1}</Text>
            </Pressable>
          )
        })}
      </View>

      <Card style={{ gap: spacing.sm }}>
        <View style={styles.rowBetween}>
          <Text variant="label" tone="muted">Question {index + 1} of {quiz.questions.length} · {q.points ?? 1} pt{(q.points ?? 1) === 1 ? '' : 's'}</Text>
          <Pressable onPress={() => toggleFlag(index)} hitSlop={8} accessibilityRole="button" accessibilityLabel={flagged.includes(index) ? 'Unflag question' : 'Flag for review'} style={styles.meta}>
            <Flag size={16} color={flagged.includes(index) ? palette.amber[600] : colors.mutedForeground} fill={flagged.includes(index) ? palette.amber[500] : 'transparent'} />
            <Text variant="small" tone="muted">{flagged.includes(index) ? 'Flagged' : 'Review later'}</Text>
          </Pressable>
        </View>
        <Text variant="subheading">{q.prompt}</Text>
        {q.options.map((opt, oi) => {
          const selected = answers[index] === oi
          return (
            <Pressable key={oi} onPress={() => choose(index, oi)} accessibilityRole="radio" accessibilityState={{ selected }}
              style={[styles.option, { borderColor: selected ? palette.violet[600] : colors.border, backgroundColor: selected ? (isDark ? 'rgba(139,92,246,0.2)' : palette.violet[50]) : 'transparent' }]}>
              <View style={[styles.radio, { borderColor: selected ? palette.violet[600] : colors.inputBorder, backgroundColor: selected ? palette.violet[600] : 'transparent' }]}>
                <Text variant="small" style={{ color: selected ? palette.white : colors.foreground, fontWeight: '700' }}>{LETTERS[oi]}</Text>
              </View>
              <Text variant="body" style={{ flex: 1 }}>{opt}</Text>
            </Pressable>
          )
        })}
        {answers[index] !== null ? <Button title="Clear answer" size="sm" variant="ghost" onPress={() => setAnswers((prev) => prev.map((a, i) => (i === index ? null : a)))} style={{ alignSelf: 'flex-start' }} /> : null}
      </Card>

      <View style={styles.nav}>
        <Button title="Prev" variant="outline" onPress={() => setIndex((i) => Math.max(0, i - 1))} disabled={index === 0} icon={<ChevronLeft size={16} color={colors.foreground} />} style={{ flex: 1 }} />
        {last ? (
          <Button title={submitting ? 'Submitting…' : 'Submit'} onPress={onSubmit} loading={submitting} disabled={submitting} icon={<Send size={16} color={palette.white} />} style={{ flex: 1, backgroundColor: palette.violet[600] }} />
        ) : (
          <Button title="Next" onPress={() => setIndex((i) => Math.min(quiz.questions.length - 1, i + 1))} iconRight={<ChevronRight size={16} color={palette.white} />} style={{ flex: 1 }} />
        )}
      </View>
      {!last ? <Button title={submitting ? 'Submitting…' : 'Submit now'} variant="outline" onPress={onSubmit} loading={submitting} disabled={submitting} /> : null}
    </Screen>
  )
}

const styles = StyleSheet.create({
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 6 },
  timerBar: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.md, borderRadius: radius.lg, borderWidth: 1 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  cell: { width: 38, height: 38, borderRadius: radius.sm, alignItems: 'center', justifyContent: 'center' },
  option: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.md, borderRadius: radius.md, borderWidth: 1, minHeight: 48 },
  radio: { width: 28, height: 28, borderRadius: 14, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
  explain: { padding: spacing.sm, borderRadius: radius.md },
  nav: { flexDirection: 'row', gap: spacing.sm },
})
