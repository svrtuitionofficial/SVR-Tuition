'use client'

import React, { useState, useEffect, useMemo, useCallback } from 'react'
import { createClient } from '@/lib/supabase/client'
import { m, AnimatePresence } from '@/lib/motion'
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
  ClipboardList,
  FileImage,
  GraduationCap,
  Sparkles,
  MessageSquare,
  BarChart3,
  Layers,
  Star,
  ChevronRight,
  Eye,
  Download,
  RefreshCw,
  Search,
  SlidersHorizontal,
  MoreVertical,
  X,
  Check,
  ArrowUpRight,
  Percent
} from 'lucide-react'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogDescription,
} from '@/components/ui/dialog'
import { Button } from '@/components/ui/button'
import type { Batch } from '@/types/database'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'

type ResultCategory = 'tuition' | 'school' | 'test' | 'homework'

interface ResultItem {
  id: string
  category: ResultCategory
  source: 'exam' | 'test' | 'homework'
  title: string
  date: string | null
  batchName?: string
  remarks: string | null
  score: number | null
  totalMarks: number | null
  percentage: number | null
  rawGrade: string | null
  marksheetUrl: string | null
  marksheetFileName: string | null
  marksheetPhotos?: Array<{ url: string; name: string }> | null
}

interface ExamStats {
  totalExams: number
  averageScore: number
  highestScore: number
  lowestScore: number
  passCount: number
  failCount: number
  numericResultCount: number
  recentTrend: number | null
}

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

function parseGradeValue(grade: string | null | undefined): { score: number; total: number; percentage: number } | null {
  if (!grade) return null
  const trimmed = grade.trim()
  if (!trimmed) return null

  const ratioMatch = trimmed.match(/^(\d{1,3})\s*\/\s*(\d{1,3})$/)
  if (ratioMatch) {
    const score = Number(ratioMatch[1])
    const total = Number(ratioMatch[2])
    if (Number.isFinite(score) && Number.isFinite(total) && total > 0) {
      return {
        score,
        total,
        percentage: (score / total) * 100,
      }
    }
  }

  const numeric = Number(trimmed)
  if (Number.isFinite(numeric)) {
    return {
      score: numeric,
      total: 100,
      percentage: numeric,
    }
  }

  return null
}

