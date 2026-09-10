'use client'

import { useState, useEffect } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Profile, Marks } from '@/types/database'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { Button } from '@/components/ui/button'
import { SelectField } from '@/components/ui/select-field'
import { 
  BookOpen, 
  Trophy,
  TrendingUp,
  TrendingDown,
  Eye,
  ChevronDown
} from 'lucide-react'

interface MarksWithExam extends Marks {
  exam?: {
    name: string
    description: string | null
    total_marks: number
    exam_date: string
    batch?: { name: string }
  }
}

export default function ParentResultsPage() {
  const [students, setStudents] = useState<Profile[]>([])
  const [selectedStudent, setSelectedStudent] = useState<string | null>(null)
  const [marks, setMarks] = useState<MarksWithExam[]>([])
  const [loading, setLoading] = useState(true)
  const [expandedExam, setExpandedExam] = useState<string | null>(null)
  const [parentId, setParentId] = useState<string | null>(null)
  const supabase = createClient()

  useEffect(() => {
    loadStudents()
  }, [])

  useEffect(() => {
    if (selectedStudent) {
      loadMarks()
    }
  }, [selectedStudent])

  async function loadStudents() {
    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) return

      setParentId(user.id)
      const cacheKey = `offline:parent-students:${user.id}`
      const cached = await readOfflineCache<Profile[]>(cacheKey)
      if (cached && cached.length > 0) {
        setStudents(cached)
        if (!selectedStudent) {
          setSelectedStudent(cached[0].id)
        }
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      const { data: links } = await supabase
        .from('parent_student')
        .select('student_id')
        .eq('parent_id', user.id)

      if (!links || links.length === 0) {
        setLoading(false)
        return
      }

      const studentIds = links.map((l: { student_id: string }) => l.student_id)
      const { data: studentProfiles } = await supabase
        .from('profiles')
        .select('*')
        .in('id', studentIds)

      if (studentProfiles) {
        setStudents(studentProfiles as Profile[])
        if (studentProfiles.length > 0) {
          setSelectedStudent(studentProfiles[0].id)
        }
        await writeOfflineCache(cacheKey, studentProfiles as Profile[], 30 * 60 * 1000)
      }
    } catch (error) {
      console.error('Error loading students:', error)
    } finally {
      setLoading(false)
    }
  }

  async function loadMarks() {
    if (!selectedStudent) return

    const cacheKey = parentId
      ? `offline:parent-results:${parentId}:${selectedStudent}`
      : null
    if (cacheKey) {
      const cached = await readOfflineCache<MarksWithExam[]>(cacheKey)
      if (cached && cached.length > 0) {
        setMarks(cached)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }
    }

    const { data } = await supabase
      .from('marks')
      .select('*, exam:exams(name, description, total_marks, exam_date, batch:batches(name))')
      .eq('student_id', selectedStudent)
      .order('created_at', { ascending: false })

    if (data) {
      const nextMarks = data as MarksWithExam[]
      setMarks(nextMarks)
      if (cacheKey) {
        await writeOfflineCache(cacheKey, nextMarks, 20 * 60 * 1000)
      }
    }
  }

  function getGradeColor(percentage: number) {
    if (percentage >= 90) return 'text-emerald-400'
    if (percentage >= 80) return 'text-green-400'
    if (percentage >= 70) return 'text-blue-400'
    if (percentage >= 60) return 'text-amber-400'
    if (percentage >= 40) return 'text-orange-400'
    return 'text-red-400'
  }

  function getGradeBg(percentage: number) {
    if (percentage >= 90) return 'bg-emerald-500/10 border-emerald-500/30'
    if (percentage >= 80) return 'bg-green-500/10 border-green-500/30'
    if (percentage >= 70) return 'bg-blue-500/10 border-blue-500/30'
    if (percentage >= 60) return 'bg-amber-500/10 border-amber-500/30'
    if (percentage >= 40) return 'bg-orange-500/10 border-orange-500/30'
    return 'bg-red-500/10 border-red-500/30'
  }

  function getLetterGrade(percentage: number) {
    if (percentage >= 90) return 'A+'
    if (percentage >= 80) return 'A'
    if (percentage >= 70) return 'B+'
    if (percentage >= 60) return 'B'
    if (percentage >= 50) return 'C'
    if (percentage >= 40) return 'D'
    return 'F'
  }

  const averagePercentage = marks.length > 0
    ? marks.reduce((acc, m) => acc + (m.score / (m.exam?.total_marks || 100)) * 100, 0) / marks.length
    : 0

  const highestScore = marks.length > 0
    ? Math.max(...marks.map(m => (m.score / (m.exam?.total_marks || 100)) * 100))
    : 0

  const lowestScore = marks.length > 0
    ? Math.min(...marks.map(m => (m.score / (m.exam?.total_marks || 100)) * 100))
    : 0

  if (loading) {
    return (
      <div className="min-h-screen flex items-center justify-center">
        <div className="animate-spin rounded-full h-12 w-12 border-t-2 border-b-2 border-amber-500"></div>
      </div>
    )
  }

  if (students.length === 0) {
    return (
      <div className="min-h-screen flex items-center justify-center">
        <div className="text-center">
          <Eye className="w-16 h-16 text-slate-600 mx-auto mb-4" />
          <h2 className="text-2xl font-bold text-white mb-2">No Students Linked</h2>
          <p className="text-slate-400">Contact the administrator to link your account.</p>
        </div>
      </div>
    )
  }

  return (
    <div className="space-y-8">
      {/* Header */}
      <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
        <div>
          <h1 className="text-3xl font-bold text-white flex items-center gap-3">
            <div className="p-2 rounded-xl bg-gradient-to-br from-blue-400/20 to-cyan-500/20">
              <BookOpen className="w-8 h-8 text-blue-400" />
            </div>
            Exam Results
          </h1>
          <p className="text-slate-400 mt-1">View your child&apos;s exam scores and progress</p>
        </div>

        {students.length > 1 && (
          <SelectField
            value={selectedStudent || ''}
            onChange={(e) => setSelectedStudent(e.target.value)}
            className="w-full sm:w-auto bg-slate-800/50 border-slate-700 text-white focus-visible:ring-amber-500"
          >
            {students.map(s => (
              <option key={s.id} value={s.id}>{s.full_name}</option>
            ))}
          </SelectField>
        )}
      </div>

      {/* Stats */}
      <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
        <div className="p-4 rounded-xl bg-slate-800/50 border border-slate-700/50">
          <div className="flex items-center gap-2 mb-2">
            <BookOpen className="w-5 h-5 text-blue-400" />
            <span className="text-sm text-slate-400">Total Exams</span>
          </div>
          <p className="text-2xl font-bold text-white">{marks.length}</p>
        </div>
        <div className="p-4 rounded-xl bg-slate-800/50 border border-slate-700/50">
          <div className="flex items-center gap-2 mb-2">
            <Trophy className="w-5 h-5 text-amber-400" />
            <span className="text-sm text-slate-400">Average</span>
          </div>
          <p className={`text-2xl font-bold ${getGradeColor(averagePercentage)}`}>
            {averagePercentage.toFixed(1)}%
          </p>
        </div>
        <div className="p-4 rounded-xl bg-slate-800/50 border border-slate-700/50">
          <div className="flex items-center gap-2 mb-2">
            <TrendingUp className="w-5 h-5 text-green-400" />
            <span className="text-sm text-slate-400">Highest</span>
          </div>
          <p className="text-2xl font-bold text-green-400">{highestScore.toFixed(1)}%</p>
        </div>
        <div className="p-4 rounded-xl bg-slate-800/50 border border-slate-700/50">
          <div className="flex items-center gap-2 mb-2">
            <TrendingDown className="w-5 h-5 text-red-400" />
            <span className="text-sm text-slate-400">Lowest</span>
          </div>
          <p className="text-2xl font-bold text-red-400">{lowestScore.toFixed(1)}%</p>
        </div>
      </div>

      {/* Results List */}
      <div
        className="space-y-4"
        style={{ contentVisibility: 'auto', containIntrinsicSize: '1px 600px' }}
      >
        {marks.length > 0 ? (
          marks.map((mark) => {
            const totalMarks = mark.exam?.total_marks || 100
            const percentage = (mark.score / totalMarks) * 100
            const isExpanded = expandedExam === mark.id

            return (
              <div
                key={mark.id}
                className={`rounded-2xl border transition-all ${getGradeBg(percentage)}`}
              >
                <Button
                  type="button"
                  variant="ghost"
                  onClick={() => setExpandedExam(isExpanded ? null : mark.id)}
                  className="w-full h-auto rounded-2xl p-4 flex items-center justify-between text-left gap-4"
                >
                  <div className="flex items-center gap-4">
                    <div className={`w-12 h-12 rounded-xl flex items-center justify-center font-bold text-lg ${getGradeColor(percentage)} bg-slate-900/50`}>
                      {getLetterGrade(percentage)}
                    </div>
                    <div>
                      <h3 className="font-semibold text-white">{mark.exam?.name || 'Exam'}</h3>
                      <div className="flex items-center gap-2 text-sm text-slate-400">
                        <span>{mark.exam?.batch?.name || 'Batch'}</span>
                        <span>•</span>
                        <span>
                          {mark.exam?.exam_date 
                            ? new Date(mark.exam.exam_date).toLocaleDateString('en-IN', {
                                day: 'numeric',
                                month: 'short',
                                year: 'numeric'
                              })
                            : 'Date unknown'}
                        </span>
                      </div>
                    </div>
                  </div>
                  <div className="flex items-center gap-4">
                    <div className="text-right">
                      <p className={`text-xl font-bold ${getGradeColor(percentage)}`}>
                        {mark.score}/{totalMarks}
                      </p>
                      <p className="text-sm text-slate-400">{percentage.toFixed(1)}%</p>
                    </div>
                    <ChevronDown className={`w-5 h-5 text-slate-400 transition-transform ${isExpanded ? 'rotate-180' : ''}`} />
                  </div>
                </Button>

                {isExpanded && (
                  <div className="px-4 pb-4 border-t border-slate-700/30">
                    <div className="pt-4 space-y-3">
                      {/* Progress Bar */}
                      <div>
                        <div className="flex items-center justify-between text-sm mb-2">
                          <span className="text-slate-400">Score</span>
                          <span className={getGradeColor(percentage)}>{percentage.toFixed(1)}%</span>
                        </div>
                        <div className="w-full h-3 bg-slate-900/50 rounded-full overflow-hidden">
                          <div 
                            className={`h-full rounded-full transition-all ${
                              percentage >= 80 ? 'bg-green-500' :
                              percentage >= 60 ? 'bg-blue-500' :
                              percentage >= 40 ? 'bg-amber-500' : 'bg-red-500'
                            }`}
                            style={{ width: `${percentage}%` }}
                          />
                        </div>
                      </div>

                      {/* Description */}
                      {mark.exam?.description && (
                        <div>
                          <p className="text-sm text-slate-400">Description</p>
                          <p className="text-white">{mark.exam.description}</p>
                        </div>
                      )}

                      {/* Remarks */}
                      {mark.remarks && (
                        <div className="p-3 rounded-xl bg-slate-900/50">
                          <p className="text-sm text-slate-400 mb-1">Teacher&apos;s Remarks</p>
                          <p className="text-white">{mark.remarks}</p>
                        </div>
                      )}
                    </div>
                  </div>
                )}
              </div>
            )
          })
        ) : (
          <div className="p-12 rounded-2xl bg-slate-800/50 border border-slate-700/50 text-center">
            <BookOpen className="w-12 h-12 text-slate-600 mx-auto mb-4" />
            <p className="text-slate-400">No exam results available yet</p>
          </div>
        )}
      </div>

      {/* Read-Only Notice */}
      <div className="p-4 rounded-xl bg-amber-500/10 border border-amber-500/20 flex items-center gap-3">
        <Eye className="w-5 h-5 text-amber-400" />
        <p className="text-sm text-slate-400">
          This is a read-only view. Contact the tuition center for any result queries.
        </p>
      </div>
    </div>
  )
}
