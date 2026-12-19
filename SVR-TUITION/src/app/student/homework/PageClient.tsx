'use client'

import React, { useState, useEffect, useCallback, useMemo, useRef } from 'react'
import Link from 'next/link'
import {
  BookOpen,
  Upload,
  Clock,
  FileText,
  CheckCircle2,
  AlertCircle,
  Calendar,
  Search,
  SlidersHorizontal,
  X,
  ChevronRight,
  Sparkles,
  ExternalLink,
  RotateCcw,
  Check,
  GraduationCap,
  Layers,
  ArrowRight,
  MoreVertical,
  Paperclip,
  Download,
  Eye,
  Award,
  ScanLine
} from 'lucide-react'
import { Card, CardContent } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogDescription,
} from '@/components/ui/dialog'
import { createClient } from '@/lib/supabase/client'
import { toast } from 'sonner'
import { Batch, Homework } from '@/types/database'
import { uploadFile } from '@/lib/upload-file'
import { validateFile } from '@/lib/file-validation'
import { DocumentScannerModal } from '@/components/submissions/DocumentScannerModal'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { sendOrQueueRequest } from '@/lib/offline-queue'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { m } from '@/lib/motion'
import { useVibration } from '@/hooks/use-vibration'

interface HomeworkWithStatus extends Homework {
  batch?: Batch
  submission?: {
    id: string
    file_url: string | null
    corrected_file_url?: string | null
    corrected_file_name?: string | null
    submitted_at: string
    grade: string | null
    feedback: string | null
    is_pending?: boolean
    is_failed?: boolean
  }
}