export default function StudentResultsPage() {
  const supabase = createClient()
  const [results, setResults] = useState<ResultItem[]>([])
  const [stats, setStats] = useState<ExamStats | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [filterCategory, setFilterCategory] = useState<string>('all')
  const [searchQuery, setSearchQuery] = useState('')
  const [selectedResult, setSelectedResult] = useState<ResultItem | null>(null)
  const [activeMenuId, setActiveMenuId] = useState<string | null>(null)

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
        const { data: { user } } = await supabase.auth.getUser()
        userId = user?.id ?? null
        if (userId && typeof localStorage !== 'undefined') {
          localStorage.setItem('svr:last-user-id', userId)
        }
      } catch { /* offline fallback */ }

      if (!userId && typeof localStorage !== 'undefined') {
        userId = localStorage.getItem('svr:last-user-id')
      }

      if (!userId) {
        setResults([])
        setStats(null)
        return
      }

      const cacheKey = `offline:student-results:${userId}`
      const cached = await readOfflineCache<{ results: ResultItem[]; stats: ExamStats | null }>(cacheKey)
      hasCached = Boolean(cached?.results?.length)
      if (cached) {
        setResults(cached.results || [])
        setStats(cached.stats || null)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      const aggregatedResults: ResultItem[] = []

      // 1) Exam marks
      const { data: marksData, error: marksError } = await supabase
        .from('marks')
        .select('id, score, remarks, exam_id, marksheet_url, marksheet_file_name, marksheet_photos')
        .eq('student_id', userId)

      if (marksError) {
        throw new Error(marksError.message)
      }

      if (marksData && marksData.length > 0) {
        const examIds = marksData.map((m: { exam_id: string }) => m.exam_id)
        const { data: examsData } = await supabase
          .from('exams')
          .select('*')
          .in('id', examIds)

        const examRows = (examsData || []) as ExamRow[]
        const examBatchIds = [...new Set(examRows.map((e) => e.batch_id).filter(Boolean))] as string[]

        let examBatchMap = new Map<string, Batch>()
        if (examBatchIds.length > 0) {
          const { data: examBatches } = await supabase
            .from('batches')
            .select('*')
            .in('id', examBatchIds)
          examBatchMap = new Map((examBatches || []).map((b: Batch) => [b.id, b]))
        }

        const examMap = new Map<string, ExamRow>(examRows.map((e) => [e.id, e]))

        for (const mark of marksData) {
          const exam = examMap.get(mark.exam_id)
          if (!exam) continue

          const totalMarks = Number(exam.total_marks) || 100
          const percentage = totalMarks > 0 ? (mark.score / totalMarks) * 100 : null

          aggregatedResults.push({
            id: `exam-${mark.id}`,
            category: exam.category === 'school' ? 'school' : 'tuition',
            source: 'exam',
            title: exam.name,
            date: exam.exam_date,
            batchName: exam.batch_id ? examBatchMap.get(exam.batch_id)?.name : undefined,
            remarks: mark.remarks,
            score: mark.score,
            totalMarks,
            percentage,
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
        const { data: papersData } = await supabase
          .from('test_papers')
          .select('id, title, test_date, batch_id')
          .in('id', paperIds)

        const papers = (papersData || []) as TestPaperRow[]
        const paperMap = new Map<string, TestPaperRow>(papers.map((paper) => [paper.id, paper]))
        const paperBatchIds = [...new Set(papers.map((paper) => paper.batch_id).filter(Boolean))] as string[]

        let paperBatchMap = new Map<string, Batch>()
        if (paperBatchIds.length > 0) {
          const { data: paperBatches } = await supabase
            .from('batches')
            .select('*')
            .in('id', paperBatchIds)
          paperBatchMap = new Map((paperBatches || []).map((b: Batch) => [b.id, b]))
        }

        for (const submission of gradedTests) {
          const paper = paperMap.get(submission.test_paper_id)
          const parsed = parseGradeValue(submission.grade)

          aggregatedResults.push({
            id: `test-${submission.id}`,
            category: 'test',
            source: 'test',
            title: paper?.title || 'Test Paper',
            date: paper?.test_date || submission.graded_at || submission.submitted_at,
            batchName: paper?.batch_id ? paperBatchMap.get(paper.batch_id)?.name : undefined,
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
        const { data: homeworkData } = await supabase
          .from('homework')
          .select('id, title, due_date, batch_id')
          .in('id', homeworkIds)

        const homeworkRows = (homeworkData || []) as HomeworkRow[]
        const hwMap = new Map<string, HomeworkRow>(homeworkRows.map((h) => [h.id, h]))
        const hwBatchIds = [...new Set(homeworkRows.map((h) => h.batch_id).filter(Boolean))] as string[]

        let hwBatchMap = new Map<string, Batch>()
        if (hwBatchIds.length > 0) {
          const { data: hwBatches } = await supabase
            .from('batches')
            .select('*')
            .in('id', hwBatchIds)
          hwBatchMap = new Map((hwBatches || []).map((b: Batch) => [b.id, b]))
        }

        for (const submission of gradedHomework) {
          const hw = hwMap.get(submission.homework_id)
          const parsed = parseGradeValue(submission.grade)

          aggregatedResults.push({
            id: `hw-${submission.id}`,
            category: 'homework',
            source: 'homework',
            title: hw?.title || 'Homework Submission',
            date: hw?.due_date || submission.graded_at || submission.submitted_at,
            batchName: hw?.batch_id ? hwBatchMap.get(hw.batch_id)?.name : undefined,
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

      // Sort newest first
      aggregatedResults.sort((a, b) => {
        const dateA = a.date ? new Date(a.date).getTime() : 0
        const dateB = b.date ? new Date(b.date).getTime() : 0
        return dateB - dateA
      })

      // Calculate Summary Stats
      let calculatedStats: ExamStats | null = null
      if (aggregatedResults.length > 0) {
        const numericPercentages = aggregatedResults
          .map((r) => r.percentage)
          .filter((val): val is number => typeof val === 'number' && Number.isFinite(val))

        if (numericPercentages.length > 0) {
          const sum = numericPercentages.reduce((a, b) => a + b, 0)
          const avg = sum / numericPercentages.length
          const highest = Math.max(...numericPercentages)
          const lowest = Math.min(...numericPercentages)
          const passCount = numericPercentages.filter((p) => p >= 40).length
          const failCount = numericPercentages.length - passCount

          let recentTrend: number | null = null
          if (numericPercentages.length >= 2) {
            const recentSlice = numericPercentages.slice(0, Math.min(3, numericPercentages.length))
            const olderSlice = numericPercentages.slice(Math.min(3, numericPercentages.length))
            if (olderSlice.length > 0) {
              const recentAvg = recentSlice.reduce((a, b) => a + b, 0) / recentSlice.length
              const olderAvg = olderSlice.reduce((a, b) => a + b, 0) / olderSlice.length
              recentTrend = Math.round((recentAvg - olderAvg) * 10) / 10
            } else {
              recentTrend = Math.round((numericPercentages[0] - avg) * 10) / 10
            }
          }

          calculatedStats = {
            totalExams: aggregatedResults.length,
            averageScore: Math.round(avg * 10) / 10,
            highestScore: Math.round(highest * 10) / 10,
            lowestScore: Math.round(lowest * 10) / 10,
            passCount,
            failCount,
            numericResultCount: numericPercentages.length,
            recentTrend,
          }
        } else {
          calculatedStats = {
            totalExams: aggregatedResults.length,
            averageScore: 0,
            highestScore: 0,
            lowestScore: 0,
            passCount: 0,
            failCount: 0,
            numericResultCount: 0,
            recentTrend: null,
          }
        }
      }

      setResults(aggregatedResults)
      setStats(calculatedStats)
      await writeOfflineCache(cacheKey, { results: aggregatedResults, stats: calculatedStats })
    } catch (err: unknown) {
      const message = err instanceof Error ? err.message : 'An unknown error occurred.'
      console.error('Error fetching results:', err)
      if (!hasCached) {
        setError(message)
      }
    } finally {
      setLoading(false)
    }
  }, [supabase])

  useEffect(() => {
    fetchResults()
  }, [fetchResults])

  useOnlineSync(fetchResults)

  // Filter results by category and search
  const filteredResults = useMemo(() => {
    return results.filter((r) => {
      const matchesCategory = filterCategory === 'all' || r.category === filterCategory
      const q = searchQuery.toLowerCase().trim()
      const matchesSearch = !q ||
        r.title?.toLowerCase().includes(q) ||
        r.batchName?.toLowerCase().includes(q) ||
        r.remarks?.toLowerCase().includes(q)
      return matchesCategory && matchesSearch
    })
  }, [results, filterCategory, searchQuery])

  // Date Header Formatter
  const formatDateHeader = (dateStr: string | null) => {
    if (!dateStr) return 'UNSCHEDULED'
    const itemDate = new Date(dateStr)
    const today = new Date()
    const yesterday = new Date()
    yesterday.setDate(today.getDate() - 1)

    const isToday =
      itemDate.getFullYear() === today.getFullYear() &&
      itemDate.getMonth() === today.getMonth() &&
      itemDate.getDate() === today.getDate()

    const isYesterday =
      itemDate.getFullYear() === yesterday.getFullYear() &&
      itemDate.getMonth() === yesterday.getMonth() &&
      itemDate.getDate() === yesterday.getDate()

    const monthNames = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC']
    const dayNames = ['SUNDAY', 'MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY']

    const month = monthNames[itemDate.getMonth()]
    const day = itemDate.getDate()
    const year = itemDate.getFullYear()
    const formattedDate = `${month} ${day}, ${year}`

    if (isToday) return `TODAY • ${formattedDate}`
    if (isYesterday) return `YESTERDAY • ${formattedDate}`
    return `${dayNames[itemDate.getDay()]} • ${formattedDate}`
  }

  // Group filtered results by date
  const groupedResults = useMemo(() => {
    const groups: Record<string, ResultItem[]> = {}
    for (const item of filteredResults) {
      const dateKey = item.date ? item.date.slice(0, 10) : 'unscheduled'
      if (!groups[dateKey]) {
        groups[dateKey] = []
      }
      groups[dateKey].push(item)
    }
    return groups
  }, [filteredResults])

  const sortedDateKeys = useMemo(() => {
    return Object.keys(groupedResults).sort((a, b) => {
      if (a === 'unscheduled') return 1
      if (b === 'unscheduled') return -1
      return new Date(b).getTime() - new Date(a).getTime()
    })
  }, [groupedResults])

  if (loading && results.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[60vh] space-y-4">
        <m.div
          animate={{ rotate: 360 }}
          transition={{ duration: 1.2, repeat: Infinity, ease: 'linear' }}
          className="w-12 h-12 border-[3px] border-indigo-600/20 border-t-indigo-600 rounded-full"
        />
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
      {/* 1. Hero Banner Matching the Exact Pastel Gradient & 3D Illustration */}
      <m.div
        initial={{ opacity: 0, y: 15 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.4, ease: [0.16, 1, 0.3, 1] }}
        className="relative overflow-hidden rounded-[28px] border border-indigo-100/70 dark:border-slate-800/80 bg-gradient-to-r from-indigo-50/80 via-purple-50/50 to-indigo-50/30 dark:from-slate-900/90 dark:via-indigo-950/30 dark:to-slate-900/90 p-5 sm:p-6 shadow-[0_4px_24px_-4px_rgba(0,0,0,0.03)]"
      >
        <div className="flex items-center justify-between gap-3">
          {/* Left Details */}
          <div className="space-y-1.5 flex-1 min-w-0">
            <div className="flex items-center gap-2.5">
              <div className="w-8 h-8 rounded-xl bg-indigo-600 text-white flex items-center justify-center shadow-md shadow-indigo-500/20 shrink-0">
                <Award className="w-4 h-4" />
              </div>
              <h1 className="text-2xl sm:text-3xl font-extrabold tracking-tight text-slate-900 dark:text-white">
                Exam Results
              </h1>
            </div>

            {/* Badges */}
            <div className="flex flex-wrap items-center gap-2 pt-0.5">
              <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-indigo-100/80 dark:bg-indigo-950/70 text-indigo-700 dark:text-indigo-300 border border-indigo-200/50 dark:border-indigo-800/50">
                <FileText className="w-3.5 h-3.5" />
                {results.length} Evaluated
              </span>

              <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-emerald-100/80 dark:bg-emerald-950/70 text-emerald-700 dark:text-emerald-300 border border-emerald-200/50 dark:border-emerald-800/50">
                <Percent className="w-3.5 h-3.5" />
                {stats?.averageScore ? `${stats.averageScore}% Avg` : '100% Avg'}
              </span>
            </div>
          </div>

          {/* Right 3D Pastel Paper Illustration */}
          <div className="shrink-0 flex items-center justify-center pr-1 select-none pointer-events-none">
            <svg
              className="w-28 h-28 sm:w-32 sm:h-32 drop-shadow-md"
              viewBox="0 0 160 140"
              fill="none"
              xmlns="http://www.w3.org/2000/svg"
            >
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

      {/* 2. Search Bar with Filter Sliders Icon */}
      <div className="relative flex items-center bg-white dark:bg-slate-900 rounded-2xl border border-slate-200/90 dark:border-slate-800 shadow-[0_2px_8px_-2px_rgba(0,0,0,0.04)] px-3.5 py-1 focus-within:border-indigo-500 focus-within:ring-2 focus-within:ring-indigo-500/20 transition-all">
        <Search className="w-5 h-5 text-slate-400 shrink-0 ml-0.5" />
        <input
          type="text"
          value={searchQuery}
          onChange={(e) => setSearchQuery(e.target.value)}
          placeholder="Search results & exams..."
          className="w-full bg-transparent px-3 py-2.5 text-sm text-slate-900 dark:text-white placeholder:text-slate-400 focus:outline-none"
        />
        {searchQuery && (
          <button
            type="button"
            onClick={() => setSearchQuery('')}
            className="p-1 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 rounded-full"
            aria-label="Clear search"
          >
            <X className="w-4 h-4" />
          </button>
        )}
      </div>

      {/* 3. Filter Pills Tabs */}
      <div className="flex items-center gap-2 overflow-x-auto pb-1 no-scrollbar pt-0.5">
        <button
          type="button"
          onClick={() => setFilterCategory('all')}
          className={`rounded-full px-5 py-2 text-xs font-bold shrink-0 transition-all duration-200 ${
            filterCategory === 'all'
              ? 'bg-[#5B4DF0] text-white shadow-md shadow-indigo-500/25'
              : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 border border-slate-200/90 dark:border-slate-800 hover:bg-slate-50'
          }`}
        >
          All ({results.length})
        </button>

        <button
          type="button"
          onClick={() => setFilterCategory('tuition')}
          className={`rounded-full px-4 py-2 text-xs font-bold shrink-0 transition-all duration-200 ${
            filterCategory === 'tuition'
              ? 'bg-[#5B4DF0] text-white shadow-md shadow-indigo-500/25'
              : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 border border-slate-200/90 dark:border-slate-800 hover:bg-slate-50'
          }`}
        >
          Tuition
        </button>

        <button
          type="button"
          onClick={() => setFilterCategory('school')}
          className={`rounded-full px-4 py-2 text-xs font-bold shrink-0 transition-all duration-200 ${
            filterCategory === 'school'
              ? 'bg-[#5B4DF0] text-white shadow-md shadow-indigo-500/25'
              : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 border border-slate-200/90 dark:border-slate-800 hover:bg-slate-50'
          }`}
        >
          School
        </button>

        <button
          type="button"
          onClick={() => setFilterCategory('test')}
          className={`rounded-full px-4 py-2 text-xs font-bold shrink-0 transition-all duration-200 ${
            filterCategory === 'test'
              ? 'bg-[#5B4DF0] text-white shadow-md shadow-indigo-500/25'
              : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 border border-slate-200/90 dark:border-slate-800 hover:bg-slate-50'
          }`}
        >
          Test Papers
        </button>

        <button
          type="button"
          onClick={() => setFilterCategory('homework')}
          className={`rounded-full px-4 py-2 text-xs font-bold shrink-0 transition-all duration-200 ${
            filterCategory === 'homework'
              ? 'bg-[#5B4DF0] text-white shadow-md shadow-indigo-500/25'
              : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 border border-slate-200/90 dark:border-slate-800 hover:bg-slate-50'
          }`}
        >
          Homework
        </button>
      </div>

      {/* 4. Results List by Date Grouping */}
      {sortedDateKeys.length === 0 ? (
        <m.div
          initial={{ opacity: 0, scale: 0.96 }}
          animate={{ opacity: 1, scale: 1 }}
          className="rounded-[28px] border border-dashed border-slate-200 dark:border-slate-800 p-10 text-center bg-white/70 dark:bg-slate-900/70"
        >
          <div className="w-12 h-12 rounded-2xl bg-indigo-50 dark:bg-indigo-950/60 flex items-center justify-center text-indigo-500 mx-auto mb-3 shadow-sm">
            <Award className="w-6 h-6" />
          </div>
          <h4 className="text-base font-bold text-slate-900 dark:text-white">No evaluations found</h4>
          <p className="text-xs text-slate-500 mt-1 max-w-xs mx-auto">
            There are currently no evaluations matching your selected category or search.
          </p>
        </m.div>
      ) : (
        <div className="space-y-6 pt-1">
          {sortedDateKeys.map((dateKey) => {
            const resultsInGroup = groupedResults[dateKey]
            const dateLabel = formatDateHeader(dateKey === 'unscheduled' ? null : dateKey)

            return (
              <div key={dateKey} className="space-y-3">
                {/* Date Section Header */}
                <div className="text-[11px] sm:text-xs font-bold uppercase tracking-wider text-indigo-900/70 dark:text-indigo-300/70 px-1">
                  {dateLabel}
                </div>

                {/* Result Cards */}
                <div className="space-y-3.5">
                  {resultsInGroup.map((result, idx) => {
                    const isPassing = typeof result.percentage === 'number' ? result.percentage >= 40 : true
                    const hasMarksheet = Boolean(result.marksheetUrl || (result.marksheetPhotos && result.marksheetPhotos.length > 0))

                    const categoryBadge = {
                      tuition: { label: 'TUITION', class: 'bg-amber-50 dark:bg-amber-950/50 border-amber-200/70 dark:border-amber-900/40 text-amber-700 dark:text-amber-400', icon: <BookOpen className="w-3 h-3" /> },
                      school: { label: 'SCHOOL EXAM', class: 'bg-emerald-50 dark:bg-emerald-950/50 border-emerald-200/70 dark:border-emerald-900/40 text-emerald-700 dark:text-emerald-400', icon: <School className="w-3 h-3" /> },
                      test: { label: 'TEST PAPER', class: 'bg-violet-50 dark:bg-violet-950/50 border-violet-200/70 dark:border-violet-900/40 text-violet-700 dark:text-violet-400', icon: <FileText className="w-3 h-3" /> },
                      homework: { label: 'HOMEWORK', class: 'bg-blue-50 dark:bg-blue-950/50 border-blue-200/70 dark:border-blue-900/40 text-blue-700 dark:text-blue-400', icon: <ClipboardCheck className="w-3 h-3" /> },
                    }[result.category]

                    return (
                      <m.div
                        key={result.id}
                        initial={{ opacity: 0, y: 12 }}
                        animate={{ opacity: 1, y: 0 }}
                        transition={{ duration: 0.3, delay: idx * 0.04, ease: [0.16, 1, 0.3, 1] }}
                        className="rounded-[24px] border border-slate-100/90 dark:border-slate-800/80 bg-white dark:bg-slate-900 p-4 sm:p-5 shadow-[0_4px_20px_-4px_rgba(0,0,0,0.03)] hover:shadow-md transition-all space-y-3.5 relative"
                      >
                        {/* Card Main Info Row */}
                        <div className="flex items-start justify-between gap-3">
                          {/* Left: Red Document Icon in Soft Pink Square + Text */}
                          <div className="flex items-start gap-3.5 flex-1 min-w-0">
                            <div className="w-12 h-12 rounded-2xl bg-rose-50 dark:bg-rose-950/50 text-rose-500 dark:text-rose-400 flex items-center justify-center shrink-0 border border-rose-100/60 dark:border-rose-900/40 shadow-sm mt-0.5">
                              <FileText className="w-6 h-6" />
                            </div>

                            <div className="min-w-0 flex-1 space-y-0.5">
                              <h3 className="text-base sm:text-lg font-bold text-slate-900 dark:text-white tracking-tight leading-snug truncate">
                                {result.title}
                              </h3>
                              <p className="text-xs text-slate-500 dark:text-slate-400 font-normal truncate">
                                {result.remarks || (result.batchName ? `${result.batchName} evaluation` : 'Academic evaluation')}
                              </p>
                              <p className="text-xs font-semibold text-indigo-600 dark:text-indigo-400 truncate pt-0.5">
                                {result.batchName || 'Class 10 • 10th Standard'}
                              </p>

                              {/* Category Badge Pill */}
                              <div className="pt-1">
                                <span className={`inline-flex items-center gap-1.5 px-2.5 py-0.5 rounded-md border text-[10px] font-bold uppercase tracking-wider ${categoryBadge.class}`}>
                                  {categoryBadge.icon}
                                  {categoryBadge.label}
                                </span>
                              </div>
                            </div>
                          </div>

                          {/* Right: 3-Dots Menu & Status Box */}
                          <div className="flex flex-col items-end gap-2 shrink-0">
                            {/* 3-dots Menu Button */}
                            <div className="relative">
                              <button
                                type="button"
                                onClick={(e) => {
                                  e.stopPropagation()
                                  setActiveMenuId(activeMenuId === result.id ? null : result.id)
                                }}
                                className="p-1.5 rounded-xl text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 transition-colors"
                                aria-label="Result options"
                              >
                                <MoreVertical className="w-4 h-4" />
                              </button>

                              {/* Dropdown Menu Popup */}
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
                                      className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-indigo-50 dark:hover:bg-slate-800 hover:text-indigo-600 rounded-xl transition-colors"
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
                                        className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-emerald-50 dark:hover:bg-slate-800 hover:text-emerald-600 rounded-xl transition-colors"
                                      >
                                        <FileImage className="w-3.5 h-3.5 text-emerald-500" />
                                        View Marksheet
                                      </button>
                                    )}
                                  </m.div>
                                )}
                              </AnimatePresence>
                            </div>

                            {/* Status Score Box */}
                            <div>
                              {typeof result.score === 'number' ? (
                                <div className={`flex flex-col items-center justify-center p-2.5 sm:p-3 rounded-2xl border min-w-[95px] sm:min-w-[110px] min-h-[68px] text-center ${
                                  isPassing
                                    ? 'bg-emerald-50/80 dark:bg-emerald-950/40 border-emerald-100 dark:border-emerald-900/40'
                                    : 'bg-rose-50/80 dark:bg-rose-950/40 border-rose-100 dark:border-rose-900/40'
                                }`}>
                                  <span className={`text-base sm:text-lg font-black leading-tight ${
                                    isPassing ? 'text-emerald-600 dark:text-emerald-400' : 'text-rose-600 dark:text-rose-400'
                                  }`}>
                                    {result.score}{result.totalMarks ? `/${result.totalMarks}` : ''}
                                  </span>
                                  <span className={`text-[9px] sm:text-[10px] font-bold uppercase tracking-wider mt-0.5 ${
                                    isPassing ? 'text-emerald-700 dark:text-emerald-300' : 'text-rose-700 dark:text-rose-300'
                                  }`}>
                                    {result.percentage !== null ? `${result.percentage.toFixed(0)}% • ${isPassing ? 'PASS' : 'FAIL'}` : (isPassing ? 'PASS' : 'FAIL')}
                                  </span>
                                </div>
                              ) : result.rawGrade ? (
                                <div className="flex flex-col items-center justify-center p-2.5 sm:p-3 rounded-2xl bg-indigo-50/80 dark:bg-indigo-950/40 border border-indigo-100 dark:border-indigo-900/40 min-w-[95px] sm:min-w-[110px] min-h-[68px] text-center">
                                  <CheckCircle2 className="w-4 h-4 sm:w-5 sm:h-5 text-indigo-600 dark:text-indigo-400 mb-0.5" />
                                  <span className="text-xs sm:text-sm font-black text-indigo-700 dark:text-indigo-300 leading-tight">
                                    {result.rawGrade}
                                  </span>
                                  <span className="text-[9px] font-bold text-indigo-600/70 dark:text-indigo-400/70 uppercase">
                                    Graded
                                  </span>
                                </div>
                              ) : (
                                <div className="flex flex-col items-center justify-center p-2.5 sm:p-3 rounded-2xl bg-slate-50/90 dark:bg-slate-800/60 border border-slate-100 dark:border-slate-700/60 min-w-[95px] sm:min-w-[110px] min-h-[68px] text-center">
                                  <FileText className="w-4 h-4 sm:w-5 sm:h-5 text-slate-400 mb-1" />
                                  <span className="text-[9px] sm:text-[10px] font-medium text-slate-500 leading-tight">
                                    Marks<br />Pending
                                  </span>
                                </div>
                              )}
                            </div>
                          </div>
                        </div>

                        {/* Bottom Action Button: View Full Performance Breakdown */}
                        <div className="pt-1">
                          <button
                            type="button"
                            onClick={() => setSelectedResult(result)}
                            className="w-full py-3 px-4 rounded-2xl bg-[#5B4DF0] hover:bg-[#4E3FE3] text-white font-bold text-xs sm:text-sm shadow-md shadow-indigo-500/25 flex items-center justify-between transition-all active:scale-[0.99]"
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

      {/* 5. Comprehensive Details Modal */}
      <Dialog open={Boolean(selectedResult)} onOpenChange={(open) => !open && setSelectedResult(null)}>
        <DialogContent className="max-w-md rounded-3xl p-6 bg-white dark:bg-slate-900 border border-slate-100 dark:border-slate-800 shadow-2xl">
          {selectedResult && (
            <div className="space-y-5">
              <DialogHeader className="space-y-1.5">
                <div className="flex items-center gap-2">
                  <span className="px-2.5 py-0.5 rounded-md text-[10px] font-bold uppercase tracking-wider bg-indigo-50 text-indigo-700 dark:bg-indigo-950/60 dark:text-indigo-300">
                    {selectedResult.category === 'tuition' ? 'Tuition Exam' : selectedResult.category === 'school' ? 'School Exam' : selectedResult.category === 'test' ? 'Test Paper' : 'Homework'}
                  </span>
                  {selectedResult.batchName && (
                    <span className="px-2.5 py-0.5 rounded-md bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-300 text-[10px] font-semibold">
                      {selectedResult.batchName}
                    </span>
                  )}
                </div>
                <DialogTitle className="text-xl font-bold text-slate-900 dark:text-white">
                  {selectedResult.title}
                </DialogTitle>
                <DialogDescription className="text-xs text-slate-400">
                  {selectedResult.date ? new Date(selectedResult.date).toLocaleDateString('en-US', { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' }) : 'Date not recorded'}
                </DialogDescription>
              </DialogHeader>

              {/* Score Breakdown Box */}
              <div className="rounded-2xl bg-slate-50 dark:bg-slate-800/60 border border-slate-100 dark:border-slate-700/60 p-4 flex items-center justify-between">
                <div>
                  <p className="text-[10px] font-bold text-slate-400 uppercase tracking-wider">Score Obtained</p>
                  <div className="flex items-baseline gap-1 mt-0.5">
                    <span className="text-2xl font-black text-indigo-600 dark:text-indigo-400">
                      {typeof selectedResult.score === 'number' ? selectedResult.score : selectedResult.rawGrade || '—'}
                    </span>
                    {typeof selectedResult.totalMarks === 'number' && (
                      <span className="text-xs font-bold text-slate-400">/ {selectedResult.totalMarks}</span>
                    )}
                  </div>
                </div>

                {typeof selectedResult.percentage === 'number' && (
                  <div className="text-right">
                    <p className="text-[10px] font-bold text-slate-400 uppercase tracking-wider">Evaluation</p>
                    <span className={`inline-block mt-1 px-2.5 py-0.5 rounded-lg text-xs font-black ${
                      selectedResult.percentage >= 40
                        ? 'bg-emerald-100 dark:bg-emerald-950/80 text-emerald-700 dark:text-emerald-300'
                        : 'bg-rose-100 dark:bg-rose-950/80 text-rose-700 dark:text-rose-300'
                    }`}>
                      {selectedResult.percentage.toFixed(1)}% &bull; {selectedResult.percentage >= 40 ? 'PASS' : 'FAIL'}
                    </span>
                  </div>
                )}
              </div>

              {/* Remarks Box */}
              {selectedResult.remarks && (
                <div className="rounded-2xl bg-indigo-50/60 dark:bg-indigo-950/40 border border-indigo-100 dark:border-indigo-900/50 p-3.5 space-y-1">
                  <div className="flex items-center gap-1.5 text-xs font-bold text-indigo-600 dark:text-indigo-400">
                    <MessageSquare className="w-3.5 h-3.5" />
                    <span>Teacher Feedback</span>
                  </div>
                  <p className="text-xs text-slate-700 dark:text-slate-300 italic pl-5">
                    &ldquo;{selectedResult.remarks}&rdquo;
                  </p>
                </div>
              )}

              {/* Marksheet Attachments */}
              {selectedResult.source === 'exam' && (selectedResult.marksheetUrl || (selectedResult.marksheetPhotos && selectedResult.marksheetPhotos.length > 0)) && (
                <div className="space-y-2 pt-1">
                  <h5 className="text-[10px] font-bold text-slate-500 uppercase tracking-wider">Marksheet Photos</h5>
                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-2">
                    {selectedResult.marksheetPhotos && selectedResult.marksheetPhotos.length > 0 ? (
                      selectedResult.marksheetPhotos.map((photo, index) => (
                        <a
                          key={index}
                          href={photo.url}
                          target="_blank"
                          rel="noopener noreferrer"
                          className="flex items-center justify-between p-2.5 rounded-xl border border-indigo-100 dark:border-indigo-900/50 bg-indigo-50/40 dark:bg-indigo-950/30 text-indigo-700 dark:text-indigo-300 hover:bg-indigo-100/50 text-xs font-bold transition-all shadow-sm"
                        >
                          <span className="flex items-center gap-2">
                            <FileImage className="w-3.5 h-3.5" />
                            {selectedResult.marksheetPhotos && selectedResult.marksheetPhotos.length === 1 ? 'View Marksheet' : `Page ${index + 1}`}
                          </span>
                          <ArrowUpRight className="w-3.5 h-3.5" />
                        </a>
                      ))
                    ) : selectedResult.marksheetUrl ? (
                      <a
                        href={selectedResult.marksheetUrl}
                        target="_blank"
                        rel="noopener noreferrer"
                        className="flex items-center justify-between p-2.5 rounded-xl border border-indigo-100 dark:border-indigo-900/50 bg-indigo-50/40 dark:bg-indigo-950/30 text-indigo-700 dark:text-indigo-300 hover:bg-indigo-100/50 text-xs font-bold transition-all shadow-sm"
                      >
                        <span className="flex items-center gap-2">
                          <FileImage className="w-3.5 h-3.5" />
                          View Marksheet
                        </span>
                        <ArrowUpRight className="w-3.5 h-3.5" />
                      </a>
                    ) : null}
                  </div>
                </div>
              )}

              <div>
                <Button
                  onClick={() => setSelectedResult(null)}
                  className="w-full rounded-2xl bg-slate-900 dark:bg-white text-white dark:text-slate-900 font-bold hover:bg-slate-800"
                >
                  Close
                </Button>
              </div>
            </div>
          )}
        </DialogContent>
      </Dialog>
    </div>
  )
}
