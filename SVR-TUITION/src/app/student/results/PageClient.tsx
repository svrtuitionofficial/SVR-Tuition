'use client'

import React, { useState, useEffect, useMemo, useCallback } from 'react'
import { createClient } from '@/lib/supabase/client'
import { m, AnimatePresence } from '@/lib/motion'
import { isStagingWhatsAppBlocked } from '@/lib/staging-guard'
import {
  Award,
  TrendingUp,
  TrendingDown,
  Calendar,
  BookOpen,
  School,
  CheckCircle2,
  XCircle,
  FileText,
  ClipboardCheck,
  FileImage,
  MessageSquare,
  ChevronRight,
  Eye,
  RefreshCw,
  Search,
  MoreVertical,
  X,
  ArrowUpRight,
  Percent,
  ListChecks,
  Share2,
  Atom,
  Calculator,
  Globe,
  Languages,
  Code,
  GraduationCap,
} from 'lucide-react'
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogDescription } from '@/components/ui/dialog'
import { Button } from '@/components/ui/button'
import { toast } from 'sonner'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { cn } from '@/lib/utils'
import {
  CATEGORY_META,
  PASS_MARK,
  computeExamStats,
  examResultCategory,
  filterResults,
  getSubjectMeta,
  groupHeader,
  groupKeyOf,
  numStr,
  parseGradeValue,
  resultShareText,
  sortGroupKeys,
  sortResults,
  type ExamStats,
  type ResultCategory,
  type ResultItem,
} from '@/lib/results-data'

interface ExamRow {
  id: string
  name: string
  exam_date: string
  total_marks: number | null
  category: string | null
  batch_id: string | null
}

interface TestPaperRow {
  id: string
  title: string
  test_date: string | null
  batch_id: string | null
}

interface HomeworkRow {
  id: string
  title: string
  due_date: string | null
  batch_id: string | null
}

const FILTERS: Array<{ v: ResultCategory | 'all'; label: string }> = [
  { v: 'all', label: 'All' },
  { v: 'tuition', label: 'Tuition' },
  { v: 'school', label: 'School' },
  { v: 'test', label: 'Test Papers' },
  { v: 'quiz', label: 'Quizzes' },
  { v: 'homework', label: 'Homework' },
]

function CategoryIcon({ icon, className }: { icon: (typeof CATEGORY_META)[ResultCategory]['icon']; className?: string }) {
  switch (icon) {
    case 'book':
      return <BookOpen className={className} />
    case 'school':
      return <School className={className} />
    case 'file':
      return <FileText className={className} />
    case 'clipboard':
      return <ClipboardCheck className={className} />
    default:
      return <ListChecks className={className} />
  }
}

function SubjectIcon({ icon, className }: { icon: ReturnType<typeof getSubjectMeta>['icon']; className?: string }) {
  switch (icon) {
    case 'atom':
      return <Atom className={className} />
    case 'calculator':
      return <Calculator className={className} />
    case 'book':
      return <BookOpen className={className} />
    case 'globe':
      return <Globe className={className} />
    case 'languages':
      return <Languages className={className} />
    case 'code':
      return <Code className={className} />
    default:
      return <GraduationCap className={className} />
  }
}

async function batchNames(supabase: ReturnType<typeof createClient>, ids: Array<string | null | undefined>): Promise<Map<string, string>> {
  const clean = [...new Set(ids.filter((x): x is string => Boolean(x)))]
  if (clean.length === 0) return new Map()
  const { data } = await supabase.from('batches').select('id, name').in('id', clean)
  return new Map(((data || []) as Array<{ id: string; name: string }>).map((b) => [b.id, b.name]))
}

