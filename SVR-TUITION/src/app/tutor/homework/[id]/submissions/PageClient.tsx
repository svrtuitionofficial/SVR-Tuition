'use client'

import { useState, useEffect } from 'react'
import { useParams } from 'next/navigation'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { createClient } from '@/lib/supabase/client'
import { toast } from 'sonner'
import { FileText, Download, CheckCircle, Clock, User, MessageSquare, Save } from 'lucide-react'
import { Homework, Profile } from '@/types/database'

interface Submission {
  id: string
  homework_id: string
  student_id: string
  file_url: string | null
  submitted_at: string
  grade: string | null
  feedback: string | null
  graded_at: string | null
  student?: Profile
}

const SCORE_FORMAT_REGEX = /^\d{1,3}\/\d{1,3}$/
const SIMPLE_PERCENT_REGEX = /^\d{1,3}$/

function normalizeScoreFormat(value: string): string | null {
  const trimmed = value.trim()
  if (!trimmed) return ''

  if (SCORE_FORMAT_REGEX.test(trimmed)) {
    const [earnedRaw, totalRaw] = trimmed.split('/')
    const earned = Number(earnedRaw)
    const total = Number(totalRaw)

    if (!Number.isFinite(earned) || !Number.isFinite(total)) return null
    if (total <= 0) return null
    if (earned < 0) return null
    if (earned > total) return null

    return `${earned}/${total}`
  }

  // Mobile numeric keyboards often hide '/'. Accept plain score and normalize to /100.
  if (SIMPLE_PERCENT_REGEX.test(trimmed)) {
    const score = Number(trimmed)
    if (score < 0 || score > 100) return null
    return `${score}/100`
  }

  return null
}

