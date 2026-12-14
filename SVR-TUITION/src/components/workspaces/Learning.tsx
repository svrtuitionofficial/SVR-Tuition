'use client'

import { useCallback, useState } from 'react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { NoStudentsLinked, StudentSelector, ParentErrorState } from '@/components/parent/ParentShared'
import { useLinkedStudents } from '@/components/parent/useLinkedStudents'
import { batches, Field, fieldClass, formClass, Panel, Picker, read, ResourceStatus, rowClass, Status, today, useAction, useResource, userId, Workspace, type Named } from './shared'

type Chapter = { id: string; batch_id: string; title: string; subject: string | null; chapter_no: number | null; planned_start: string | null; planned_end: string | null; covered_at: string | null; notes: string | null; sort: number }
type Cell = { c: string; e: number; p: number }
type Mastery = { chapters: Chapter[]; students: Named[]; cells: (Cell & { s: string })[] }
type Insights = {
  exams: { id: string; name: string; exam_date: string; score: number; total_marks: number; class_avg: number; rank: number; class_size: number; batch_id: string }[]
  attendance: { month: string; attended: number; total: number }[]
  homework: { due: number; on_time: number; late: number }
  chapters: Chapter[]
  mastery: Cell[]
  batches: Named[]
}

function Percent({ value, total }: { value: number; total: number }) {
  if (total <= 0) return <span className="text-muted-foreground">—</span>
  const percent = Math.round((value / total) * 100)
  return <div className="min-w-20"><span className="tabular-nums">{percent}%</span><progress aria-label="Percentage" className="block h-2 w-full accent-indigo-600" max={100} value={percent} /></div>
}

export function FamilyWorkspace({ title, role, children }: {
  title: string; role: 'student' | 'parent'; children: (id: string) => React.ReactNode
}) {
  return role === 'parent' ? <ParentView title={title}>{children}</ParentView> : <OwnView title={title}>{children}</OwnView>
}

function OwnView({ title, children }: { title: string; children: (id: string) => React.ReactNode }) {
  const uid = useResource(userId)
  return <Workspace title={title}><ResourceStatus resource={uid} />{uid.value && children(uid.value)}</Workspace>
}

function ParentView({ title, children }: { title: string; children: (id: string) => React.ReactNode }) {
  const family = useLinkedStudents()
  return <Workspace title={title}>
    {family.error ? <ParentErrorState error={family.error} onRetry={family.refresh} />
      : family.loading ? <Status message="Loading linked students…" />
        : family.selectedId ? <><StudentSelector students={family.students} value={family.selectedId} onChange={family.select} />{children(family.selectedId)}</>
          : <NoStudentsLinked />}
  </Workspace>
}

export function ProgressInsights({ role }: { role: 'student' | 'parent' }) {
  return <FamilyWorkspace title="Progress Insights" role={role}>{id => <InsightDetails key={id} id={id} />}</FamilyWorkspace>
}