export default function StudentResultsPage() {
  const supabase = useMemo(() => createClient(), [])
  const [results, setResults] = useState<ResultItem[]>([])
  const [stats, setStats] = useState<ExamStats | null>(null)
  const [loading, setLoading] = useState(true)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [filterCategory, setFilterCategory] = useState<ResultCategory | 'all'>('all')
  const [searchQuery, setSearchQuery] = useState('')
  const [selectedResult, setSelectedResult] = useState<ResultItem | null>(null)
  const [activeMenuId, setActiveMenuId] = useState<string | null>(null)
  const [studentName, setStudentName] = useState<string | null>(null)

  // Close popup menu on outside click
  useEffect(() => {
    const handleClickOutside = () => setActiveMenuId(null)
    if (activeMenuId) {
      window.addEventListener('click', handleClickOutside)
      return () => window.removeEventListener('click', handleClickOutside)
    }
  }, [activeMenuId])

  const fetchResults = useCallback(async () => {
    setLoading(true)
    setError(null)
    let hasCached = false

    try {
      let userId: string | null = null
      try {
        const {
          data: { user },
        } = await supabase.auth.getUser()
        userId = user?.id ?? null
        if (userId && typeof localStorage !== 'undefined') {
          localStorage.setItem('svr:last-user-id', userId)
        }
      } catch {
        /* offline fallback */
      }

      if (!userId && typeof localStorage !== 'undefined') {
        userId = localStorage.getItem('svr:last-user-id')
      }

      if (!userId) {
        setResults([])
        setStats(null)
        return
      }

      const cacheKey = `offline:student-results:${userId}`
      const cached = await readOfflineCache<{ results: ResultItem[]; stats: ExamStats | null; studentName?: string | null }>(cacheKey)
      hasCached = Boolean(cached?.results?.length)
      if (cached) {
        setResults(cached.results || [])
        setStats(cached.stats || null)
        setStudentName(cached.studentName ?? null)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      const aggregated: ResultItem[] = []

      // 1) Exam marks (tuition / school / auto-graded quizzes)
      const { data: marksData, error: marksError } = await supabase
        .from('marks')
        .select('id, score, remarks, exam_id, marksheet_url, marksheet_file_name, marksheet_photos')
        .eq('student_id', userId)
      if (marksError) throw new Error(marksError.message)

      if (marksData && marksData.length > 0) {
        const examIds = marksData.map((mk: { exam_id: string }) => mk.exam_id)
        const { data: examsData } = await supabase.from('exams').select('*').in('id', examIds)
        const examRows = (examsData || []) as ExamRow[]
        const bn = await batchNames(supabase, examRows.map((e) => e.batch_id))
        const examMap = new Map<string, ExamRow>(examRows.map((e) => [e.id, e]))

        for (const mark of marksData) {
          const exam = examMap.get(mark.exam_id)
          if (!exam) continue
          const totalMarks = Number(exam.total_marks) || 100
          const score = typeof mark.score === 'number' ? mark.score : mark.score == null ? null : Number(mark.score)
          aggregated.push({
            id: `exam-${mark.id}`,
            category: examResultCategory(exam.category, mark.remarks),
            source: 'exam',
            title: exam.name,
            date: exam.exam_date,
            batchName: exam.batch_id ? bn.get(exam.batch_id) : undefined,
            remarks: mark.remarks,
            score,
            totalMarks,
            percentage: score == null || !Number.isFinite(score) ? null : (score / totalMarks) * 100,
            rawGrade: null,
            marksheetUrl: mark.marksheet_url || null,
            marksheetFileName: mark.marksheet_file_name || null,
            marksheetPhotos: mark.marksheet_photos || null,
          })
        }
      }

      // 2) Graded test papers
      const { data: gradedTests } = await supabase
        .from('test_submissions')
        .select('id, test_paper_id, grade, feedback, graded_at, submitted_at')
        .eq('student_id', userId)
        .not('grade', 'is', null)

      if (gradedTests && gradedTests.length > 0) {
        const paperIds = [...new Set(gradedTests.map((row: { test_paper_id: string }) => row.test_paper_id))]
        const { data: papersData } = await supabase.from('test_papers').select('id, title, test_date, batch_id').in('id', paperIds)
        const papers = (papersData || []) as TestPaperRow[]
        const paperMap = new Map<string, TestPaperRow>(papers.map((p) => [p.id, p]))
        const bn = await batchNames(supabase, papers.map((p) => p.batch_id))

        for (const submission of gradedTests) {
          const paper = paperMap.get(submission.test_paper_id)
          if (!paper) continue
          const parsed = parseGradeValue(submission.grade)
          aggregated.push({
            id: `test-${submission.id}`,
            category: 'test',
            source: 'test',
            title: paper.title || 'Test Paper',
            date: paper.test_date || submission.graded_at || submission.submitted_at,
            batchName: paper.batch_id ? bn.get(paper.batch_id) : undefined,
            remarks: submission.feedback || null,
            score: parsed?.score ?? null,
            totalMarks: parsed?.total ?? null,
            percentage: parsed?.percentage ?? null,
            rawGrade: submission.grade,
            marksheetUrl: null,
            marksheetFileName: null,
          })
        }
      }

      // 3) Graded homework
      const { data: gradedHomework } = await supabase
        .from('homework_submissions')
        .select('id, homework_id, grade, feedback, graded_at, submitted_at')
        .eq('student_id', userId)
        .not('grade', 'is', null)

      if (gradedHomework && gradedHomework.length > 0) {
        const homeworkIds = [...new Set(gradedHomework.map((row: { homework_id: string }) => row.homework_id))]
        const { data: homeworkData } = await supabase.from('homework').select('id, title, due_date, batch_id').in('id', homeworkIds)
        const homeworkRows = (homeworkData || []) as HomeworkRow[]
        const hwMap = new Map<string, HomeworkRow>(homeworkRows.map((h) => [h.id, h]))
        const bn = await batchNames(supabase, homeworkRows.map((h) => h.batch_id))

        for (const submission of gradedHomework) {
          const hw = hwMap.get(submission.homework_id)
          if (!hw) continue
          const parsed = parseGradeValue(submission.grade)
          aggregated.push({
            id: `hw-${submission.id}`,
            category: 'homework',
            source: 'homework',
            title: hw.title || 'Homework Submission',
            date: hw.due_date || submission.graded_at || submission.submitted_at,
            batchName: hw.batch_id ? bn.get(hw.batch_id) : undefined,
            remarks: submission.feedback || null,
            score: parsed?.score ?? null,
            totalMarks: parsed?.total ?? null,
            percentage: parsed?.percentage ?? null,
            rawGrade: submission.grade,
            marksheetUrl: null,
            marksheetFileName: null,
          })
        }
      }

      const sorted = sortResults(aggregated)
      const calculatedStats = computeExamStats(sorted)
      let name: string | null = null
      try {
        const { data: profile } = await supabase.from('profiles').select('full_name').eq('id', userId).maybeSingle()
        name = (profile as { full_name?: string | null } | null)?.full_name ?? null
      } catch {
        /* optional */
      }
      setResults(sorted)
      setStats(calculatedStats)
      setStudentName(name)
      await writeOfflineCache(cacheKey, { results: sorted, stats: calculatedStats, studentName: name })
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : 'An unknown error occurred.'
      console.error('Error fetching results:', err)
      if (!hasCached) setError(message)
    } finally {
      setLoading(false)
      setRefreshing(false)
    }
  }, [supabase])

  useEffect(() => {
    fetchResults()
  }, [fetchResults])

  useOnlineSync(fetchResults)

  const filteredResults = useMemo(() => filterResults(results, filterCategory, searchQuery), [results, filterCategory, searchQuery])

  const groupedResults = useMemo(() => {
    const groups: Record<string, ResultItem[]> = {}
    for (const item of filteredResults) {
      const key = groupKeyOf(item)
      if (!groups[key]) groups[key] = []
      groups[key].push(item)
    }
    return groups
  }, [filteredResults])

  const sortedDateKeys = useMemo(() => sortGroupKeys(Object.keys(groupedResults)), [groupedResults])

  const shareResult = async (r: ResultItem) => {
    const text = resultShareText(r, studentName)
    try {
      if (typeof navigator !== 'undefined' && typeof navigator.share === 'function') {
        await navigator.share({ title: `${r.title} — SVR Tuition`, text })
        return
      }
    } catch (e) {
      if (e instanceof Error && e.name === 'AbortError') return
    }
    // WhatsApp fallback when the Web Share API is unavailable (desktop browsers).
    if (isStagingWhatsAppBlocked()) {
      console.info('[STAGING SANDBOX] Blocked WhatsApp result share')
      return
    }
    window.open(`https://wa.me/?text=${encodeURIComponent(text)}`, '_blank', 'noopener,noreferrer')
  }

  const hasNumeric = Boolean(stats && stats.numericResultCount > 0)

  if (loading && results.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[60vh] space-y-4">
        <m.div animate={{ rotate: 360 }} transition={{ duration: 1.2, repeat: Infinity, ease: 'linear' }} className="w-12 h-12 border-[3px] border-indigo-600/20 border-t-indigo-600 rounded-full" />
        <p className="text-sm font-semibold text-slate-500 animate-pulse">Loading academic performance...</p>
      </div>
    )
  }

  if (error && results.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[50vh] p-6 text-center">
        <div className="w-14 h-14 rounded-3xl bg-red-50 dark:bg-red-950/40 flex items-center justify-center text-red-600 mb-4 shadow-sm">
          <XCircle className="w-7 h-7" />
        </div>
        <h3 className="text-lg font-bold text-slate-900 dark:text-white">Failed to load results</h3>
        <p className="text-xs text-slate-500 mt-1 max-w-sm">{error}</p>
        <Button onClick={fetchResults} className="mt-5 rounded-2xl bg-indigo-600 text-white hover:bg-indigo-700 font-semibold px-6 shadow-md shadow-indigo-500/20">
          <RefreshCw className="w-4 h-4 mr-2" />
          Try Again
        </Button>
      </div>
    )
  }

  return (
    <div className="space-y-4 max-w-xl mx-auto pb-16 px-1 sm:px-2">
      {/* 1. Hero Banner */}
      <m.div
        initial={{ opacity: 0, y: 15 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.4, ease: [0.16, 1, 0.3, 1] }}
        className="relative overflow-hidden rounded-[28px] border border-indigo-100/70 dark:border-slate-800/80 bg-gradient-to-r from-indigo-50/80 via-purple-50/50 to-indigo-50/30 dark:from-slate-900/90 dark:via-indigo-950/30 dark:to-slate-900/90 p-5 sm:p-6 shadow-[0_4px_24px_-4px_rgba(0,0,0,0.03)]"
      >
        <div className="flex items-center justify-between gap-3">
          <div className="space-y-1.5 flex-1 min-w-0">
            <div className="flex items-center gap-2.5">
              <div className="w-8 h-8 rounded-xl bg-[#5B4DF0] text-white flex items-center justify-center shadow-md shadow-indigo-500/20 shrink-0">
                <Award className="w-4 h-4" />
              </div>
              <h1 className="text-2xl sm:text-3xl font-extrabold tracking-tight text-slate-900 dark:text-white truncate">Exam Results</h1>
            </div>
            <p className="text-xs text-slate-500 dark:text-slate-400">Track your grades, exam evaluations &amp; scores</p>

            <div className="flex flex-wrap items-center gap-2 pt-0.5">
              <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-indigo-100/80 dark:bg-indigo-950/70 text-indigo-700 dark:text-indigo-300 border border-indigo-200/50 dark:border-indigo-800/50">
                <FileText className="w-3.5 h-3.5" />
                {results.length} Evaluated
              </span>
              {/* Nothing graded yet is not a 100% average. */}
              <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-emerald-100/80 dark:bg-emerald-950/70 text-emerald-700 dark:text-emerald-300 border border-emerald-200/50 dark:border-emerald-800/50">
                <Percent className="w-3.5 h-3.5" />
                {hasNumeric && stats ? `${numStr(stats.averageScore)}% Avg` : '— Avg'}
              </span>
              <button
                type="button"
                onClick={() => {
                  setRefreshing(true)
                  void fetchResults()
                }}
                aria-label="Refresh results"
                title="Refresh"
                className="inline-flex items-center justify-center w-7 h-7 rounded-full bg-white/80 dark:bg-slate-800 border border-slate-200/70 dark:border-slate-700 text-slate-500 cursor-pointer"
              >
                <RefreshCw className={cn('w-3.5 h-3.5', refreshing && 'animate-spin')} />
              </button>
            </div>
          </div>

          <div className="shrink-0 flex items-center justify-center pr-1 select-none pointer-events-none">
            <svg className="w-28 h-28 sm:w-32 sm:h-32 drop-shadow-md" viewBox="0 0 160 140" fill="none" xmlns="http://www.w3.org/2000/svg">
              <rect x="56" y="22" width="68" height="92" rx="14" fill="#93C5FD" fillOpacity="0.4" transform="rotate(18 56 22)" />
              <rect x="42" y="16" width="68" height="92" rx="14" fill="#C7D2FE" fillOpacity="0.65" transform="rotate(8 42 16)" />
              <rect x="26" y="12" width="74" height="98" rx="14" fill="#FFFFFF" stroke="#E0E7FF" strokeWidth="2" />
              <rect x="40" y="30" width="22" height="5" rx="2.5" fill="#6366F1" fillOpacity="0.4" />
              <rect x="40" y="44" width="46" height="6" rx="3" fill="#818CF8" />
              <rect x="40" y="58" width="42" height="6" rx="3" fill="#A5B4FC" />
              <rect x="40" y="72" width="28" height="6" rx="3" fill="#C7D2FE" />
              <circle cx="34" cy="98" r="18" fill="#7C3AED" filter="drop-shadow(0 6px 12px rgba(124,58,237,0.35))" />
              <path d="M34 90 V102 M29 97 L34 102 L39 97" stroke="#FFFFFF" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" />
              <path d="M28 106 H40" stroke="#FFFFFF" strokeWidth="2.5" strokeLinecap="round" />
              <circle cx="118" cy="22" r="3.5" fill="#F59E0B" />
              <path d="M142 50 L144 54.5 L149 56 L144 57.5 L142 62 L140 57.5 L135 56 L140 54.5 Z" fill="#6366F1" />
              <path d="M20 42 L21.5 45.5 L25 47 L21.5 48.5 L20 52 L18.5 48.5 L15 47 L18.5 45.5 Z" fill="#EC4899" />
              <circle cx="110" cy="118" r="3.5" fill="#3B82F6" fillOpacity="0.7" />
            </svg>
          </div>
        </div>
      </m.div>

      {/* 2. Performance Summary Overview Strip */}
      {stats && stats.totalExams > 0 && (
        <div className="grid grid-cols-1 min-[360px]:grid-cols-3 gap-2">
          <div className="p-3 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/90 dark:border-slate-800 shadow-2xs">
            <div className="flex items-center justify-between gap-1">
              <p className="text-[9px] font-extrabold tracking-[0.06em] text-slate-400">AVERAGE</p>
              {stats.recentTrend !== null && (
                <span
                  className={cn(
                    'inline-flex items-center gap-0.5 px-1 py-0.5 rounded-md text-[9px] font-extrabold',
                    stats.recentTrend >= 0 ? 'bg-emerald-50 dark:bg-emerald-500/15 text-emerald-600' : 'bg-rose-50 dark:bg-rose-500/15 text-rose-600'
                  )}
                  title="Latest 3 results vs earlier"
                >
                  {stats.recentTrend >= 0 ? <TrendingUp className="w-2.5 h-2.5" /> : <TrendingDown className="w-2.5 h-2.5" />}
                  {stats.recentTrend > 0 ? '+' : ''}
                  {numStr(stats.recentTrend)}%
                </span>
              )}
            </div>
            <p className="text-lg font-black tracking-tight text-slate-900 dark:text-white">{hasNumeric ? `${numStr(stats.averageScore)}%` : '—'}</p>
            <p className="text-[9.5px] font-semibold text-slate-500">{stats.numericResultCount} tests graded</p>
          </div>
          <div className="p-3 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/90 dark:border-slate-800 shadow-2xs">
            <p className="text-[9px] font-extrabold tracking-[0.06em] text-slate-400">PASS RATE</p>
            <p className="text-lg font-black tracking-tight text-emerald-600 dark:text-emerald-400">{hasNumeric ? `${Math.round((stats.passCount / stats.numericResultCount) * 100)}%` : '—'}</p>
            <p className="text-[9.5px] font-semibold text-slate-500">
              {stats.passCount} pass / {stats.numericResultCount} total
            </p>
          </div>
          <div className="p-3 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/90 dark:border-slate-800 shadow-2xs">
            <p className="text-[9px] font-extrabold tracking-[0.06em] text-slate-400">HIGHEST</p>
            <p className="text-lg font-black tracking-tight text-indigo-600 dark:text-indigo-400">{hasNumeric ? `${numStr(stats.highestScore)}%` : '—'}</p>
            <p className="text-[9.5px] font-semibold text-slate-500">Personal best</p>
          </div>
        </div>
      )}

      {/* 3. Search */}
      <div className="relative flex items-center bg-white dark:bg-slate-900 rounded-2xl border border-slate-200/90 dark:border-slate-800 shadow-[0_2px_8px_-2px_rgba(0,0,0,0.04)] px-3.5 py-1 focus-within:border-indigo-500 focus-within:ring-2 focus-within:ring-indigo-500/20 transition-all">
        <Search className="w-5 h-5 text-slate-400 shrink-0 ml-0.5" />
        <input
          type="text"
          value={searchQuery}
          onChange={(e) => setSearchQuery(e.target.value)}
          placeholder="Search results & exams..."
          aria-label="Search results"
          className="w-full bg-transparent px-3 py-2.5 text-sm text-slate-900 dark:text-white placeholder:text-slate-400 focus:outline-none"
        />
        {searchQuery && (
          <button type="button" onClick={() => setSearchQuery('')} className="p-1 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 rounded-full cursor-pointer" aria-label="Clear search">
            <X className="w-4 h-4" />
          </button>
        )}
      </div>

      {/* 4. Filter Pills */}
      <div className="flex items-center gap-2 overflow-x-auto pb-1 no-scrollbar pt-0.5">
        {FILTERS.map((f) => (
          <button
            key={f.v}
            type="button"
            onClick={() => setFilterCategory(f.v)}
            aria-label={`Filter by ${f.label}`}
            className={cn(
              'rounded-full px-4 py-2 text-xs font-bold shrink-0 transition-all duration-200 cursor-pointer',
              filterCategory === f.v
                ? 'bg-[#5B4DF0] text-white shadow-md shadow-indigo-500/25'
                : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 border border-slate-200/90 dark:border-slate-800 hover:bg-slate-50'
            )}
          >
            {f.v === 'all' ? `All (${results.length})` : f.label}
          </button>
        ))}
      </div>

      {/* 5. Results List by Date Grouping */}
      {sortedDateKeys.length === 0 ? (
        <m.div initial={{ opacity: 0, scale: 0.96 }} animate={{ opacity: 1, scale: 1 }} className="rounded-[28px] border border-dashed border-slate-200 dark:border-slate-800 p-10 text-center bg-white/70 dark:bg-slate-900/70">
          <div className="w-12 h-12 rounded-2xl bg-indigo-50 dark:bg-indigo-950/60 flex items-center justify-center text-indigo-500 mx-auto mb-3 shadow-sm">
            <Award className="w-6 h-6" />
          </div>
          <h4 className="text-base font-bold text-slate-900 dark:text-white">No evaluations found</h4>
          <p className="text-xs text-slate-500 mt-1 max-w-xs mx-auto">
            {searchQuery ? `No academic evaluations match "${searchQuery}".` : 'There are currently no evaluations matching your selected filter.'}
          </p>
        </m.div>
      ) : (
        <div className="space-y-6 pt-1">
          {sortedDateKeys.map((dateKey) => {
            const resultsInGroup = groupedResults[dateKey]
            const dateLabel = groupHeader(dateKey)

            return (
              <div key={dateKey} className="space-y-3">
                <div className="flex items-center gap-2">
                  <span className="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-full bg-slate-100 dark:bg-white/[0.06] border border-slate-200 dark:border-white/10 text-[10px] font-extrabold tracking-wider text-slate-500 dark:text-slate-400">
                    <Calendar className="w-3 h-3" />
                    {dateLabel}
                  </span>
                  <span className="flex-1 h-px bg-slate-200 dark:bg-white/10" />
                </div>

                <div className="space-y-3.5">
                  {resultsInGroup.map((result, idx) => {
                    const pct = result.percentage
                    const isPassing = typeof pct === 'number' ? pct >= PASS_MARK : true
                    const hasMarksheet = Boolean(result.marksheetUrl || (result.marksheetPhotos && result.marksheetPhotos.length > 0))
                    const hasGrade = Boolean(result.rawGrade)
                    const cat = CATEGORY_META[result.category]
                    const subj = getSubjectMeta(result.title || result.batchName)

                    return (
                      <m.div
                        key={result.id}
                        initial={{ opacity: 0, y: 12 }}
                        animate={{ opacity: 1, y: 0 }}
                        transition={{ duration: 0.3, delay: Math.min(idx, 8) * 0.04, ease: [0.16, 1, 0.3, 1] }}
                        className="rounded-[24px] border border-slate-100/90 dark:border-slate-800/80 bg-white dark:bg-slate-900 p-4 sm:p-5 shadow-[0_4px_20px_-4px_rgba(0,0,0,0.03)] hover:shadow-md transition-all space-y-3.5 relative"
                      >
                        <div className="flex items-start justify-between gap-3">
                          <div className="flex items-start gap-3.5 flex-1 min-w-0">
                            <div className={cn('w-12 h-12 rounded-2xl flex items-center justify-center shrink-0 border shadow-sm mt-0.5', subj.box)} title={subj.label}>
                              <SubjectIcon icon={subj.icon} className="w-6 h-6" />
                            </div>

                            <div className="min-w-0 flex-1 space-y-0.5">
                              <h3 className="text-base sm:text-lg font-black text-slate-900 dark:text-white tracking-tight leading-snug line-clamp-2">{result.title}</h3>
                              <p className="text-xs text-slate-500 dark:text-slate-400 font-medium truncate">{result.remarks || (result.batchName ? `${result.batchName} evaluation` : 'Academic evaluation')}</p>
                              {result.batchName && <p className={cn('text-xs font-bold truncate', subj.tag)}>{result.batchName}</p>}

                              <div className="pt-1 flex flex-wrap items-center gap-1.5">
                                <span className={cn('inline-flex items-center gap-1.5 px-2.5 py-0.5 rounded-md border text-[10px] font-bold uppercase tracking-wider', cat.pill)}>
                                  <CategoryIcon icon={cat.icon} className="w-3 h-3" />
                                  {cat.label}
                                </span>
                                {hasMarksheet && (
                                  <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-md border text-[10px] font-bold uppercase tracking-wider bg-emerald-50 dark:bg-emerald-500/15 border-emerald-200 dark:border-emerald-500/30 text-emerald-700 dark:text-emerald-300">
                                    <FileImage className="w-3 h-3" /> Marksheet
                                  </span>
                                )}
                              </div>
                            </div>
                          </div>

                          <div className="flex flex-col items-end gap-2 shrink-0">
                            <div className="relative">
                              <button
                                type="button"
                                onClick={(e) => {
                                  e.stopPropagation()
                                  setActiveMenuId(activeMenuId === result.id ? null : result.id)
                                }}
                                className="p-1.5 rounded-xl text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 transition-colors cursor-pointer"
                                aria-label="Result options"
                              >
                                <MoreVertical className="w-4 h-4" />
                              </button>

                              <AnimatePresence>
                                {activeMenuId === result.id && (
                                  <m.div
                                    initial={{ opacity: 0, scale: 0.9, y: -5 }}
                                    animate={{ opacity: 1, scale: 1, y: 0 }}
                                    exit={{ opacity: 0, scale: 0.9, y: -5 }}
                                    transition={{ duration: 0.15 }}
                                    className="absolute right-0 top-8 z-30 w-44 rounded-2xl bg-white dark:bg-slate-900 border border-slate-100 dark:border-slate-800 shadow-xl p-1.5 space-y-0.5"
                                  >
                                    <button
                                      type="button"
                                      onClick={() => {
                                        setSelectedResult(result)
                                        setActiveMenuId(null)
                                      }}
                                      className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-indigo-50 dark:hover:bg-slate-800 hover:text-indigo-600 rounded-xl transition-colors cursor-pointer"
                                    >
                                      <Eye className="w-3.5 h-3.5 text-indigo-500" />
                                      View Details
                                    </button>
                                    {hasMarksheet && (
                                      <button
                                        type="button"
                                        onClick={() => {
                                          setSelectedResult(result)
                                          setActiveMenuId(null)
                                        }}
                                        className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-emerald-50 dark:hover:bg-slate-800 hover:text-emerald-600 rounded-xl transition-colors cursor-pointer"
                                      >
                                        <FileImage className="w-3.5 h-3.5 text-emerald-500" />
                                        View Marksheet
                                      </button>
                                    )}
                                    <button
                                      type="button"
                                      onClick={() => {
                                        setActiveMenuId(null)
                                        void shareResult(result)
                                      }}
                                      className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-sky-50 dark:hover:bg-slate-800 hover:text-sky-600 rounded-xl transition-colors cursor-pointer"
                                    >
                                      <Share2 className="w-3.5 h-3.5 text-sky-500" />
                                      Share Result
                                    </button>
                                  </m.div>
                                )}
                              </AnimatePresence>
                            </div>

                            {/* Score box */}
                            {typeof pct === 'number' ? (
                              <div
                                className={cn(
                                  'flex flex-col items-center justify-center p-2.5 sm:p-3 rounded-2xl border min-w-[95px] sm:min-w-[110px] min-h-[68px] text-center',
                                  isPassing ? 'bg-emerald-50/80 dark:bg-emerald-950/40 border-emerald-100 dark:border-emerald-900/40' : 'bg-rose-50/80 dark:bg-rose-950/40 border-rose-100 dark:border-rose-900/40'
                                )}
                              >
                                <span className={cn('text-base sm:text-lg font-black leading-tight', isPassing ? 'text-emerald-600 dark:text-emerald-400' : 'text-rose-600 dark:text-rose-400')}>
                                  {numStr(result.score)}
                                  {result.totalMarks ? `/${numStr(result.totalMarks)}` : ''}
                                </span>
                                <span className={cn('text-[9px] sm:text-[10px] font-bold uppercase tracking-wider mt-0.5', isPassing ? 'text-emerald-700 dark:text-emerald-300' : 'text-rose-700 dark:text-rose-300')}>
                                  {pct.toFixed(0)}% • {isPassing ? 'PASS' : 'FAIL'}
                                </span>
                              </div>
                            ) : hasGrade ? (
                              <div className="flex flex-col items-center justify-center p-2.5 sm:p-3 rounded-2xl bg-indigo-50/80 dark:bg-indigo-950/40 border border-indigo-100 dark:border-indigo-900/40 min-w-[95px] sm:min-w-[110px] min-h-[68px] text-center">
                                <CheckCircle2 className="w-4 h-4 sm:w-5 sm:h-5 text-indigo-600 dark:text-indigo-400 mb-0.5" />
                                <span className="text-xs sm:text-sm font-black text-indigo-700 dark:text-indigo-300 leading-tight">{result.rawGrade}</span>
                                <span className="text-[9px] font-bold text-indigo-600/70 dark:text-indigo-400/70 uppercase">Graded</span>
                              </div>
                            ) : (
                              <div className="flex flex-col items-center justify-center p-2.5 sm:p-3 rounded-2xl bg-slate-50/90 dark:bg-slate-800/60 border border-slate-100 dark:border-slate-700/60 min-w-[95px] sm:min-w-[110px] min-h-[68px] text-center">
                                <FileText className="w-4 h-4 sm:w-5 sm:h-5 text-slate-400 mb-1" />
                                <span className="text-[9px] sm:text-[10px] font-medium text-slate-500 leading-tight">
                                  Marks
                                  <br />
                                  Pending
                                </span>
                              </div>
                            )}
                          </div>
                        </div>

                        <div className="pt-1">
                          <button
                            type="button"
                            onClick={() => setSelectedResult(result)}
                            aria-label={`View evaluation details for ${result.title}`}
                            className="w-full py-3 px-4 rounded-2xl bg-[#5B4DF0] hover:bg-[#4E3FE3] text-white font-bold text-xs sm:text-sm shadow-md shadow-indigo-500/25 flex items-center justify-between transition-all active:scale-[0.99] cursor-pointer"
                          >
                            <span className="flex items-center gap-2">
                              <Eye className="w-4 h-4" />
                              <span>View Evaluation Details</span>
                            </span>
                            <ChevronRight className="w-4 h-4" />
                          </button>
                        </div>
                      </m.div>
                    )
                  })}
                </div>
              </div>
            )
          })}
        </div>
      )}

      {/* 6. Details Modal */}
      <Dialog open={Boolean(selectedResult)} onOpenChange={(open) => !open && setSelectedResult(null)}>
        <DialogContent className="max-w-md rounded-3xl p-6 bg-white dark:bg-slate-900 border border-slate-100 dark:border-slate-800 shadow-2xl">
          {selectedResult &&
            (() => {
              const subj = getSubjectMeta(selectedResult.title || selectedResult.batchName)
              const cat = CATEGORY_META[selectedResult.category]
              const pct = selectedResult.percentage
              const pass = (pct ?? 0) >= PASS_MARK
              const photos =
                selectedResult.source === 'exam'
                  ? selectedResult.marksheetPhotos && selectedResult.marksheetPhotos.length > 0
                    ? selectedResult.marksheetPhotos
                    : selectedResult.marksheetUrl
                      ? [{ url: selectedResult.marksheetUrl, name: selectedResult.marksheetFileName || 'Marksheet' }]
                      : []
                  : []
              return (
                <div className="space-y-5">
                  <DialogHeader className="space-y-1.5 text-left">
                    <div className="flex items-start gap-3">
                      <div className={cn('w-11 h-11 rounded-2xl flex items-center justify-center shrink-0 border', subj.box)}>
                        <SubjectIcon icon={subj.icon} className="w-5 h-5" />
                      </div>
                      <div className="min-w-0 flex-1">
                        <div className="flex flex-wrap items-center gap-1.5">
                          <span className={cn('px-2.5 py-0.5 rounded-md border text-[10px] font-bold uppercase tracking-wider', cat.pill)}>{cat.long}</span>
                          {selectedResult.batchName && <span className="px-2.5 py-0.5 rounded-md bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-300 text-[10px] font-semibold">{selectedResult.batchName}</span>}
                        </div>
                        <DialogTitle className="text-xl font-bold text-slate-900 dark:text-white mt-1 leading-snug">{selectedResult.title}</DialogTitle>
                      </div>
                    </div>
                    <DialogDescription className="text-xs text-slate-400 flex items-center gap-1">
                      <Calendar className="w-3 h-3" />
                      {selectedResult.date ? new Date(selectedResult.date).toLocaleDateString('en-US', { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' }) : 'Date not recorded'}
                    </DialogDescription>
                  </DialogHeader>

                  <div className="rounded-2xl bg-slate-50 dark:bg-slate-800/60 border border-slate-100 dark:border-slate-700/60 p-4 flex items-center justify-between">
                    <div>
                      <p className="text-[10px] font-bold text-slate-400 uppercase tracking-wider">Score Obtained</p>
                      <div className="flex items-baseline gap-1 mt-0.5">
                        <span className="text-2xl font-black text-indigo-600 dark:text-indigo-400">{typeof selectedResult.score === 'number' ? numStr(selectedResult.score) : selectedResult.rawGrade || '—'}</span>
                        {typeof selectedResult.totalMarks === 'number' && selectedResult.totalMarks !== 0 && <span className="text-xs font-bold text-slate-400">/ {numStr(selectedResult.totalMarks)}</span>}
                      </div>
                    </div>
                    {typeof pct === 'number' && (
                      <div className="text-right">
                        <p className="text-[10px] font-bold text-slate-400 uppercase tracking-wider">Evaluation</p>
                        <span className={cn('inline-block mt-1 px-2.5 py-0.5 rounded-lg text-xs font-black', pass ? 'bg-emerald-100 dark:bg-emerald-950/80 text-emerald-700 dark:text-emerald-300' : 'bg-rose-100 dark:bg-rose-950/80 text-rose-700 dark:text-rose-300')}>
                          {pct.toFixed(1)}% &bull; {pass ? 'PASS' : 'FAIL'}
                        </span>
                      </div>
                    )}
                  </div>

                  {selectedResult.remarks && (
                    <div className="rounded-2xl bg-indigo-50/60 dark:bg-indigo-950/40 border border-indigo-100 dark:border-indigo-900/50 p-3.5 space-y-1">
                      <div className="flex items-center gap-1.5 text-xs font-bold text-indigo-600 dark:text-indigo-400">
                        <MessageSquare className="w-3.5 h-3.5" />
                        <span>Teacher Feedback</span>
                      </div>
                      <p className="text-xs text-slate-700 dark:text-slate-300 italic pl-5">&ldquo;{selectedResult.remarks}&rdquo;</p>
                    </div>
                  )}

                  {photos.length > 0 && (
                    <div className="space-y-2 pt-1">
                      <h5 className="text-[10px] font-bold text-slate-500 uppercase tracking-wider">Marksheet Attachments ({photos.length})</h5>
                      <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                        {photos.map((photo, index) => (
                          <a
                            key={index}
                            href={photo.url}
                            target="_blank"
                            rel="noopener noreferrer"
                            className="flex items-center justify-between p-2.5 rounded-xl border border-indigo-100 dark:border-indigo-900/50 bg-indigo-50/40 dark:bg-indigo-950/30 text-indigo-700 dark:text-indigo-300 hover:bg-indigo-100/50 text-xs font-bold transition-all shadow-sm"
                          >
                            <span className="flex items-center gap-2 min-w-0">
                              <FileImage className="w-3.5 h-3.5 shrink-0" />
                              <span className="truncate">
                                {photos.length === 1 ? 'View Marksheet Photo' : `Marksheet Page ${index + 1}`}
                                {photo.name ? ` • ${photo.name}` : ''}
                              </span>
                            </span>
                            <ArrowUpRight className="w-3.5 h-3.5 shrink-0" />
                          </a>
                        ))}
                      </div>
                    </div>
                  )}

                  <div className="flex gap-2">
                    <Button variant="outline" onClick={() => void shareResult(selectedResult)} className="rounded-2xl font-bold gap-1.5">
                      <Share2 className="w-4 h-4" /> Share
                    </Button>
                    <Button onClick={() => setSelectedResult(null)} className="flex-1 rounded-2xl bg-slate-900 dark:bg-white text-white dark:text-slate-900 font-bold hover:bg-slate-800">
                      Close
                    </Button>
                  </div>
                </div>
              )
            })()}
        </DialogContent>
      </Dialog>
    </div>
  )
}
