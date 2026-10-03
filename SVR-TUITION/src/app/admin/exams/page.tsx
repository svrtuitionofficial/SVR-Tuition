'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { SelectField } from '@/components/ui/select-field'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { PageState } from '@/components/ui/PageState'
import { ConfirmHost, useConfirm } from '@/components/admin/ConfirmDialog'
import { SearchableSelect } from '@/components/admin/SearchableSelect'
import { ShowMore } from '@/components/admin/ShowMore'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'
import { selectAll } from '@/lib/select-all'
import { useWindowed } from '@/lib/use-windowed'
import { toast } from 'sonner'
import { Calendar, Plus, Edit, Trash2, Clock, BookOpen, School } from 'lucide-react'

type ExamCategory = 'tuition' | 'school'

interface BatchRow {
  id: string
  name: string
  subject: string
  is_active: boolean
}

interface ExamRow {
  id: string
  name: string
  batch_id: string
  category: string | null
  exam_date: string
  start_time: string | null
  end_time: string | null
  total_marks: number
}

interface ExamFormData {
  name: string
  batch_id: string
  exam_date: string
  start_time: string
  end_time: string
  total_marks: string
  category: ExamCategory
}

const emptyForm = (): ExamFormData => ({ name: '', batch_id: '', exam_date: getTodayIST(), start_time: '09:00', end_time: '12:00', total_marks: '100', category: 'tuition' })