function InsightDetails({ id }: { id: string }) {
  const [batch, setBatch] = useState('')
  const data = useResource(useCallback(() => read<Insights>(createClient().rpc('learning_student_insights', { p_student_id: id })), [id]))
  const stats = data.value
  if (!stats) return <ResourceStatus resource={data} />
  const exams = stats.exams.filter(exam => !batch || exam.batch_id === batch)
  const chapters = stats.chapters.filter(chapter => !batch || chapter.batch_id === batch)
  const mastery = new Map(stats.mastery.map(cell => [cell.c, cell]))
  return <>
    <Picker label="Batch" options={stats.batches} value={batch} onChange={setBatch} placeholder="All batches" />
    <Panel title="Exam scores and class rank">
      {!exams.length && <Status message="Exam trends appear when marks are available." />}
      {exams.slice().reverse().map(exam => <div key={exam.id} className="grid grid-cols-[minmax(0,1fr)_minmax(5rem,1fr)] items-center gap-3 border-b py-2">
        <div><p className="font-medium">{exam.name}</p><p className="text-sm text-muted-foreground">{exam.exam_date} · {exam.score}/{exam.total_marks} · Rank {exam.rank}/{exam.class_size} · Class average {exam.class_avg}</p></div>
        <Percent value={exam.score} total={exam.total_marks} />
      </div>)}
    </Panel>
    <Panel title="Chapter mastery">
      {!chapters.length && <Status message="Mastery appears as tutors add and tag chapters." />}
      {chapters.map(chapter => {
        const cell = mastery.get(chapter.id)
        return <div key={chapter.id} className="grid grid-cols-[minmax(0,2fr)_minmax(5rem,1fr)] items-center gap-3 py-1">
          <span>{chapter.title}{chapter.subject ? ` · ${chapter.subject}` : ''}</span>
          {cell ? <Percent value={cell.e} total={cell.p} /> : <span className="text-sm text-muted-foreground">Awaiting marks</span>}
        </div>
      })}
    </Panel>
    <div className={formClass}>
      <Panel title="Attendance by month">
        {!stats.attendance.length && <Status message="No attendance records yet." />}
        {stats.attendance.map(month => <div key={month.month} className="grid grid-cols-2 gap-3">
          <span>{month.month} · {month.attended}/{month.total}</span><Percent value={month.attended} total={month.total} />
        </div>)}
      </Panel>
      <Panel title="Homework over the last 90 days">
        <p>{stats.homework.on_time} on time · {stats.homework.late} late · {stats.homework.due - stats.homework.on_time - stats.homework.late} missing</p>
        <Percent value={stats.homework.on_time + stats.homework.late} total={stats.homework.due} />
      </Panel>
    </div>
  </>
}

