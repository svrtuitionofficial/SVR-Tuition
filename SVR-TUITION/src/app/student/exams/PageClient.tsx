'use client'

import { useState, useEffect } from 'react'
import { Card, CardContent } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { Calendar, Clock, BookOpen, School } from 'lucide-react'
import { getTodayIST } from '@/lib/date-utils'
import { Batch, Exam } from '@/types/database'

type ExamCategory = 'tuition' | 'school'

export default function StudentExamsPage() {
  const supabase = createClient()
  const [exams, setExams] = useState<(Exam & { batch?: Batch })[]>([])
  const [loading, setLoading] = useState(true)
  const [filterCategory, setFilterCategory] = useState<ExamCategory | 'all'>('all')

  useEffect(() => {
    let isMounted = true
    
    async function fetchData() {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user || !isMounted) {
        if (isMounted) setLoading(false)
        return
      }

      const cacheKey = `offline:student-exams:${user.id}`
      const cached = await readOfflineCache<{ exams: (Exam & { batch?: Batch })[] }>(cacheKey)
      if (cached?.exams?.length) {
        setExams(cached.exams)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      // Fetch student's enrolled batch IDs
      const { data: enrollments } = await supabase
        .from('enrollments')
        .select('batch_id')
        .eq('student_id', user.id)
        .eq('is_active', true)

      if (!enrollments || enrollments.length === 0) {
        if (isMounted) setLoading(false)
        return
      }

      const batchIds = enrollments.map((e: { batch_id: string }) => e.batch_id)

      // Fetch batch details
      const { data: batchesData } = await supabase
        .from('batches')
        .select('*')
        .in('id', batchIds)

      // Fetch exams for enrolled batches
      const { data: examsData } = await supabase
        .from('exams')
        .select('*')
        .in('batch_id', batchIds)
        .order('exam_date', { ascending: true })

      if (isMounted && examsData && batchesData) {
        const batchMap = new Map(batchesData.map((b: Batch) => [b.id, b]))
        const examsWithBatch = examsData.map((exam: Exam) => ({
          ...exam,
          batch: batchMap.get(exam.batch_id),
        }))
        setExams(examsWithBatch)
        await writeOfflineCache(cacheKey, { exams: examsWithBatch }, 20 * 60 * 1000)
      }

      if (isMounted) setLoading(false)
    }
    
    fetchData()
    
    return () => {
      isMounted = false
    }
  }, [supabase])

  const today = getTodayIST()
  
  const filteredExams = filterCategory === 'all' 
    ? exams 
    : exams.filter(e => e.category === filterCategory)

  const upcomingExams = filteredExams.filter(e => e.exam_date >= today)
  const pastExams = filteredExams.filter(e => e.exam_date < today)

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-100">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-indigo-600"></div>
      </div>
    )
  }

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Exam Timetable</h1>
        <p className="text-gray-500 dark:text-gray-400 mt-1">
          View upcoming and past exams for your enrolled batches
        </p>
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

      {exams.length === 0 ? (
        <Card>
          <CardContent className="text-center py-12">
            <Calendar className="h-12 w-12 mx-auto mb-4 text-gray-400" />
            <p className="text-gray-500">No exams scheduled for your batches</p>
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-8">
          {/* Upcoming Exams */}
          <div>
            <h2 className="text-xl font-semibold text-gray-900 dark:text-white mb-4 flex items-center gap-2">
              <Calendar className="h-5 w-5 text-indigo-600" />
              Upcoming Exams ({upcomingExams.length})
            </h2>
            {upcomingExams.length === 0 ? (
              <Card>
                <CardContent className="text-center py-8">
                  <p className="text-gray-500">No upcoming exams</p>
                </CardContent>
              </Card>
            ) : (
              <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
                {upcomingExams.map(exam => {
                  const daysUntil = Math.ceil(
                    (new Date(exam.exam_date).getTime() - new Date().getTime()) / (1000 * 60 * 60 * 24)
                  )
                  const isToday = exam.exam_date === today
                  
                  return (
                    <Card 
                      key={exam.id} 
                      className={`${isToday ? 'border-2 border-orange-500' : ''}`}
                    >
                      <CardContent className="p-4">
                        <div className="flex items-start justify-between">
                          <div className="flex items-start gap-3">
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
                              <h3 className="font-semibold text-gray-900 dark:text-white">
                                {exam.name}
                              </h3>
                              {exam.batch && (
                                <p className="text-sm text-indigo-600 dark:text-indigo-400">
                                  {exam.batch.name} - {exam.batch.subject}
                                </p>
                              )}
                              <div className="flex items-center gap-3 text-sm text-gray-500 mt-2">
                                <span className="flex items-center gap-1">
                                  <Calendar className="h-3.5 w-3.5" />
                                  {new Date(exam.exam_date).toLocaleDateString()}
                                </span>
                                <span className="flex items-center gap-1">
                                  <Clock className="h-3.5 w-3.5" />
                                  {exam.start_time} - {exam.end_time}
                                </span>
                              </div>
                              <p className="text-sm text-gray-500 mt-1">
                                Total Marks: {exam.total_marks}
                              </p>
                            </div>
                          </div>
                          <div className="text-right">
                            <span className={`px-2 py-1 text-xs font-medium rounded-full ${
                              exam.category === 'school'
                                ? 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400'
                                : 'bg-indigo-100 text-indigo-700 dark:bg-indigo-900/30 dark:text-indigo-400'
                            }`}>
                              {exam.category === 'school' ? 'School' : 'Tuition'}
                            </span>
                            <p className={`text-sm mt-2 font-medium ${
                              isToday 
                                ? 'text-orange-600' 
                                : daysUntil <= 3 
                                  ? 'text-red-600' 
                                  : 'text-gray-500'
                            }`}>
                              {isToday ? 'Today!' : daysUntil === 1 ? 'Tomorrow' : `${daysUntil} days left`}
                            </p>
                          </div>
                        </div>
                      </CardContent>
                    </Card>
                  )
                })}
              </div>
            )}
          </div>

          {/* Past Exams */}
          {pastExams.length > 0 && (
            <div>
              <h2 className="text-xl font-semibold text-gray-900 dark:text-white mb-4 flex items-center gap-2">
                <Clock className="h-5 w-5 text-gray-500" />
                Past Exams ({pastExams.length})
              </h2>
              <Card>
                <CardContent className="p-0">
                  <div className="divide-y divide-gray-200 dark:divide-gray-700">
                    {pastExams.slice(0, 10).map(exam => (
                      <div key={exam.id} className="p-4 flex items-center justify-between">
                        <div className="flex items-center gap-3">
                          <div className={`p-1.5 rounded-lg ${
                            exam.category === 'school'
                              ? 'bg-green-100 dark:bg-green-900/30'
                              : 'bg-indigo-100 dark:bg-indigo-900/30'
                          }`}>
                            {exam.category === 'school' ? (
                              <School className="h-4 w-4 text-green-600 dark:text-green-400" />
                            ) : (
                              <BookOpen className="h-4 w-4 text-indigo-600 dark:text-indigo-400" />
                            )}
                          </div>
                          <div>
                            <h4 className="font-medium text-gray-900 dark:text-white">
                              {exam.name}
                            </h4>
                            <p className="text-sm text-gray-500">
                              {exam.batch?.name} • {new Date(exam.exam_date).toLocaleDateString()}
                            </p>
                          </div>
                        </div>
                        <span className="text-sm text-gray-500">
                          {exam.total_marks} marks
                        </span>
                      </div>
                    ))}
                  </div>
                </CardContent>
              </Card>
            </div>
          )}
        </div>
      )}
    </div>
  )
}