export default function HomeworkSubmissionsPage() {
  const params = useParams()
  const homeworkId = params.id as string
  const supabase = createClient()
  
  const [homework, setHomework] = useState<Homework | null>(null)
  const [submissions, setSubmissions] = useState<Submission[]>([])
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState<string | null>(null)
  const [grades, setGrades] = useState<Record<string, { grade: string; feedback: string }>>({})

  useEffect(() => {
    fetchData()
  }, [homeworkId])

  async function fetchData() {
    // Fetch homework details
    const { data: hw } = await supabase
      .from('homework')
      .select('*')
      .eq('id', homeworkId)
      .single()

    setHomework(hw)

    // Fetch submissions
    const { data: subs } = await supabase
      .from('homework_submissions')
      .select('*')
      .eq('homework_id', homeworkId)
      .order('submitted_at', { ascending: false })

    if (subs && subs.length > 0) {
      // Fetch student profiles
      const studentIds = subs.map((s: { student_id: string }) => s.student_id)
      const { data: profiles } = await supabase
        .from('profiles')
        .select('*')
        .in('id', studentIds)

      const profileMap = new Map((profiles || []).map((p: Profile) => [p.id, p]))
      
      const subsWithStudents = subs.map((s: { id: string; homework_id: string; student_id: string; file_url: string | null; submitted_at: string; grade: string | null; feedback: string | null; graded_at: string | null }) => ({
        ...s,
        student: profileMap.get(s.student_id),
      }))
      
      setSubmissions(subsWithStudents)

      // Initialize grades state
      const initialGrades: Record<string, { grade: string; feedback: string }> = {}
      subs.forEach((s: { id: string; grade: string | null; feedback: string | null }) => {
        initialGrades[s.id] = {
          grade: s.grade || '',
          feedback: s.feedback || '',
        }
      })
      setGrades(initialGrades)
    }

    setLoading(false)
  }

  async function saveGrade(submissionId: string) {
    setSaving(submissionId)
    
    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) throw new Error('Not authenticated')

      const gradeData = grades[submissionId]
      const normalizedGrade = normalizeScoreFormat(gradeData.grade)

      if (normalizedGrade === null) {
        toast.error('Enter grade as 80 or 80/100')
        setSaving(null)
        return
      }
      
      const { error } = await supabase
        .from('homework_submissions')
        .update({
          grade: normalizedGrade || null,
          feedback: gradeData.feedback || null,
          graded_by: user.id,
          graded_at: new Date().toISOString(),
        })
        .eq('id', submissionId)

      if (error) throw error
      
      toast.success('Grade saved')
      fetchData()
    } catch (error) {
      console.error('Save error:', error)
      toast.error('Failed to save grade')
    }

    setSaving(null)
  }

  function updateGrade(submissionId: string, field: 'grade' | 'feedback', value: string) {
    setGrades(prev => ({
      ...prev,
      [submissionId]: {
        ...prev[submissionId],
        [field]: value,
      },
    }))
  }

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-[400px]">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-indigo-600"></div>
      </div>
    )
  }

  if (!homework) {
    return (
      <div className="text-center py-12">
        <p className="text-gray-500">Homework not found</p>
      </div>
    )
  }

  return (
    <div className="space-y-6">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-emerald-50 via-white to-cyan-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-emerald-500/10 blur-3xl" />
        <div className="absolute -left-8 -bottom-8 h-32 w-32 rounded-full bg-cyan-500/10 blur-3xl" />
        <div className="relative">
          <a href="/tutor/homework" className="inline-flex text-sm font-medium text-emerald-700 transition-colors hover:text-emerald-800 dark:text-emerald-300 dark:hover:text-emerald-200">
            ← Back to Homework
          </a>
          <h1 className="mt-2 text-3xl font-semibold tracking-tight text-slate-900 dark:text-slate-100 lg:text-4xl">{homework.title}</h1>
          <p className="mt-2 text-sm text-slate-600 dark:text-slate-300 lg:text-base">
            {submissions.length} submissions received
          </p>
        </div>
      </section>

      {/* Homework Details */}
      <Card>
        <CardContent className="pt-6">
          <div className="flex flex-wrap gap-4 text-sm">
            {homework.description && (
              <p className="w-full text-gray-600 dark:text-gray-400">{homework.description}</p>
            )}
            {homework.due_date && (
              <span className="flex items-center gap-1 text-gray-500">
                <Clock className="h-4 w-4" />
                Due: {new Date(homework.due_date).toLocaleDateString()}
              </span>
            )}
            {homework.file_url && (
              <a
                href={`/api/tutor/homework/${homework.id}/material`}
                target="_blank"
                rel="noopener noreferrer"
                className="flex items-center gap-1 text-indigo-600 hover:underline"
              >
                <FileText className="h-4 w-4" />
                View Assignment File
              </a>
            )}
          </div>
        </CardContent>
      </Card>

      {/* Submissions */}
      {submissions.length === 0 ? (
        <Card>
          <CardContent className="text-center py-12">
            <FileText className="h-12 w-12 mx-auto mb-4 text-gray-400" />
            <p className="text-gray-500">No submissions yet</p>
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-4">
          {submissions.map(sub => (
            <Card key={sub.id}>
              <CardContent className="pt-6">
                <div className="flex flex-col lg:flex-row lg:items-start gap-4">
                  {/* Student Info */}
                  <div className="flex items-center gap-3 lg:w-1/4">
                    <div className="p-2 bg-gray-100 dark:bg-gray-800 rounded-full">
                      <User className="h-5 w-5 text-gray-500" />
                    </div>
                    <div>
                      <p className="font-medium text-gray-900 dark:text-white">
                        {sub.student?.full_name || 'Unknown'}
                      </p>
                      <p className="text-sm text-gray-500">{sub.student?.email}</p>
                      <p className="text-xs text-gray-400 mt-1">
                        Submitted: {new Date(sub.submitted_at).toLocaleString()}
                      </p>
                    </div>
                  </div>

                  {/* Submission */}
                  <div className="lg:w-1/4">
                    {sub.file_url ? (
                      <a
                        href={`/api/tutor/homework/submissions/${sub.id}/view`}
                        target="_blank"
                        rel="noopener noreferrer"
                        className="inline-flex items-center gap-2 px-4 py-2 bg-indigo-100 dark:bg-indigo-900/30 text-indigo-700 dark:text-indigo-400 rounded-lg hover:bg-indigo-200 dark:hover:bg-indigo-900/50"
                      >
                        <Download className="h-4 w-4" />
                        Download Submission
                      </a>
                    ) : (
                      <span className="text-gray-500">No file submitted</span>
                    )}
                  </div>

                  {/* Grading */}
                  <div className="flex-1 space-y-3">
                    <div className="flex gap-3">
                      <div className="w-24">
                        <label className="text-xs text-gray-500">Grade</label>
                        <Input
                          value={grades[sub.id]?.grade || ''}
                          onChange={(e) => updateGrade(sub.id, 'grade', e.target.value)}
                          placeholder="80 or 80/100"
                          inputMode="text"
                          className="mt-1"
                        />
                      </div>
                      <div className="flex-1">
                        <label className="text-xs text-gray-500">Feedback</label>
                        <Input
                          value={grades[sub.id]?.feedback || ''}
                          onChange={(e) => updateGrade(sub.id, 'feedback', e.target.value)}
                          placeholder="Optional feedback..."
                          className="mt-1"
                        />
                      </div>
                      <div className="flex items-end">
                        <Button
                          onClick={() => saveGrade(sub.id)}
                          disabled={saving === sub.id}
                          size="sm"
                        >
                          <Save className="h-4 w-4 mr-1" />
                          {saving === sub.id ? 'Saving...' : 'Save'}
                        </Button>
                      </div>
                    </div>
                    
                    {sub.graded_at && (
                      <p className="text-xs text-green-600 flex items-center gap-1">
                        <CheckCircle className="h-3 w-3" />
                        Graded on {new Date(sub.graded_at).toLocaleDateString()}
                      </p>
                    )}
                  </div>
                </div>
              </CardContent>
            </Card>
          ))}
        </div>
      )}
    </div>
  )
}