export function Syllabus({ role }: { role: 'admin' | 'tutor' }) {
  const [batch, setBatch] = useState('')
  const [edit, setEdit] = useState<Chapter | null>(null)
  const choices = useResource(useCallback(() => batches(role), [role]))
  const chapters = useResource(useCallback(() => batch ? read<Chapter[]>(
    createClient().from('syllabus_chapters').select('*').eq('batch_id', batch).order('sort').order('created_at').limit(400),
  ) : Promise.resolve([]), [batch]))
  const action = useAction()
  const list = chapters.value ?? []

  function save(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const formElement = event.currentTarget
    const values = new FormData(formElement)
    const str = (key: string) => String(values.get(key) ?? '').trim()
    void action.run(async () => {
      const row = {
        batch_id: batch, title: str('title'), subject: str('subject') || null,
        chapter_no: str('number') ? Number(str('number')) : null, planned_start: str('start') || null,
        planned_end: str('end') || null, notes: str('notes') || null,
      }
      const query = createClient().from('syllabus_chapters')
      await read(edit ? query.update(row).eq('id', edit.id).select('id').single()
        : query.insert({ ...row, sort: Math.max(0, ...list.map(item => item.sort)) + 1 }).select('id').single())
      setEdit(null)
      formElement.reset()
      chapters.reload()
    }, 'Chapter saved.')
  }

  function move(index: number, direction: -1 | 1) {
    const ids = list.map(chapter => chapter.id)
    const target = index + direction
    if (target < 0 || target >= ids.length) return
    ;[ids[index], ids[target]] = [ids[target], ids[index]]
    void action.run(async () => {
      await read(createClient().rpc('syllabus_reorder', { p_batch_id: batch, p_ids: ids }))
      chapters.reload()
    })
  }

  return <Workspace title="Syllabus Tracker">
    <ResourceStatus resource={choices} />
    <Picker label="Batch" options={choices.value ?? []} value={batch} onChange={value => { setBatch(value); setEdit(null) }} />
    {!!batch && <>
      <ResourceStatus resource={chapters} />
      <Status message={action.message} error={action.failed} />
      <Panel title={edit ? 'Edit chapter' : 'Add a chapter'}>
        <form key={batch + (edit?.id ?? '')} className={formClass} onSubmit={save}>
          <Field label="Chapter title"><input className={fieldClass} name="title" defaultValue={edit?.title} required maxLength={200} /></Field>
          <Field label="Subject"><input className={fieldClass} name="subject" defaultValue={edit?.subject ?? ''} maxLength={80} /></Field>
          <Field label="Chapter number"><input className={fieldClass} name="number" type="number" min={0} max={9999} defaultValue={edit?.chapter_no ?? ''} /></Field>
          <Field label="Notes"><textarea className={fieldClass} name="notes" defaultValue={edit?.notes ?? ''} maxLength={2000} /></Field>
          <Field label="Planned start"><input className={fieldClass} type="date" name="start" defaultValue={edit?.planned_start ?? ''} /></Field>
          <Field label="Planned finish"><input className={fieldClass} type="date" name="end" defaultValue={edit?.planned_end ?? ''} /></Field>
          <div className={rowClass}><Button disabled={action.busy || !chapters.value}>Save chapter</Button>{edit && <Button type="button" variant="outline" onClick={() => setEdit(null)}>Cancel</Button>}</div>
        </form>
      </Panel>
      <Panel title={`Chapters · ${list.filter(chapter => chapter.covered_at).length}/${list.length} covered`}>
        {!list.length && <Status message="No chapters in this batch yet." />}
        {list.map((chapter, index) => <div className="space-y-2 border-b pb-3" key={chapter.id}>
          <h3 className="font-semibold">{chapter.chapter_no === null ? '' : `${chapter.chapter_no}. `}{chapter.title}</h3>
          <p className="text-sm text-muted-foreground">{chapter.covered_at ? `Covered ${chapter.covered_at}` : chapter.planned_end ? `Planned finish ${chapter.planned_end}` : 'Pending'}{chapter.notes && ` · ${chapter.notes}`}</p>
          <div className={rowClass}>
            <Button size="sm" variant="outline" onClick={() => setEdit(chapter)}>Edit</Button>
            <Button size="sm" variant="outline" disabled={action.busy} onClick={() => void action.run(async () => {
              await read(createClient().from('syllabus_chapters').update({ covered_at: chapter.covered_at ? null : today() }).eq('id', chapter.id).select('id').single()); chapters.reload()
            })}>{chapter.covered_at ? 'Reopen' : 'Mark covered'}</Button>
            <Button size="sm" variant="outline" disabled={action.busy || !index} onClick={() => move(index, -1)}>Move up</Button>
            <Button size="sm" variant="outline" disabled={action.busy || index === list.length - 1} onClick={() => move(index, 1)}>Move down</Button>
            <Button size="sm" variant="outline" disabled={action.busy} onClick={() => {
              if (window.confirm(`Delete “${chapter.title}”?`)) void action.run(async () => {
                await read(createClient().from('syllabus_chapters').delete().eq('id', chapter.id).select('id').single()); chapters.reload()
              })
            }}>Delete</Button>
          </div>
        </div>)}
      </Panel>
      <TagExams batch={batch} chapters={list} />
      <TagQuizQuestions key={batch} batch={batch} chapters={list} />
    </>}
  </Workspace>
}

