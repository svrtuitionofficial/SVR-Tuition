'use client'

import Link from 'next/link'
import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import type { AnswerFeedback } from '@/lib/ai/answer-feedback'
import { MAX_SCRIPT_PHOTOS, type GradingResult } from '@/lib/ai/grading'
import { QUESTION_TYPES, type Paper, type PaperQuestion, type PaperSpec } from '@/lib/ai/paper'
import { api, batches, dateTime, Field, fieldClass, formClass, Panel, Picker, read, ResourceStatus, roster, rowClass, Status, useAction, useResource, userId, Workspace } from './shared'

const db = createClient
const input = (form: FormData, key: string) => String(form.get(key) ?? '').trim()

async function picture(file: File): Promise<string> {
  const url = URL.createObjectURL(file)
  try {
    const image = new Image()
    image.src = url
    await image.decode()
    const scale = Math.min(1, 1440 / Math.max(image.naturalWidth, image.naturalHeight))
    const canvas = document.createElement('canvas')
    canvas.width = Math.max(1, Math.round(image.naturalWidth * scale))
    canvas.height = Math.max(1, Math.round(image.naturalHeight * scale))
    const context = canvas.getContext('2d')
    if (!context) throw new Error('Image processing unavailable')
    context.fillStyle = 'white'
    context.fillRect(0, 0, canvas.width, canvas.height)
    context.drawImage(image, 0, 0, canvas.width, canvas.height)
    const full = canvas.toDataURL('image/jpeg', 0.8)
    const result = full.length <= 680_000 ? full : canvas.toDataURL('image/jpeg', 0.57)
    if (result.length > 680_000) throw new Error('Image too large')
    return result
  } catch {
    throw new Error('This photo could not be read. Take a new photo or choose a JPEG or PNG.')
  } finally {
    URL.revokeObjectURL(url)
  }
}

function files(form: FormData, name: string) {
  return form.getAll(name).filter((value): value is File => value instanceof File && value.size > 0)
}

type Check = { id: string | null; subject?: string | null; chapter?: string | null; question?: string | null; result: AnswerFeedback; created_at?: string }

