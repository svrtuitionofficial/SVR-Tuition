'use client'

import { useState, useEffect } from 'react'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { SelectField } from '@/components/ui/select-field'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'
import { toast } from 'sonner'
import { Calendar, Plus, Edit, Trash2, Clock, BookOpen, School } from 'lucide-react'
import { Batch, Exam } from '@/types/database'

type ExamCategory = 'tuition' | 'school'

interface ExamFormData {
  name: string
  batch_id: string
  exam_date: string
  start_time: string
  end_time: string
  total_marks: number
  category: ExamCategory
}

export default function AdminExamsPage() {
  const supabase = createClient()
  const [exams, setExams] = useState<(Exam & { batch?: Batch })[]>([])
  const [batches, setBatches] = useState<Batch[]>([])
  const [loading, setLoading] = useState(true)
  const [showModal, setShowModal] = useState(false)
  const [editingExam, setEditingExam] = useState<Exam | null>(null)
  const [filterCategory, setFilterCategory] = useState<ExamCategory | 'all'>('all')
  
  const [formData, setFormData] = useState<ExamFormData>({
    name: '',
    batch_id: '',
    exam_date: getTodayIST(),
    start_time: '09:00',
    end_time: '12:00',
    total_marks: 100,
    category: 'tuition',
  })

  useEffect(() => {
    fetchData()
  }, [])

  async function fetchData() {
    // Fetch batches
    const { data: batchesData } = await supabase
      .from('batches')
      .select('*')
      .eq('is_active', true)
      .order('name')

    setBatches(batchesData || [])

    // Fetch exams
    const { data: examsData } = await supabase
      .from('exams')
      .select('*')
      .order('exam_date', { ascending: true })

    if (examsData && batchesData) {
      const batchMap = new Map(batchesData.map((b: Batch) => [b.id, b]))
      const examsWithBatch = examsData.map((exam: Exam) => ({
        ...exam,
        batch: batchMap.get(exam.batch_id),
      }))
      setExams(examsWithBatch)
    }

    setLoading(false)
  }

  function openAddModal() {
    setEditingExam(null)
    setFormData({
      name: '',
      batch_id: batches[0]?.id || '',
      exam_date: getTodayIST(),
      start_time: '09:00',
      end_time: '12:00',
      total_marks: 100,
      category: 'tuition',
    })
    setShowModal(true)
  }

  function openEditModal(exam: Exam) {
    setEditingExam(exam)
    setFormData({
      name: exam.name,
      batch_id: exam.batch_id,
      exam_date: exam.exam_date,
      start_time: exam.start_time || '09:00',
      end_time: exam.end_time || '12:00',
      total_marks: exam.total_marks,
      category: (exam.category as ExamCategory) || 'tuition',
    })
    setShowModal(true)
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault()

    try {
      if (editingExam) {
        const { error } = await supabase
          .from('exams')
          .update({
            name: formData.name,
            batch_id: formData.batch_id,
            exam_date: formData.exam_date,
            start_time: formData.start_time,
            end_time: formData.end_time,
            total_marks: formData.total_marks,
            category: formData.category,
          })
          .eq('id', editingExam.id)

        if (error) throw error
        toast.success('Exam updated successfully')
      } else {
        const { error } = await supabase
          .from('exams')
          .insert({
            name: formData.name,
            batch_id: formData.batch_id,
            exam_date: formData.exam_date,
            start_time: formData.start_time,
            end_time: formData.end_time,
            total_marks: formData.total_marks,
            category: formData.category,
          })

        if (error) throw error
        toast.success('Exam created successfully')
      }

      setShowModal(false)
      fetchData()
    } catch (error) {
      console.error('Save error:', error)
      toast.error('Failed to save exam')
    }
  }

  async function handleDelete(exam: Exam) {
    if (!confirm('Are you sure you want to delete this exam? This will also delete all associated marks.')) return

    try {
      const { error } = await supabase
        .from('exams')
        .delete()
        .eq('id', exam.id)

      if (error) throw error
      toast.success('Exam deleted')
      fetchData()
    } catch (error) {
      console.error('Delete error:', error)
      toast.error('Failed to delete exam')
    }
  }

  const filteredExams = filterCategory === 'all' 
    ? exams 
    : exams.filter(e => e.category === filterCategory)

  // Group exams by date
  const examsByDate = filteredExams.reduce((acc, exam) => {
    const date = exam.exam_date
    if (!acc[date]) acc[date] = []
    acc[date].push(exam)
    return acc
  }, {} as Record<string, typeof exams>)

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-[400px]">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-indigo-600"></div>
      </div>
    )
  }

  return (
    <div className="space-y-6">
      <div className="flex items-center justify-between">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Exam Timetable</h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1">
            Manage exam schedules for all batches
          </p>
        </div>
        <Button onClick={openAddModal}>
          <Plus className="h-4 w-4 mr-2" />
          Add Exam
        </Button>
      </div>

      {/* Filter */}
      <div className="flex flex-wrap gap-2">
        <Button
          size="sm"
          variant="outline"
          onClick={() => setFilterCategory('all')}
          className={
            filterCategory === 'all'
              ? 'bg-indigo-600 text-white border-transparent hover:bg-indigo-600/90'
              : 'bg-gray-100 dark:bg-gray-800 text-gray-600 dark:text-gray-400 hover:bg-gray-200 dark:hover:bg-gray-700'
          }
        >
          All Exams
        </Button>
        <Button
          size="sm"
          variant="outline"
          onClick={() => setFilterCategory('tuition')}
          className={
            filterCategory === 'tuition'
              ? 'bg-indigo-600 text-white border-transparent hover:bg-indigo-600/90'
              : 'bg-gray-100 dark:bg-gray-800 text-gray-600 dark:text-gray-400 hover:bg-gray-200 dark:hover:bg-gray-700'
          }
        >
          <BookOpen className="h-4 w-4" />
          Tuition Exams
        </Button>
        <Button
          size="sm"
          variant="outline"
          onClick={() => setFilterCategory('school')}
          className={
            filterCategory === 'school'
              ? 'bg-indigo-600 text-white border-transparent hover:bg-indigo-600/90'
              : 'bg-gray-100 dark:bg-gray-800 text-gray-600 dark:text-gray-400 hover:bg-gray-200 dark:hover:bg-gray-700'
          }
        >
          <School className="h-4 w-4" />
          School Exams
        </Button>
      </div>

      {/* Exams List */}
      {Object.keys(examsByDate).length === 0 ? (
        <Card>
          <CardContent className="text-center py-12">
            <Calendar className="h-12 w-12 mx-auto mb-4 text-gray-400" />
            <p className="text-gray-500">No exams scheduled</p>
            <Button onClick={openAddModal} variant="outline" className="mt-4">
              Schedule First Exam
            </Button>
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-6">
          {Object.entries(examsByDate)
            .sort(([a], [b]) => new Date(a).getTime() - new Date(b).getTime())
            .map(([date, dateExams]) => (
              <Card key={date}>
                <CardHeader className="pb-3">
                  <CardTitle className="flex items-center gap-2 text-lg">
                    <Calendar className="h-5 w-5 text-indigo-600" />
                    {new Date(date).toLocaleDateString('en-US', {
                      weekday: 'long',
                      year: 'numeric',
                      month: 'long',
                      day: 'numeric',
                    })}
                  </CardTitle>
                </CardHeader>
                <CardContent>
                  <div className="space-y-3">
                    {dateExams.map(exam => (
                      <div
                        key={exam.id}
                        className="flex items-center justify-between p-4 bg-gray-50 dark:bg-gray-800 rounded-lg"
                      >
                        <div className="flex items-center gap-4">
                          <div className={`p-2 rounded-lg ${
                            exam.category === 'school'
                              ? 'bg-green-100 dark:bg-green-900/30'
                              : 'bg-indigo-100 dark:bg-indigo-900/30'
                          }`}>
                            {exam.category === 'school' ? (
                              <School className="h-5 w-5 text-green-600 dark:text-green-400" />
                            ) : (
                              <BookOpen className="h-5 w-5 text-indigo-600 dark:text-indigo-400" />
                            )}
                          </div>
                          <div>
                            <h4 className="font-medium text-gray-900 dark:text-white">
                              {exam.name}
                            </h4>
                            <div className="flex items-center gap-3 text-sm text-gray-500 mt-1">
                              <span className="flex items-center gap-1">
                                <Clock className="h-3.5 w-3.5" />
                                {exam.start_time} - {exam.end_time}
                              </span>
                              <span>•</span>
                              <span>{exam.total_marks} marks</span>
                              {exam.batch && (
                                <>
                                  <span>•</span>
                                  <span className="text-indigo-600 dark:text-indigo-400">
                                    {exam.batch.name}
                                  </span>
                                </>
                              )}
                            </div>
                          </div>
                        </div>
                        <div className="flex items-center gap-2">
                          <span className={`px-2 py-1 text-xs font-medium rounded-full ${
                            exam.category === 'school'
                              ? 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400'
                              : 'bg-indigo-100 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-400'
                          }`}>
                            {exam.category === 'school' ? 'School' : 'Tuition'}
                          </span>
                          <Button
                            type="button"
                            size="icon-sm"
                            variant="ghost"
                            onClick={() => openEditModal(exam)}
                            className="text-gray-500 hover:bg-gray-200 dark:hover:bg-gray-700"
                          >
                            <Edit className="h-4 w-4" />
                          </Button>
                          <Button
                            type="button"
                            size="icon-sm"
                            variant="ghost"
                            onClick={() => handleDelete(exam)}
                            className="text-red-600 hover:bg-red-100 dark:hover:bg-red-900/30"
                          >
                            <Trash2 className="h-4 w-4" />
                          </Button>
                        </div>
                      </div>
                    ))}
                  </div>
                </CardContent>
              </Card>
            ))}
        </div>
      )}

      {/* Add/Edit Modal */}
      {showModal && (
        <div className="fixed inset-0 bg-black/50 flex items-center justify-center z-50">
          <div className="bg-white dark:bg-gray-900 rounded-xl p-6 w-full max-w-md mx-4">
            <h2 className="text-xl font-bold mb-4">
              {editingExam ? 'Edit Exam' : 'Add New Exam'}
            </h2>
            <form onSubmit={handleSubmit} className="space-y-4">
              <div>
                <Label htmlFor="name">Exam Name *</Label>
                <Input
                  id="name"
                  value={formData.name}
                  onChange={(e) => setFormData({ ...formData, name: e.target.value })}
                  placeholder="e.g., Mid-Term Mathematics"
                  required
                />
              </div>

              <div>
                <Label htmlFor="batch">Batch *</Label>
                <SelectField
                  id="batch"
                  value={formData.batch_id}
                  onChange={(e) => setFormData({ ...formData, batch_id: e.target.value })}
                  className="mt-1 bg-white dark:bg-gray-800 border-gray-300 dark:border-gray-700"
                  required
                >
                  <option value="">Select batch</option>
                  {batches.map(batch => (
                    <option key={batch.id} value={batch.id}>
                      {batch.name} - {batch.subject}
                    </option>
                  ))}
                </SelectField>
              </div>

              <div>
                <Label htmlFor="category">Category *</Label>
                <SelectField
                  id="category"
                  value={formData.category}
                  onChange={(e) => setFormData({ ...formData, category: e.target.value as ExamCategory })}
                  className="mt-1 bg-white dark:bg-gray-800 border-gray-300 dark:border-gray-700"
                >
                  <option value="tuition">Tuition Exam</option>
                  <option value="school">School Exam</option>
                </SelectField>
              </div>

              <div>
                <Label htmlFor="exam_date">Exam Date *</Label>
                <Input
                  id="exam_date"
                  type="date"
                  value={formData.exam_date}
                  onChange={(e) => setFormData({ ...formData, exam_date: e.target.value })}
                  required
                />
              </div>

              <div className="grid grid-cols-2 gap-4">
                <div>
                  <Label htmlFor="start_time">Start Time *</Label>
                  <Input
                    id="start_time"
                    type="time"
                    value={formData.start_time}
                    onChange={(e) => setFormData({ ...formData, start_time: e.target.value })}
                    required
                  />
                </div>
                <div>
                  <Label htmlFor="end_time">End Time *</Label>
                  <Input
                    id="end_time"
                    type="time"
                    value={formData.end_time}
                    onChange={(e) => setFormData({ ...formData, end_time: e.target.value })}
                    required
                  />
                </div>
              </div>

              <div>
                <Label htmlFor="total_marks">Total Marks *</Label>
                <Input
                  id="total_marks"
                  type="number"
                  min="1"
                  value={formData.total_marks}
                  onChange={(e) => setFormData({ ...formData, total_marks: parseInt(e.target.value) || 100 })}
                  required
                />
              </div>

              <div className="flex gap-3 pt-4">
                <Button
                  type="button"
                  variant="outline"
                  onClick={() => setShowModal(false)}
                  className="flex-1"
                >
                  Cancel
                </Button>
                <Button type="submit" className="flex-1">
                  {editingExam ? 'Update' : 'Create'} Exam
                </Button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  )
}