export default function StudentHomeworkPage() {
  const supabase = useMemo(() => createClient(), [])
  const { lightClick, successPattern: hapticSuccess, errorPattern: hapticError } = useVibration()
  const fileInputRef = useRef<HTMLInputElement>(null)

  const [homework, setHomework] = useState<HomeworkWithStatus[]>([])
  const [loading, setLoading] = useState(true)
  const [uploading, setUploading] = useState<string | null>(null)
  const [selectedFile, setSelectedFile] = useState<File | null>(null)
  const [submittingId, setSubmittingId] = useState<string | null>(null)
  const [isSubmitModalOpen, setIsSubmitModalOpen] = useState(false)
  const [isScannerOpen, setIsScannerOpen] = useState(false)

  // Filter States
  const [searchQuery, setSearchQuery] = useState('')
  const [selectedBatch, setSelectedBatch] = useState<string>('all')
  const [filterTab, setFilterTab] = useState<'all' | 'pending' | 'overdue' | 'submitted'>('all')
  const [isFilterModalOpen, setIsFilterModalOpen] = useState(false)

  const uploadGuidanceText = 'Allowed: PDF, DOC, DOCX, JPG, JPEG, PNG (max 10MB).'

  const fetchData = useCallback(async () => {
    let userId: string | null = null
    try {
      const { data: { user } } = await supabase.auth.getUser()
      userId = user?.id ?? null
      if (userId && typeof localStorage !== 'undefined') {
        localStorage.setItem('svr:last-user-id', userId)
      }
    } catch {
      // offline
    }

    if (!userId && typeof localStorage !== 'undefined') {
      userId = localStorage.getItem('svr:last-user-id')
    }
    if (!userId) {
      setLoading(false)
      return
    }

    const cacheKey = `offline:student-homework:${userId}`
    const cached = await readOfflineCache<HomeworkWithStatus[]>(cacheKey)
    if (cached && cached.length > 0) {
      setHomework(cached)
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) {
        return
      }
    }

    try {
      const { data: enrollments } = await supabase
        .from('enrollments')
        .select('batch_id')
        .eq('student_id', userId)
        .eq('is_active', true)

      if (!enrollments || enrollments.length === 0) {
        setLoading(false)
        return
      }

      const batchIds = enrollments.map((e: { batch_id: string }) => e.batch_id)

      const [batchesResult, homeworkResult] = await Promise.all([
        supabase
          .from('batches')
          .select('id, name, subject')
          .in('id', batchIds),
        supabase
          .from('homework')
          .select('*')
          .in('batch_id', batchIds)
          .order('due_date', { ascending: true })
      ])

      const batchMap = new Map((batchesResult.data || []).map((b: Batch) => [b.id, b]))
      const homeworkData = homeworkResult.data || []

      if (homeworkData.length === 0) {
        setLoading(false)
        return
      }

      const homeworkIds = homeworkData.map((h: Homework) => h.id)
      const { data: submissions } = await supabase
        .from('homework_submissions')
        .select('id, homework_id, file_url, corrected_file_url, corrected_file_name, submitted_at, grade, feedback')
        .eq('student_id', userId)
        .in('homework_id', homeworkIds)

      const submissionMap = new Map(
        (submissions || []).map((s: { homework_id: string; id: string; file_url: string | null; corrected_file_url?: string | null; corrected_file_name?: string | null; submitted_at: string; grade: string | null; feedback: string | null }) => [s.homework_id, s])
      )

      const homeworkWithStatus: HomeworkWithStatus[] = homeworkData.map((h: Homework) => ({
        ...h,
        batch: batchMap.get(h.batch_id) as Batch,
        submission: submissionMap.get(h.id),
      }))

      setHomework(homeworkWithStatus)
      await writeOfflineCache(cacheKey, homeworkWithStatus, 7 * 24 * 60 * 60 * 1000)
      setLoading(false)
    } catch {
      if (!cached || cached.length === 0) {
        toast.error('Unable to load homework right now.')
      }
      setLoading(false)
    }
  }, [supabase])

  useOnlineSync(fetchData)

  useEffect(() => {
    fetchData()
  }, [fetchData])

  // Extract unique batches for the filter dropdown
  const uniqueBatches = useMemo(() => {
    const map = new Map<string, string>()
    homework.forEach(h => {
      if (h.batch?.id && h.batch?.name) {
        map.set(h.batch.id, `${h.batch.name} • ${h.batch.subject || 'All Subjects'}`)
      }
    })
    return Array.from(map.entries()).map(([id, label]) => ({ id, label }))
  }, [homework])

  // Offline queue listeners
  useEffect(() => {
    if (typeof window === 'undefined') return

    const handleQueueFlush = (event: Event) => {
      const detail = (event as CustomEvent).detail as { meta?: { kind?: string; clientId?: string } } | undefined
      if (detail?.meta?.kind !== 'homework-submit' || !detail.meta.clientId) return

      setHomework((prev) =>
        prev.map((item) =>
          item.id === detail.meta?.clientId && item.submission?.is_pending
            ? {
                ...item,
                submission: {
                  ...item.submission,
                  is_pending: false,
                  is_failed: false,
                },
              }
            : item
        )
      )
    }

    const handleQueueFailed = (event: Event) => {
      const detail = (event as CustomEvent).detail as { meta?: { kind?: string; clientId?: string } } | undefined
      if (detail?.meta?.kind !== 'homework-submit' || !detail.meta.clientId) return

      setHomework((prev) =>
        prev.map((item) =>
          item.id === detail.meta?.clientId
            ? {
                ...item,
                submission: item.submission
                  ? {
                      ...item.submission,
                      is_pending: false,
                      is_failed: true,
                    }
                  : item.submission,
              }
            : item
        )
      )
      toast.error('Homework submission failed to sync. Please resubmit.')
    }

    window.addEventListener('offline-queue:flushed', handleQueueFlush)
    window.addEventListener('offline-queue:failed', handleQueueFailed)
    return () => {
      window.removeEventListener('offline-queue:flushed', handleQueueFlush)
      window.removeEventListener('offline-queue:failed', handleQueueFailed)
    }
  }, [])

  // Timezone-aware today calculation
  const today = useMemo(() => {
    const d = new Date()
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
  }, [])

  // Helper to calculate relative due dates
  const getDueStatus = useCallback((dueDateStr: string | null) => {
    if (!dueDateStr) return { label: 'No Due Date', color: 'text-slate-500', isOverdue: false, isToday: false }
    
    // Parse YYYY-MM-DD
    const due = new Date(dueDateStr)
    const now = new Date()
    due.setHours(0, 0, 0, 0)
    now.setHours(0, 0, 0, 0)

    const diffDays = Math.round((due.getTime() - now.getTime()) / (1000 * 60 * 60 * 24))

    if (diffDays < 0) {
      const pastDays = Math.abs(diffDays)
      return {
        label: pastDays === 1 ? 'Overdue by 1 day' : `Overdue by ${pastDays} days`,
        color: 'text-rose-600 dark:text-rose-400 bg-rose-50 dark:bg-rose-950/60 border-rose-200 dark:border-rose-900/50',
        isOverdue: true,
        isToday: false,
      }
    } else if (diffDays === 0) {
      return {
        label: 'Due Today',
        color: 'text-amber-700 dark:text-amber-400 bg-amber-50 dark:bg-amber-950/60 border-amber-200 dark:border-amber-900/50',
        isOverdue: false,
        isToday: true,
      }
    } else if (diffDays === 1) {
      return {
        label: 'Due Tomorrow',
        color: 'text-indigo-700 dark:text-indigo-300 bg-indigo-50 dark:bg-indigo-950/60 border-indigo-200 dark:border-indigo-900/50',
        isOverdue: false,
        isToday: false,
      }
    } else {
      return {
        label: `Due in ${diffDays} days`,
        color: 'text-slate-700 dark:text-slate-300 bg-slate-100 dark:bg-slate-800 border-slate-200 dark:border-slate-700',
        isOverdue: false,
        isToday: false,
      }
    }
  }, [])

  // Submit handler
  const handleOpenSubmitModal = (hwId: string) => {
    lightClick()
    setSubmittingId(hwId)
    setSelectedFile(null)
    setIsSubmitModalOpen(true)
  }

  const handleFileSelect = (e: React.ChangeEvent<HTMLInputElement>) => {
    if (e.target.files && e.target.files[0]) {
      const file = e.target.files[0]
      const validation = validateFile(file, 'homework_submission')
      if (!validation.valid) {
        hapticError()
        toast.error(validation.error || 'Invalid file format')
        return
      }
      setSelectedFile(file)
      lightClick()
    }
  }

  const handleConfirmSubmit = async () => {
    if (!submittingId || !selectedFile) {
      toast.error('Please select a file to upload')
      return
    }

    const validation = validateFile(selectedFile, 'homework_submission')
    if (!validation.valid) {
      hapticError()
      toast.error(validation.error || 'Invalid file for homework submission')
      return
    }

    const homeworkId = submittingId
    setUploading(homeworkId)

    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) throw new Error('Not authenticated')

      const { url: driveUrl } = await uploadFile(selectedFile, 'homework_submission', user.id)

      const { queued, response } = await sendOrQueueRequest(
        '/api/student/homework/submit',
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            homeworkId,
            fileUrl: driveUrl,
          }),
        },
        { meta: { kind: 'homework-submit', clientId: homeworkId } }
      )

      if (queued) {
        const now = new Date().toISOString()
        setHomework((prev) =>
          prev.map((item) =>
            item.id === homeworkId
              ? {
                  ...item,
                  submission: {
                    id: `pending-${homeworkId}`,
                    file_url: driveUrl,
                    submitted_at: now,
                    grade: null,
                    feedback: null,
                    is_pending: true,
                  },
                }
              : item
          )
        )
        toast.message('You are offline. Submission queued for sync.')
        hapticSuccess()
      } else {
        const persistRes = response
        if (!persistRes || !persistRes.ok) {
          const errorPayload = await persistRes?.json().catch(() => ({ error: 'Failed to save submission' }))
          const persistMessage =
            typeof errorPayload?.error === 'string' && errorPayload.error.trim()
              ? errorPayload.error.trim()
              : 'Failed to save submission'
          throw new Error(persistMessage)
        }

        hapticSuccess()
        toast.success('Homework submitted successfully!')
        fetchData()
      }

      setIsSubmitModalOpen(false)
      setSelectedFile(null)
      setSubmittingId(null)
    } catch (error) {
      hapticError()
      const message = error instanceof Error ? error.message : 'Failed to submit homework'
      if (message.toLowerCase().includes('google drive is required')) {
        toast.error('Google Drive is not configured. Please contact admin.')
      } else {
        toast.error(message)
      }
    } finally {
      setUploading(null)
    }
  }

  const retrySubmission = useCallback(async (homeworkId: string, fileUrl: string | null) => {
    if (!fileUrl) {
      toast.error('No submission file available to retry')
      return
    }

    try {
      const { queued, response } = await sendOrQueueRequest(
        '/api/student/homework/submit',
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            homeworkId,
            fileUrl,
          }),
        },
        { meta: { kind: 'homework-submit', clientId: homeworkId } }
      )

      if (queued) {
        setHomework((prev) =>
          prev.map((item) =>
            item.id === homeworkId && item.submission
              ? {
                  ...item,
                  submission: {
                    ...item.submission,
                    is_pending: true,
                    is_failed: false,
                  },
                }
              : item
          )
        )
        toast.message('You are offline. Submission queued for sync.')
        return
      }

      const persistRes = response
      if (!persistRes || !persistRes.ok) {
        const errorPayload = await persistRes?.json().catch(() => ({ error: 'Failed to save submission' }))
        const persistMessage =
          typeof errorPayload?.error === 'string' && errorPayload.error.trim()
            ? errorPayload.error.trim()
            : 'Failed to save submission'
        throw new Error(persistMessage)
      }

      toast.success('Homework re-submitted successfully!')
      fetchData()
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Failed to resubmit homework'
      toast.error(message)
      setHomework((prev) =>
        prev.map((item) =>
          item.id === homeworkId && item.submission
            ? {
                ...item,
                submission: {
                  ...item.submission,
                  is_pending: false,
                  is_failed: true,
                },
              }
            : item
        )
      )
    }
  }, [fetchData])

  const discardFailedSubmission = useCallback((homeworkId: string) => {
    setHomework((prev) =>
      prev.map((item) =>
        item.id === homeworkId
          ? {
              ...item,
              submission: undefined,
            }
          : item
      )
    )
  }, [])

  // Computed counts for hero badges
  const pendingCount = useMemo(() => {
    return homework.filter(h =>
      !h.submission && (h.homework_type === 'study' || !h.due_date || h.due_date >= today)
    ).length
  }, [homework, today])

  const overdueCount = useMemo(() => {
    return homework.filter(h =>
      !h.submission && h.homework_type === 'write' && h.due_date && h.due_date < today
    ).length
  }, [homework, today])

  const submittedCount = useMemo(() => {
    return homework.filter(h => h.submission).length
  }, [homework])

  // Filtered Homework List
  const filteredHomework = useMemo(() => {
    return homework.filter(hw => {
      // 1. Batch filter
      const matchesBatch = selectedBatch === 'all' || hw.batch_id === selectedBatch

      // 2. Search query
      const q = searchQuery.toLowerCase().trim()
      const matchesSearch = !q ||
        hw.title?.toLowerCase().includes(q) ||
        hw.description?.toLowerCase().includes(q) ||
        hw.batch?.name?.toLowerCase().includes(q) ||
        hw.batch?.subject?.toLowerCase().includes(q)

      // 3. Tab filter
      let matchesTab = true
      if (filterTab === 'pending') {
        matchesTab = !hw.submission && (hw.homework_type === 'study' || !hw.due_date || hw.due_date >= today)
      } else if (filterTab === 'overdue') {
        matchesTab = !hw.submission && hw.homework_type === 'write' && Boolean(hw.due_date) && hw.due_date! < today
      } else if (filterTab === 'submitted') {
        matchesTab = Boolean(hw.submission)
      }

      return matchesBatch && matchesSearch && matchesTab
    })
  }, [homework, selectedBatch, searchQuery, filterTab, today])

  // Date Grouping for clean feed display
  const groupedHomework = useMemo(() => {
    const groups: { [key: string]: HomeworkWithStatus[] } = {}

    filteredHomework.forEach(hw => {
      let key = 'ASSIGNMENTS'
      if (hw.submission) {
        key = 'SUBMITTED & GRADED'
      } else if (hw.homework_type === 'write' && hw.due_date && hw.due_date < today) {
        key = '⚠️ OVERDUE TASKS'
      } else if (hw.due_date === today) {
        key = '⏰ DUE TODAY'
      } else if (hw.due_date) {
        const d = new Date(hw.due_date)
        key = `DUE • ${d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' }).toUpperCase()}`
      }

      if (!groups[key]) groups[key] = []
      groups[key].push(hw)
    })

    return groups
  }, [filteredHomework, today])

  const groupKeys = useMemo(() => Object.keys(groupedHomework), [groupedHomework])

  if (loading && homework.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[60vh] space-y-4">
        <m.div
          animate={{ rotate: 360 }}
          transition={{ duration: 1.2, repeat: Infinity, ease: 'linear' }}
          className="w-12 h-12 border-[3px] border-amber-600/20 border-t-amber-600 rounded-full"
        />
        <p className="text-sm font-semibold text-slate-500 animate-pulse">Loading homework assignments...</p>
      </div>
    )
  }

  const activeSubmitHomework = homework.find(h => h.id === submittingId)

  return (
    <div className="space-y-4 max-w-xl mx-auto pb-16 px-1 sm:px-2">
      {/* 1. Hero Banner with Pastel Amber/Indigo Gradient and 3D Illustration */}
      <m.div
        initial={{ opacity: 0, y: 15 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.4, ease: [0.16, 1, 0.3, 1] }}
        className="relative overflow-hidden rounded-[28px] border border-amber-100/70 dark:border-slate-800/80 bg-gradient-to-r from-amber-50/80 via-orange-50/50 to-indigo-50/30 dark:from-slate-900/90 dark:via-amber-950/20 dark:to-slate-900/90 p-5 sm:p-6 shadow-[0_4px_24px_-4px_rgba(0,0,0,0.03)]"
      >
        <div className="flex items-center justify-between gap-3">
          <div className="space-y-1.5 flex-1 min-w-0">
            <h1 className="text-2xl sm:text-3xl font-extrabold tracking-tight text-slate-900 dark:text-white">
              Homework
            </h1>

            {/* Badges */}
            <div className="flex flex-wrap items-center gap-2 pt-0.5">
              <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-amber-100/80 dark:bg-amber-950/70 text-amber-800 dark:text-amber-300 border border-amber-200/50 dark:border-amber-800/50">
                <Clock className="w-3.5 h-3.5 text-amber-600" />
                {pendingCount} Pending
              </span>

              {overdueCount > 0 && (
                <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-rose-100/80 dark:bg-rose-950/70 text-rose-700 dark:text-rose-300 border border-rose-200/50 dark:border-rose-800/50">
                  <AlertCircle className="w-3.5 h-3.5 text-rose-600" />
                  {overdueCount} Overdue
                </span>
              )}

              <span className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full text-xs font-semibold bg-emerald-100/80 dark:bg-emerald-950/70 text-emerald-700 dark:text-emerald-300 border border-emerald-200/50 dark:border-emerald-800/50">
                <CheckCircle2 className="w-3.5 h-3.5 text-emerald-600" />
                {submittedCount} Done
              </span>
            </div>
          </div>

          {/* 3D Pastel Homework & Stationery Illustration */}
          <div className="shrink-0 flex items-center justify-center pr-1 select-none pointer-events-none">
            <svg
              className="w-28 h-28 sm:w-32 sm:h-32 drop-shadow-md"
              viewBox="0 0 160 140"
              fill="none"
              xmlns="http://www.w3.org/2000/svg"
            >
              {/* Back Book */}
              <rect x="52" y="24" width="70" height="90" rx="12" fill="#FDE68A" fillOpacity="0.5" transform="rotate(16 52 24)" />
              {/* Mid Book */}
              <rect x="40" y="18" width="72" height="92" rx="12" fill="#FED7AA" fillOpacity="0.75" transform="rotate(6 40 18)" />
              {/* Front Notebook */}
              <rect x="24" y="14" width="76" height="96" rx="12" fill="#FFFFFF" stroke="#E2E8F0" strokeWidth="2" />
              {/* Notebook spine */}
              <rect x="24" y="14" width="12" height="96" rx="6" fill="#F59E0B" />
              {/* Lines */}
              <rect x="44" y="32" width="24" height="4" rx="2" fill="#F59E0B" fillOpacity="0.5" />
              <rect x="44" y="44" width="46" height="5" rx="2.5" fill="#CBD5E1" />
              <rect x="44" y="56" width="42" height="5" rx="2.5" fill="#E2E8F0" />
              <rect x="44" y="68" width="30" height="5" rx="2.5" fill="#E2E8F0" />
              
              {/* Checklist Badge Bubble */}
              <circle cx="36" cy="96" r="18" fill="#10B981" filter="drop-shadow(0 6px 12px rgba(16,185,129,0.35))" />
              <path d="M28 96 L33 101 L44 90" stroke="#FFFFFF" strokeWidth="2.8" strokeLinecap="round" strokeLinejoin="round" />
              
              {/* Pencil / Pen */}
              <g transform="translate(100, 45) rotate(42)">
                <rect x="0" y="0" width="12" height="55" rx="4" fill="#6366F1" />
                <path d="M0 0 L6 -10 L12 0 Z" fill="#F43F5E" />
                <rect x="0" y="45" width="12" height="10" fill="#E2E8F0" />
              </g>
              
              {/* Star Sparkles */}
              <circle cx="125" cy="20" r="3.5" fill="#F59E0B" />
              <path d="M142 65 L144 69.5 L149 71 L144 72.5 L142 77 L140 72.5 L135 71 L140 69.5 Z" fill="#F59E0B" />
              <path d="M16 48 L17.5 51.5 L21 53 L17.5 54.5 L16 58 L14.5 54.5 L11 53 L14.5 51.5 Z" fill="#6366F1" />
            </svg>
          </div>
        </div>
      </m.div>

      {/* 2. Search & Filter Bar */}
      <div className="flex items-center gap-2">
        <div className="relative flex-1">
          <Search className="absolute left-3.5 top-1/2 -translate-y-1/2 w-4 h-4 text-slate-400" />
          <input
            type="text"
            placeholder="Search homework or subjects..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="w-full pl-10 pr-9 py-2.5 rounded-2xl bg-white dark:bg-slate-900 border border-slate-200/80 dark:border-slate-800 text-xs sm:text-sm font-medium focus:outline-none focus:ring-2 focus:ring-amber-500/20 focus:border-amber-500 transition-all shadow-[0_2px_8px_-2px_rgba(0,0,0,0.03)] placeholder:text-slate-400"
          />
          {searchQuery && (
            <button
              type="button"
              onClick={() => setSearchQuery('')}
              className="absolute right-3 top-1/2 -translate-y-1/2 text-slate-400 hover:text-slate-600 p-1"
              aria-label="Clear search"
            >
              <X className="w-3.5 h-3.5" />
            </button>
          )}
        </div>

        {/* Filter Sliders Button */}
        <button
          type="button"
          onClick={() => {
            lightClick()
            setIsFilterModalOpen(true)
          }}
          className={`shrink-0 flex items-center justify-center w-10 h-10 rounded-2xl border transition-all ${
            selectedBatch !== 'all'
              ? 'bg-amber-500 text-white border-amber-600 shadow-md shadow-amber-500/20'
              : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-300 border-slate-200/80 dark:border-slate-800 hover:border-slate-300 shadow-[0_2px_8px_-2px_rgba(0,0,0,0.03)]'
          }`}
          aria-label="Filter Batches"
        >
          <SlidersHorizontal className="w-4 h-4" />
        </button>
      </div>

      {/* 3. Filter Tabs (All, Pending, Overdue, Submitted) */}
      <div className="flex items-center gap-1.5 overflow-x-auto pb-1 no-scrollbar text-xs font-semibold select-none">
        <button
          type="button"
          onClick={() => {
            lightClick()
            setFilterTab('all')
          }}
          className={`px-3.5 py-1.5 rounded-full transition-all whitespace-nowrap ${
            filterTab === 'all'
              ? 'bg-slate-900 text-white dark:bg-white dark:text-slate-900 shadow-sm'
              : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
          }`}
        >
          All ({homework.length})
        </button>

        <button
          type="button"
          onClick={() => {
            lightClick()
            setFilterTab('pending')
          }}
          className={`px-3.5 py-1.5 rounded-full transition-all whitespace-nowrap flex items-center gap-1.5 ${
            filterTab === 'pending'
              ? 'bg-amber-600 text-white shadow-sm'
              : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
          }`}
        >
          <Clock className="w-3 h-3" />
          Pending ({pendingCount})
        </button>

        {overdueCount > 0 && (
          <button
            type="button"
            onClick={() => {
              lightClick()
              setFilterTab('overdue')
            }}
            className={`px-3.5 py-1.5 rounded-full transition-all whitespace-nowrap flex items-center gap-1.5 ${
              filterTab === 'overdue'
                ? 'bg-rose-600 text-white shadow-sm'
                : 'bg-white dark:bg-slate-900 text-rose-600 dark:text-rose-400 border border-rose-200 dark:border-rose-900/50 hover:bg-rose-50'
            }`}
          >
            <AlertCircle className="w-3 h-3" />
            Overdue ({overdueCount})
          </button>
        )}

        <button
          type="button"
          onClick={() => {
            lightClick()
            setFilterTab('submitted')
          }}
          className={`px-3.5 py-1.5 rounded-full transition-all whitespace-nowrap flex items-center gap-1.5 ${
            filterTab === 'submitted'
              ? 'bg-emerald-600 text-white shadow-sm'
              : 'bg-white dark:bg-slate-900 text-slate-600 dark:text-slate-400 border border-slate-200/80 dark:border-slate-800 hover:bg-slate-50'
          }`}
        >
          <CheckCircle2 className="w-3 h-3" />
          Submitted ({submittedCount})
        </button>
      </div>

      {/* Active Batch Filter indicator */}
      {selectedBatch !== 'all' && (
        <div className="flex items-center justify-between px-3 py-2 rounded-xl bg-amber-50 dark:bg-amber-950/40 border border-amber-200/60 dark:border-amber-900/50 text-xs text-amber-800 dark:text-amber-300">
          <span className="truncate">
            Filtered by: <strong>{uniqueBatches.find(b => b.id === selectedBatch)?.label}</strong>
          </span>
          <button
            type="button"
            onClick={() => setSelectedBatch('all')}
            className="text-amber-700 dark:text-amber-400 hover:underline shrink-0 ml-2 font-bold"
          >
            Reset
          </button>
        </div>
      )}

      {/* 4. Homework Cards by Date Group */}
      {filteredHomework.length === 0 ? (
        <div className="rounded-[28px] border border-slate-200/80 dark:border-slate-800 bg-white dark:bg-slate-900 p-8 text-center space-y-3 shadow-[0_4px_24px_-4px_rgba(0,0,0,0.03)]">
          <div className="w-14 h-14 rounded-2xl bg-amber-50 dark:bg-amber-950/60 text-amber-500 mx-auto flex items-center justify-center">
            <BookOpen className="w-7 h-7" />
          </div>
          <h2 className="text-base font-bold text-slate-900 dark:text-white">
            No homework found
          </h2>
          <p className="text-xs text-slate-500 dark:text-slate-400 max-w-xs mx-auto">
            {searchQuery || selectedBatch !== 'all' || filterTab !== 'all'
              ? 'Try changing your search terms or filters to find assignments.'
              : 'You have no homework assigned at the moment. Enjoy your study time!'}
          </p>
          {(searchQuery || selectedBatch !== 'all' || filterTab !== 'all') && (
            <Button
              variant="outline"
              size="sm"
              onClick={() => {
                setSearchQuery('')
                setSelectedBatch('all')
                setFilterTab('all')
              }}
              className="rounded-xl mt-2"
            >
              Clear Filters
            </Button>
          )}
        </div>
      ) : (
        <div className="space-y-6 pt-1">
          {groupKeys.map((groupKey) => {
            const items = groupedHomework[groupKey]
            if (!items || items.length === 0) return null

            return (
              <div key={groupKey} className="space-y-3">
                {/* Relative Date / Status Header */}
                <div className="flex items-center gap-2 px-1">
                  <span className={`text-[11px] font-extrabold tracking-wider ${
                    groupKey.includes('OVERDUE')
                      ? 'text-rose-600 dark:text-rose-400'
                      : groupKey.includes('DUE TODAY')
                        ? 'text-amber-600 dark:text-amber-400'
                        : 'text-slate-400 dark:text-slate-500'
                  }`}>
                    {groupKey}
                  </span>
                  <div className="flex-1 h-px bg-slate-200/60 dark:bg-slate-800" />
                </div>

                {/* Cards */}
                <div className="space-y-3">
                  {items.map((hw) => {
                    const isWritten = hw.homework_type === 'write'
                    const dueInfo = isWritten
                      ? getDueStatus(hw.due_date)
                      : {
                          label: hw.due_date
                            ? `Due: ${new Date(hw.due_date).toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })}`
                            : 'No Due Date',
                          color: 'text-slate-600 dark:text-slate-400 bg-slate-100 dark:bg-slate-800 border-slate-200 dark:border-slate-700',
                          isOverdue: false,
                          isToday: false,
                        }
                    const hasSubmission = Boolean(hw.submission)
                    const isPendingSync = hw.submission?.is_pending
                    const isFailedSync = hw.submission?.is_failed

                    return (
                      <m.div
                        key={hw.id}
                        initial={{ opacity: 0, y: 10 }}
                        animate={{ opacity: 1, y: 0 }}
                        className={`rounded-[24px] border transition-all duration-300 bg-white dark:bg-slate-900 p-4 sm:p-5 shadow-[0_4px_24px_-4px_rgba(0,0,0,0.04)] ${
                          dueInfo.isOverdue && !hasSubmission
                            ? 'border-rose-200 dark:border-rose-900/60'
                            : 'border-slate-200/90 dark:border-slate-800/80 hover:border-amber-200 dark:hover:border-slate-700'
                        }`}
                      >
                        <div className="space-y-3.5">
                          {/* Top Row: Icon + Subject/Batch + Type Badges */}
                          <div className="flex items-start gap-3">
                            {/* Icon Container */}
                            <div className={`w-11 h-11 rounded-2xl flex items-center justify-center shrink-0 shadow-sm ${
                              isWritten
                                ? 'bg-amber-50 dark:bg-amber-950/60 text-amber-600 dark:text-amber-400 border border-amber-100 dark:border-amber-900/50'
                                : 'bg-indigo-50 dark:bg-indigo-950/60 text-indigo-600 dark:text-indigo-400 border border-indigo-100 dark:border-indigo-900/50'
                            }`}>
                              {isWritten ? <Upload className="w-5 h-5" /> : <BookOpen className="w-5 h-5" />}
                            </div>

                            {/* Info */}
                            <div className="flex-1 min-w-0">
                              <div className="flex items-center gap-2 flex-wrap mb-1">
                                {hw.batch && (
                                  <span className="text-[11px] font-bold text-slate-500 dark:text-slate-400 truncate">
                                    {hw.batch.name} • {hw.batch.subject || 'All'}
                                  </span>
                                )}

                                {/* Task Type Badge */}
                                <span className={`inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[10px] font-extrabold uppercase tracking-wider ${
                                  isWritten
                                    ? 'bg-amber-50 dark:bg-amber-950/70 text-amber-700 dark:text-amber-300 border border-amber-200/60 dark:border-amber-900/50'
                                    : 'bg-indigo-50 dark:bg-indigo-950/70 text-indigo-700 dark:text-indigo-300 border border-indigo-200/60 dark:border-indigo-900/50'
                                }`}>
                                  {isWritten ? '✍️ Written' : '📖 Self-Study'}
                                </span>
                              </div>

                              <Link
                                href={`/student/homework/${hw.id}/view`}
                                className="group inline-block"
                              >
                                <h3 className="text-base font-bold text-slate-900 dark:text-white tracking-tight group-hover:text-amber-600 dark:group-hover:text-amber-400 transition-colors line-clamp-1">
                                  {hw.title}
                                </h3>
                              </Link>
                            </div>
                          </div>

                          {/* Description if present */}
                          {hw.description && (
                            <p className="text-xs text-slate-600 dark:text-slate-400 leading-relaxed line-clamp-2">
                              {hw.description}
                            </p>
                          )}

                          {/* Due Date & Attachment Row */}
                          <div className="flex flex-wrap items-center justify-between gap-2 pt-1">
                            <div className="flex flex-wrap items-center gap-2 text-xs">
                              {/* Due Date Pill */}
                              {hw.due_date && (
                                <span className={`inline-flex items-center gap-1 px-2.5 py-1 rounded-lg text-xs font-semibold border ${dueInfo.color}`}>
                                  <Calendar className="w-3.5 h-3.5" />
                                  {dueInfo.label}
                                </span>
                              )}

                              {/* Material Attachment Link */}
                              {hw.file_url && (
                                <Link
                                  href={`/student/homework/${hw.id}/view`}
                                  className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg text-xs font-semibold bg-indigo-50 dark:bg-indigo-950/50 text-indigo-600 dark:text-indigo-400 border border-indigo-200/60 dark:border-indigo-900/40 hover:bg-indigo-100 transition-colors"
                                >
                                  <Paperclip className="w-3.5 h-3.5" />
                                  Assignment Material
                                </Link>
                              )}
                            </div>
                          </div>

                          {/* 5. Status / Action Box */}
                          <div className="pt-2">
                            {/* Case A: Already submitted */}
                            {hasSubmission && (
                              <div className="space-y-2 rounded-2xl bg-emerald-50/60 dark:bg-emerald-950/30 border border-emerald-100 dark:border-emerald-900/40 p-3.5">
                                <div className="flex items-center justify-between gap-2 flex-wrap">
                                  <span className={`inline-flex items-center gap-1.5 text-xs font-bold ${
                                    isPendingSync
                                      ? 'text-amber-700 dark:text-amber-400'
                                      : isFailedSync
                                        ? 'text-rose-700 dark:text-rose-400'
                                        : 'text-emerald-700 dark:text-emerald-300'
                                  }`}>
                                    <CheckCircle2 className="w-4 h-4" />
                                    {isPendingSync
                                      ? 'Queued for sync'
                                      : isFailedSync
                                        ? 'Sync failed - resubmit needed'
                                        : `Submitted on ${new Date(hw.submission!.submitted_at).toLocaleDateString('en-US', { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' })}`}
                                  </span>

                                  <div className="flex items-center gap-2">
                                    {hw.submission?.id && !isPendingSync && !isFailedSync && (
                                      <a
                                        href={`/api/student/homework/submissions/${hw.submission.id}/view`}
                                        target="_blank"
                                        rel="noopener noreferrer"
                                        className="inline-flex items-center gap-1 text-xs font-bold text-slate-600 dark:text-slate-300 hover:text-slate-900 dark:hover:text-white px-2.5 py-1 rounded-lg bg-white dark:bg-slate-800 border border-slate-200/80 dark:border-slate-700 shadow-xs transition-colors"
                                      >
                                        <Eye className="w-3.5 h-3.5" />
                                        View Sheet
                                      </a>
                                    )}

                                    {!hw.submission?.grade && !isPendingSync && (
                                      <button
                                        type="button"
                                        onClick={() => handleOpenSubmitModal(hw.id)}
                                        className="text-xs font-bold text-amber-600 dark:text-amber-400 hover:underline px-1"
                                      >
                                        Resubmit
                                      </button>
                                    )}
                                  </div>
                                </div>

                                {/* Grade, Tutor Remark & Corrected File if evaluated */}
                                {(hw.submission?.grade || hw.submission?.feedback || hw.submission?.corrected_file_url) && (
                                  <div className="mt-2 pt-2 border-t border-emerald-200/60 dark:border-emerald-900/50 space-y-2">
                                    {hw.submission.grade && (
                                      <div className="flex items-center gap-2">
                                        <span className="inline-flex items-center gap-1 px-2 py-0.5 rounded-md bg-emerald-600 text-white text-[11px] font-extrabold shadow-xs">
                                          <Award className="w-3 h-3" />
                                          Grade: {hw.submission.grade}
                                        </span>
                                      </div>
                                    )}
                                    {hw.submission.feedback && (
                                      <p className="text-xs text-emerald-800 dark:text-emerald-300 bg-white/80 dark:bg-slate-900/60 p-2.5 rounded-xl border border-emerald-100 dark:border-emerald-900/40 whitespace-pre-wrap">
                                        <strong>Tutor Remark:</strong> {hw.submission.feedback}
                                      </p>
                                    )}
                                    {hw.submission.corrected_file_url && (
                                      <div className="flex flex-wrap items-center justify-between gap-2 rounded-xl bg-white/90 dark:bg-slate-900/70 px-3 py-2 border border-emerald-200/80 dark:border-emerald-800/60">
                                        <span className="inline-flex items-center gap-1.5 text-xs font-bold text-emerald-800 dark:text-emerald-200 truncate">
                                          <Paperclip className="w-3.5 h-3.5 text-emerald-600 shrink-0" />
                                          <span className="truncate">{hw.submission.corrected_file_name || 'Corrected File'}</span>
                                        </span>
                                        <div className="flex items-center gap-1.5 shrink-0">
                                          <a
                                            href={`/api/student/homework/submissions/${hw.submission.id}/view?kind=corrected`}
                                            target="_blank"
                                            rel="noopener noreferrer"
                                            className="inline-flex items-center gap-1 text-[11px] font-bold text-indigo-600 dark:text-indigo-400 hover:underline px-2 py-1 rounded-lg bg-indigo-50 dark:bg-indigo-950/50"
                                          >
                                            <Eye className="w-3 h-3" />
                                            View
                                          </a>
                                          <a
                                            href={`/api/student/homework/submissions/${hw.submission.id}/view?kind=corrected&mode=download`}
                                            target="_blank"
                                            rel="noopener noreferrer"
                                            className="inline-flex items-center gap-1 text-[11px] font-bold text-emerald-700 dark:text-emerald-300 hover:underline px-2 py-1 rounded-lg bg-emerald-100/70 dark:bg-emerald-900/40"
                                          >
                                            <Download className="w-3 h-3" />
                                            Download
                                          </a>
                                        </div>
                                      </div>
                                    )}
                                  </div>
                                )}

                                {/* Retry or discard on sync failure */}
                                {isFailedSync && (
                                  <div className="flex items-center gap-2 pt-2">
                                    <Button
                                      size="sm"
                                      variant="outline"
                                      onClick={() => retrySubmission(hw.id, hw.submission?.file_url || null)}
                                      className="rounded-xl text-xs h-8"
                                    >
                                      <RotateCcw className="w-3.5 h-3.5 mr-1" />
                                      Retry Sync
                                    </Button>
                                    <Button
                                      size="sm"
                                      variant="ghost"
                                      onClick={() => discardFailedSubmission(hw.id)}
                                      className="rounded-xl text-xs h-8 text-rose-600"
                                    >
                                      Discard
                                    </Button>
                                  </div>
                                )}
                              </div>
                            )}

                            {/* Case B: Pending Written Submission */}
                            {!hasSubmission && isWritten && (
                              <Button
                                type="button"
                                onClick={() => handleOpenSubmitModal(hw.id)}
                                className="w-full justify-between h-11 px-4 rounded-xl bg-gradient-to-r from-amber-600 to-amber-700 hover:from-amber-700 hover:to-amber-800 text-white font-bold text-xs shadow-md shadow-amber-600/20 hover:shadow-lg transition-all"
                              >
                                <span className="flex items-center gap-2">
                                  <Upload className="w-4 h-4" />
                                  Submit Homework
                                </span>
                                <ChevronRight className="w-4 h-4 opacity-80" />
                              </Button>
                            )}

                            {/* Case C: Self-Study Task */}
                            {!hasSubmission && !isWritten && (
                              <div className="flex items-center justify-between px-3.5 py-2.5 rounded-xl bg-indigo-50/60 dark:bg-indigo-950/40 border border-indigo-100/80 dark:border-indigo-900/50 text-xs text-indigo-700 dark:text-indigo-300 font-semibold">
                                <span className="flex items-center gap-1.5">
                                  <Sparkles className="w-3.5 h-3.5 text-indigo-500" />
                                  Self-Study Topic
                                </span>
                                <Link
                                  href={`/student/homework/${hw.id}/view`}
                                  className="text-[11px] font-bold text-indigo-600 dark:text-indigo-400 hover:underline flex items-center gap-0.5"
                                >
                                  View Notes <ArrowRight className="w-3 h-3" />
                                </Link>
                              </div>
                            )}
                          </div>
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

      {/* 6. File Upload / Submission Modal */}
      <Dialog open={isSubmitModalOpen} onOpenChange={setIsSubmitModalOpen}>
        <DialogContent className="sm:max-w-md rounded-[28px] p-6">
          <DialogHeader className="space-y-2">
            <div className="w-12 h-12 rounded-2xl bg-amber-50 dark:bg-amber-950/60 text-amber-600 flex items-center justify-center mx-auto mb-1">
              <Upload className="w-6 h-6" />
            </div>
            <DialogTitle className="text-center text-lg font-bold text-slate-900 dark:text-white">
              Submit Homework
            </DialogTitle>
            <DialogDescription className="text-center text-xs text-slate-500 dark:text-slate-400">
              {activeSubmitHomework
                ? `${activeSubmitHomework.title} • ${activeSubmitHomework.batch?.name || ''}`
                : 'Upload your completed homework document or image.'}
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-4 pt-2">
            {/* File Dropzone / Select */}
            <div
              onClick={() => fileInputRef.current?.click()}
              className="border-2 border-dashed border-slate-200 dark:border-slate-700 hover:border-amber-500 dark:hover:border-amber-500 rounded-2xl p-5 text-center cursor-pointer transition-all bg-slate-50/50 dark:bg-slate-800/40 hover:bg-amber-50/30"
            >
              <input
                ref={fileInputRef}
                type="file"
                accept=".pdf,.doc,.docx,.jpg,.jpeg,.png"
                onChange={handleFileSelect}
                className="hidden"
                aria-label="Upload homework file"
              />

              <div className="space-y-2">
                <div className="w-10 h-10 rounded-full bg-amber-100 dark:bg-amber-900/50 text-amber-600 dark:text-amber-400 flex items-center justify-center mx-auto">
                  <FileText className="w-5 h-5" />
                </div>
                <div>
                  <p className="text-xs font-bold text-slate-900 dark:text-white">
                    {selectedFile ? selectedFile.name : 'Click to select homework file'}
                  </p>
                  <p className="text-[11px] text-slate-400 mt-0.5">
                    {selectedFile
                      ? `${(selectedFile.size / (1024 * 1024)).toFixed(2)} MB`
                      : uploadGuidanceText}
                  </p>
                </div>
              </div>
            </div>

            <Button
              type="button"
              variant="outline"
              onClick={() => setIsScannerOpen(true)}
              className="w-full gap-2 rounded-xl border-amber-200 dark:border-amber-800 text-amber-700 dark:text-amber-300"
            >
              <ScanLine className="w-4 h-4" />
              Scan Answer Script (Free PDF)
            </Button>

            {/* Actions */}
            <div className="flex items-center gap-2 pt-2">
              <Button
                type="button"
                variant="outline"
                onClick={() => setIsSubmitModalOpen(false)}
                className="flex-1 rounded-xl"
              >
                Cancel
              </Button>

              <Button
                type="button"
                onClick={handleConfirmSubmit}
                disabled={!selectedFile || Boolean(uploading)}
                className="flex-1 rounded-xl bg-amber-600 hover:bg-amber-700 text-white font-bold"
              >
                {uploading ? 'Uploading...' : 'Confirm Submit'}
              </Button>
            </div>
          </div>
        </DialogContent>
      </Dialog>

      <DocumentScannerModal
        open={isScannerOpen}
        onOpenChange={setIsScannerOpen}
        title="Scan Homework Answer Script"
        onComplete={(scannedFile) => {
          const validation = validateFile(scannedFile, 'homework_submission')
          if (!validation.valid) {
            toast.error(validation.error || 'Scanned PDF exceeds upload limit')
            return
          }
          setSelectedFile(scannedFile)
          lightClick()
          toast.success(`Scanned PDF ready (${(scannedFile.size / (1024 * 1024)).toFixed(2)} MB)`)
        }}
      />

      {/* 7. Batch Filter Modal */}
      <Dialog open={isFilterModalOpen} onOpenChange={setIsFilterModalOpen}>
        <DialogContent className="sm:max-w-md rounded-[28px] p-6">
          <DialogHeader className="space-y-1">
            <DialogTitle className="text-base font-bold text-slate-900 dark:text-white">
              Filter by Batch / Subject
            </DialogTitle>
            <DialogDescription className="text-xs text-slate-500">
              Select a batch to narrow down your homework view.
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-2 pt-2 max-h-[50vh] overflow-y-auto pr-1">
            <button
              type="button"
              onClick={() => {
                setSelectedBatch('all')
                setIsFilterModalOpen(false)
                lightClick()
              }}
              className={`w-full flex items-center justify-between p-3 rounded-2xl text-xs font-bold transition-all ${
                selectedBatch === 'all'
                  ? 'bg-amber-500 text-white shadow-sm'
                  : 'bg-slate-50 dark:bg-slate-800/60 text-slate-700 dark:text-slate-300 hover:bg-slate-100'
              }`}
            >
              <span>All Batches &amp; Subjects</span>
              {selectedBatch === 'all' && <Check className="w-4 h-4" />}
            </button>

            {uniqueBatches.map(b => (
              <button
                key={b.id}
                type="button"
                onClick={() => {
                  setSelectedBatch(b.id)
                  setIsFilterModalOpen(false)
                  lightClick()
                }}
                className={`w-full flex items-center justify-between p-3 rounded-2xl text-xs font-bold transition-all ${
                  selectedBatch === b.id
                    ? 'bg-amber-500 text-white shadow-sm'
                    : 'bg-slate-50 dark:bg-slate-800/60 text-slate-700 dark:text-slate-300 hover:bg-slate-100'
                }`}
              >
                <span className="truncate">{b.label}</span>
                {selectedBatch === b.id && <Check className="w-4 h-4" />}
              </button>
            ))}
          </div>
        </DialogContent>
      </Dialog>
    </div>
  )
}