export function AnswerCheck() {
  const [current, setCurrent] = useState<Check | null>(null)
  const [remaining, setRemaining] = useState<number>()
  const action = useAction()
  const history = useResource(useCallback(async () => read<Check[]>(
    db().from('ai_answer_feedback').select('id,subject,chapter,question,result,created_at').eq('student_id', await userId()).order('created_at', { ascending: false }).limit(20),
  ), []))
  const available = useResource(useCallback(() => batches('student'), []))
  const [batch, setBatch] = useState('')
  const [doubt, setDoubt] = useState('')
  return <Workspace title="AI Answer Check">
    <Panel title="Check a written answer">
      <form className={formClass} onSubmit={event => {
        event.preventDefault()
        const form = new FormData(event.currentTarget)
        void action.run(async () => {
          const answers = files(form, 'answer')
          const questionFile = files(form, 'questionPhoto')[0]
          const question = input(form, 'question')
          const subject = input(form, 'subject')
          const chapter = input(form, 'chapter')
          if (!answers.length || answers.length > 2) throw new Error('Choose one or two answer photos.')
          if (!question && !questionFile) throw new Error('Type the question or add a photo.')
          const response = await api<Check & { remaining: number }>('/api/ai/answer-feedback', {
            question, subject, chapter, maxMarks: input(form, 'maxMarks') ? Number(form.get('maxMarks')) : undefined,
            answerImages: await Promise.all(answers.map(picture)), questionImage: questionFile ? await picture(questionFile) : undefined,
          })
          setCurrent({ ...response, question, subject, chapter }); setRemaining(response.remaining); history.reload(); setDoubt('')
        })
      }}>
        <Field label="Subject"><input className={fieldClass} name="subject" maxLength={80} /></Field>
        <Field label="Chapter"><input className={fieldClass} name="chapter" maxLength={120} /></Field>
        <Field label="Question"><textarea className={fieldClass} name="question" maxLength={3000} /></Field>
        <Field label="Maximum marks (optional)"><input className={fieldClass} name="maxMarks" type="number" min={0.5} max={100} step={0.5} /></Field>
        <Field label="Photo of the question"><input className={fieldClass} name="questionPhoto" type="file" accept="image/*" /></Field>
        <Field label="Answer photos (one or two)"><input className={fieldClass} name="answer" type="file" accept="image/*" multiple required /></Field>
        <Button disabled={action.busy}>{action.busy ? 'Checking…' : 'Check answer'}</Button>
      </form>
      <Status message={action.message} error={action.failed} />
      {remaining !== undefined && <p className="text-sm text-muted-foreground">{remaining} checks remaining today</p>}
    </Panel>
    {current && <Panel title="Answer feedback">
      <p className="font-semibold">{current.result.estimatedMarks}/{current.result.maxMarks} estimated marks</p>
      <p>{current.result.verdict}</p>
      {([
        ['What went well', current.result.whatWasGood], ['Missing steps', current.result.missingSteps], ['Mistakes', current.result.mistakes], ['Tips', current.result.tips],
      ] as const).map(([label, items]) => !!items.length && <div key={label}><h3 className="font-medium">{label}</h3><ul className="list-disc space-y-1 pl-5">{items.map((item, index) => <li key={index}>{item}</li>)}</ul></div>)}
      {current.result.modelAnswerOutline && <details><summary>Model answer outline</summary><p className="mt-2 whitespace-pre-wrap">{current.result.modelAnswerOutline}</p></details>}
      {!!available.value?.length && <form className="space-y-3 border-t pt-3" onSubmit={event => {
        event.preventDefault()
        const values = new FormData(event.currentTarget)
        void action.run(async () => {
          const { id } = await read<{ id: string }>(db().from('doubts').insert({
            batch_id: batch, student_id: await userId(), subject: input(values, 'title'), question: input(values, 'message'),
          }).select('id').single())
          setDoubt(id)
        }, 'Doubt posted.')
      }}>
        <h3 className="font-semibold">Ask your tutor</h3>
        <Picker label="Batch" options={available.value} value={batch} onChange={setBatch} required />
        <Field label="Title"><input className={fieldClass} name="title" maxLength={120} required defaultValue={current.chapter ? `Question about ${current.chapter}`.slice(0, 120) : 'Question about my answer'} /></Field>
        <Field label="Message"><textarea className={fieldClass} name="message" maxLength={2000} required defaultValue={current.question ?? ''} /></Field>
        <Button disabled={action.busy || !!doubt}>Post to Doubt Desk</Button>
        {doubt && <Link className="ml-2 underline" href={`/student/doubts/${doubt}`}>Open doubt</Link>}
      </form>}
    </Panel>}
    <Panel title="Previous checks">
      <ResourceStatus resource={history} />
      {history.value?.length === 0 && <Status message="Your answer checks will appear here." />}
      {history.value?.map(check => <div className="flex flex-wrap justify-between gap-2 border-b pb-2" key={check.id}>
        <p>{check.subject || check.chapter || 'Answer check'} · {dateTime(check.created_at)} · {check.result.estimatedMarks}/{check.result.maxMarks}</p>
        <Button size="sm" variant="outline" onClick={() => { setCurrent(check); setDoubt('') }}>Show feedback</Button>
      </div>)}
    </Panel>
  </Workspace>
}

type DataAnswer = { answer: string; table: { columns: string[]; rows: (string | number | boolean | null)[][] } | null; actions: { label: string; route: string }[]; remaining: number }

export function AskData() {
  const [question, setQuestion] = useState('')
  const [response, setResponse] = useState<DataAnswer | null>(null)
  const action = useAction()
  return <Workspace title="Ask Your Data">
    <Panel>
      <form onSubmit={event => {
        event.preventDefault()
        void action.run(async () => setResponse(await api<DataAnswer>('/api/ai/ask-data', { question })))
      }} className="space-y-3">
        <Field label="Ask about fees, attendance, attendance trends, or enrolments"><textarea className={fieldClass} value={question} onChange={event => setQuestion(event.target.value)} minLength={3} maxLength={300} required /></Field>
        <div className={rowClass}><Button disabled={action.busy}>{action.busy ? 'Checking records…' : 'Ask'}</Button>
          {['How many students owe fees?', 'Which batches have low attendance?'].map(prompt => <Button type="button" size="sm" variant="outline" key={prompt} onClick={() => setQuestion(prompt)}>{prompt}</Button>)}
        </div>
      </form>
      <Status message={action.message} error={action.failed} />
    </Panel>
    {response && <Panel title="Answer">
      <p className="whitespace-pre-wrap">{response.answer}</p>
      {response.table && <div className="overflow-x-auto"><table className="w-full text-sm"><thead><tr>{response.table.columns.map((column, index) => <th key={index} scope="col" className="p-2 text-left">{column}</th>)}</tr></thead>
        <tbody>{response.table.rows.map((row, index) => <tr className="border-t" key={index}>{row.map((cell, column) => <td key={column} className="p-2">{cell === null ? '—' : String(cell)}</td>)}</tr>)}</tbody>
      </table></div>}
      <div className={rowClass}>{response.actions.filter(item => /^\/admin(?:\/|$)/.test(item.route) && !item.route.includes('\\')).map(item => <Button asChild variant="outline" key={item.route}><Link href={item.route}>{item.label}</Link></Button>)}</div>
      <p className="text-sm text-muted-foreground">{response.remaining} questions remaining today</p>
    </Panel>}
  </Workspace>
}

