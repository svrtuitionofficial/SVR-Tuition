import React, { useEffect, useMemo, useRef, useState } from 'react'
import { Pressable, StyleSheet, View } from 'react-native'
import { AlertTriangle, BellRing, CheckCircle2, Clock, Download, ListChecks, Plus, Send, Timer, Trash2, Users, Wand2, X } from 'lucide-react-native'
import { Badge, Button, Card, CardHeader, EmptyState, IconButton, Input, Screen, Segmented, Select, Sheet, SkeletonList, Text, useToast } from '../../components/ui'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { api } from '../../lib/api'
import { confirm } from '../../lib/confirm'
import { haptics } from '../../lib/haptics'
import { parseQuizText, type ParsedQuestion } from '../../lib/quiz-parse'
import { storage } from '../../lib/storage'
import { shareTextFile, toCsv } from '../../lib/share'
import { supabase } from '../../lib/supabase'
import type { TutorScreenProps } from '../../navigation/types'
import type { TutorQuizOverviewRow } from '../../types/database'
import { palette, radius, spacing, useTheme } from '../../theme'

type Q = ParsedQuestion & { id: string }
type Batch = { id: string; name: string; subject: string }
type Published = { id: string; title: string; batch_id: string; max_score: number; created_at: string; duration_minutes: number; student_ids: string[] | null }
type Data = { ready: boolean; warning?: string; batches: Batch[]; quizzes: Published[]; rows: TutorQuizOverviewRow[] }
type Tab = 'create' | 'tests'
type Target = 'batch' | 'students'
type Status = 'done' | 'timed_out' | 'expired' | 'in_progress' | 'pending'

const errMsg = (e: unknown) => (e && typeof e === 'object' && 'message' in e ? String((e as { message: unknown }).message) : '')
const DRAFT_KEY = 'svr-quiz-builder-draft-v2'
const LETTERS = ['A', 'B', 'C', 'D', 'E', 'F']
const newId = () => `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`
const blankQ = (): Q => ({ id: newId(), prompt: '', options: ['', '', '', ''], correctIndex: -1, points: 1 })
const fmtDate = (s: string) => new Date(s).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })
const fmtTime = (s: string) => new Date(s).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' })

const statusOf = (r: TutorQuizOverviewRow, q: Published, now: number): Status =>
  r.submitted_at ? (r.timed_out ? 'timed_out' : 'done') : r.started_at ? (new Date(r.started_at).getTime() + q.duration_minutes * 60000 < now ? 'expired' : 'in_progress') : 'pending'

const PLACEHOLDER = `Paste questions in any format, e.g.

1. The SI unit of force is:
A) Joule  B) Newton  C) Watt  D) Pascal
Ans: B

Newton's First Law is the law of
a. Momentum
b. Inertia *
c. Gravitation`

