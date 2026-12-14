'use client'

import { useCallback, useState } from 'react'
import Link from 'next/link'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import type { StudentStats } from '@/lib/ai/remarks'
import { api, batches, Field, fieldClass, formClass, Panel, Picker, read, ResourceStatus, rowClass, Status, today, useAction, useResource, userId, Workspace } from './shared'

type SavedRemark = { remark: string; approved: boolean; aiDrafted: boolean }
type RemarksData = { students: StudentStats[]; remarks: Record<string, SavedRemark> }

export function Remarks({ role }: { role: 'admin' | 'tutor' }) {
  const [batch, setBatch] = useState('')
  const [period, setPeriod] = useState(today().slice(0, 7))
  const available = useResource(useCallback(() => batches(role), [role]))
  return <Workspace title="Report Card Remarks">
    <Button asChild variant="outline"><Link href={`/${role}/report-cards`}>Back to report cards</Link></Button>
    <Panel>
      <ResourceStatus resource={available} />
      <div className={formClass}>
        <Picker label="Batch" options={available.value ?? []} value={batch} onChange={setBatch} />
        <Field label="Report month"><input className={fieldClass} type="month" value={period} min="2020-01" max={today().slice(0, 7)} onChange={event => { if (event.target.value) setPeriod(event.target.value) }} /></Field>
      </div>
    </Panel>
    {batch && <RemarkEditor key={batch + period} batchId={batch} period={period} />}
  </Workspace>
}

function RemarkEditor({ batchId, period }: { batchId: string; period: string }) {
  const [selected, setSelected] = useState<string[]>([])
  const [drafts, setDrafts] = useState<Record<string, SavedRemark>>({})
  const action = useAction()
  const [year, month] = period.split('-').map(Number)
  const data = useResource(useCallback(() => {
    const query = new URLSearchParams({ batchId, year: String(year), month: String(month) })
    return api<RemarksData>(`/api/ai/draft-remarks?${query}`)
  }, [batchId, year, month]))
  return <Panel title="Review and approve remarks">
    <ResourceStatus resource={data} /><Status message={action.message} error={action.failed} />
    {data.value?.students.length === 0 && <Status message="No students found for this batch." />}
    <div className={rowClass}>
      <Button variant="outline" disabled={!selected.length || selected.length > 30 || action.busy} onClick={() => void action.run(async () => {
        const result = await api<{ drafts: { studentId: string; remark: string }[] }>('/api/ai/draft-remarks', { batchId, month, year, studentIds: selected })
        setDrafts(current => ({ ...current, ...Object.fromEntries(result.drafts.map(draft => [
          draft.studentId, { remark: draft.remark, approved: false, aiDrafted: true },
        ])) }))
      }, 'Drafts ready for review.')}>Draft for selected students ({selected.length}/30)</Button>
    </div>
    {data.value?.students.map(student => {
      const saved = data.value?.remarks[student.studentId]
      const draft = drafts[student.studentId] ?? saved
      return <form key={student.studentId} className="space-y-2 border-t py-3" onSubmit={event => {
        event.preventDefault()
        void action.run(async () => {
          const remark = draft?.remark.trim()
          if (!remark) throw new Error('Write a remark before approving it.')
          await read(createClient().from('report_card_remarks').upsert({
            author_id: await userId(), student_id: student.studentId, month, year, remark, approved: true, ai_drafted: draft.aiDrafted,
          }, { onConflict: 'student_id,month,year' }))
          setDrafts(current => ({ ...current, [student.studentId]: { ...draft, approved: true } }))
          data.reload()
        }, 'Remark approved for the report card.')
      }}>
        <label className={rowClass}><input type="checkbox" checked={selected.includes(student.studentId)} onChange={event =>
          setSelected(event.target.checked ? [...selected, student.studentId] : selected.filter(id => id !== student.studentId))
        } /> <strong>{student.name}</strong></label>
        <p className="text-sm text-muted-foreground">Attendance {student.attendancePercent ?? '—'}% · Test average {student.averagePercent ?? '—'}% · Homework {student.homeworkDone}/{student.homeworkTotal}</p>
        <Field label="Report card remark"><textarea className={fieldClass} maxLength={1000} value={draft?.remark ?? ''} required onChange={event =>
          setDrafts(current => ({ ...current, [student.studentId]: { remark: event.target.value, aiDrafted: draft?.aiDrafted ?? false, approved: false } }))
        } /></Field>
        <Button size="sm" disabled={action.busy || !!draft?.approved}>{draft?.approved ? 'Approved' : 'Approve remark'}</Button>
      </form>
    })}
  </Panel>
}