type SavedPaper = { id: string; title: string; paper: Paper & { spec?: PaperSpec }; created_at: string }

export function PaperGenerator({ role }: { role: 'admin' | 'tutor' }) {
  const [spec, setSpec] = useState<PaperSpec | null>(null)
  const [paper, setPaper] = useState<Paper | null>(null)
  const [savedId, setSavedId] = useState<string | null>(null)
  const [batchId, setBatchId] = useState('')
  const [keyVisible, setKeyVisible] = useState(false)
  const action = useAction()
  const history = useResource(useCallback(async () => read<SavedPaper[]>(
    db().from('ai_generated_papers').select('id,title,paper,created_at').eq('created_by', await userId()).order('created_at', { ascending: false }).limit(20),
  ), []))
  const available = useResource(useCallback(() => batches(role), [role]))
  function editQuestion(section: number, question: number, patch: Partial<PaperQuestion>) {
    setPaper(current => current && ({ ...current, sections: current.sections.map((item, index) => index !== section ? item : {
      ...item, questions: item.questions.map((row, position) => position !== question ? row : { ...row, ...patch }),
    }) }))
  }

  return <Workspace title="AI Paper Generator">
    <Panel title="Paper requirements">
      <form className={formClass} onSubmit={event => {
        event.preventDefault()
        const form = new FormData(event.currentTarget)
        const settings: PaperSpec = {
          subject: input(form, 'subject'), classLevel: input(form, 'level'), board: input(form, 'board'),
          chapters: input(form, 'chapters').split(/[,\n]+/).map(value => value.trim()).filter(Boolean),
          minutes: Number(form.get('minutes')), notes: input(form, 'notes'), tamil: form.has('tamil'),
          mix: QUESTION_TYPES.map(type => ({ type, count: Number(form.get(`count-${type}`)), marks: Number(form.get(`marks-${type}`)) })).filter(row => row.count > 0),
          difficulty: { easy: Number(form.get('easy')), medium: Number(form.get('medium')), hard: Number(form.get('hard')) },
        }
        void action.run(async () => {
          const result = await api<{ paper: Paper }>('/api/ai/generate-paper', settings)
          setPaper(result.paper); setSpec(settings); setSavedId(null)
        })
      }}>
        <Field label="Subject"><input className={fieldClass} name="subject" required maxLength={80} /></Field>
        <Field label="Class"><input className={fieldClass} name="level" required maxLength={40} /></Field>
        <Field label="Board"><input className={fieldClass} name="board" maxLength={40} /></Field>
        <Field label="Chapters or topics, separated by commas"><textarea className={fieldClass} name="chapters" required /></Field>
        <Field label="Duration in minutes"><input className={fieldClass} type="number" name="minutes" defaultValue={45} min={5} max={240} required /></Field>
        <Field label="Notes"><textarea className={fieldClass} name="notes" maxLength={1000} /></Field>
        {QUESTION_TYPES.map(type => <fieldset key={type} className="grid grid-cols-2 gap-2 rounded-xl border p-2">
          <legend className="capitalize">{type.replaceAll('_', ' ')}</legend>
          <Field label="Count"><input className={fieldClass} type="number" name={`count-${type}`} defaultValue={type === 'mcq' ? 5 : 0} min={0} max={30} /></Field>
          <Field label="Marks each"><input className={fieldClass} type="number" name={`marks-${type}`} defaultValue={type === 'mcq' ? 1 : 2} min={1} max={20} /></Field>
        </fieldset>)}
        <fieldset className="grid grid-cols-3 gap-2 rounded-xl border p-2"><legend>Difficulty mix (%)</legend>
          {([['easy', 30], ['medium', 50], ['hard', 20]] as const).map(([label, amount]) => <Field label={label} key={label}><input className={fieldClass} name={label} type="number" min={0} max={100} defaultValue={amount} /></Field>)}
        </fieldset>
        <label className={rowClass}><input type="checkbox" name="tamil" /> Include Tamil wording</label>
        <Button disabled={action.busy}>{action.busy ? 'Working…' : 'Generate paper'}</Button>
      </form>
    </Panel>
    <Status message={action.message} error={action.failed} />
    {paper && <Panel title="Review generated paper">
      <Field label="Paper title"><input className={fieldClass} maxLength={200} value={paper.title} onChange={event => setPaper({ ...paper, title: event.target.value })} /></Field>
      {!!paper.instructions.length && <p className="whitespace-pre-line">{paper.instructions.join('\n')}</p>}
      {paper.sections.map((section, sectionIndex) => <details key={sectionIndex} open={sectionIndex === 0}>
        <summary className="font-semibold">{section.title}</summary>
        {section.questions.map((question, index) => <div key={index} className="space-y-2 border-b py-3">
          <Field label={`Question ${index + 1} · ${question.marks} marks`}><textarea className={fieldClass} value={question.q} onChange={event => editQuestion(sectionIndex, index, { q: event.target.value })} /></Field>
          {question.qTa && <Field label="Tamil question"><textarea className={fieldClass} value={question.qTa} onChange={event => editQuestion(sectionIndex, index, { qTa: event.target.value })} /></Field>}
          {question.options?.map((option, position) => <Field label={`Option ${position + 1}`} key={position}><input className={fieldClass} value={option} onChange={event =>
            editQuestion(sectionIndex, index, { options: question.options?.map((value, i) => i === position ? event.target.value : value) })
          } /></Field>)}
          {question.options && <Field label="Correct option"><select className={fieldClass} value={question.answerIndex} onChange={event => editQuestion(sectionIndex, index, { answerIndex: Number(event.target.value) })}>
            {question.options.map((_, position) => <option key={position} value={position}>{position + 1}</option>)}
          </select></Field>}
          <Field label="Answer"><textarea className={fieldClass} value={question.answer} onChange={event => editQuestion(sectionIndex, index, { answer: event.target.value })} /></Field>
          {spec && <Button variant="outline" size="sm" disabled={action.busy} onClick={() => void action.run(async () => {
            const result = await api<{ question: PaperQuestion }>('/api/ai/generate-paper', {
              ...spec, mode: 'question', type: question.type, marks: question.marks, difficulty: question.difficulty,
              avoid: paper.sections.flatMap(item => item.questions.map(row => row.q)).slice(0, 20),
            })
            editQuestion(sectionIndex, index, result.question)
          }, 'Question regenerated.')}>Regenerate question</Button>}
        </div>)}
      </details>)}
      <div className={rowClass}>
        <Button disabled={action.busy || !paper.title.trim()} onClick={() => void action.run(async () => {
          const row = { title: paper.title.trim(), subject: spec?.subject || null, class_level: spec?.classLevel || null, paper: { ...paper, spec } }
          const query = db().from('ai_generated_papers')
          const saved = await read<{ id: string }>(savedId ? query.update(row).eq('id', savedId).select('id').single()
            : query.insert({ ...row, created_by: await userId() }).select('id').single())
          setSavedId(saved.id); history.reload()
        }, 'Paper saved.')}>Save paper</Button>
        <Button variant="outline" onClick={() => setKeyVisible(!keyVisible)}>{keyVisible ? 'Hide printable copy' : 'Show printable copy'}</Button>
      </div>
      {keyVisible && <PrintablePaper paper={paper} />}
      <form className={rowClass} onSubmit={event => {
        event.preventDefault()
        void action.run(async () => {
          const questions = paper.sections.flatMap(item => item.questions).filter(question => question.options?.length && question.answerIndex !== undefined)
            .map(question => ({ prompt: question.q, options: question.options, correctIndex: question.answerIndex, points: question.marks, explanation: question.answer }))
          if (!questions.length) throw new Error('This paper has no multiple-choice questions.')
          const { id } = await read<{ id: string }>(db().from('quizzes').insert({
            title: paper.title, batch_id: batchId, questions, created_by: await userId(), is_published: true,
            duration_minutes: spec?.minutes ?? null,
          }).select('id').single())
          await api('/api/notifications/send', { recipients: `batch:${batchId}`, title: 'New quiz', message: paper.title, type: 'quiz', link: `/student/quizzes/${id}` })
        }, 'Quiz published.')
      }}>
        <Picker label="Publish multiple-choice questions to batch" required options={available.value ?? []} value={batchId} onChange={setBatchId} />
        <Button disabled={action.busy || !batchId} variant="outline">Publish quiz</Button>
      </form>
    </Panel>}
    <Panel title="Saved papers">
      <ResourceStatus resource={history} />
      {history.value?.length === 0 && <Status message="No saved papers yet." />}
      {history.value?.map(item => <div className={rowClass} key={item.id}>
        <span>{item.title} · {dateTime(item.created_at)}</span>
        <Button size="sm" variant="outline" onClick={() => { setPaper(item.paper); setSavedId(item.id); setSpec(item.paper.spec ?? null) }}>Open</Button>
        <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
          if (window.confirm(`Delete “${item.title}”?`)) void action.run(async () => {
            await read(db().from('ai_generated_papers').delete().eq('id', item.id).select('id').single())
            if (savedId === item.id) { setSavedId(null); setPaper(null) }
            history.reload()
          }, 'Paper deleted.')
        }}>Delete</Button>
      </div>)}
    </Panel>
  </Workspace>
}