export default function QuizBuilderScreen(_props: TutorScreenProps<'TutorQuizBuilder'>) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const { profile } = useAuth()
  const uid = profile!.id
  const [tab, setTab] = useState<Tab>('create')

  // ---------- Create ----------
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const [duration, setDuration] = useState('15')
  const [rawText, setRawText] = useState('')
  const [questions, setQuestions] = useState<Q[]>([])
  const [showPaste, setShowPaste] = useState(true)
  const hydrated = useRef(false)

  useEffect(() => {
    storage.getJSON<{ title?: string; description?: string; duration?: string; rawText?: string; questions?: Q[] } | null>(DRAFT_KEY, null).then((d) => {
      if (d) {
        setTitle(d.title || ''); setDescription(d.description || ''); setDuration(d.duration || '15'); setRawText(d.rawText || '')
        if (Array.isArray(d.questions) && d.questions.length) { setQuestions(d.questions); setShowPaste(false) }
      }
      hydrated.current = true
    })
  }, [])
  useEffect(() => { if (hydrated.current) storage.setJSON(DRAFT_KEY, { title, description, duration, rawText, questions }) }, [title, description, duration, rawText, questions])

  const maxScore = useMemo(() => questions.reduce((s, q) => s + (q.points || 1), 0), [questions])
  const missingAnswer = useMemo(() => questions.filter((q) => q.correctIndex < 0 || !q.options[q.correctIndex]?.trim()).length, [questions])
  const update = (id: string, fn: (q: Q) => Q) => setQuestions((prev) => prev.map((q) => (q.id === id ? fn(q) : q)))

  const autoFormat = () => {
    const { questions: parsed, skipped } = parseQuizText(rawText)
    if (!parsed.length) { toast.error('No questions found. Each question needs at least 2 options (A) B) …).'); return }
    setQuestions((prev) => [...prev, ...parsed.map((p) => ({ ...p, id: newId() }))])
    setRawText('')
    setShowPaste(false)
    haptics.successPattern()
    const needKey = parsed.filter((p) => p.correctIndex < 0).length
    toast.success(`${parsed.length} question${parsed.length === 1 ? '' : 's'} formatted${skipped ? ` · ${skipped} line block skipped` : ''}${needKey ? ` · mark ${needKey} correct answer${needKey === 1 ? '' : 's'}` : ''}`)
  }

  const validate = (): boolean => {
    if (!title.trim()) { toast.error('Enter a test title'); return false }
    if (!questions.length) { toast.error('Add at least one question'); return false }
    const minutes = parseInt(duration, 10)
    if (!(minutes >= 1 && minutes <= 180)) { toast.error('Time limit must be 1 to 180 minutes'); return false }
    for (let i = 0; i < questions.length; i++) {
      const q = questions[i]
      if (!q.prompt.trim()) { toast.error(`Q${i + 1}: question text is empty`); return false }
      if (q.options.filter((o) => o.trim()).length < 2) { toast.error(`Q${i + 1}: needs at least 2 options`); return false }
      if (q.correctIndex < 0 || !q.options[q.correctIndex]?.trim()) { toast.error(`Q${i + 1}: tap a letter to mark the correct answer`); return false }
    }
    return true
  }

  // ---------- Assign ----------
  const [assignOpen, setAssignOpen] = useState(false)
  const [target, setTarget] = useState<Target>('batch')
  const [assignBatch, setAssignBatch] = useState('')
  const [selected, setSelected] = useState<string[]>([])
  const [creating, setCreating] = useState(false)

  const data = useAsyncData<Data>(async () => {
    const { data: links, error: lErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', uid)
    if (lErr) throw lErr
    const ids = (links || []).map((l) => l.batch_id)
    if (!ids.length) return { ready: true, batches: [], quizzes: [], rows: [] }
    const [{ data: batches }, { data: quizzes, error: qErr }] = await Promise.all([
      supabase.from('batches').select('id, name, subject').in('id', ids).eq('is_active', true).order('name'),
      supabase.from('quizzes').select('id, title, batch_id, max_score, created_at, duration_minutes, student_ids').in('batch_id', ids).order('created_at', { ascending: false }).limit(40),
    ])
    if (qErr) return { ready: false, warning: 'Online tests need the database update 20260914_quiz_assign_timer.sql. Ask the admin to apply it.', batches: batches || [], quizzes: [], rows: [] }
    const qIds = (quizzes || []).map((q) => q.id)
    const { data: rows, error: rErr } = qIds.length ? await supabase.rpc('tutor_quiz_overview', { p_quiz_ids: qIds }) : { data: [], error: null }
    return { ready: true, warning: rErr ? 'Attempt tracking needs the database update 20260914_quiz_assign_timer.sql.' : undefined, batches: batches || [], quizzes: (quizzes || []) as Published[], rows: rows || [] }
  }, { cacheKey: `tutor-quizzes-v2:${uid}`, deps: [uid] })

  useEffect(() => { if (!assignBatch && data.data?.batches[0]) setAssignBatch(data.data.batches[0].id) }, [data.data, assignBatch])
  useEffect(() => { setSelected([]) }, [assignBatch])

  const roster = useAsyncData<{ id: string; name: string }[]>(async () => {
    const { data: enr, error } = await supabase.from('enrollments').select('student_id').eq('batch_id', assignBatch).eq('is_active', true)
    if (error) throw error
    const ids = (enr || []).map((e) => e.student_id)
    if (!ids.length) return []
    const { data: profs } = await supabase.from('profiles').select('id, full_name, email').in('id', ids).order('full_name')
    return (profs || []).map((p) => ({ id: p.id, name: p.full_name || p.email }))
  }, { cacheKey: `quiz-roster:${assignBatch}`, deps: [assignBatch], enabled: !!assignBatch, refetchOnFocus: false })

  const batchName = (id: string) => data.data?.batches.find((b) => b.id === id)?.name || 'Batch'

  const createTest = async () => {
    const batch = data.data?.batches.find((b) => b.id === assignBatch)
    if (!batch) { toast.error('Select a batch'); return }
    const ids = target === 'students' ? selected : null
    if (ids && !ids.length) { toast.error('Pick at least one student'); return }
    const minutes = parseInt(duration, 10)
    const who = ids ? `${ids.length} student${ids.length === 1 ? '' : 's'} in ${batch.name}` : `everyone in ${batch.name}`
    if (!(await confirm(`Assign "${title.trim()}" (${questions.length} questions · ${minutes} min · ${maxScore} marks) to ${who}? They are notified now and the timer starts when each student opens it.`, { title: 'Create test', confirmLabel: 'Assign & notify' }))) return
    setCreating(true)
    try {
      const payload = questions.map((q) => {
        const kept = q.options.map((o, i) => ({ o: o.trim(), i })).filter((x) => x.o)
        return { prompt: q.prompt.trim(), options: kept.map((x) => x.o), correctIndex: kept.findIndex((x) => x.i === q.correctIndex), points: q.points || 1, ...(q.explanation?.trim() ? { explanation: q.explanation.trim() } : {}) }
      })
      const { data: created, error } = await supabase.from('quizzes').insert({ batch_id: batch.id, title: title.trim(), description: description.trim() || null, questions: payload, duration_minutes: minutes, created_by: uid, student_ids: ids }).select('id').single()
      if (error) throw error
      const body = { title: `New test: ${title.trim()}`, message: `${questions.length} questions · ${minutes} min · ${maxScore} marks. Timer starts when you open it.`, type: 'test', priority: 'high', relatedId: created.id, link: `/student/quizzes/${created.id}` }
      const sends = ids ? ids.map((id) => api('/api/notifications/send', { body: { ...body, recipients: `student:${id}` } })) : [api('/api/notifications/send', { body: { ...body, recipients: `batch:${batch.id}` } })]
      const results = await Promise.allSettled(sends)
      if (results.some((r) => r.status === 'rejected')) toast.info('Test created, but some students could not be notified.')
      haptics.successPattern()
      toast.success(`Assigned to ${who}`)
      setTitle(''); setDescription(''); setRawText(''); setQuestions([]); setShowPaste(true); setSelected([]); setTarget('batch')
      await storage.remove(DRAFT_KEY)
      setAssignOpen(false)
      setTab('tests')
      await data.refetch()
    } catch (e) {
      toast.error(errMsg(e) || 'Could not create the test')
    } finally {
      setCreating(false)
    }
  }

  // ---------- Tests ----------
  const [detail, setDetail] = useState<Published | null>(null)
  const [now, setNow] = useState(Date.now())
  useEffect(() => { if (!detail) return; const t = setInterval(() => setNow(Date.now()), 1000); return () => clearInterval(t) }, [detail])
  useEffect(() => { if (data.data) setNow(Date.now()) }, [data.data])

  const rowsFor = (q: Published) => (data.data?.rows || []).filter((r) => r.quiz_id === q.id)
  const summary = (q: Published) => {
    const rows = rowsFor(q)
    const st = rows.map((r) => statusOf(r, q, now))
    const done = rows.filter((r) => r.submitted_at)
    const avg = done.length && q.max_score ? Math.round((done.reduce((s, r) => s + (r.score || 0), 0) / done.length / q.max_score) * 100) : null
    return { total: rows.length, done: done.length, timedOut: st.filter((s) => s === 'timed_out' || s === 'expired').length, inProgress: st.filter((s) => s === 'in_progress').length, pending: st.filter((s) => s === 'pending').length, avg }
  }
  const detailRows = useMemo(() => (detail ? rowsFor(detail).map((r) => ({ ...r, status: statusOf(r, detail, now) })) : []), [detail, data.data, now]) // eslint-disable-line react-hooks/exhaustive-deps

  const removeQuiz = async (q: Published) => {
    if (!(await confirm(`Delete "${q.title}"? Students can no longer open it. Scores already saved to Marks are kept.`, { destructive: true, confirmLabel: 'Delete' }))) return
    const { error } = await supabase.from('quizzes').delete().eq('id', q.id)
    if (error) { toast.error(error.message); return }
    setDetail(null)
    toast.success('Test deleted')
    await data.refetch()
  }

  const remindPending = async () => {
    if (!detail) return
    const pending = detailRows.filter((r) => r.status === 'pending')
    if (!pending.length) return
    const results = await Promise.allSettled(pending.map((r) => api('/api/notifications/send', { body: { title: `Reminder: ${detail.title}`, message: `You have not attempted "${detail.title}" yet · ${detail.duration_minutes} min · ${detail.max_score} marks.`, recipients: `student:${r.student_id}`, type: 'test', priority: 'high', relatedId: detail.id, link: `/student/quizzes/${detail.id}` } })))
    const ok = results.filter((r) => r.status === 'fulfilled').length
    if (ok) toast.success(`Reminded ${ok} student${ok === 1 ? '' : 's'}`); else toast.error('Could not send reminders')
  }

  const shareResults = async () => {
    if (!detail) return
    const label: Record<Status, string> = { done: 'Submitted', timed_out: 'Time ended', expired: 'Time ended', in_progress: 'In progress', pending: 'Not attempted' }
    const csv = toCsv(['Student', 'Score', 'Max Score', 'Percentage', 'Status'], detailRows.map((r) => [r.student_name, r.score ?? '', detail.max_score, r.score !== null && detail.max_score ? `${Math.round((r.score / detail.max_score) * 100)}%` : '', label[r.status]]))
    await shareTextFile(csv, `${detail.title}-results.csv`, 'text/csv')
  }

  const statusBadge = (s: Status, r: TutorQuizOverviewRow) => {
    if (s === 'done' || s === 'timed_out') return null
    if (s === 'expired') return <Badge label="Time ended" tone="destructive" />
    if (s === 'in_progress') { const left = Math.max(0, Math.ceil((new Date(r.started_at!).getTime() + (detail?.duration_minutes || 0) * 60000 - now) / 60000)); return <Badge label={`${left} min left`} tone="warning" /> }
    return <Badge label="Not attempted" tone="neutral" />
  }

  const sectionTitle = (label: string, n: number, color: string) => (
    <View style={[styles.rowBetween, { marginTop: spacing.sm }]}>
      <Text variant="small" style={{ fontWeight: '800', letterSpacing: 1, color }}>{label.toUpperCase()}</Text>
      <Badge label={String(n)} tone="neutral" />
    </View>
  )

  const renderRow = (r: TutorQuizOverviewRow & { status: Status }) => {
    const pct = r.score !== null && detail?.max_score ? Math.round((r.score / detail.max_score) * 100) : null
    return (
      <View key={r.student_id} style={[styles.tr, { borderColor: colors.border }]}>
        <View style={{ flex: 1, gap: 2 }}>
          <Text variant="label" numberOfLines={1}>{r.student_name}</Text>
          {r.submitted_at ? <Text variant="small" tone="muted">{r.timed_out ? 'Time ended · auto-submitted ' : 'Submitted '}{fmtTime(r.submitted_at)}</Text> : r.started_at ? <Text variant="small" tone="muted">Started {fmtTime(r.started_at)}</Text> : null}
        </View>
        {r.submitted_at ? (
          <View style={{ alignItems: 'flex-end', gap: 2 }}>
            <Text variant="subheading" style={{ color: (pct ?? 0) >= 40 ? palette.emerald[600] : palette.rose[600] }}>{r.score}/{detail?.max_score}</Text>
            {r.timed_out ? <Badge label="Time ended" tone="destructive" /> : <Text variant="small" tone="muted">{pct}%</Text>}
          </View>
        ) : statusBadge(r.status, r)}
      </View>
    )
  }

  // ---------- UI ----------
  return (
    <Screen refreshing={data.refreshing} onRefresh={data.refresh}>
      <View style={[styles.hero, { backgroundColor: isDark ? colors.card : palette.violet[50], borderColor: isDark ? colors.cardBorder : palette.violet[100] }]}>
        <View style={styles.rowBetween}>
          <View style={{ flex: 1, gap: 4 }}>
            <Text variant="title">Quiz Builder</Text>
            <Text variant="caption" tone="muted">Paste questions, auto-format, assign with a timer. Scores land instantly.</Text>
          </View>
          <View style={[styles.heroIcon, { backgroundColor: isDark ? 'rgba(139,92,246,0.2)' : palette.white }]}><ListChecks size={22} color={palette.violet[600]} /></View>
        </View>
      </View>

      <Segmented<Tab> value={tab} onChange={setTab} options={[{ value: 'create', label: 'Create' }, { value: 'tests', label: 'My Tests', count: data.data?.quizzes.length }]} />

      {tab === 'create' ? (
        <>
          <Card style={{ gap: spacing.md }}>
            <CardHeader title="Test details" />
            <Input placeholder="Title (e.g. Laws of Motion – Unit 1)" value={title} onChangeText={setTitle} />
            <View style={styles.row}>
              <Input placeholder="Instructions (optional)" value={description} onChangeText={setDescription} containerStyle={{ flex: 2 }} />
              <Input placeholder="15" keyboardType="number-pad" value={duration} onChangeText={setDuration} left={<Timer size={16} color={colors.mutedForeground} />} right={<Text variant="small" tone="muted">min</Text>} containerStyle={{ flex: 1 }} />
            </View>
          </Card>

          <Card style={{ gap: spacing.md }}>
            <CardHeader title="Questions" subtitle={questions.length ? `${questions.length} question${questions.length === 1 ? '' : 's'} · ${maxScore} marks` : 'Paste any MCQ text — numbering and options are aligned for you.'}
              right={questions.length ? <Button title="Paste" size="sm" variant={showPaste ? 'secondary' : 'outline'} onPress={() => setShowPaste((v) => !v)} icon={<Wand2 size={14} color={colors.foreground} />} /> : undefined} />

            {showPaste || !questions.length ? (
              <View style={{ gap: spacing.sm }}>
                <Input placeholder={PLACEHOLDER} value={rawText} onChangeText={setRawText} multiline style={{ minHeight: 180, textAlignVertical: 'top' }} autoCapitalize="none" autoCorrect={false} />
                <Button title="Auto-format questions" onPress={autoFormat} disabled={!rawText.trim()} icon={<Wand2 size={16} color={palette.white} />} style={{ backgroundColor: palette.violet[600] }} />
              </View>
            ) : null}

            {missingAnswer ? (
              <View style={[styles.note, { backgroundColor: isDark ? 'rgba(245,158,11,0.15)' : palette.amber[50], borderColor: palette.amber[300] }]}>
                <AlertTriangle size={16} color={palette.amber[600]} />
                <Text variant="small" style={{ flex: 1, color: isDark ? palette.amber[300] : palette.amber[700] }}>{missingAnswer} question{missingAnswer === 1 ? '' : 's'} need a correct answer. Tap the option letter to mark it.</Text>
              </View>
            ) : null}

            {questions.map((q, i) => (
              <View key={q.id} style={[styles.question, { borderColor: q.correctIndex < 0 ? palette.amber[400] : colors.border, backgroundColor: colors.surface }]}>
                <View style={styles.rowBetween}>
                  <Text variant="label" style={{ color: palette.violet[600] }}>Q{i + 1}</Text>
                  <View style={[styles.row, { alignItems: 'center' }]}>
                    <Input keyboardType="number-pad" value={String(q.points)} onChangeText={(v) => update(q.id, (x) => ({ ...x, points: Math.max(1, parseInt(v, 10) || 1) }))} right={<Text variant="small" tone="muted">pts</Text>} containerStyle={{ width: 88 }} />
                    <IconButton label="Remove question" onPress={() => setQuestions((p) => p.filter((x) => x.id !== q.id))} size={40}><Trash2 size={18} color={colors.destructive} /></IconButton>
                  </View>
                </View>
                <Input placeholder="Question text" value={q.prompt} onChangeText={(v) => update(q.id, (x) => ({ ...x, prompt: v }))} multiline />
                {q.options.map((opt, oi) => {
                  const correct = q.correctIndex === oi
                  return (
                    <View key={oi} style={styles.optRow}>
                      <Pressable onPress={() => { haptics.selection(); update(q.id, (x) => ({ ...x, correctIndex: oi })) }} accessibilityRole="radio" accessibilityState={{ selected: correct }} accessibilityLabel={`Mark option ${LETTERS[oi]} correct`}
                        style={[styles.letter, { backgroundColor: correct ? palette.emerald[600] : colors.card, borderColor: correct ? palette.emerald[600] : colors.inputBorder }]}>
                        {correct ? <CheckCircle2 size={16} color={palette.white} /> : <Text variant="label">{LETTERS[oi]}</Text>}
                      </Pressable>
                      <Input placeholder={`Option ${LETTERS[oi]}`} value={opt} onChangeText={(v) => update(q.id, (x) => ({ ...x, options: x.options.map((o, k) => (k === oi ? v : o)) }))} containerStyle={{ flex: 1 }} />
                      {q.options.length > 2 ? <IconButton label={`Remove option ${LETTERS[oi]}`} size={36} onPress={() => update(q.id, (x) => ({ ...x, options: x.options.filter((_, k) => k !== oi), correctIndex: x.correctIndex === oi ? -1 : x.correctIndex > oi ? x.correctIndex - 1 : x.correctIndex }))}><X size={16} color={colors.mutedForeground} /></IconButton> : null}
                    </View>
                  )
                })}
                <View style={styles.rowBetween}>
                  <Text variant="small" tone="muted">{q.correctIndex >= 0 ? `Correct: ${LETTERS[q.correctIndex]}` : 'Tap a letter to mark the correct answer'}</Text>
                  {q.options.length < 6 ? <Button title="Add option" size="sm" variant="ghost" onPress={() => update(q.id, (x) => ({ ...x, options: [...x.options, ''] }))} icon={<Plus size={14} color={colors.foreground} />} /> : null}
                </View>
                <Input placeholder="Explanation shown after submit (optional)" value={q.explanation || ''} onChangeText={(v) => update(q.id, (x) => ({ ...x, explanation: v }))} />
              </View>
            ))}

            <Button title="Add question manually" variant="outline" onPress={() => { setQuestions((p) => [...p, blankQ()]); setShowPaste(false) }} icon={<Plus size={16} color={colors.foreground} />} />
          </Card>

          <Button title="Create Test" size="lg" onPress={() => { if (validate()) setAssignOpen(true) }} disabled={!questions.length || !data.data?.ready || !data.data?.batches.length} icon={<Send size={18} color={palette.white} />} style={{ backgroundColor: palette.violet[600] }} />
          {data.data?.warning ? <Text variant="small" style={{ color: palette.amber[600], textAlign: 'center' }}>{data.data.warning}</Text> : null}
          {data.data && !data.data.batches.length ? <Text variant="small" tone="muted" style={{ textAlign: 'center' }}>You are not linked to any active batch yet.</Text> : null}
        </>
      ) : (
        <>
          {data.data?.warning ? <Text variant="small" style={{ color: palette.amber[600] }}>{data.data.warning}</Text> : null}
          {data.loading && !data.data ? <SkeletonList count={3} /> : !data.data?.quizzes.length ? (
            <EmptyState title="No tests yet" description="Create a test and assign it to a batch or selected students." icon={<ListChecks size={26} color={colors.mutedForeground} />} />
          ) : data.data.quizzes.map((q) => {
            const s = summary(q)
            return (
              <Pressable key={q.id} onPress={() => setDetail(q)} accessibilityRole="button" style={[styles.quizCard, { borderColor: colors.cardBorder, backgroundColor: colors.card }]}>
                <View style={styles.rowBetween}>
                  <View style={{ flex: 1, gap: 3 }}>
                    <Text variant="subheading" numberOfLines={1}>{q.title}</Text>
                    <Text variant="small" tone="muted" numberOfLines={1}>{batchName(q.batch_id)} · {q.student_ids ? `${q.student_ids.length} student${q.student_ids.length === 1 ? '' : 's'}` : 'Whole batch'} · {fmtDate(q.created_at)} · {q.duration_minutes} min · {q.max_score} marks</Text>
                  </View>
                  <View style={{ alignItems: 'flex-end' }}>
                    <Text variant="heading" style={{ color: palette.violet[600] }}>{s.done}<Text variant="caption" tone="muted">/{s.total}</Text></Text>
                    <Text variant="small" tone="muted">attempted</Text>
                  </View>
                </View>
                <View style={styles.chips}>
                  {s.avg !== null ? <Badge label={`Avg ${s.avg}%`} tone={s.avg >= 40 ? 'success' : 'destructive'} /> : null}
                  {s.inProgress ? <Badge label={`${s.inProgress} writing`} tone="warning" icon={<Clock size={11} color={palette.amber[600]} />} /> : null}
                  {s.timedOut ? <Badge label={`${s.timedOut} time ended`} tone="destructive" /> : null}
                  {s.pending ? <Badge label={`${s.pending} yet to attempt`} tone="neutral" icon={<Users size={11} color={colors.mutedForeground} />} /> : <Badge label="Everyone done" tone="success" />}
                </View>
              </Pressable>
            )
          })}
        </>
      )}

      {/* Assign sheet */}
      <Sheet visible={assignOpen} onClose={() => (creating ? null : setAssignOpen(false))} title="Assign test" subtitle={`${title.trim() || 'Untitled'} · ${questions.length} Qs · ${duration} min`}
        footer={<Button title={creating ? 'Creating…' : 'Assign & Notify'} onPress={createTest} loading={creating} disabled={creating} icon={<Send size={16} color={palette.white} />} style={{ flex: 1, backgroundColor: palette.violet[600] }} />}>
        <View style={{ gap: spacing.md }}>
          <Select label="Batch" value={assignBatch} options={(data.data?.batches || []).map((b) => ({ value: b.id, label: `${b.name} · ${b.subject}` }))} onChange={setAssignBatch} />
          <Segmented<Target> value={target} onChange={setTarget} options={[{ value: 'batch', label: 'Whole batch' }, { value: 'students', label: 'Selected students', count: selected.length || undefined }]} />
          {target === 'students' ? (
            roster.loading && !roster.data ? <SkeletonList count={3} /> : !roster.data?.length ? <Text variant="caption" tone="muted">No active students in this batch.</Text> : (
              <View style={{ gap: spacing.xs }}>
                <Button title={selected.length === roster.data.length ? 'Clear all' : 'Select all'} size="sm" variant="ghost" onPress={() => setSelected(selected.length === roster.data!.length ? [] : roster.data!.map((s) => s.id))} style={{ alignSelf: 'flex-end' }} />
                {roster.data.map((s) => {
                  const on = selected.includes(s.id)
                  return (
                    <Pressable key={s.id} onPress={() => { haptics.selection(); setSelected((p) => (on ? p.filter((x) => x !== s.id) : [...p, s.id])) }} accessibilityRole="checkbox" accessibilityState={{ checked: on }}
                      style={[styles.studentRow, { borderColor: on ? palette.violet[500] : colors.border, backgroundColor: on ? (isDark ? 'rgba(139,92,246,0.18)' : palette.violet[50]) : colors.surface }]}>
                      <View style={[styles.check, { borderColor: on ? palette.violet[600] : colors.inputBorder, backgroundColor: on ? palette.violet[600] : 'transparent' }]}>{on ? <CheckCircle2 size={14} color={palette.white} /> : null}</View>
                      <Text variant="body" style={{ flex: 1 }} numberOfLines={1}>{s.name}</Text>
                    </Pressable>
                  )
                })}
              </View>
            )
          ) : <Text variant="caption" tone="muted">Every active student in {batchName(assignBatch)} gets this test and a notification.</Text>}
        </View>
      </Sheet>

      {/* Detail sheet */}
      <Sheet visible={!!detail} onClose={() => setDetail(null)} title={detail?.title || 'Results'} subtitle={detail ? `${batchName(detail.batch_id)} · ${detail.duration_minutes} min · out of ${detail.max_score}` : undefined}
        footer={detail ? (
          <>
            <Button title="CSV" variant="outline" onPress={shareResults} disabled={!detailRows.length} icon={<Download size={16} color={colors.foreground} />} style={{ flex: 1 }} />
            <Button title="Remind" variant="outline" onPress={remindPending} disabled={!detailRows.some((r) => r.status === 'pending')} icon={<BellRing size={16} color={colors.foreground} />} style={{ flex: 1 }} />
            <Button title="Delete" variant="destructive" onPress={() => removeQuiz(detail)} icon={<Trash2 size={16} color={palette.white} />} style={{ flex: 1 }} />
          </>
        ) : undefined}>
        {detail ? (() => {
          const s = summary(detail)
          const done = detailRows.filter((r) => r.status === 'done' || r.status === 'timed_out')
          const live = detailRows.filter((r) => r.status === 'in_progress' || r.status === 'expired')
          const pending = detailRows.filter((r) => r.status === 'pending')
          return (
            <View style={{ gap: spacing.xs }}>
              <View style={styles.statRow}>
                {[{ v: `${s.done}/${s.total}`, l: 'Attempted' }, { v: s.avg === null ? '—' : `${s.avg}%`, l: 'Average' }, { v: String(s.timedOut), l: 'Time ended' }, { v: String(s.pending), l: 'Pending' }].map((t) => (
                  <View key={t.l} style={[styles.stat, { backgroundColor: colors.surface, borderColor: colors.border }]}><Text variant="heading">{t.v}</Text><Text variant="small" tone="muted">{t.l}</Text></View>
                ))}
              </View>
              {!detailRows.length ? <Text variant="caption" tone="muted">No students assigned.</Text> : null}
              {done.length ? sectionTitle('Submitted', done.length, palette.emerald[600]) : null}
              {done.map(renderRow)}
              {live.length ? sectionTitle('Writing now', live.length, palette.amber[600]) : null}
              {live.map(renderRow)}
              {pending.length ? sectionTitle('Yet to attempt', pending.length, colors.mutedForeground) : null}
              {pending.map(renderRow)}
            </View>
          )
        })() : null}
      </Sheet>
    </Screen>
  )
}

