'use client'

import React, { useState, useEffect, useRef, useMemo } from 'react'
import Link from 'next/link'
import { createClient } from '@/lib/supabase/client'
import {
  FileText,
  Download,
  Calendar,
  BookOpen,
  Search,
  Upload,
  CheckCircle2,
  Clock,
  MoreVertical,
  SlidersHorizontal,
  ChevronRight,
  Sparkles,
  Eye,
  Check,
  X,
  FileSpreadsheet,
  Layers,
  FolderOpen,
  GraduationCap,
  Award,
  ArrowUpRight,
  ArrowLeft,
  FileCheck,
  AlertCircle,
  Paperclip,
  CheckCheck
} from 'lucide-react'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogDescription,
} from '@/components/ui/dialog'
import { Batch, TestPaper, TestSubmission } from '@/types/database'
import { toast } from 'sonner'
import { uploadFile } from '@/lib/upload-file'
import { usePathname, useRouter, useSearchParams } from 'next/navigation'
import { validateFile } from '@/lib/file-validation'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { m, AnimatePresence } from '@/lib/motion'

interface TestPaperWithSubmission extends TestPaper {
  batch?: Batch
  submission?: TestSubmission
}

export default function StudentTestPapersPage() {
  const supabase = createClient()
  const router = useRouter()
  const pathname = usePathname()
  const searchParams = useSearchParams()

  const [testPapers, setTestPapers] = useState<TestPaperWithSubmission[]>([])
  const [batches, setBatches] = useState<Batch[]>([])
  const [loading, setLoading] = useState(true)
  const [selectedBatch, setSelectedBatch] = useState<string>('all')
  const [searchQuery, setSearchQuery] = useState('')
  const [filterTab, setFilterTab] = useState<'all' | 'pending' | 'submitted'>('all')
  const [showFilterModal, setShowFilterModal] = useState(false)
  const [activeMenuPaperId, setActiveMenuPaperId] = useState<string | null>(null)
  const [selectedPaperDetails, setSelectedPaperDetails] = useState<TestPaperWithSubmission | null>(null)
  const [uploadingPaperId, setUploadingPaperId] = useState<string | null>(null)
  const [selectedPaperForSubmit, setSelectedPaperForSubmit] = useState<string | null>(null)
  const [currentUser, setCurrentUser] = useState<{ id: string } | null>(null)
  const fileInputRef = useRef<HTMLInputElement>(null)

  useEffect(() => {
    fetchData()
  }, [])

  useOnlineSync(fetchData)

  useEffect(() => {
    const downloadError = searchParams.get('downloadError')
    if (!downloadError) return

    toast.error(downloadError)

    const nextSearchParams = new URLSearchParams(searchParams.toString())
    nextSearchParams.delete('downloadError')
    const nextQuery = nextSearchParams.toString()
    router.replace(nextQuery ? `${pathname}?${nextQuery}` : pathname)
  }, [pathname, router, searchParams])

  // Close 3-dots popup on click outside
  useEffect(() => {
    const handleClickOutside = () => setActiveMenuPaperId(null)
    if (activeMenuPaperId) {
      window.addEventListener('click', handleClickOutside)
      return () => window.removeEventListener('click', handleClickOutside)
    }
  }, [activeMenuPaperId])

  async function fetchData() {
    try {
      let userId: string | null = null
      try {
        const { data: { user } } = await supabase.auth.getUser()
        userId = user?.id ?? null
        if (userId && typeof localStorage !== 'undefined') {
          localStorage.setItem('svr:last-user-id', userId)
        }
      } catch { /* offline */ }

      if (!userId && typeof localStorage !== 'undefined') {
        userId = localStorage.getItem('svr:last-user-id')
      }
      if (!userId) {
        setLoading(false)
        return
      }
      setCurrentUser({ id: userId })

      const cacheKey = `offline:student-test-papers:${userId}`
      const cached = await readOfflineCache<{ testPapers: TestPaperWithSubmission[]; batches: Batch[] }>(cacheKey)
      if (cached) {
        setTestPapers(cached.testPapers || [])
        setBatches(cached.batches || [])
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      // 1. Fetch student's enrolled batch IDs
      const { data: enrollments } = await supabase
        .from('enrollments')
        .select('batch_id')
        .eq('student_id', userId)
        .eq('is_active', true)

      const batchIds = enrollments?.map((e: { batch_id: string }) => e.batch_id) || []

      // 2. Fetch batch details and test papers in parallel
      const [batchesRes, individualPapersRes, batchPapersRes] = await Promise.all([
        batchIds.length > 0
          ? supabase.from('batches').select('*').in('id', batchIds)
          : Promise.resolve({ data: [], error: null }),
        supabase.from('test_papers').select('*').eq('student_id', userId),
        batchIds.length > 0
          ? supabase.from('test_papers').select('*').in('batch_id', batchIds)
          : Promise.resolve({ data: [], error: null })
      ])

      const currentBatches: Batch[] = batchesRes.data || []
      setBatches(currentBatches)

      const allPapers = [
        ...(individualPapersRes.data || []),
        ...(batchPapersRes.data || [])
      ]

      const uniquePapers = Array.from(
        new Map(allPapers.map((p: TestPaper) => [p.id, p])).values()
      ).sort((a, b) => new Date(b.test_date).getTime() - new Date(a.test_date).getTime())

      // 3. Fetch user's submissions
      const { data: submissions } = await supabase
        .from('test_submissions')
        .select('*')
        .eq('student_id', userId)

      const submissionMap = new Map<string, TestSubmission>(
        (submissions || []).map((s: TestSubmission) => [s.test_paper_id, s])
      )

      const papersWithMetadata: TestPaperWithSubmission[] = uniquePapers.map((paper: TestPaper) => ({
        ...paper,
        batch: currentBatches.find((b: Batch) => b.id === paper.batch_id),
        submission: submissionMap.get(paper.id),
      }))

      setTestPapers(papersWithMetadata)
      await writeOfflineCache(cacheKey, { testPapers: papersWithMetadata, batches: currentBatches }, 7 * 24 * 60 * 60 * 1000)
    } catch (err) {
      if (!testPapers.length) {
        console.error('Data fetch failed:', err)
        toast.error('Unable to load test papers right now.')
      }
    } finally {
      setLoading(false)
    }
  }

  const handleFileSelect = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0]
    if (!file || !selectedPaperForSubmit) return

    const validation = validateFile(file, 'test_submission')
    if (!validation.valid) {
      toast.error(validation.error || 'Invalid test submission file')
      return
    }

    setUploadingPaperId(selectedPaperForSubmit)

    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) throw new Error('Not authenticated')

      const { data: profile } = await supabase
        .from('profiles')
        .select('full_name')
        .eq('id', user.id)
        .single()

      const studentName = profile?.full_name || 'Student'
      const paper = testPapers.find(p => p.id === selectedPaperForSubmit)
      const testPaperTitle = paper?.title || 'Test Paper'

      if (paper?.test_type === 'tuition') {
        throw new Error('This is an in-class tuition test. Submission is evaluated physically.')
      }

      const { url: driveUrl } = await uploadFile(file, 'test_submission', `${testPaperTitle}/${studentName}`)

      const persistRes = await fetch('/api/student/test-submissions/submit', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          testPaperId: selectedPaperForSubmit,
          fileUrl: driveUrl,
          fileName: file.name,
        }),
      })

      if (!persistRes.ok) {
        const errorPayload = await persistRes.json().catch(() => ({ error: 'Failed to save submission' }))
        const persistMessage =
          typeof errorPayload?.error === 'string' && errorPayload.error.trim()
            ? errorPayload.error.trim()
            : 'Failed to save submission'
        throw new Error(persistMessage)
      }

      const persisted = (await persistRes.json().catch(() => null)) as { data?: { id?: string } } | null
      const submissionId = persisted?.data?.id

      try {
        await fetch('/api/test-submissions/notify', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            testPaperId: selectedPaperForSubmit,
            testPaperTitle,
            studentName,
            submissionId,
          })
        })
      } catch (notifyError) {
        console.warn('Failed to notify tutors:', notifyError)
      }

      toast.success('Answer sheet submitted successfully!')
      fetchData()
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Failed to submit answer sheet. Please try again.'
      toast.error(message)
    } finally {
      setUploadingPaperId(null)
      setSelectedPaperForSubmit(null)
      if (fileInputRef.current) {
        fileInputRef.current.value = ''
      }
    }
  }

  const triggerFileInput = (paperId: string) => {
    setSelectedPaperForSubmit(paperId)
    fileInputRef.current?.click()
  }

  // Filter papers based on Search, Batch, and Tabs (All, Pending, Submitted)
  const filteredPapers = useMemo(() => {
    return testPapers.filter(paper => {
      const matchesBatch = selectedBatch === 'all' ||
        (selectedBatch === 'individual' && !paper.batch_id) ||
        paper.batch_id === selectedBatch

      const q = searchQuery.toLowerCase().trim()
      const matchesSearch = !q ||
        paper.title?.toLowerCase().includes(q) ||
        paper.description?.toLowerCase().includes(q) ||
        paper.batch?.name?.toLowerCase().includes(q) ||
        paper.batch?.subject?.toLowerCase().includes(q)

      let matchesTab = true
      if (filterTab === 'pending') {
        // Pending: Home tests awaiting student submission
        matchesTab = paper.test_type !== 'tuition' && !paper.submission
      } else if (filterTab === 'submitted') {
        matchesTab = Boolean(paper.submission)
      }

      return matchesBatch && matchesSearch && matchesTab
    })
  }, [testPapers, selectedBatch, searchQuery, filterTab])

  // Count metrics for quick strip
  const totalCount = testPapers.length
  const pendingCount = testPapers.filter(p => p.test_type !== 'tuition' && !p.submission).length
  const submittedCount = testPapers.filter(p => p.submission).length

  // Date Header Formatter
  const formatDateHeader = (dateStr: string) => {
    if (!dateStr) return 'Unscheduled'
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

    const formattedDate = itemDate.toLocaleDateString('en-US', {
      month: 'short',
      day: 'numeric',
      year: 'numeric'
    })

    if (isToday) return `Today • ${formattedDate}`
    if (isYesterday) return `Yesterday • ${formattedDate}`
    return `${itemDate.toLocaleDateString('en-US', { weekday: 'short' })} • ${formattedDate}`
  }

  // Format short date for badges
  const formatShortDate = (dateStr: string) => {
    if (!dateStr) return ''
    const d = new Date(dateStr)
    return d.toLocaleDateString('en-US', { month: 'short', day: 'numeric' })
  }

  // Group papers by date string
  const groupedPapers = useMemo(() => {
    const groups: Record<string, TestPaperWithSubmission[]> = {}
    for (const paper of filteredPapers) {
      const dateKey = paper.test_date || 'unscheduled'
      if (!groups[dateKey]) {
        groups[dateKey] = []
      }
      groups[dateKey].push(paper)
    }
    return groups
  }, [filteredPapers])

  const sortedDateKeys = useMemo(() => {
    return Object.keys(groupedPapers).sort((a, b) => {
      if (a === 'unscheduled') return 1
      if (b === 'unscheduled') return -1
      return new Date(b).getTime() - new Date(a).getTime()
    })
  }, [groupedPapers])

  if (loading && testPapers.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[50vh] space-y-3">
        <m.div
          animate={{ rotate: 360 }}
          transition={{ duration: 1, repeat: Infinity, ease: 'linear' }}
          className="w-10 h-10 border-2 border-indigo-600/20 border-t-indigo-600 rounded-full"
        />
        <p className="text-xs font-semibold text-slate-400 animate-pulse">Loading exam papers...</p>
      </div>
    )
  }

  return (
    <div className="space-y-4 max-w-2xl mx-auto pb-20 px-2 sm:px-4">
      {/* Top Navigation Bar with Back Button */}
      <div className="flex items-center justify-between gap-2 pt-1">
        <Link
          href="/student/papers"
          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-bold text-slate-700 dark:text-slate-200 bg-white dark:bg-slate-900 hover:bg-slate-100 dark:hover:bg-slate-800 border border-slate-200/80 dark:border-slate-800 transition-all shadow-2xs active:scale-95 shrink-0"
        >
          <ArrowLeft className="w-3.5 h-3.5" />
          <span>Papers Hub</span>
        </Link>

        <div className="flex items-center gap-1 p-1 rounded-2xl bg-slate-100 dark:bg-slate-800/90 border border-slate-200/70 dark:border-slate-700/70 text-xs font-semibold">
          <Link
            href="/student/papers"
            className="flex items-center gap-1.5 px-2.5 py-1 rounded-xl text-slate-500 hover:text-slate-900 dark:hover:text-white transition-colors"
          >
            <Layers className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">Hub</span>
          </Link>

          <Link
            href="/student/question-papers"
            className="flex items-center gap-1.5 px-2.5 py-1 rounded-xl text-slate-500 dark:text-slate-400 hover:text-indigo-600 transition-colors"
          >
            <FolderOpen className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">Question Papers</span>
          </Link>

          <span className="flex items-center gap-1.5 px-3 py-1 rounded-xl bg-white dark:bg-slate-900 text-indigo-600 dark:text-indigo-400 shadow-xs border border-slate-200/60 dark:border-slate-800 font-bold">
            <FileText className="w-3.5 h-3.5" />
            <span>Test Papers</span>
          </span>
        </div>
      </div>

      {/* Hidden file input for submitting answers */}
      <input
        ref={fileInputRef}
        type="file"
        accept=".pdf,.jpg,.jpeg,.png"
        onChange={handleFileSelect}
        className="hidden"
        title="Upload submission file"
        aria-label="Upload submission file"
      />

      {/* Modern Compact Header with Quick Metrics */}
      <div className="rounded-3xl border border-slate-200/80 dark:border-slate-800/80 bg-gradient-to-b from-white to-slate-50/50 dark:from-slate-900 dark:to-slate-900/60 p-4 sm:p-5 shadow-xs space-y-4">
        <div className="flex items-center justify-between">
          <div className="flex items-center gap-3">
            <div className="w-11 h-11 rounded-2xl bg-indigo-600/10 dark:bg-indigo-500/20 text-indigo-600 dark:text-indigo-400 flex items-center justify-center shrink-0 border border-indigo-200/50 dark:border-indigo-800/50">
              <FileSpreadsheet className="w-5 h-5" />
            </div>
            <div>
              <h1 className="text-xl sm:text-2xl font-black tracking-tight text-slate-900 dark:text-white">
                Exam &amp; Test Papers
              </h1>
              <p className="text-xs text-slate-500 dark:text-slate-400">
                Download question papers &amp; submit your answer sheets
              </p>
            </div>
          </div>
        </div>

        {/* 3 Modern Metric Stat Pills */}
        <div className="grid grid-cols-3 gap-2 pt-1">
          <div className="rounded-2xl p-2.5 sm:p-3 bg-indigo-50/70 dark:bg-indigo-950/30 border border-indigo-100/80 dark:border-indigo-900/40 text-center">
            <p className="text-[10px] font-bold uppercase tracking-wider text-indigo-600 dark:text-indigo-400">Total Tests</p>
            <p className="text-lg sm:text-xl font-black text-slate-900 dark:text-white mt-0.5">{totalCount}</p>
          </div>

          <div className={`rounded-2xl p-2.5 sm:p-3 border text-center transition-all ${
            pendingCount > 0
              ? 'bg-amber-50/80 dark:bg-amber-950/30 border-amber-200/70 dark:border-amber-900/40 text-amber-700 dark:text-amber-300'
              : 'bg-slate-50 dark:bg-slate-800/50 border-slate-200/60 dark:border-slate-800 text-slate-500'
          }`}>
            <p className="text-[10px] font-bold uppercase tracking-wider">Pending Sheets</p>
            <p className="text-lg sm:text-xl font-black mt-0.5">{pendingCount}</p>
          </div>

          <div className="rounded-2xl p-2.5 sm:p-3 bg-emerald-50/70 dark:bg-emerald-950/30 border border-emerald-100/80 dark:border-emerald-900/40 text-center">
            <p className="text-[10px] font-bold uppercase tracking-wider text-emerald-600 dark:text-emerald-400">Submitted</p>
            <p className="text-lg sm:text-xl font-black text-slate-900 dark:text-white mt-0.5">{submittedCount}</p>
          </div>
        </div>
      </div>

      {/* Modern Search & Segmented Filter Bar */}
      <div className="space-y-2.5">
        <div className="flex items-center gap-2">
          {/* Search Box */}
          <div className="relative flex-1 flex items-center bg-white dark:bg-slate-900 rounded-2xl border border-slate-200/80 dark:border-slate-800 px-3.5 py-1 focus-within:border-indigo-500 focus-within:ring-2 focus-within:ring-indigo-500/20 transition-all">
            <Search className="w-4 h-4 text-slate-400 shrink-0" />
            <input
              type="text"
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              placeholder="Search by subject, title or batch..."
              className="w-full bg-transparent px-2.5 py-2 text-xs sm:text-sm text-slate-900 dark:text-white placeholder:text-slate-400 focus:outline-none"
            />
            {searchQuery && (
              <button
                type="button"
                onClick={() => setSearchQuery('')}
                className="p-1 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 rounded-full"
                aria-label="Clear search"
              >
                <X className="w-3.5 h-3.5" />
              </button>
            )}
          </div>

          {/* Batch Filter Button */}
          <button
            type="button"
            onClick={() => setShowFilterModal(true)}
            className={`p-2.5 rounded-2xl border transition-all flex items-center gap-1.5 shrink-0 text-xs font-bold ${
              selectedBatch !== 'all'
                ? 'bg-indigo-600 text-white border-indigo-600 shadow-xs'
                : 'bg-white dark:bg-slate-900 border-slate-200/80 dark:border-slate-800 text-slate-600 dark:text-slate-300 hover:border-indigo-300'
            }`}
            title="Filter by Batch"
          >
            <SlidersHorizontal className="w-4 h-4" />
            <span className="hidden sm:inline">
              {selectedBatch === 'all' ? 'Batches' : batches.find(b => b.id === selectedBatch)?.name || 'Filtered'}
            </span>
          </button>
        </div>

        {/* Filter Pills Tabs */}
        <div className="flex items-center gap-2 overflow-x-auto pb-0.5 no-scrollbar">
          <button
            type="button"
            onClick={() => setFilterTab('all')}
            className={`rounded-full px-4 py-1.5 text-xs font-bold transition-all shrink-0 flex items-center gap-1.5 ${
              filterTab === 'all'
                ? 'bg-slate-900 text-white dark:bg-white dark:text-slate-900 shadow-xs'
                : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
            }`}
          >
            <span>All Tests</span>
            <span className={`px-1.5 py-0.2 rounded-full text-[10px] ${
              filterTab === 'all' ? 'bg-white/20 dark:bg-black/20 text-white dark:text-slate-900' : 'bg-slate-100 dark:bg-slate-800 text-slate-500'
            }`}>
              {totalCount}
            </span>
          </button>

          <button
            type="button"
            onClick={() => setFilterTab('pending')}
            className={`rounded-full px-4 py-1.5 text-xs font-bold transition-all shrink-0 flex items-center gap-1.5 ${
              filterTab === 'pending'
                ? 'bg-amber-600 text-white shadow-xs'
                : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
            }`}
          >
            <span>Pending Sheets</span>
            {pendingCount > 0 && (
              <span className={`px-1.5 py-0.2 rounded-full text-[10px] ${
                filterTab === 'pending' ? 'bg-white/25 text-white' : 'bg-amber-100 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300'
              }`}>
                {pendingCount}
              </span>
            )}
          </button>

          <button
            type="button"
            onClick={() => setFilterTab('submitted')}
            className={`rounded-full px-4 py-1.5 text-xs font-bold transition-all shrink-0 flex items-center gap-1.5 ${
              filterTab === 'submitted'
                ? 'bg-emerald-600 text-white shadow-xs'
                : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
            }`}
          >
            <span>Submitted</span>
            <span className={`px-1.5 py-0.2 rounded-full text-[10px] ${
              filterTab === 'submitted' ? 'bg-white/25 text-white' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-950/60 dark:text-emerald-300'
            }`}>
              {submittedCount}
            </span>
          </button>

          {selectedBatch !== 'all' && (
            <button
              type="button"
              onClick={() => setSelectedBatch('all')}
              className="ml-auto text-[11px] font-bold text-indigo-600 dark:text-indigo-400 flex items-center gap-1 shrink-0 px-2 py-1 hover:underline"
            >
              Clear Filter <X className="w-3 h-3" />
            </button>
          )}
        </div>
      </div>

      {/* Exam Papers List */}
      {sortedDateKeys.length === 0 ? (
        <m.div
          initial={{ opacity: 0, scale: 0.98 }}
          animate={{ opacity: 1, scale: 1 }}
          className="rounded-3xl border border-dashed border-slate-200 dark:border-slate-800 p-8 text-center bg-white/60 dark:bg-slate-900/60 space-y-2"
        >
          <div className="w-12 h-12 rounded-2xl bg-indigo-50 dark:bg-indigo-950/50 text-indigo-600 dark:text-indigo-400 flex items-center justify-center mx-auto">
            <FileSpreadsheet className="w-6 h-6" />
          </div>
          <h3 className="text-sm font-bold text-slate-800 dark:text-white">No test papers found</h3>
          <p className="text-xs text-slate-400 max-w-xs mx-auto">
            {filterTab === 'pending'
              ? 'All pending answer sheets have been submitted!'
              : 'No test papers found matching your search or filters.'}
          </p>
        </m.div>
      ) : (
        <div className="space-y-6 pt-1">
          {sortedDateKeys.map((dateKey) => {
            const papersInGroup = groupedPapers[dateKey]
            const dateLabel = formatDateHeader(dateKey)

            return (
              <div key={dateKey} className="space-y-3">
                {/* Clean Date Marker Header */}
                <div className="flex items-center gap-2 px-1">
                  <span className="text-[11px] font-bold uppercase tracking-wider text-slate-500 dark:text-slate-400">
                    {dateLabel}
                  </span>
                  <div className="h-px flex-1 bg-slate-200/70 dark:bg-slate-800" />
                </div>

                {/* Exam Cards */}
                <div className="space-y-3.5">
                  {papersInGroup.map((paper, idx) => {
                    const isTuitionTest = paper.test_type === 'tuition'
                    const hasPdf = Boolean(paper.file_url)
                    const isSubmitted = Boolean(paper.submission)
                    const subjectName = paper.batch?.subject || 'General'
                    const batchName = paper.batch?.name || 'Assigned Test'

                    return (
                      <m.div
                        key={paper.id}
                        initial={{ opacity: 0, y: 10 }}
                        animate={{ opacity: 1, y: 0 }}
                        transition={{ duration: 0.25, delay: idx * 0.03 }}
                        className="rounded-3xl border border-slate-200/80 dark:border-slate-800/80 bg-white dark:bg-slate-900 p-4 sm:p-5 shadow-xs hover:border-slate-300 dark:hover:border-slate-700 transition-all space-y-3.5 relative overflow-hidden"
                      >
                        {/* 1. Header Badges Row */}
                        <div className="flex items-center justify-between gap-2">
                          <div className="flex flex-wrap items-center gap-1.5">
                            {/* Subject Pill */}
                            <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-lg bg-indigo-50 dark:bg-indigo-950/60 text-indigo-700 dark:text-indigo-300 text-[11px] font-extrabold tracking-wide">
                              <BookOpen className="w-3 h-3" />
                              {subjectName}
                            </span>

                            {/* Batch Pill */}
                            <span className="px-2 py-0.5 rounded-lg bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-300 text-[10px] font-semibold truncate max-w-[130px]">
                              {batchName}
                            </span>

                            {/* Test Type Tag */}
                            {isTuitionTest ? (
                              <span className="px-2 py-0.5 rounded-lg bg-amber-50 dark:bg-amber-950/40 text-amber-700 dark:text-amber-300 border border-amber-200/50 dark:border-amber-900/40 text-[10px] font-bold">
                                In-Class Test
                              </span>
                            ) : (
                              <span className="px-2 py-0.5 rounded-lg bg-blue-50 dark:bg-blue-950/40 text-blue-700 dark:text-blue-300 border border-blue-200/50 dark:border-blue-900/40 text-[10px] font-bold">
                                Home Exam
                              </span>
                            )}
                          </div>

                          {/* 3-Dots Options Menu */}
                          <div className="relative shrink-0">
                            <button
                              type="button"
                              onClick={(e) => {
                                e.stopPropagation()
                                setActiveMenuPaperId(activeMenuPaperId === paper.id ? null : paper.id)
                              }}
                              className="p-1 rounded-lg text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 transition-colors"
                              aria-label="Options"
                            >
                              <MoreVertical className="w-4 h-4" />
                            </button>

                            <AnimatePresence>
                              {activeMenuPaperId === paper.id && (
                                <m.div
                                  initial={{ opacity: 0, scale: 0.92, y: -4 }}
                                  animate={{ opacity: 1, scale: 1, y: 0 }}
                                  exit={{ opacity: 0, scale: 0.92, y: -4 }}
                                  transition={{ duration: 0.12 }}
                                  className="absolute right-0 top-7 z-30 w-44 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 shadow-xl p-1.5 space-y-0.5"
                                >
                                  {hasPdf && (
                                    <a
                                      href={`/api/test-papers/${paper.id}/view?mode=download&returnTo=${encodeURIComponent(pathname)}`}
                                      className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-indigo-50 dark:hover:bg-slate-800 hover:text-indigo-600 rounded-xl transition-colors"
                                      onClick={() => setActiveMenuPaperId(null)}
                                    >
                                      <Download className="w-3.5 h-3.5 text-indigo-500" />
                                      Download Paper
                                    </a>
                                  )}

                                  {isSubmitted && (
                                    <a
                                      href={`/api/test-submissions/${paper.submission?.id}/view`}
                                      target="_blank"
                                      rel="noopener noreferrer"
                                      className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-emerald-50 dark:hover:bg-slate-800 hover:text-emerald-600 rounded-xl transition-colors"
                                      onClick={() => setActiveMenuPaperId(null)}
                                    >
                                      <Eye className="w-3.5 h-3.5 text-emerald-500" />
                                      View Answer Sheet
                                    </a>
                                  )}

                                  {paper.submission?.corrected_file_url && (
                                    <a
                                      href={`/api/test-submissions/${paper.submission.id}/view?kind=corrected`}
                                      target="_blank"
                                      rel="noopener noreferrer"
                                      className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-emerald-50 dark:hover:bg-slate-800 hover:text-emerald-600 rounded-xl transition-colors"
                                      onClick={() => setActiveMenuPaperId(null)}
                                    >
                                      <Paperclip className="w-3.5 h-3.5 text-emerald-500" />
                                      View Corrected File
                                    </a>
                                  )}

                                  <button
                                    type="button"
                                    onClick={() => {
                                      setSelectedPaperDetails(paper)
                                      setActiveMenuPaperId(null)
                                    }}
                                    className="flex items-center gap-2 w-full px-3 py-2 text-xs font-semibold text-slate-700 dark:text-slate-200 hover:bg-slate-100 dark:hover:bg-slate-800 rounded-xl transition-colors"
                                  >
                                    <FileSpreadsheet className="w-3.5 h-3.5 text-slate-400" />
                                    Paper Details
                                  </button>
                                </m.div>
                              )}
                            </AnimatePresence>
                          </div>
                        </div>

                        {/* 2. Paper Title & Date Info */}
                        <div className="space-y-0.5">
                          <h2 className="text-base sm:text-lg font-black tracking-tight text-slate-900 dark:text-white leading-snug">
                            {paper.title}
                          </h2>
                          {paper.description && (
                            <p className="text-xs text-slate-500 dark:text-slate-400 line-clamp-1">
                              {paper.description}
                            </p>
                          )}
                        </div>

                        {/* 3. Dual-Sheet Action Grid: Question Paper & Answer Sheet */}
                        <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5 pt-1">
                          {/* Box 1: Question Paper Sheet */}
                          <div className="rounded-2xl p-3 bg-slate-50/80 dark:bg-slate-800/50 border border-slate-200/60 dark:border-slate-700/60 flex items-center justify-between gap-2">
                            <div className="flex items-center gap-2.5 min-w-0">
                              <div className="w-8 h-8 rounded-xl bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-700 text-indigo-600 dark:text-indigo-400 flex items-center justify-center shrink-0 shadow-2xs">
                                <FileText className="w-4 h-4" />
                              </div>
                              <div className="min-w-0">
                                <p className="text-[10px] font-bold uppercase tracking-wider text-slate-400">Question Paper</p>
                                <p className="text-xs font-bold text-slate-800 dark:text-slate-200 truncate">
                                  {hasPdf ? 'PDF Ready' : 'Pending Upload'}
                                </p>
                              </div>
                            </div>

                            {hasPdf ? (
                              <a
                                href={`/api/test-papers/${paper.id}/view?mode=download&returnTo=${encodeURIComponent(pathname)}`}
                                className="px-3 py-1.5 rounded-xl bg-indigo-600 hover:bg-indigo-700 text-white text-xs font-bold shrink-0 flex items-center gap-1 shadow-xs transition-all active:scale-95"
                              >
                                <Download className="w-3.5 h-3.5" />
                                <span>Get Paper</span>
                              </a>
                            ) : (
                              <span className="text-[10px] font-semibold text-slate-400 px-2 py-1">
                                Unavailable
                              </span>
                            )}
                          </div>

                          {/* Box 2: Answer Sheet Section */}
                          {isTuitionTest ? (
                            <div className="rounded-2xl p-3 bg-amber-50/50 dark:bg-amber-950/20 border border-amber-200/50 dark:border-amber-900/30 flex items-center justify-between gap-2">
                              <div className="flex items-center gap-2.5 min-w-0">
                                <div className="w-8 h-8 rounded-xl bg-amber-100/70 dark:bg-amber-900/40 text-amber-700 dark:text-amber-400 flex items-center justify-center shrink-0">
                                  <GraduationCap className="w-4 h-4" />
                                </div>
                                <div className="min-w-0">
                                  <p className="text-[10px] font-bold uppercase tracking-wider text-amber-700 dark:text-amber-400">Answer Sheet</p>
                                  <p className="text-xs font-bold text-slate-800 dark:text-slate-200 truncate">
                                    In-Class Evaluation
                                  </p>
                                </div>
                              </div>
                              <span className="text-[10px] font-bold text-amber-700 dark:text-amber-300 bg-amber-100/60 dark:bg-amber-900/40 px-2.5 py-1 rounded-lg shrink-0">
                                Physical
                              </span>
                            </div>
                          ) : isSubmitted ? (
                            <div className="rounded-2xl p-3 bg-emerald-50/60 dark:bg-emerald-950/20 border border-emerald-200/60 dark:border-emerald-900/30 flex items-center justify-between gap-2">
                              <div className="flex items-center gap-2.5 min-w-0">
                                <div className="w-8 h-8 rounded-xl bg-emerald-100 dark:bg-emerald-900/50 text-emerald-600 dark:text-emerald-400 flex items-center justify-center shrink-0">
                                  <FileCheck className="w-4 h-4" />
                                </div>
                                <div className="min-w-0">
                                  <div className="flex items-center gap-1.5">
                                    <p className="text-[10px] font-bold uppercase tracking-wider text-emerald-700 dark:text-emerald-400">Answer Sheet</p>
                                    {paper.submission?.grade && (
                                      <span className="px-1.5 py-0.2 rounded-md bg-emerald-600 text-white text-[9px] font-black">
                                        {paper.submission.grade}
                                      </span>
                                    )}
                                  </div>
                                  <p className="text-xs font-bold text-slate-800 dark:text-slate-200 truncate">
                                    {paper.submission?.file_name || 'Submitted'}
                                  </p>
                                </div>
                              </div>

                              <a
                                href={`/api/test-submissions/${paper.submission?.id}/view`}
                                target="_blank"
                                rel="noopener noreferrer"
                                className="px-2.5 py-1.5 rounded-xl bg-white dark:bg-slate-900 border border-emerald-200 dark:border-emerald-800 text-emerald-700 dark:text-emerald-300 hover:bg-emerald-50 dark:hover:bg-slate-800 text-xs font-bold shrink-0 flex items-center gap-1 transition-all"
                              >
                                <Eye className="w-3.5 h-3.5" />
                                <span>View</span>
                              </a>
                            </div>
                          ) : (
                            <div className="rounded-2xl p-3 bg-indigo-50/60 dark:bg-indigo-950/20 border border-indigo-200/60 dark:border-indigo-900/30 flex items-center justify-between gap-2">
                              <div className="flex items-center gap-2.5 min-w-0">
                                <div className="w-8 h-8 rounded-xl bg-indigo-100 dark:bg-indigo-900/50 text-indigo-600 dark:text-indigo-400 flex items-center justify-center shrink-0">
                                  <Upload className="w-4 h-4" />
                                </div>
                                <div className="min-w-0">
                                  <p className="text-[10px] font-bold uppercase tracking-wider text-indigo-600 dark:text-indigo-400">Answer Sheet</p>
                                  <p className="text-xs font-bold text-slate-800 dark:text-slate-200 truncate">
                                    {uploadingPaperId === paper.id ? 'Uploading...' : 'Not Submitted'}
                                  </p>
                                </div>
                              </div>

                              <button
                                type="button"
                                onClick={() => triggerFileInput(paper.id)}
                                disabled={uploadingPaperId === paper.id}
                                className="px-3 py-1.5 rounded-xl bg-[#5B4DF0] hover:bg-[#4E3FE3] text-white text-xs font-bold shrink-0 flex items-center gap-1 shadow-xs transition-all active:scale-95 disabled:opacity-60"
                              >
                                {uploadingPaperId === paper.id ? (
                                  <Clock className="w-3.5 h-3.5 animate-spin" />
                                ) : (
                                  <Upload className="w-3.5 h-3.5" />
                                )}
                                <span>{uploadingPaperId === paper.id ? 'Saving...' : 'Upload'}</span>
                              </button>
                            </div>
                          )}
                        </div>

                        {(paper.submission?.feedback || paper.submission?.corrected_file_url) && (
                          <div className="rounded-2xl p-3 bg-emerald-50/70 dark:bg-emerald-950/25 border border-emerald-200/70 dark:border-emerald-900/40 space-y-2">
                            {paper.submission.feedback && (
                              <p className="text-xs text-emerald-900 dark:text-emerald-200 whitespace-pre-wrap">
                                <span className="font-bold">Tutor Remark:</span> {paper.submission.feedback}
                              </p>
                            )}
                            {paper.submission.corrected_file_url && (
                              <div className="flex flex-wrap items-center justify-between gap-2 rounded-xl bg-white/90 dark:bg-slate-900/80 px-2.5 py-1.5 border border-emerald-200/70 dark:border-emerald-800/50">
                                <span className="inline-flex items-center gap-1.5 text-xs font-bold text-emerald-800 dark:text-emerald-200 truncate">
                                  <Paperclip className="w-3.5 h-3.5 text-emerald-600 shrink-0" />
                                  <span className="truncate">{paper.submission.corrected_file_name || 'Corrected File'}</span>
                                </span>
                                <div className="flex items-center gap-1.5 shrink-0">
                                  <a
                                    href={`/api/test-submissions/${paper.submission.id}/view?kind=corrected`}
                                    target="_blank"
                                    rel="noopener noreferrer"
                                    className="inline-flex items-center gap-1 px-2 py-0.5 rounded-lg bg-indigo-50 dark:bg-indigo-950/50 text-indigo-600 dark:text-indigo-400 text-[11px] font-bold hover:underline"
                                  >
                                    <Eye className="w-3 h-3" />
                                    View
                                  </a>
                                  <a
                                    href={`/api/test-submissions/${paper.submission.id}/view?kind=corrected&mode=download`}
                                    target="_blank"
                                    rel="noopener noreferrer"
                                    className="inline-flex items-center gap-1 px-2 py-0.5 rounded-lg bg-emerald-600 text-white text-[11px] font-bold hover:bg-emerald-700"
                                  >
                                    <Download className="w-3 h-3" />
                                    Download
                                  </a>
                                </div>
                              </div>
                            )}
                          </div>
                        )}
                      </m.div>
                    )
                  })}
                </div>
              </div>
            )
          })}
        </div>
      )}

      {/* Batch Filter Modal */}
      <Dialog open={showFilterModal} onOpenChange={setShowFilterModal}>
        <DialogContent className="max-w-sm rounded-3xl p-5 bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 shadow-2xl">
          <DialogHeader>
            <DialogTitle className="text-lg font-black text-slate-900 dark:text-white">
              Filter by Batch
            </DialogTitle>
            <DialogDescription className="text-xs text-slate-400">
              Filter test papers by your enrolled classes.
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-1.5 pt-2">
            <button
              type="button"
              onClick={() => {
                setSelectedBatch('all')
                setShowFilterModal(false)
              }}
              className={`w-full flex items-center justify-between px-3.5 py-2.5 rounded-2xl text-xs font-bold border transition-all ${
                selectedBatch === 'all'
                  ? 'bg-indigo-600 text-white border-indigo-600 shadow-xs'
                  : 'bg-slate-50 dark:bg-slate-800/60 border-slate-200/60 dark:border-slate-700 text-slate-700 dark:text-slate-200'
              }`}
            >
              <span>All Test Papers</span>
              {selectedBatch === 'all' && <Check className="w-4 h-4" />}
            </button>

            {testPapers.some(p => !p.batch_id) && (
              <button
                type="button"
                onClick={() => {
                  setSelectedBatch('individual')
                  setShowFilterModal(false)
                }}
                className={`w-full flex items-center justify-between px-3.5 py-2.5 rounded-2xl text-xs font-bold border transition-all ${
                  selectedBatch === 'individual'
                    ? 'bg-indigo-600 text-white border-indigo-600 shadow-xs'
                    : 'bg-slate-50 dark:bg-slate-800/60 border-slate-200/60 dark:border-slate-700 text-slate-700 dark:text-slate-200'
                }`}
              >
                <span>Personal Tests</span>
                {selectedBatch === 'individual' && <Check className="w-4 h-4" />}
              </button>
            )}

            {batches.map(batch => (
              <button
                key={batch.id}
                type="button"
                onClick={() => {
                  setSelectedBatch(batch.id)
                  setShowFilterModal(false)
                }}
                className={`w-full flex items-center justify-between px-3.5 py-2.5 rounded-2xl text-xs font-bold border transition-all ${
                  selectedBatch === batch.id
                    ? 'bg-indigo-600 text-white border-indigo-600 shadow-xs'
                    : 'bg-slate-50 dark:bg-slate-800/60 border-slate-200/60 dark:border-slate-700 text-slate-700 dark:text-slate-200'
                }`}
              >
                <div className="text-left">
                  <p>{batch.name}</p>
                  <p className="text-[10px] opacity-75 font-normal">{batch.subject}</p>
                </div>
                {selectedBatch === batch.id && <Check className="w-4 h-4" />}
              </button>
            ))}
          </div>
        </DialogContent>
      </Dialog>

      {/* Paper Details Dialog */}
      <Dialog open={Boolean(selectedPaperDetails)} onOpenChange={(open) => !open && setSelectedPaperDetails(null)}>
        <DialogContent className="max-w-md rounded-3xl p-5 sm:p-6 bg-white dark:bg-slate-900 border border-slate-200 dark:border-slate-800 shadow-2xl">
          {selectedPaperDetails && (
            <div className="space-y-4">
              <DialogHeader className="space-y-1.5">
                <div className="flex items-center gap-2">
                  <span className="px-2 py-0.5 rounded-md bg-indigo-50 text-indigo-700 dark:bg-indigo-950/60 dark:text-indigo-300 text-[10px] font-extrabold uppercase tracking-wider">
                    {selectedPaperDetails.batch?.subject || 'General'}
                  </span>
                  <span className={`px-2 py-0.5 rounded-md text-[10px] font-bold uppercase tracking-wider ${
                    selectedPaperDetails.test_type === 'tuition'
                      ? 'bg-amber-50 text-amber-700 dark:bg-amber-950/60 dark:text-amber-300'
                      : 'bg-blue-50 text-blue-700 dark:bg-blue-950/60 dark:text-blue-300'
                  }`}>
                    {selectedPaperDetails.test_type === 'tuition' ? 'In-Class Test' : 'Home Exam'}
                  </span>
                </div>
                <DialogTitle className="text-lg font-black text-slate-900 dark:text-white">
                  {selectedPaperDetails.title}
                </DialogTitle>
                <DialogDescription className="text-xs text-slate-400">
                  {selectedPaperDetails.test_date ? new Date(selectedPaperDetails.test_date).toLocaleDateString('en-US', { weekday: 'long', year: 'numeric', month: 'long', day: 'numeric' }) : 'Scheduled'}
                </DialogDescription>
              </DialogHeader>

              {selectedPaperDetails.description && (
                <div className="p-3 rounded-2xl bg-slate-50 dark:bg-slate-800/70 text-xs text-slate-600 dark:text-slate-300">
                  <p className="font-bold text-slate-400 uppercase tracking-wider text-[10px] mb-0.5">Instructions &amp; Topics</p>
                  {selectedPaperDetails.description}
                </div>
              )}

              {/* Submission Information in Dialog */}
              {selectedPaperDetails.submission ? (
                <div className="p-3.5 rounded-2xl bg-emerald-50/70 dark:bg-emerald-950/30 border border-emerald-200/60 dark:border-emerald-900/40 space-y-1.5">
                  <div className="flex items-center justify-between">
                    <span className="text-xs font-bold text-emerald-700 dark:text-emerald-300 flex items-center gap-1.5">
                      <CheckCircle2 className="w-4 h-4" />
                      Answer Sheet Submitted
                    </span>
                    {selectedPaperDetails.submission.grade && (
                      <span className="px-2 py-0.5 rounded-md bg-emerald-600 text-white text-xs font-black">
                        Grade: {selectedPaperDetails.submission.grade}
                      </span>
                    )}
                  </div>
                  <p className="text-xs text-slate-600 dark:text-slate-300 truncate">
                    File: <span className="font-semibold">{selectedPaperDetails.submission.file_name}</span>
                  </p>
                  <p className="text-[10px] text-slate-400">
                    Uploaded: {new Date(selectedPaperDetails.submission.submitted_at).toLocaleString()}
                  </p>
                  {selectedPaperDetails.submission.feedback && (
                    <p className="text-xs text-emerald-900 dark:text-emerald-200 bg-white/80 dark:bg-slate-900/60 p-2.5 rounded-xl border border-emerald-100 dark:border-emerald-900/40 whitespace-pre-wrap">
                      <strong>Tutor Remark:</strong> {selectedPaperDetails.submission.feedback}
                    </p>
                  )}
                  {selectedPaperDetails.submission.corrected_file_url && (
                    <div className="flex flex-wrap items-center justify-between gap-2 pt-1">
                      <span className="inline-flex items-center gap-1.5 text-xs font-bold text-emerald-800 dark:text-emerald-200 truncate">
                        <Paperclip className="w-3.5 h-3.5 text-emerald-600 shrink-0" />
                        <span className="truncate">{selectedPaperDetails.submission.corrected_file_name || 'Corrected File'}</span>
                      </span>
                      <div className="flex items-center gap-2 shrink-0">
                        <a
                          href={`/api/test-submissions/${selectedPaperDetails.submission.id}/view?kind=corrected`}
                          target="_blank"
                          rel="noopener noreferrer"
                          className="text-xs font-bold text-indigo-600 dark:text-indigo-400 hover:underline"
                        >
                          View Corrected
                        </a>
                        <a
                          href={`/api/test-submissions/${selectedPaperDetails.submission.id}/view?kind=corrected&mode=download`}
                          target="_blank"
                          rel="noopener noreferrer"
                          className="text-xs font-bold text-emerald-700 dark:text-emerald-300 hover:underline"
                        >
                          Download
                        </a>
                      </div>
                    </div>
                  )}
                </div>
              ) : selectedPaperDetails.test_type !== 'tuition' ? (
                <div className="p-3 rounded-2xl bg-indigo-50/60 dark:bg-indigo-950/30 border border-indigo-200/50 dark:border-indigo-900/30 text-xs text-indigo-700 dark:text-indigo-300 flex items-center justify-between">
                  <span>Answer sheet not submitted yet</span>
                  <button
                    type="button"
                    onClick={() => {
                      const id = selectedPaperDetails.id
                      setSelectedPaperDetails(null)
                      triggerFileInput(id)
                    }}
                    className="px-2.5 py-1 rounded-xl bg-indigo-600 text-white text-xs font-bold hover:bg-indigo-700 transition-colors"
                  >
                    Upload Sheet
                  </button>
                </div>
              ) : null}

              {/* Action Buttons in Modal */}
              <div className="flex items-center gap-2 pt-1">
                {selectedPaperDetails.file_url && (
                  <a
                    href={`/api/test-papers/${selectedPaperDetails.id}/view?mode=download&returnTo=${encodeURIComponent(pathname)}`}
                    className="flex-1 py-2.5 px-3 rounded-2xl bg-indigo-600 hover:bg-indigo-700 text-white text-xs font-bold flex items-center justify-center gap-1.5 shadow-xs transition-colors"
                  >
                    <Download className="w-4 h-4" />
                    Download Paper
                  </a>
                )}
                {selectedPaperDetails.submission && (
                  <a
                    href={`/api/test-submissions/${selectedPaperDetails.submission.id}/view`}
                    target="_blank"
                    rel="noopener noreferrer"
                    className="flex-1 py-2.5 px-3 rounded-2xl bg-emerald-600 hover:bg-emerald-700 text-white text-xs font-bold flex items-center justify-center gap-1.5 transition-colors"
                  >
                    <Eye className="w-4 h-4" />
                    View Submission
                  </a>
                )}
              </div>
            </div>
          )}
        </DialogContent>
      </Dialog>
    </div>
  )
}