/** Port of the Flutter `lib/screens/admin/exams_screen.dart`. */
export default function AdminExamsPage() {
  const supabase = createClient()
  const { confirm, host } = useConfirm()
  const [exams, setExams] = useState<ExamRow[]>([])
  const [batches, setBatches] = useState<BatchRow[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [showModal, setShowModal] = useState(false)
  const [editingExam, setEditingExam] = useState<ExamRow | null>(null)
  const [saving, setSaving] = useState(false)
  const [filterCategory, setFilterCategory] = useState<ExamCategory | 'all'>('all')
  const [formData, setFormData] = useState<ExamFormData>(emptyForm)

  const fetchData = useCallback(async () => {
    try {
      // All batches, not just active ones: an exam on a deactivated batch used to render "Unknown batch" and open
      // with an empty Batch select while still submitting the hidden id. New exams are still restricted to active
      // batches. Only the rendered columns; exams page past PostgREST's 1000-row cap.
      const [batchRes, examRows] = await Promise.all([
        supabase.from('batches').select('id, name, subject, is_active').order('name'),
        selectAll<ExamRow>((f, t) => supabase.from('exams').select('id, name, batch_id, category, exam_date, start_time, end_time, total_marks').order('exam_date', { ascending: true }).order('id').range(f, t)),
      ])
      if (batchRes.error) throw batchRes.error
      setBatches((batchRes.data ?? []) as BatchRow[])
      setExams(examRows)
      setError(null)
    } catch (e) {
      console.error(e)
      setError(e instanceof Error ? e.message : 'Failed to load exams')
    } finally {
      setLoading(false)
    }
  }, [supabase])

  useEffect(() => {
    void fetchData()
  }, [fetchData])
  useOnlineSync(fetchData)

  const batchMap = useMemo(() => new Map(batches.map((b) => [b.id, b])), [batches])

  function openAddModal() {
    setEditingExam(null)
    setFormData(emptyForm())
    setShowModal(true)
  }

  function openEditModal(exam: ExamRow) {
    setEditingExam(exam)
    setFormData({
      name: exam.name,
      batch_id: exam.batch_id,
      exam_date: exam.exam_date || getTodayIST(),
      start_time: exam.start_time || '09:00',
      end_time: exam.end_time || '12:00',
      total_marks: String(exam.total_marks),
      category: exam.category === 'school' ? 'school' : 'tuition',
    })
    setShowModal(true)
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault()
    if (!formData.name.trim() || !formData.batch_id || !formData.exam_date || !formData.start_time || !formData.end_time) {
      toast.error('Please fill in all required fields')
      return
    }
    setSaving(true)
    const payload = {
      name: formData.name.trim(),
      batch_id: formData.batch_id,
      exam_date: formData.exam_date,
      start_time: formData.start_time,
      end_time: formData.end_time,
      total_marks: parseInt(formData.total_marks.trim(), 10) || 100,
      category: formData.category,
    }
    try {
      if (editingExam) {
        const { error: err } = await supabase.from('exams').update(payload).eq('id', editingExam.id)
        if (err) throw err
        toast.success('Exam updated successfully')
      } else {
        const { error: err } = await supabase.from('exams').insert(payload)
        if (err) throw err
        toast.success('Exam created successfully')
      }
      setShowModal(false)
      await fetchData()
    } catch (err) {
      console.error('Save error:', err)
      toast.error('Failed to save exam')
    } finally {
      setSaving(false)
    }
  }

  async function handleDelete(exam: ExamRow) {
    if (!(await confirm({ message: 'Are you sure you want to delete this exam? This will also delete all associated marks.', confirmLabel: 'Delete', destructive: true }))) return
    try {
      const { error: err } = await supabase.from('exams').delete().eq('id', exam.id)
      if (err) throw err
      toast.success('Exam deleted')
      await fetchData()
    } catch (err) {
      console.error('Delete error:', err)
      toast.error('Failed to delete exam')
    }
  }

  const groups = useMemo(() => {
    const list = filterCategory === 'all' ? exams : exams.filter((e) => e.category === filterCategory)
    const map = new Map<string, ExamRow[]>()
    for (const e of list) {
      const arr = map.get(e.exam_date) ?? []
      arr.push(e)
      map.set(e.exam_date, arr)
    }
    return [...map.entries()].sort(([a], [b]) => a.localeCompare(b))
  }, [exams, filterCategory])
  const groupRows = useWindowed(groups, 15)

  // Only active batches can be chosen; an exam already on a deactivated batch keeps it (flagged) so editing the
  // exam does not silently resubmit an id the admin cannot see.
  const batchOptions = useMemo(
    () => batches.filter((b) => b.is_active || b.id === editingExam?.batch_id).map((b) => ({ value: b.id, label: `${b.name} - ${b.subject}${b.is_active ? '' : ' (inactive)'}` })),
    [batches, editingExam]
  )

  if (loading && exams.length === 0 && !error) {
    return <PageState isLoading loadingMessage="Loading exams..." />
  }

  const filters: { value: ExamCategory | 'all'; label: string; icon?: typeof BookOpen }[] = [
    { value: 'all', label: 'All Exams' },
    { value: 'tuition', label: 'Tuition Exams', icon: BookOpen },
    { value: 'school', label: 'School Exams', icon: School },
  ]

  return (
    <div className="space-y-6">
      <ConfirmHost {...host} />
      <div className="flex items-center justify-between gap-3">
        <div>
          <h1 className="text-3xl font-bold text-foreground">Exam Timetable</h1>
          <p className="mt-1 text-muted-foreground">Manage exam schedules for all batches</p>
        </div>
        <Button onClick={openAddModal}>
          <Plus className="h-4 w-4 sm:mr-2" />
          <span className="hidden sm:inline">Add Exam</span>
        </Button>
      </div>

      <div className="flex flex-wrap gap-2" role="tablist" aria-label="Exam category">
        {filters.map((f) => (
          <Button
            key={f.value}
            size="sm"
            variant="outline"
            role="tab"
            aria-selected={filterCategory === f.value}
            onClick={() => setFilterCategory(f.value)}
            className={filterCategory === f.value ? 'border-transparent bg-indigo-600 text-white hover:bg-indigo-600/90' : 'bg-muted text-muted-foreground hover:bg-muted/70'}
          >
            {f.icon && <f.icon className="h-4 w-4" />}
            {f.label}
          </Button>
        ))}
      </div>

      {error && exams.length === 0 ? (
        <PageState isError error={error} onRetry={fetchData} />
      ) : groups.length === 0 ? (
        <Card>
          <CardContent className="py-12 text-center">
            <Calendar className="mx-auto mb-4 h-12 w-12 text-muted-foreground" />
            <p className="text-muted-foreground">No exams scheduled</p>
            <Button onClick={openAddModal} variant="outline" className="mt-4">
              Schedule First Exam
            </Button>
          </CardContent>
        </Card>
      ) : (
        <>
          <div className="grid grid-cols-1 gap-6 xl:grid-cols-2">
            {groupRows.visible.map(([date, dateExams]) => (
              <Card key={date}>
                <CardHeader className="pb-3">
                  <CardTitle className="flex items-center gap-2 text-lg">
                    <Calendar className="h-5 w-5 text-indigo-600" />
                    {new Date(`${date}T12:00:00`).toLocaleDateString('en-US', { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' })}
                  </CardTitle>
                </CardHeader>
                <CardContent>
                  <div className="space-y-3">
                    {dateExams.map((exam) => {
                      const school = exam.category === 'school'
                      return (
                        <div key={exam.id} className="flex items-center justify-between gap-3 rounded-lg bg-muted/40 p-4">
                          <div className="flex min-w-0 items-center gap-4">
                            <div className={`shrink-0 rounded-lg p-2 ${school ? 'bg-green-100 dark:bg-green-900/30' : 'bg-indigo-100 dark:bg-indigo-900/30'}`}>
                              {school ? <School className="h-5 w-5 text-green-600 dark:text-green-400" /> : <BookOpen className="h-5 w-5 text-indigo-600 dark:text-indigo-400" />}
                            </div>
                            <div className="min-w-0">
                              <h4 className="font-medium text-foreground">{exam.name}</h4>
                              <div className="mt-1 flex flex-wrap items-center gap-x-3 gap-y-1 text-sm text-muted-foreground">
                                <span className="flex items-center gap-1">
                                  <Clock className="h-3.5 w-3.5" />
                                  {exam.start_time ?? ''} - {exam.end_time ?? ''}
                                </span>
                                <span>•</span>
                                <span>{exam.total_marks} marks</span>
                                <span>•</span>
                                <span className="text-indigo-600 dark:text-indigo-400">{batchMap.get(exam.batch_id)?.name ?? 'Unknown batch'}</span>
                              </div>
                              <span className={`mt-1 inline-block rounded-full px-2 py-0.5 text-xs font-medium ${school ? 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400' : 'bg-indigo-100 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-400'}`}>
                                {school ? 'School' : 'Tuition'}
                              </span>
                            </div>
                          </div>
                          <div className="flex shrink-0 items-center gap-1">
                            <Button type="button" size="icon-sm" variant="ghost" onClick={() => openEditModal(exam)} aria-label="Edit exam">
                              <Edit className="h-4 w-4" />
                            </Button>
                            <Button type="button" size="icon-sm" variant="ghost" onClick={() => void handleDelete(exam)} className="text-red-600 hover:bg-red-100 dark:hover:bg-red-900/30" aria-label="Delete exam">
                              <Trash2 className="h-4 w-4" />
                            </Button>
                          </div>
                        </div>
                      )
                    })}
                  </div>
                </CardContent>
              </Card>
            ))}
          </div>
          <ShowMore remaining={groupRows.remaining} pageSize={groupRows.pageSize} onTap={groupRows.showMore} />
        </>
      )}

      <DialogBase open={showModal} onOpenChange={(o) => !o && !saving && setShowModal(false)} title={editingExam ? 'Edit Exam' : 'Add New Exam'} size="md">
        <form onSubmit={handleSubmit} className="space-y-4">
          <div>
            <Label htmlFor="name">Exam Name *</Label>
            <Input id="name" value={formData.name} onChange={(e) => setFormData({ ...formData, name: e.target.value })} placeholder="e.g., Mid-Term Mathematics" required />
          </div>
          <SearchableSelect label="Batch" required value={formData.batch_id} onChange={(v) => setFormData({ ...formData, batch_id: v })} options={batchOptions} placeholder="Select batch" />
          <div>
            <Label htmlFor="category">Category *</Label>
            <SelectField id="category" value={formData.category} onChange={(e) => setFormData({ ...formData, category: e.target.value as ExamCategory })} className="mt-1">
              <option value="tuition">Tuition Exam</option>
              <option value="school">School Exam</option>
            </SelectField>
          </div>
          <div>
            <Label htmlFor="exam_date">Exam Date *</Label>
            <Input id="exam_date" type="date" value={formData.exam_date} onChange={(e) => setFormData({ ...formData, exam_date: e.target.value })} required />
          </div>
          <div className="grid grid-cols-2 gap-4">
            <div>
              <Label htmlFor="start_time">Start Time *</Label>
              <Input id="start_time" type="time" value={formData.start_time} onChange={(e) => setFormData({ ...formData, start_time: e.target.value })} required />
            </div>
            <div>
              <Label htmlFor="end_time">End Time *</Label>
              <Input id="end_time" type="time" value={formData.end_time} onChange={(e) => setFormData({ ...formData, end_time: e.target.value })} required />
            </div>
          </div>
          <div>
            <Label htmlFor="total_marks">Total Marks *</Label>
            <Input id="total_marks" type="number" min="1" inputMode="numeric" value={formData.total_marks} onChange={(e) => setFormData({ ...formData, total_marks: e.target.value })} required />
          </div>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => setShowModal(false)} disabled={saving} className="flex-1">
              Cancel
            </Button>
            <Button type="submit" disabled={saving} className="flex-1">
              {saving ? 'Saving...' : editingExam ? 'Update Exam' : 'Create Exam'}
            </Button>
          </DialogFooter>
        </form>
      </DialogBase>
    </div>
  )
}
