'use client'

import { useCallback, useEffect, useRef, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import type { Paper } from '@/lib/ai/paper'
import { readMockAnswers } from '@/lib/mock-answers'
import { parseBankQuestion } from '@/lib/quiz-bank'
import { batches, dateTime, Field, fieldClass, formClass, Panel, Picker, read, ResourceStatus, roster, rowClass, Status, useAction, useResource, userId, Workspace } from './shared'

type Question = { prompt: string; options: string[]; correctIndex?: number; explanation?: string; points?: number; chapter_id?: string }
type Test = { id: string; batch_id: string; batch_name: string; title: string; description: string | null; duration_minutes: number; question_count: number; opens_at: string | null; closes_at: string | null; started_at?: string; submitted_at?: string; score?: number; max_score: number; assigned?: number; submitted?: number }
type Attempt = { title: string; deadline_at: string; server_now: string; started_at: string; submitted_at: string | null; answers: unknown; questions: Question[]; order: number[] }
type Result = { title: string; student_name: string; score: number; max_score: number; correct: number; wrong: number; unattempted: number; key_visible: boolean; answers: unknown; order: number[]; questions: Question[]; scores: number[] }
type Section = { title: string; count: number }
type Edit = Test & { questions: Question[]; sections: Section[] | null; negative_marking: number; shuffle: boolean; locked: boolean; student_ids: string[] | null }

const db = createClient
const toIst = (value?: string | null) => value ? new Date(new Date(value).getTime() + 19800000).toISOString().slice(0, 16) : ''
const fromIst = (value: FormDataEntryValue | null) => value ? new Date(`${value}:00+05:30`).toISOString() : null

export function MockTests({ role }: { role: 'student' | 'tutor' }) {
  const [attempt, setAttempt] = useState<{ key: string; id: string; data: Attempt } | null>(null)
  const [result, setResult] = useState<{ id: string; student?: string } | null>(null)
  const [details, setDetails] = useState<Test | null>(null)
  const [editing, setEditing] = useState<Edit | 'new' | null>(null)
  const [now, setNow] = useState(Date.now)
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 15_000)
    return () => window.clearInterval(timer)
  }, [])
  const action = useAction()
  const tests = useResource(useCallback(() => read<Test[]>(db().rpc(role === 'student' ? 'mock_student_list' : 'mock_tutor_list')), [role]))

  function open(test: Test) {
    if (test.submitted_at) { setResult({ id: test.id }); return }
    if (!test.started_at && !window.confirm(`Start “${test.title}”? The ${test.duration_minutes}-minute timer starts immediately.`)) return
    void action.run(async () => {
      const uid = await userId()
      const data = await read<Attempt>(db().rpc('mock_open', { p_quiz_id: test.id }))
      if (data.submitted_at) setResult({ id: test.id })
      else setAttempt({ key: `svr:mock:${uid}:${test.id}:${data.started_at}`, id: test.id, data })
    })
  }

  return <Workspace title="Mock Tests">
    {result ? <>
      <Button variant="outline" onClick={() => { setResult(null); tests.reload() }}>Back to {details ? 'test results' : 'mock tests'}</Button>
      <MockResult id={result.id} student={result.student} />
    </> : attempt ? <TimedAttempt attempt={attempt} onDone={() => { setResult({ id: attempt.id }); setAttempt(null) }} />
      : editing ? <MockEditor edit={editing} close={() => { setEditing(null); tests.reload() }} />
        : details ? <>
          <Button variant="outline" onClick={() => { setDetails(null); tests.reload() }}>Back to mock tests</Button>
          <TutorResults test={details} onResult={student => setResult({ id: details.id, student })} />
        </> : <>
          <ResourceStatus resource={tests} /><Status message={action.message} error={action.failed} />
          {role === 'tutor' && <Button onClick={() => setEditing('new')}>Create mock test</Button>}
          {tests.value?.length === 0 && <Status message="No mock tests are available." />}
          {tests.value?.map(test => <Panel title={test.title} key={test.id}>
            <p className="text-sm text-muted-foreground">{test.batch_name} · {test.question_count} questions · {test.duration_minutes} minutes · {test.max_score} marks</p>
            {test.description && <p>{test.description}</p>}
            {(test.opens_at || test.closes_at) && <p className="text-sm text-muted-foreground">Opens {dateTime(test.opens_at)} · Closes {dateTime(test.closes_at)}</p>}
            {role === 'student' ? <Button disabled={action.busy || (!test.started_at && !!test.opens_at && Date.parse(test.opens_at) > now)}
              onClick={() => open(test)}>{test.submitted_at ? `Review score · ${test.score}/${test.max_score}` : test.started_at ? 'Resume test' : 'Start test'}</Button>
              : <div className={rowClass}>
                <Button variant="outline" onClick={() => setDetails(test)}>Results · {test.submitted}/{test.assigned} submitted</Button>
                <Button variant="outline" disabled={action.busy} onClick={() => void action.run(async () => setEditing(await read<Edit>(
                  db().rpc('mock_tutor_get', { p_id: test.id }),
                )))}>Edit</Button>
                <Button variant="outline" disabled={action.busy} onClick={() => {
                  if (window.confirm(`Delete “${test.title}”?`)) void action.run(async () => {
                    await read(db().rpc('mock_delete_test', { p_id: test.id })); tests.reload()
                  }, 'Test deleted.')
                }}>Delete</Button>
              </div>}
          </Panel>)}
        </>}
  </Workspace>
}