function PrintablePaper({ paper }: { paper: Paper }) {
  const [answers, setAnswers] = useState(false)
  function print() {
    const popup = window.open('', '_blank')
    if (!popup) return
    popup.opener = null
    popup.document.title = paper.title
    const add = (type: string, text: string) => {
      const node = popup.document.createElement(type)
      node.textContent = text
      node.style.whiteSpace = 'pre-wrap'
      popup.document.body.appendChild(node)
    }
    add('h1', paper.title)
    paper.instructions.forEach(instruction => add('p', instruction))
    paper.sections.forEach(section => {
      add('h2', section.title)
      section.questions.forEach((question, index) => {
        add('p', `${index + 1}. ${question.q} (${question.marks} marks)`)
        if (question.qTa) add('p', question.qTa)
        question.options?.forEach((option, position) => add('p', `${String.fromCharCode(65 + position)}. ${option}`))
        if (answers) add('p', [question.answer, ...question.scheme].join('\n'))
      })
    })
    popup.print()
  }
  return <div className={rowClass}>
    <label className={rowClass}><input type="checkbox" checked={answers} onChange={event => setAnswers(event.target.checked)} /> Include answer key</label>
    <Button variant="outline" onClick={print}>Print or save as PDF</Button>
  </div>
}

type Exam = { id: string; name: string; batch_id: string; description: string | null; total_marks: number | null }
type ExistingMark = { score: number; marksheet_url: string | null; marksheet_file_name: string | null; marksheet_photos: unknown }