function TagQuizQuestions({ batch, chapters }: { batch: string; chapters: Chapter[] }) {
  const [quizId, setQuiz] = useState('')
  const action = useAction()
  const quizzes = useResource(useCallback(() => read<{ id: string; title: string; questions: { prompt: string; chapter_id?: string | null }[] }[]>(
    createClient().from('quizzes').select('id,title,questions').eq('batch_id',batch).eq('is_mock',false).order('created_at', { ascending: false }).limit(50),
  ), [batch]))
  const active = quizzes.value?.find(quiz => quiz.id === quizId)
  return <Panel title="Tag quiz questions to chapters">
    <ResourceStatus resource={quizzes} /><Status message={action.message} error={action.failed} />
    <Picker label="Quiz" options={(quizzes.value ?? []).map(quiz => ({ id:quiz.id, name:quiz.title }))} value={quizId} onChange={setQuiz} />
    {active && <form className="space-y-3" key={quizId} onSubmit={event => {
      event.preventDefault()
      const values = new FormData(event.currentTarget)
      void action.run(async () => {
        const tags = active.questions.map((_, index) => values.get(String(index)) || null)
        await read(createClient().rpc('learning_tag_quiz', { p_quiz_id:quizId, p_tags:tags }))
        quizzes.reload()
      }, 'Quiz chapter tags saved.')
    }}>
      {active.questions.map((question, index) => <Field key={index} label={`${index + 1}. ${question.prompt}`}>
        <select className={fieldClass} name={String(index)} defaultValue={question.chapter_id ?? ''}>
          <option value="">No chapter</option>
          {chapters.map(chapter => <option key={chapter.id} value={chapter.id}>{chapter.title}</option>)}
        </select>
      </Field>)}
      <Button disabled={action.busy}>Save quiz tags</Button>
    </form>}
  </Panel>
}

function TagExams({ batch, chapters }: { batch: string; chapters: Chapter[] }) {
  const action = useAction()
  const exams = useResource(useCallback(() => read<{ id: string; name: string; chapter_id: string | null }[]>(
    createClient().from('exams').select('id,name,chapter_id').eq('batch_id', batch).order('exam_date', { ascending: false }).limit(80),
  ), [batch]))
  return <Panel title="Tag exams to chapters">
    <ResourceStatus resource={exams} /><Status message={action.message} error={action.failed} />
    {exams.value?.map(exam => <form className={rowClass} key={`${exam.id}:${exam.chapter_id}`} onSubmit={event => {
      event.preventDefault()
      const chapter = new FormData(event.currentTarget).get('chapter')
      void action.run(async () => {
        await read(createClient().from('exams').update({ chapter_id: chapter || null }).eq('id', exam.id).select('id').single())
        exams.reload()
      }, 'Exam tag saved.')
    }}>
      <Field label={exam.name}><select name="chapter" className={fieldClass} defaultValue={exam.chapter_id ?? ''}>
        <option value="">No chapter</option>{chapters.map(chapter => <option key={chapter.id} value={chapter.id}>{chapter.title}</option>)}
      </select></Field><Button size="sm" variant="outline" disabled={action.busy}>Save tag</Button>
    </form>)}
  </Panel>
}

export function TopicMastery() {
  const [batch, setBatch] = useState('')
  const choices = useResource(useCallback(() => batches('tutor'), []))
  const data = useResource(useCallback(() => batch ? read<Mastery>(
    createClient().rpc('learning_batch_mastery', { p_batch_id: batch }),
  ) : Promise.resolve(null), [batch]))
  const cells = new Map(data.value?.cells.map(cell => [`${cell.s}:${cell.c}`, cell]))
  return <Workspace title="Topic Mastery">
    <Picker label="Batch" options={choices.value ?? []} value={batch} onChange={setBatch} />
    <ResourceStatus resource={choices} /><ResourceStatus resource={data} />
    {data.value && <Panel title="Mastery by student and chapter">
      {data.value.chapters.length === 0 ? <Status message="Add chapters in the Syllabus Tracker to see mastery." /> : <div className="overflow-x-auto">
        <table className="w-full text-sm"><thead><tr><th className="p-2 text-left">Student</th>{data.value.chapters.map(chapter => <th scope="col" className="p-2 text-left" key={chapter.id}>{chapter.title}</th>)}</tr></thead>
          <tbody>{data.value.students.map(student => <tr className="border-t" key={student.id}>
            <th scope="row" className="p-2 text-left">{student.name}</th>{data.value?.chapters.map(chapter => {
              const cell = cells.get(`${student.id}:${chapter.id}`)
              return <td className="p-2" key={chapter.id}>{cell ? <Percent value={cell.e} total={cell.p} /> : '—'}</td>
            })}
          </tr>)}</tbody>
        </table>
      </div>}
    </Panel>}
  </Workspace>
}