function TimedAttempt({ attempt, onDone }: { attempt: { key: string; id: string; data: Attempt }; onDone: () => void }) {
  const { data, id, key } = attempt
  const [answers, setAnswers] = useState(() => {
    try { return readMockAnswers(JSON.parse(localStorage.getItem(key) || 'null') ?? data.answers) } catch { return readMockAnswers(data.answers) }
  })
  const [index, setIndex] = useState(0)
  const [offset] = useState(() => Date.parse(data.server_now) - Date.now())
  const [remaining, setRemaining] = useState(() => Math.max(0, Math.ceil((Date.parse(data.deadline_at) - (Date.now() + offset)) / 1000)))
  const [deadline, setDeadline] = useState(Date.parse(data.deadline_at))
  const [syncError, setSyncError] = useState(false)
  const action = useAction()
  const done = useRef(onDone)
  const pendingSave = useRef<Promise<unknown>>(Promise.resolve())
  const submitting = useRef(false)
  const autoTried = useRef(false)
  useEffect(() => { done.current = onDone }, [onDone])

  useEffect(() => {
    function tick() {
      setRemaining(Math.max(0, Math.ceil((deadline - Date.now() - offset) / 1000)))
    }
    const timer = window.setInterval(tick, 500)
    window.addEventListener('focus', tick)
    return () => { window.clearInterval(timer); window.removeEventListener('focus', tick) }
  }, [deadline, offset])

  useEffect(() => {
    function sync() {
      if (submitting.current) return
      pendingSave.current = pendingSave.current.then(async () => {
        if (submitting.current) return
        const saved = await read<{ submitted: boolean; deadline_at?: string }>(db().rpc('mock_save', { p_quiz_id: id, p_answers: answers }))
        if (saved.submitted) {
          try { localStorage.removeItem(key) } catch { /* storage unavailable */ }
          done.current()
        } else if (saved.deadline_at) setDeadline(Date.parse(saved.deadline_at))
        setSyncError(false)
      }).catch(() => setSyncError(true))
    }
    const timer = window.setTimeout(sync, 450)
    window.addEventListener('online', sync)
    return () => { window.clearTimeout(timer); window.removeEventListener('online', sync) }
  }, [answers, id, key])

  function submit(auto: boolean) {
    if (submitting.current) return
    submitting.current = true
    void action.run(async () => {
      try {
        await pendingSave.current
        await read(db().rpc('mock_submit', { p_quiz_id: id, p_answers: answers, p_auto: auto }))
        try { localStorage.removeItem(key) } catch { /* storage unavailable */ }
        done.current()
      } finally {
        submitting.current = false
      }
    })
  }

  useEffect(() => {
    if (remaining === 0 && !autoTried.current) {
      autoTried.current = true
      submit(true)
    }
    // The timer submits the current draft once on expiry. The user can retry a failed submission.
  }, [remaining])

  const questionIndex = data.order[index]
  const question = data.questions[questionIndex]
  function choose(option?: number) {
    const next = { ...answers, [questionIndex]: { ...answers[questionIndex], choice: option ?? null } }
    try { localStorage.setItem(key, JSON.stringify(next)) } catch { /* storage unavailable */ }
    setAnswers(next)
  }

  return <Panel title={data.title}>
    <div className="flex flex-wrap items-center justify-between gap-2">
      <p className="tabular-nums" aria-label="Time remaining">{Math.floor(remaining / 60)}:{String(remaining % 60).padStart(2, '0')} remaining</p>
      <p>{data.order.filter(questionId => answers[questionId]?.choice != null).length} of {data.order.length} answered</p>
    </div>
    <Status message={action.message || (syncError ? 'Answers could not sync. The app will retry when connectivity returns.' : '')} error={action.failed || syncError} />
    {question && <fieldset disabled={remaining === 0 || action.busy} className="space-y-2">
      <legend className="mb-2 whitespace-pre-wrap font-semibold">{index + 1}. {question.prompt}</legend>
      {question.options.map((option, position) => <label className={`${rowClass} rounded-xl border p-3`} key={position}>
        <input type="radio" name="answer" checked={answers[questionIndex]?.choice === position} onChange={() => choose(position)} /> {option}
      </label>)}
      <Button type="button" variant="ghost" onClick={() => choose()}>Clear answer</Button>
    </fieldset>}
    <div className={rowClass}>{data.order.map((questionId, position) => <Button key={questionId} size="sm"
      aria-label={`Question ${position + 1}`} aria-current={position === index}
      variant={position === index ? 'default' : answers[questionId]?.choice == null ? 'outline' : 'secondary'}
      onClick={() => setIndex(position)}>{position + 1}</Button>)}</div>
    <div className={rowClass}>
      <Button variant="outline" disabled={!index} onClick={() => setIndex(index - 1)}>Previous</Button>
      <Button variant="outline" disabled={index + 1 >= data.order.length} onClick={() => setIndex(index + 1)}>Next</Button>
      <Button disabled={action.busy} onClick={() => { if (!remaining || window.confirm('Submit your mock test?')) submit(!remaining) }}>Submit test</Button>
    </div>
  </Panel>
}