const styles = StyleSheet.create({
  hero: { borderRadius: radius.xxl, borderWidth: 1, padding: spacing.lg, gap: spacing.sm },
  heroIcon: { width: 44, height: 44, borderRadius: radius.lg, alignItems: 'center', justifyContent: 'center' },
  row: { flexDirection: 'row', alignItems: 'flex-start', gap: spacing.sm },
  rowBetween: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: spacing.sm },
  note: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderRadius: radius.md, borderWidth: 1 },
  question: { borderWidth: 1, borderRadius: radius.lg, padding: spacing.md, gap: spacing.sm },
  optRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm },
  letter: { width: 40, height: 40, borderRadius: 20, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
  quizCard: { borderWidth: 1, borderRadius: radius.xl, padding: spacing.md, gap: spacing.sm },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  tr: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, paddingVertical: spacing.sm, borderBottomWidth: StyleSheet.hairlineWidth },
  statRow: { flexDirection: 'row', gap: spacing.xs, marginBottom: spacing.sm },
  stat: { flex: 1, alignItems: 'center', padding: spacing.sm, borderRadius: radius.md, borderWidth: 1 },
  studentRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, padding: spacing.sm, borderRadius: radius.md, borderWidth: 1, minHeight: 48 },
  check: { width: 22, height: 22, borderRadius: 6, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
})