export function AiGrading() {
  const [examId, setExamId] = useState('')
  const [studentId, setStudentId] = useState('')
  const [draft, setResult] = useState<{ examId: string; studentId: string; grading: GradingResult } | null>(null)
  const [score, setScore] = useState('')
  const [remarks, setRemarks] = useState('')
  const [useSubmission, setUseSubmission] = useState(false)
  const action = useAction()
  const result = draft?.examId === examId && draft.studentId === studentId ? draft.grading : null
  const exams = useResource(useCallback(async () => {
    const ids = (await batches('tutor')).map(item => item.id)
    if (!ids.length) return []
    return read<Exam[]>(db().from('exams').select('id,name,batch_id,description,total_marks').in('batch_id', ids).gt('total_marks', 0).order('exam_date', { ascending: false }).limit(200))
  }, []))
  const exam = exams.value?.find(item => item.id === examId)
  const batchId = String(exam?.batch_id ?? '')
  const students = useResource(useCallback(() => batchId ? roster(batchId) : Promise.resolve([]), [batchId]))
  const testPaperId = exam?.description?.match(/\[(?:TP|linked_test_paper):([\da-f-]{36})\]/i)?.[1]
  const submission = useResource(useCallback(() => testPaperId && studentId
    ? read<{ id: string; file_name: string | null } | null>(db().from('test_submissions').select('id,file_name')
      .eq('student_id',studentId).eq('test_paper_id',testPaperId).order('submitted_at', { ascending: false }).limit(1).maybeSingle())
    : Promise.resolve(null), [testPaperId, studentId]))
  const isSubmittedImage = !!submission.value && !/\.pdf$/i.test(submission.value.file_name ?? '')

  return <Workspace title="AI Grading">
    <Panel title="Review a student script">
      <ResourceStatus resource={exams} /><ResourceStatus resource={students} />
      <form className={formClass} onSubmit={event => {
        event.preventDefault()
        const form = new FormData(event.currentTarget)
        void action.run(async () => {
          const images = files(form, 'photos')
          const useSaved = useSubmission && isSubmittedImage
          if (!useSaved && (!images.length || images.length > MAX_SCRIPT_PHOTOS)) throw new Error(`Choose one to ${MAX_SCRIPT_PHOTOS} script photos.`)
          const response = await api<{ result: GradingResult }>('/api/ai/grade-script', {
            examId, studentId, ...(useSaved ? { submissionId: submission.value?.id } : { images: await Promise.all(images.map(picture)) }),
            scheme: input(form, 'scheme'),
          })
          setResult({ examId, studentId, grading: response.result }); setScore(String(Math.round(response.result.total))); setRemarks(response.result.summary)
        })
      }}>
        <Picker label="Exam" options={exams.value ?? []} value={examId} onChange={value => { setExamId(value); setStudentId(''); setResult(null); setUseSubmission(false) }} required />
        <Picker label="Student" options={students.value ?? []} value={studentId} onChange={value => { setStudentId(value); setResult(null); setUseSubmission(false) }} required />
        <Field label="Marking scheme"><textarea className={fieldClass} name="scheme" maxLength={8000} /></Field>
        {isSubmittedImage && <label className={rowClass}><input type="checkbox" checked={useSubmission} onChange={event => setUseSubmission(event.target.checked)} /> Use existing submission {submission.value?.file_name}</label>}
        {!(useSubmission && isSubmittedImage) && <Field label="Script photos"><input className={fieldClass} name="photos" type="file" accept="image/*" multiple required /></Field>}
        <Button disabled={action.busy}>{action.busy ? 'Working…' : 'Draft grade'}</Button>
      </form>
      <Status message={action.message} error={action.failed} />
    </Panel>
    {result && <Panel title="Review and approve">
      <p>AI confidence: {result.confidence}</p>
      {result.unreadable.length > 0 && <Status message={`Unreadable: ${result.unreadable.join(', ')}`} />}
      {result.questions.map((question, index) => <p className="border-b pb-2" key={index}>{question.label} · {question.awarded}/{question.max} · {question.reason}</p>)}
      <form className={formClass} onSubmit={event => {
        event.preventDefault()
        void action.run(async () => {
          const existing = await read<ExistingMark | null>(db().from('marks').select('score,marksheet_url,marksheet_file_name,marksheet_photos')
            .eq('exam_id',examId).eq('student_id',studentId).maybeSingle())
          if (!window.confirm(existing ? `Replace the existing score of ${existing.score} with ${score}?` : 'Save these marks for the selected student?')) return
          const saved = await api<{ skippedStudentIds?: string[] }>('/api/tutor/marks', { examId, marks: [{
            studentId, score: Number(score), remarks, marksheetUrl: existing?.marksheet_url,
            marksheetFileName: existing?.marksheet_file_name, marksheetPhotos: existing?.marksheet_photos,
          }] })
          if (saved.skippedStudentIds?.includes(studentId)) throw new Error('This student is no longer enrolled in the exam batch.')
          setResult(null)
        }, 'Marks saved.')
      }}>
        <Field label={`Approved score out of ${exam?.total_marks ?? result.maxTotal}`}><input className={fieldClass} type="number" min={0} max={exam?.total_marks ?? result.maxTotal} step={1} required value={score} onChange={event => setScore(event.target.value)} /></Field>
        <Field label="Remarks"><textarea className={fieldClass} value={remarks} onChange={event => setRemarks(event.target.value)} /></Field>
        <Button disabled={action.busy}>Approve and save marks</Button>
      </form>
    </Panel>}
  </Workspace>
}