function MockResult({ id, student }: { id: string; student?: string }) {
  const resource = useResource(useCallback(() => read<Result>(db().rpc('mock_result', { p_quiz_id: id, p_student_id: student ?? null })), [id, student]))
  const result = resource.value
  if (!result) return <ResourceStatus resource={resource} />
  const answers = readMockAnswers(result.answers)
  return <>
    <Panel title={result.title}>
      <p>{result.student_name} · <strong>{result.score}/{result.max_score}</strong></p>
      <p>{result.correct} correct · {result.wrong} incorrect · {result.unattempted} unanswered</p>
      {!!result.scores?.length && <p>Rank {1 + result.scores.filter(score => score > result.score).length}/{result.scores.length}</p>}
      {!result.key_visible && <Status message="The answer key becomes available after the test window closes." />}
    </Panel>
    {result.order.map((questionIndex, position) => {
      const question = result.questions[questionIndex]
      if (!question) return null
      const chosen = answers[questionIndex]?.choice
      return <Panel key={questionIndex} title={`${position + 1}. ${question.prompt}`}>
        <p>Your answer: {chosen != null ? question.options[chosen] ?? 'Unanswered' : 'Unanswered'}</p>
        {result.key_visible && question.correctIndex !== undefined && <p>Correct answer: {question.options[question.correctIndex]}</p>}
        {result.key_visible && question.explanation && <p>{question.explanation}</p>}
      </Panel>
    })}
  </>
}

function TutorResults({ test, onResult }: { test: Test; onResult: (id: string) => void }) {
  const results = useResource(useCallback(() => read<{ student_id: string; student_name: string; started_at: string | null; submitted_at: string | null; score: number; max_score: number }[]>(
    db().rpc('mock_tutor_results', { p_quiz_id: test.id }),
  ), [test.id]))
  return <Panel title={test.title}>
    <ResourceStatus resource={results} />
    {results.value?.length === 0 && <Status message="There are no assigned students." />}
    {results.value?.map(student => <div className="flex flex-wrap justify-between gap-2 border-b pb-2" key={student.student_id}>
      <p>{student.student_name} · {student.submitted_at ? `${student.score}/${student.max_score}` : student.started_at ? 'In progress' : 'Unstarted'}</p>
      {student.submitted_at && <Button size="sm" variant="outline" onClick={() => onResult(student.student_id)}>View answers</Button>}
    </div>)}
  </Panel>
}

const blank = (): Question => ({ prompt: '', options: ['', '', '', ''], correctIndex: 0, points: 1, explanation: '' })

