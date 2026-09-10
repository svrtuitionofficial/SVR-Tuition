'use client'

import { useState, useEffect, useCallback, useMemo } from 'react'
import { useParams, useRouter } from 'next/navigation'
import { Card, CardContent } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { createClient } from '@/lib/supabase/client'
import { ArrowLeft, FileText, Download, CheckCircle, Clock, User, Image as ImageIcon, File, Search } from 'lucide-react'
import { TestPaper, TestSubmission, Profile, Batch } from '@/types/database'
import { toast } from 'sonner'

interface SubmissionWithStudent extends TestSubmission {
  student?: Profile
}

export default function TestSubmissionsPage() {
  const params = useParams()
  const router = useRouter()
  const supabase = useMemo(() => createClient(), [])
  const testPaperId = params.id as string

  const [testPaper, setTestPaper] = useState<TestPaper & { batch?: Batch } | null>(null)
  const [submissions, setSubmissions] = useState<SubmissionWithStudent[]>([])
  const [loading, setLoading] = useState(true)
  const [searchQuery, setSearchQuery] = useState('')
  const [gradingSubmission, setGradingSubmission] = useState<string | null>(null)
  const [gradeInput, setGradeInput] = useState('')
  const [feedbackInput, setFeedbackInput] = useState('')

  const fetchData = useCallback(async () => {
    // Fetch test paper
    const { data: paper } = await supabase
      .from('test_papers')
      .select('*')
      .eq('id', testPaperId)
      .single()

    if (paper) {
      // Fetch batch separately if needed
      if (paper.batch_id) {
        const { data: batch } = await supabase
          .from('batches')
          .select('*')
          .eq('id', paper.batch_id)
          .single()
        setTestPaper({ ...paper, batch: batch || undefined })
      } else {
        setTestPaper(paper)
      }
    }

    // Fetch submissions
    const { data: submissionsData } = await supabase
      .from('test_submissions')
      .select('*')
      .eq('test_paper_id', testPaperId)
      .order('submitted_at', { ascending: false })

    if (submissionsData && submissionsData.length > 0) {
      // Fetch student profiles for all submissions
      const studentIds = [...new Set(submissionsData.map((s: TestSubmission) => s.student_id))]
      const { data: profiles } = await supabase
        .from('profiles')
        .select('*')
        .in('id', studentIds)

      const profileMap = new Map((profiles || []).map((p: Profile) => [p.id, p]))
      
      const submissionsWithStudents = submissionsData.map((sub: TestSubmission) => ({
        ...sub,
        student: profileMap.get(sub.student_id) || undefined,
      }))
      setSubmissions(submissionsWithStudents)
    }

    setLoading(false)
  }, [supabase, testPaperId])

  useEffect(() => {
    fetchData()
  }, [fetchData])

  const handleGrade = useCallback(async (submissionId: string) => {
    if (!gradeInput.trim()) {
      toast.error('Please enter a grade')
      return
    }

    try {
      const { data: { user } } = await supabase.auth.getUser()
      
      const { error } = await supabase
        .from('test_submissions')
        .update({
          grade: gradeInput,
          feedback: feedbackInput || null,
          graded_by: user?.id,
          graded_at: new Date().toISOString(),
        })
        .eq('id', submissionId)

      if (error) throw error

      toast.success('Submission graded successfully!')
      setGradingSubmission(null)
      setGradeInput('')
      setFeedbackInput('')
      fetchData()
    } catch (error) {
      console.error('Grade error:', error)
      toast.error('Failed to save grade')
    }
  }, [supabase, gradeInput, feedbackInput, fetchData])

  // Memoize filtered submissions to avoid recalculation on every render
  const filteredSubmissions = useMemo(() => 
    submissions.filter(sub => 
      sub.student?.full_name?.toLowerCase().includes(searchQuery.toLowerCase()) ||
      sub.student?.email?.toLowerCase().includes(searchQuery.toLowerCase())
    ), [submissions, searchQuery])

  // Memoize stats to avoid recalculation
  const stats = useMemo(() => ({
    total: submissions.length,
    graded: submissions.filter(s => s.grade).length,
    pending: submissions.filter(s => !s.grade).length,
  }), [submissions])

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-100">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-emerald-600"></div>
      </div>
    )
  }

  if (!testPaper) {
    return (
      <div className="text-center py-12">
        <p className="text-gray-500">Test paper not found</p>
        <Button onClick={() => router.back()} className="mt-4">
          Go Back
        </Button>
      </div>
    )
  }

  return (
    <div className="space-y-6">
      {/* Header */}
      <div className="flex items-start gap-4">
        <Button
          variant="outline"
          size="sm"
          onClick={() => router.back()}
          className="shrink-0"
        >
          <ArrowLeft className="h-4 w-4 mr-2" />
          Back
        </Button>
        <div className="flex-1 min-w-0">
          <h1 className="text-2xl lg:text-3xl font-bold text-gray-900 dark:text-white truncate">
            {testPaper.title}
          </h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1 text-sm lg:text-base">
            {testPaper.batch?.name} • {new Date(testPaper.test_date).toLocaleDateString()}
          </p>
        </div>
      </div>

      {/* Stats */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-4">
        <Card>
          <CardContent className="p-4">
            <div className="text-2xl font-bold text-gray-900 dark:text-white">
              {stats.total}
            </div>
            <p className="text-sm text-gray-500">Total Submissions</p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <div className="text-2xl font-bold text-green-600">
              {stats.graded}
            </div>
            <p className="text-sm text-gray-500">Graded</p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <div className="text-2xl font-bold text-yellow-600">
              {stats.pending}
            </div>
            <p className="text-sm text-gray-500">Pending Review</p>
          </CardContent>
        </Card>
        <Card>
          <CardContent className="p-4">
            <a
              href={`/api/test-papers/${testPaper.id}/view`}
              target="_blank"
              rel="noopener noreferrer"
              className="flex items-center gap-2 text-indigo-600 hover:text-indigo-700"
            >
              <Download className="h-5 w-5" />
              <span className="text-sm font-medium">View Paper</span>
            </a>
          </CardContent>
        </Card>
      </div>

      {/* Search */}
      <div className="relative max-w-md">
        <Search className="absolute left-3 top-1/2 -translate-y-1/2 h-4 w-4 text-gray-400" />
        <Input
          placeholder="Search students..."
          value={searchQuery}
          onChange={(e) => setSearchQuery(e.target.value)}
          className="pl-10"
        />
      </div>

      {/* Submissions List */}
      {filteredSubmissions.length === 0 ? (
        <Card>
          <CardContent className="text-center py-12">
            <FileText className="h-12 w-12 mx-auto mb-4 text-gray-400" />
            <p className="text-gray-500">
              {submissions.length === 0 
                ? 'No submissions yet' 
                : 'No matching submissions found'}
            </p>
          </CardContent>
        </Card>
      ) : (
        <div className="space-y-4">
          {filteredSubmissions.map(submission => (
            <Card key={submission.id}>
              <CardContent className="p-4">
                <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-4">
                  {/* Student Info */}
                  <div className="flex items-center gap-3">
                    <div className="w-10 h-10 rounded-full bg-emerald-100 dark:bg-emerald-900/30 flex items-center justify-center shrink-0">
                      <User className="h-5 w-5 text-emerald-600 dark:text-emerald-400" />
                    </div>
                    <div className="min-w-0">
                      <h4 className="font-medium text-gray-900 dark:text-white truncate">
                        {submission.student?.full_name || 'Unknown Student'}
                      </h4>
                      <p className="text-sm text-gray-500 truncate">
                        {submission.student?.email}
                      </p>
                    </div>
                  </div>

                  {/* Submission Info */}
                  <div className="flex flex-wrap items-center gap-3 text-sm">
                    <span className="flex items-center gap-1 text-gray-500">
                      {submission.file_name?.endsWith('.pdf') ? (
                        <File className="h-4 w-4" />
                      ) : (
                        <ImageIcon className="h-4 w-4" />
                      )}
                      {submission.file_name}
                    </span>
                    <span className="flex items-center gap-1 text-gray-500">
                      <Clock className="h-4 w-4" />
                      {new Date(submission.submitted_at).toLocaleDateString('en-US', {
                        month: 'short',
                        day: 'numeric',
                        hour: '2-digit',
                        minute: '2-digit',
                      })}
                    </span>
                  </div>

                  {/* Actions */}
                  <div className="flex items-center gap-2">
                    <a
                      href={`/api/test-submissions/${submission.id}/view`}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="flex items-center gap-2 px-4 py-2 bg-indigo-600 text-white rounded-lg hover:bg-indigo-700 transition-colors text-sm"
                    >
                      <Download className="h-4 w-4" />
                      View
                    </a>
                    
                    {submission.grade ? (
                      <div className="flex items-center gap-2">
                        <span className="px-3 py-2 bg-green-100 dark:bg-green-900/30 text-green-700 dark:text-green-300 rounded-lg font-medium">
                          {submission.grade}
                        </span>
                        <Button
                          variant="outline"
                          size="sm"
                          onClick={() => {
                            setGradingSubmission(submission.id)
                            setGradeInput(submission.grade || '')
                            setFeedbackInput(submission.feedback || '')
                          }}
                        >
                          Edit
                        </Button>
                      </div>
                    ) : (
                      <Button
                        variant="outline"
                        onClick={() => setGradingSubmission(submission.id)}
                      >
                        <CheckCircle className="h-4 w-4 mr-2" />
                        Grade
                      </Button>
                    )}
                  </div>
                </div>

                {/* Grading Form */}
                {gradingSubmission === submission.id && (
                  <div className="mt-4 pt-4 border-t border-gray-200 dark:border-gray-700">
                    <div className="flex flex-col sm:flex-row gap-4">
                      <div className="flex-1">
                        <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                          Grade
                        </label>
                        <Input
                          placeholder="e.g., A+, 95%, Pass"
                          value={gradeInput}
                          onChange={(e) => setGradeInput(e.target.value)}
                        />
                      </div>
                      <div className="flex-1">
                        <label className="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-1">
                          Feedback (optional)
                        </label>
                        <Input
                          placeholder="Add feedback..."
                          value={feedbackInput}
                          onChange={(e) => setFeedbackInput(e.target.value)}
                        />
                      </div>
                      <div className="flex items-end gap-2">
                        <Button onClick={() => handleGrade(submission.id)}>
                          Save
                        </Button>
                        <Button
                          variant="outline"
                          onClick={() => {
                            setGradingSubmission(null)
                            setGradeInput('')
                            setFeedbackInput('')
                          }}
                        >
                          Cancel
                        </Button>
                      </div>
                    </div>
                  </div>
                )}

                {/* Existing Feedback */}
                {submission.feedback && gradingSubmission !== submission.id && (
                  <div className="mt-3 pt-3 border-t border-gray-200 dark:border-gray-700">
                    <p className="text-sm text-gray-600 dark:text-gray-400">
                      <span className="font-medium">Feedback:</span> {submission.feedback}
                    </p>
                  </div>
                )}
              </CardContent>
            </Card>
          ))}
        </div>
      )}
    </div>
  )
}
