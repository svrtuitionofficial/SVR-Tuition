'use client'

import Link from 'next/link'
import { useParams } from 'next/navigation'
import { useEffect, useMemo, useState } from 'react'
import {
  AlertTriangle,
  ArrowLeft,
  Award,
  ExternalLink,
  Eye,
  FileText,
  Calendar,
  BookOpen,
  Download,
  Paperclip,
  Upload,
  CheckCircle2
} from 'lucide-react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { m } from '@/lib/motion'
import { useVibration } from '@/hooks/use-vibration'

type HomeworkRecord = {
  id: string
  title: string
  description: string | null
  batch_id: string
  student_id: string | null
  due_date: string | null
  file_url: string | null
  homework_type?: string
  batch?: {
    id: string
    name: string
    subject: string
  }
}

type SubmissionEvaluation = {
  id: string
  grade: string | null
  feedback: string | null
  corrected_file_url: string | null
  corrected_file_name: string | null
  graded_at: string | null
}

export default function StudentHomeworkMaterialPage() {
  const params = useParams<{ id: string }>()
  const homeworkId = params.id
  const supabase = useMemo(() => createClient(), [])
  const { lightClick } = useVibration()

  const [loading, setLoading] = useState(true)
  const [homework, setHomework] = useState<HomeworkRecord | null>(null)
  const [submission, setSubmission] = useState<SubmissionEvaluation | null>(null)
  const [error, setError] = useState<string | null>(null)

  const materialRouteUrl = useMemo(() => {
    if (!homeworkId) return null
    return `/api/student/homework/${homeworkId}/material`
  }, [homeworkId])

  useEffect(() => {
    async function loadHomeworkMaterial() {
      setLoading(true)
      setError(null)

      try {
        const {
          data: { user },
        } = await supabase.auth.getUser()

        if (!user) {
          setError('Please sign in to view this assignment.')
          setLoading(false)
          return
        }

        const { data: homeworkData, error: homeworkError } = await supabase
          .from('homework')
          .select('id, title, description, batch_id, student_id, due_date, file_url, homework_type')
          .eq('id', homeworkId)
          .single()

        if (homeworkError || !homeworkData) {
          setError('Assignment not found.')
          setLoading(false)
          return
        }

        if (homeworkData.student_id && homeworkData.student_id !== user.id) {
          setError('You are not authorized to view this assignment.')
          setLoading(false)
          return
        }

        if (!homeworkData.student_id) {
          const { data: enrollment } = await supabase
            .from('enrollments')
            .select('id')
            .eq('student_id', user.id)
            .eq('batch_id', homeworkData.batch_id)
            .eq('is_active', true)
            .maybeSingle()

          if (!enrollment) {
            setError('You are not authorized to view this assignment.')
            setLoading(false)
            return
          }
        }

        const [{ data: batchData }, { data: subData }] = await Promise.all([
          supabase
            .from('batches')
            .select('id, name, subject')
            .eq('id', homeworkData.batch_id)
            .maybeSingle(),
          supabase
            .from('homework_submissions')
            .select('id, grade, feedback, corrected_file_url, corrected_file_name, graded_at')
            .eq('homework_id', homeworkId)
            .eq('student_id', user.id)
            .maybeSingle(),
        ])

        setHomework({
          ...(homeworkData as HomeworkRecord),
          batch: batchData || undefined,
        })
        setSubmission((subData as SubmissionEvaluation | null) ?? null)
      } catch (loadError) {
        setError(loadError instanceof Error ? loadError.message : 'Failed to load assignment material.')
      } finally {
        setLoading(false)
      }
    }

    if (homeworkId) {
      void loadHomeworkMaterial()
    }
  }, [homeworkId, supabase])

  if (loading) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[60vh] space-y-4">
        <m.div
          animate={{ rotate: 360 }}
          transition={{ duration: 1.2, repeat: Infinity, ease: 'linear' }}
          className="w-12 h-12 border-[3px] border-amber-600/20 border-t-amber-600 rounded-full"
        />
        <p className="text-sm font-semibold text-slate-500 animate-pulse">Loading assignment material...</p>
      </div>
    )
  }

  if (error || !homework) {
    return (
      <div className="max-w-xl mx-auto space-y-4 px-2 py-4">
        <Link
          href="/student/homework"
          onClick={() => lightClick()}
          className="inline-flex items-center gap-2 text-xs font-bold text-amber-600 hover:text-amber-700 transition-colors"
        >
          <ArrowLeft className="h-4 w-4" />
          Back to Homework
        </Link>

        <div className="rounded-[28px] border border-rose-200 dark:border-rose-900/60 bg-white dark:bg-slate-900 p-8 text-center space-y-3 shadow-md">
          <div className="w-12 h-12 rounded-2xl bg-rose-50 dark:bg-rose-950/60 text-rose-600 mx-auto flex items-center justify-center">
            <AlertTriangle className="h-6 w-6" />
          </div>
          <h2 className="text-base font-bold text-slate-900 dark:text-white">Unable to open assignment</h2>
          <p className="text-xs text-rose-600 dark:text-rose-400 max-w-xs mx-auto">
            {error || 'The requested assignment is not accessible.'}
          </p>
        </div>
      </div>
    )
  }

  return (
    <div className="max-w-4xl mx-auto space-y-4 pb-16 px-1 sm:px-3">
      {/* Top Bar Navigation */}
      <div className="flex items-center justify-between gap-3">
        <Link
          href="/student/homework"
          onClick={() => lightClick()}
          className="inline-flex items-center gap-2 text-xs font-bold px-3 py-1.5 rounded-xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-slate-700 dark:text-slate-300 hover:text-amber-600 shadow-xs transition-colors"
        >
          <ArrowLeft className="h-4 w-4" />
          <span>Back to Homework</span>
        </Link>

        {materialRouteUrl && homework.file_url && (
          <Button asChild size="sm" variant="outline" className="rounded-xl text-xs gap-1.5 font-bold">
            <a href={materialRouteUrl} target="_blank" rel="noopener noreferrer">
              <ExternalLink className="h-3.5 w-3.5" />
              Open In Fullscreen
            </a>
          </Button>
        )}
      </div>

      {/* Header Info Card */}
      <div className="rounded-[26px] border border-slate-200/80 dark:border-slate-800 bg-white dark:bg-slate-900 p-5 shadow-[0_4px_24px_-4px_rgba(0,0,0,0.03)] space-y-2">
        <div className="flex flex-wrap items-center gap-2">
          {homework.batch && (
            <span className="text-xs font-bold text-slate-500 dark:text-slate-400">
              {homework.batch.name} • {homework.batch.subject}
            </span>
          )}

          <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[10px] font-extrabold uppercase tracking-wider bg-amber-50 dark:bg-amber-950/70 text-amber-700 dark:text-amber-300 border border-amber-200/60 dark:border-amber-900/50">
            {homework.homework_type === 'write' ? '✍️ Written Task' : '📖 Self-Study'}
          </span>

          {homework.due_date && (
            <span className="inline-flex items-center gap-1 text-xs font-semibold text-slate-600 dark:text-slate-400">
              <Calendar className="w-3.5 h-3.5 text-amber-500" />
              Due: {new Date(homework.due_date).toLocaleDateString()}
            </span>
          )}
        </div>

        <h1 className="text-xl sm:text-2xl font-extrabold text-slate-900 dark:text-white tracking-tight">
          {homework.title}
        </h1>

        {homework.description && (
          <p className="text-xs sm:text-sm text-slate-600 dark:text-slate-400 leading-relaxed pt-1">
            {homework.description}
          </p>
        )}
      </div>

      {/* Tutor Evaluation & Corrected File */}
      {submission && (submission.grade || submission.feedback || submission.corrected_file_url) && (
        <div className="rounded-[26px] border border-emerald-200/80 dark:border-emerald-900/50 bg-emerald-50/70 dark:bg-emerald-950/30 p-5 space-y-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <span className="inline-flex items-center gap-1.5 text-xs font-extrabold uppercase tracking-wider text-emerald-700 dark:text-emerald-300">
              <CheckCircle2 className="w-4 h-4" />
              Tutor Evaluation & Corrections
            </span>
            {submission.grade && (
              <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-lg bg-emerald-600 text-white text-xs font-extrabold">
                <Award className="w-3.5 h-3.5" />
                Grade: {submission.grade}
              </span>
            )}
          </div>
          {submission.feedback && (
            <p className="text-xs sm:text-sm text-emerald-900 dark:text-emerald-200 bg-white/85 dark:bg-slate-900/70 p-3 rounded-2xl border border-emerald-100 dark:border-emerald-900/40 whitespace-pre-wrap">
              <strong>Correction Notes:</strong> {submission.feedback}
            </p>
          )}
          {submission.corrected_file_url && (
            <div className="flex flex-wrap items-center justify-between gap-2 rounded-2xl bg-white dark:bg-slate-900 px-3.5 py-2.5 border border-emerald-200 dark:border-emerald-800">
              <span className="inline-flex items-center gap-2 text-xs font-bold text-slate-800 dark:text-slate-200 truncate">
                <Paperclip className="w-4 h-4 text-emerald-600 shrink-0" />
                <span className="truncate">{submission.corrected_file_name || 'Corrected File'}</span>
              </span>
              <div className="flex items-center gap-2 shrink-0">
                <a
                  href={`/api/student/homework/submissions/${submission.id}/view?kind=corrected`}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="inline-flex items-center gap-1 px-2.5 py-1 rounded-xl bg-indigo-50 dark:bg-indigo-950/50 text-indigo-600 dark:text-indigo-400 text-xs font-bold hover:underline"
                >
                  <Eye className="w-3.5 h-3.5" />
                  View
                </a>
                <a
                  href={`/api/student/homework/submissions/${submission.id}/view?kind=corrected&mode=download`}
                  target="_blank"
                  rel="noopener noreferrer"
                  className="inline-flex items-center gap-1 px-2.5 py-1 rounded-xl bg-emerald-600 text-white text-xs font-bold hover:bg-emerald-700"
                >
                  <Download className="w-3.5 h-3.5" />
                  Download
                </a>
              </div>
            </div>
          )}
        </div>
      )}

      {/* Material Display Area */}
      {!homework.file_url || !materialRouteUrl ? (
        <div className="rounded-[26px] border border-slate-200/80 dark:border-slate-800 bg-white dark:bg-slate-900 p-10 text-center space-y-3">
          <div className="w-12 h-12 rounded-2xl bg-slate-100 dark:bg-slate-800 text-slate-400 mx-auto flex items-center justify-center">
            <FileText className="h-6 w-6" />
          </div>
          <h2 className="text-sm font-bold text-slate-700 dark:text-slate-300">
            No Attachment Attached
          </h2>
          <p className="text-xs text-slate-500 dark:text-slate-400 max-w-xs mx-auto">
            This assignment has no PDF or image attachment. Please refer to the description above or instructions given in class.
          </p>
        </div>
      ) : (
        <div className="rounded-[26px] border border-slate-200/80 dark:border-slate-800 bg-white dark:bg-slate-900 overflow-hidden shadow-sm">
          <div className="flex items-center justify-between px-5 py-3 border-b border-slate-100 dark:border-slate-800">
            <span className="text-xs font-bold text-slate-700 dark:text-slate-300 flex items-center gap-1.5">
              <FileText className="w-4 h-4 text-amber-500" />
              Assignment Material Document
            </span>
            <a
              href={materialRouteUrl}
              target="_blank"
              rel="noopener noreferrer"
              className="text-xs font-bold text-amber-600 hover:text-amber-700 flex items-center gap-1"
            >
              <Download className="w-3.5 h-3.5" />
              Download
            </a>
          </div>

          <div className="h-[70vh] w-full bg-slate-50 dark:bg-slate-950">
            <iframe
              title={`Assignment material for ${homework.title}`}
              src={materialRouteUrl}
              className="h-full w-full border-0"
              loading="lazy"
            />
          </div>
        </div>
      )}
    </div>
  )
}