function MockEditor({ edit, close }: { edit: Edit | 'new'; close: () => void }) {
  const saved = edit === 'new' ? null : edit
  const [batch, setBatch] = useState(saved?.batch_id ?? '')
  const [questions, setQuestions] = useState(saved?.questions ?? [blank()])
  const [sections, setSections] = useState<Section[]>(saved?.sections ?? [])
  const [studentIds, setStudentIds] = useState(saved?.student_ids ?? [])
  const [all, setAll] = useState(saved?.student_ids == null)
  const action = useAction()
  const choices = useResource(useCallback(() => batches('tutor'), []))
  const students = useResource(useCallback(() => batch ? roster(batch) : Promise.resolve([]), [batch]))
  const [paperId, setPaperId] = useState('')
  const [chapterId, setChapterId] = useState('')
  const papers = useResource(useCallback(() => read<{id:string;title:string;paper:Paper}[]>(
    db().from('ai_generated_papers').select('id,title,paper').order('created_at', { ascending:false }).limit(20),
  ), []))
  const chapters = useResource(useCallback(() => batch ? read<{id:string;name:string}[]>(
    db().from('syllabus_chapters').select('id,name:title').eq('batch_id',batch).order('sort'),
  ) : Promise.resolve([]), [batch]))
  function change(index: number, patch: Partial<Question>) {
    setQuestions(current => current.map((question, position) => position === index ? { ...question, ...patch } : question))
  }
  function save(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    void action.run(async () => {
      if (!all && !studentIds.length) throw new Error('Select students or assign the whole batch.')
      const current = questions.map(question => ({ ...question, prompt: question.prompt.trim(), options: question.options.map(option => option.trim()) }))
      if (current.some(question => !question.prompt || question.options.some(option => !option))) throw new Error('Complete the text and all options for every question.')
      if (sections.length && sections.reduce((sum, section) => sum + section.count, 0) !== current.length) {
        throw new Error('Section counts must add up to the number of questions.')
      }
      await read(db().rpc('mock_save_test', {
        p_id: saved?.id ?? null, p_batch_id: batch, p_title: form.get('title'), p_description: form.get('description'),
        p_questions: current, p_sections: sections.length ? sections : null, p_duration: Number(form.get('duration')) || saved?.duration_minutes,
        p_negative: form.has('negative') ? Number(form.get('negative')) : saved?.negative_marking,
        p_shuffle: saved?.locked ? saved.shuffle : form.has('shuffle'), p_opens_at: fromIst(form.get('opens')),
        p_closes_at: fromIst(form.get('closes')), p_student_ids: all ? null : studentIds,
      }))
      close()
    })
  }

  return <Panel title={saved ? 'Edit mock test' : 'Create mock test'}>
    <ResourceStatus resource={choices} /><Status message={action.message} error={action.failed} />
    <form onSubmit={save} className="space-y-4">
      <div className={formClass}>
        {saved ? <p>Batch: {choices.value?.find(item => item.id === batch)?.name}</p>
          : <Picker label="Batch" value={batch} options={choices.value ?? []} onChange={value => { setBatch(value); setStudentIds([]); setChapterId(''); setQuestions(current => current.map(question => ({ ...question, chapter_id: undefined }))) }} required />}
        <Field label="Title"><input className={fieldClass} required name="title" defaultValue={saved?.title} maxLength={200} /></Field>
        <Field label="Description"><textarea className={fieldClass} name="description" defaultValue={saved?.description ?? ''} /></Field>
        <Field label="Duration in minutes"><input className={fieldClass} type="number" min={1} max={180} required name="duration" defaultValue={saved?.duration_minutes ?? 30} disabled={saved?.locked} /></Field>
        <Field label="Marks deducted for each incorrect answer"><input className={fieldClass} type="number" step="0.01" min={0} max={100} required name="negative" defaultValue={saved?.negative_marking ?? 0} disabled={saved?.locked} /></Field>
        <label className={rowClass}><input type="checkbox" name="shuffle" defaultChecked={saved?.shuffle} disabled={saved?.locked} /> Shuffle question order</label>
        <Field label="Opens at (India time)"><input className={fieldClass} type="datetime-local" name="opens" defaultValue={toIst(saved?.opens_at)} /></Field>
        <Field label="Closes at (India time)"><input className={fieldClass} type="datetime-local" name="closes" defaultValue={toIst(saved?.closes_at)} /></Field>
      </div>
      {saved?.locked ? <Status message="Attempts have begun. You can edit the title, description, and test window." /> : <>
        <details className="space-y-3 rounded-xl border p-3">
          <summary>Import questions</summary>
          <div className={formClass}>
            <Picker label="AI-generated paper" value={paperId} onChange={setPaperId} options={(papers.value ?? []).map(paper => ({id:paper.id,name:paper.title}))} />
            <Button type="button" variant="outline" disabled={!paperId || action.busy} onClick={() => void action.run(async () => {
              const paper = papers.value?.find(item => item.id === paperId)?.paper
              const imported = paper?.sections.flatMap(section => section.questions)
                .flatMap(question => {
                  const parsed = parseBankQuestion({ prompt: question.q, options: question.options, correctIndex: question.answerIndex, points: question.marks, explanation: question.answer })
                  return parsed ? [parsed] : []
                }) ?? []
              if (!imported.length) throw new Error('This paper has no multiple-choice questions.')
              setQuestions(current => [...current.filter(question => question.prompt.trim()), ...imported].slice(0,300))
            }, 'Multiple-choice questions added.')}>Import from paper</Button>
            <Picker label="Chapter question bank" value={chapterId} onChange={setChapterId} options={chapters.value ?? []} />
            <Button type="button" variant="outline" disabled={!chapterId || action.busy} onClick={() => void action.run(async () => {
              const pool = await read<unknown[]>(db().rpc('learning_practice_pool', { p_chapter_ids: [chapterId], p_limit: 20 }))
              const imported = pool.flatMap(question => {
                const parsed = parseBankQuestion(question)
                return parsed ? [{ ...parsed, chapter_id: chapterId }] : []
              })
              if (!imported.length) throw new Error('No saved questions are tagged to this chapter.')
              setQuestions(current => [...current.filter(question => question.prompt.trim()), ...imported].slice(0,300))
            }, 'Chapter questions added.')}>Import from chapter</Button>
          </div>
          <ResourceStatus resource={papers} /><ResourceStatus resource={chapters} />
        </details>
        <details className="space-y-3 rounded-xl border p-3">
          <summary>Test sections</summary>
          {sections.map((section, index) => <div key={index} className={formClass}>
            <Field label="Section name"><input className={fieldClass} required value={section.title} onChange={event => setSections(current =>
              current.map((item, position) => position === index ? { ...item, title:event.target.value } : item)
            )} /></Field>
            <Field label="Question count"><input className={fieldClass} type="number" min={1} required value={section.count} onChange={event => setSections(current =>
              current.map((item, position) => position === index ? { ...item, count:Number(event.target.value) } : item)
            )} /></Field>
            <Button type="button" size="sm" variant="outline" onClick={() => setSections(current => current.filter((_, position) => position !== index))}>Remove section</Button>
          </div>)}
          <Button variant="outline" type="button" onClick={() => setSections([...sections, { title:`Section ${sections.length + 1}`, count:1 }])}>Add section</Button>
        </details>
        <label className={rowClass}><input type="checkbox" checked={all} onChange={event => setAll(event.target.checked)} /> Assign to the whole batch</label>
        {!all && <div className="max-h-64 space-y-2 overflow-auto rounded-xl border p-3">
          <ResourceStatus resource={students} />
          {students.value?.map(student => <label key={student.id} className={rowClass}><input type="checkbox" checked={studentIds.includes(student.id)} onChange={event => setStudentIds(
            event.target.checked ? [...studentIds, student.id] : studentIds.filter(id => id !== student.id),
          )} />{student.name}</label>)}
        </div>}
        {questions.map((question, index) => <fieldset className="space-y-3 rounded-xl border p-3" key={index}>
          <legend>Question {index + 1}</legend>
          <Field label="Question"><textarea className={fieldClass} value={question.prompt} onChange={event => change(index, { prompt: event.target.value })} required /></Field>
          <div className={formClass}>{question.options.map((option, position) => <Field label={`Option ${position + 1}`} key={position}>
            <input className={fieldClass} value={option} onChange={event => change(index, { options: question.options.map((value, optionIndex) => optionIndex === position ? event.target.value : value) })} required />
          </Field>)}</div>
          <div className={formClass}>
            <Field label="Correct option"><select className={fieldClass} value={question.correctIndex ?? 0} onChange={event => change(index, { correctIndex: Number(event.target.value) })}>
              {question.options.map((_, position) => <option key={position} value={position}>{position + 1}</option>)}
            </select></Field>
            <Field label="Marks"><input className={fieldClass} type="number" min={1} required value={question.points ?? 1} onChange={event => change(index, { points: Number(event.target.value) })} /></Field>
          </div>
          <Field label="Explanation"><input className={fieldClass} value={question.explanation ?? ''} onChange={event => change(index, { explanation: event.target.value })} /></Field>
          <Picker label="Syllabus chapter" options={chapters.value ?? []} value={question.chapter_id ?? ''} onChange={value => change(index, {chapter_id:value || undefined})} placeholder="No chapter" />
          {questions.length > 1 && <Button type="button" size="sm" variant="outline" onClick={() => setQuestions(questions.filter((_, position) => position !== index))}>Remove question</Button>}
        </fieldset>)}
        <Button type="button" variant="outline" disabled={questions.length >= 300} onClick={() => setQuestions([...questions, blank()])}>Add question</Button>
      </>}
      <div className={rowClass}><Button disabled={action.busy || !batch}>Save mock test</Button><Button type="button" variant="outline" onClick={close}>Back</Button></div>
    </form>
  </Panel>
}
