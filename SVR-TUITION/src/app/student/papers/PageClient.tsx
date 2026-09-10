'use client'

import React, { useState, useEffect } from 'react'
import Link from 'next/link'
import {
  ArrowRight,
  Sparkles,
  Download,
  Upload,
  BookOpen,
  ArrowLeft,
  ChevronRight
} from 'lucide-react'
import { m } from '@/lib/motion'
import { useVibration } from '@/hooks/use-vibration'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache } from '@/lib/offline-store'

export default function StudentPapersHubPage() {
  const { lightClick } = useVibration()
  const supabase = createClient()

  const [pendingTestsCount, setPendingTestsCount] = useState<number | null>(null)

  useEffect(() => {
    async function loadQuickStats() {
      try {
        const { data: { user } } = await supabase.auth.getUser()
        if (!user) return

        const cacheKey = `offline:student-test-papers:${user.id}`
        const cached = await readOfflineCache<{ testPapers: any[] }>(cacheKey)
        if (cached?.testPapers) {
          const pending = cached.testPapers.filter(
            (p: any) => p.test_type !== 'tuition' && !p.submission
          ).length
          setPendingTestsCount(pending)
        }

        // Live check if online
        const { data: enrollments } = await supabase
          .from('enrollments')
          .select('batch_id')
          .eq('student_id', user.id)
          .eq('is_active', true)

        const batchIds = enrollments?.map((e: any) => e.batch_id) || []
        const [indivRes, batchRes, subsRes] = await Promise.all([
          supabase.from('test_papers').select('id, test_type').eq('student_id', user.id),
          batchIds.length > 0
            ? supabase.from('test_papers').select('id, test_type').in('batch_id', batchIds)
            : Promise.resolve({ data: [], error: null }),
          supabase.from('test_submissions').select('test_paper_id').eq('student_id', user.id)
        ])

        const all = [...(indivRes.data || []), ...(batchRes.data || [])]
        const unique = Array.from(new Map(all.map((p: any) => [p.id, p])).values())
        const subIds = new Set((subsRes.data || []).map((s: any) => s.test_paper_id))

        const pending = unique.filter((p: any) => p.test_type !== 'tuition' && !subIds.has(p.id)).length
        setPendingTestsCount(pending)
      } catch {
        // silent fallback
      }
    }

    loadQuickStats()
  }, [])

  return (
    <div className="space-y-4 max-w-xl mx-auto pb-20 px-2 sm:px-4 pt-1">
      {/* 1. Futuristic Glowing Hero Header */}
      <m.div
        initial={{ opacity: 0, y: 15 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.4, ease: [0.16, 1, 0.3, 1] }}
        className="relative overflow-hidden rounded-[30px] border border-indigo-200/60 dark:border-slate-800/80 bg-gradient-to-br from-indigo-500/10 via-purple-500/5 to-pink-500/10 dark:from-indigo-950/40 dark:via-slate-900/80 dark:to-purple-950/30 p-5 sm:p-6 backdrop-blur-xl shadow-[0_8px_30px_-6px_rgba(99,102,241,0.1)]"
      >
        {/* Ambient Glowing Orbs */}
        <div className="absolute -top-12 -right-12 w-36 h-36 rounded-full bg-indigo-500/15 blur-2xl pointer-events-none" />
        <div className="absolute -bottom-10 -left-10 w-32 h-32 rounded-full bg-pink-500/15 blur-2xl pointer-events-none" />

        <div className="relative flex items-center justify-between gap-4">
          <div className="space-y-1.5 flex-1 min-w-0">
            <div className="inline-flex items-center gap-1.5 px-3 py-1 rounded-full bg-white/80 dark:bg-slate-800/80 border border-indigo-200/50 dark:border-indigo-800/50 shadow-2xs backdrop-blur-md">
              <Sparkles className="w-3.5 h-3.5 text-indigo-600 dark:text-indigo-400 animate-pulse" />
              <span className="text-[11px] font-bold text-indigo-700 dark:text-indigo-300 uppercase tracking-wider">
                Academic Hub
              </span>
            </div>

            <h1 className="text-2xl sm:text-3xl font-black tracking-tight text-slate-900 dark:text-white">
              Academic Papers
            </h1>

            <p className="text-xs text-slate-500 dark:text-slate-400 font-medium leading-relaxed">
              Access question banks and submit test answer sheets.
            </p>
          </div>

          {/* Animated 3D Floating Realistic Paper Stack Icon */}
          <m.div
            animate={{ y: [0, -5, 0], rotate: [0, 1.5, 0] }}
            transition={{ duration: 3.2, repeat: Infinity, ease: 'easeInOut' }}
            className="w-16 h-16 sm:w-20 sm:h-20 rounded-3xl bg-gradient-to-br from-indigo-500 via-indigo-600 to-purple-600 p-0.5 shadow-xl shadow-indigo-500/25 shrink-0 select-none"
          >
            <div className="w-full h-full rounded-[22px] bg-gradient-to-br from-indigo-600/90 to-purple-700/90 backdrop-blur-md flex items-center justify-center border border-white/25">
              <svg className="w-10 h-10 sm:w-12 sm:h-12 drop-shadow-md" viewBox="0 0 48 48" fill="none" xmlns="http://www.w3.org/2000/svg">
                {/* Back Layer Sheet */}
                <rect x="10" y="8" width="28" height="34" rx="5" fill="white" fillOpacity="0.25" transform="rotate(-6 10 8)" />
                {/* Middle Layer Sheet */}
                <rect x="11" y="7" width="28" height="34" rx="5" fill="white" fillOpacity="0.5" transform="rotate(3 11 7)" />
                {/* Front White Document Sheet */}
                <rect x="10" y="7" width="28" height="34" rx="5" fill="white" stroke="#E0E7FF" strokeWidth="1.5" />
                {/* Paper Content Lines */}
                <rect x="15" y="14" width="10" height="3" rx="1.5" fill="#4F46E5" />
                <rect x="15" y="20" width="18" height="2.5" rx="1.25" fill="#818CF8" />
                <rect x="15" y="25" width="15" height="2.5" rx="1.25" fill="#A5B4FC" />
                <rect x="15" y="30" width="12" height="2.5" rx="1.25" fill="#C7D2FE" />
                {/* Floating Gradient Badge */}
                <circle cx="34" cy="34" r="8" fill="url(#hero-badge-grad)" />
                <path d="M31.5 34 L33.5 36 L37 32" stroke="white" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
                <defs>
                  <linearGradient id="hero-badge-grad" x1="26" y1="26" x2="42" y2="42" gradientUnits="userSpaceOnUse">
                    <stop stopColor="#6366F1" />
                    <stop offset="1" stopColor="#A855F7" />
                  </linearGradient>
                </defs>
              </svg>
            </div>
          </m.div>
        </div>
      </m.div>

      {/* 2. Interactive Main Action Cards with Realistic & Professional Logos */}
      <div className="grid grid-cols-1 gap-3.5">
        {/* Card 1: Question Papers (Realistic 3D Folder Icon) */}
        <m.div
          initial={{ opacity: 0, y: 15 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.35, delay: 0.06, ease: [0.16, 1, 0.3, 1] }}
          whileHover={{ y: -3 }}
          whileTap={{ scale: 0.985 }}
        >
          <Link
            href="/student/question-papers"
            onClick={() => lightClick()}
            className="group relative block overflow-hidden rounded-[28px] border border-slate-200/90 dark:border-slate-800/80 bg-white dark:bg-slate-900 p-5 shadow-xs hover:shadow-xl hover:border-blue-400/80 dark:hover:border-blue-600/80 transition-all duration-300"
          >
            {/* Ambient Background Gradient Corner */}
            <div className="absolute top-0 right-0 w-40 h-40 rounded-full bg-gradient-to-br from-blue-500/10 via-cyan-500/10 to-transparent -translate-y-12 translate-x-12 group-hover:scale-130 transition-transform duration-500 pointer-events-none" />

            <div className="relative flex items-center justify-between gap-4">
              {/* Left Content */}
              <div className="flex items-center gap-4 flex-1 min-w-0">
                {/* Realistic 3D Folder Logo */}
                <div className="w-14 h-14 sm:w-16 sm:h-16 rounded-2xl bg-gradient-to-br from-blue-50 to-indigo-50 dark:from-slate-800 dark:to-slate-850 p-2 flex items-center justify-center shrink-0 border border-blue-100 dark:border-slate-700/60 shadow-md shadow-blue-500/10 group-hover:scale-105 transition-transform duration-300">
                  <svg className="w-10 h-10 sm:w-11 sm:h-11 drop-shadow-sm" viewBox="0 0 64 64" fill="none" xmlns="http://www.w3.org/2000/svg">
                    {/* Folder Backing Tab */}
                    <path d="M10 18C10 14.6863 12.6863 12 16 12H26.5C28.2 12 29.8 12.7 30.9 13.9L34.1 17.5C35.2 18.7 36.8 19.4 38.5 19.4H48C51.3137 19.4 54 22.0863 54 25.4V46C54 49.3137 51.3137 52 48 52H16C12.6863 52 10 49.3137 10 46V18Z" fill="url(#folder-back)" />
                    {/* Inner Paper Sheets Peeking Out */}
                    <rect x="16" y="18" width="32" height="22" rx="3" fill="#FFFFFF" fillOpacity="0.9" />
                    <rect x="20" y="23" width="14" height="2.5" rx="1.25" fill="#3B82F6" />
                    <rect x="20" y="28" width="24" height="2" rx="1" fill="#93C5FD" />
                    <rect x="20" y="32" width="18" height="2" rx="1" fill="#BFDBFE" />
                    {/* Folder Front Cover with Gloss Gradient */}
                    <path d="M8 26C8 22.6863 10.6863 20 14 20H50C53.3137 20 56 22.6863 56 26V46C56 49.3137 53.3137 52 50 52H14C10.6863 52 8 49.3137 8 46V26Z" fill="url(#folder-front)" />
                    {/* Front Flap Highlight Accent */}
                    <path d="M12 24H52" stroke="white" strokeOpacity="0.4" strokeWidth="1.5" strokeLinecap="round" />
                    {/* Search / Archive Badge */}
                    <circle cx="44" cy="42" r="8" fill="#1D4ED8" />
                    <path d="M41 40 H47 M44 37 V43" stroke="white" strokeWidth="1.8" strokeLinecap="round" />
                    <defs>
                      <linearGradient id="folder-back" x1="10" y1="12" x2="54" y2="52" gradientUnits="userSpaceOnUse">
                        <stop stopColor="#1E40AF" />
                        <stop offset="1" stopColor="#1D4ED8" />
                      </linearGradient>
                      <linearGradient id="folder-front" x1="8" y1="20" x2="56" y2="52" gradientUnits="userSpaceOnUse">
                        <stop stopColor="#3B82F6" />
                        <stop offset="0.5" stopColor="#2563EB" />
                        <stop offset="1" stopColor="#1D4ED8" />
                      </linearGradient>
                    </defs>
                  </svg>
                </div>

                <div className="space-y-1 min-w-0 flex-1">
                  <div className="flex items-center gap-2">
                    <h2 className="text-lg font-black tracking-tight text-slate-900 dark:text-white group-hover:text-blue-600 dark:group-hover:text-blue-400 transition-colors">
                      Question Papers
                    </h2>
                    <span className="px-2 py-0.5 rounded-full bg-blue-50 dark:bg-blue-950/60 text-blue-700 dark:text-blue-300 text-[10px] font-extrabold tracking-wide uppercase">
                      Question Bank
                    </span>
                  </div>

                  <p className="text-xs text-slate-500 dark:text-slate-400 font-medium truncate">
                    Model question papers &amp; study materials
                  </p>

                  {/* Micro Chips */}
                  <div className="flex flex-wrap items-center gap-1.5 pt-1">
                    <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-lg bg-slate-100 dark:bg-slate-800/80 text-slate-600 dark:text-slate-300 text-[10px] font-bold">
                      <BookOpen className="w-3 h-3 text-blue-500" />
                      Model Sets
                    </span>
                    <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-lg bg-slate-100 dark:bg-slate-800/80 text-slate-600 dark:text-slate-300 text-[10px] font-bold">
                      <Download className="w-3 h-3 text-cyan-500" />
                      Drive Files
                    </span>
                  </div>
                </div>
              </div>

              {/* Right Action Arrow Button */}
              <div className="w-10 h-10 rounded-2xl bg-blue-50 dark:bg-blue-950/50 text-blue-600 dark:text-blue-400 group-hover:bg-blue-600 group-hover:text-white flex items-center justify-center shrink-0 shadow-2xs transition-all duration-300 group-hover:translate-x-1">
                <ArrowRight className="w-5 h-5" />
              </div>
            </div>
          </Link>
        </m.div>

        {/* Card 2: Exam & Test Papers (Realistic 3D Exam Clipboard & Sheet Icon) */}
        <m.div
          initial={{ opacity: 0, y: 15 }}
          animate={{ opacity: 1, y: 0 }}
          transition={{ duration: 0.35, delay: 0.12, ease: [0.16, 1, 0.3, 1] }}
          whileHover={{ y: -3 }}
          whileTap={{ scale: 0.985 }}
        >
          <Link
            href="/student/test-papers"
            onClick={() => lightClick()}
            className="group relative block overflow-hidden rounded-[28px] border border-slate-200/90 dark:border-slate-800/80 bg-white dark:bg-slate-900 p-5 shadow-xs hover:shadow-xl hover:border-purple-400/80 dark:hover:border-purple-600/80 transition-all duration-300"
          >
            {/* Ambient Background Gradient Corner */}
            <div className="absolute top-0 right-0 w-40 h-40 rounded-full bg-gradient-to-br from-purple-500/10 via-pink-500/10 to-transparent -translate-y-12 translate-x-12 group-hover:scale-130 transition-transform duration-500 pointer-events-none" />

            <div className="relative flex items-center justify-between gap-4">
              {/* Left Content */}
              <div className="flex items-center gap-4 flex-1 min-w-0">
                {/* Realistic 3D Exam & Answer Sheet Logo */}
                <div className="w-14 h-14 sm:w-16 sm:h-16 rounded-2xl bg-gradient-to-br from-purple-50 to-pink-50 dark:from-slate-800 dark:to-slate-850 p-2 flex items-center justify-center shrink-0 border border-purple-100 dark:border-slate-700/60 shadow-md shadow-purple-500/10 group-hover:scale-105 transition-transform duration-300">
                  <svg className="w-10 h-10 sm:w-11 sm:h-11 drop-shadow-sm" viewBox="0 0 64 64" fill="none" xmlns="http://www.w3.org/2000/svg">
                    {/* Clipboard Base with Shadow */}
                    <rect x="12" y="10" width="40" height="48" rx="8" fill="url(#board-base)" />
                    {/* Metal Clip Top */}
                    <rect x="24" y="6" width="16" height="8" rx="3" fill="url(#clip-metal)" stroke="#94A3B8" strokeWidth="1" />
                    <circle cx="32" cy="10" r="2" fill="#475569" />
                    {/* White Exam Sheet */}
                    <rect x="16" y="15" width="32" height="38" rx="4" fill="#FFFFFF" />
                    {/* Question Header & Checklist Items */}
                    <rect x="20" y="21" width="12" height="3" rx="1.5" fill="#7C3AED" />
                    <rect x="34" y="21" width="10" height="3" rx="1.5" fill="#C4B5FD" />
                    {/* Question Row 1 with Checkmark */}
                    <circle cx="23" cy="29" r="2.5" fill="#10B981" />
                    <rect x="28" y="28" width="16" height="2" rx="1" fill="#94A3B8" />
                    {/* Question Row 2 with Checkmark */}
                    <circle cx="23" cy="36" r="2.5" fill="#10B981" />
                    <rect x="28" y="35" width="14" height="2" rx="1" fill="#94A3B8" />
                    {/* Question Row 3 */}
                    <circle cx="23" cy="43" r="2.5" fill="#CBD5E1" />
                    <rect x="28" y="42" width="12" height="2" rx="1" fill="#CBD5E1" />
                    {/* Floating Verified Stamp / Grade Badge */}
                    <circle cx="44" cy="44" r="9" fill="url(#stamp-grad)" filter="drop-shadow(0 2px 4px rgba(16,185,129,0.3))" />
                    <path d="M41 44 L43.5 46.5 L48 42" stroke="white" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
                    <defs>
                      <linearGradient id="board-base" x1="12" y1="10" x2="52" y2="58" gradientUnits="userSpaceOnUse">
                        <stop stopColor="#6D28D9" />
                        <stop offset="1" stopColor="#4C1D95" />
                      </linearGradient>
                      <linearGradient id="clip-metal" x1="24" y1="6" x2="40" y2="14" gradientUnits="userSpaceOnUse">
                        <stop stopColor="#E2E8F0" />
                        <stop offset="1" stopColor="#94A3B8" />
                      </linearGradient>
                      <linearGradient id="stamp-grad" x1="35" y1="35" x2="53" y2="53" gradientUnits="userSpaceOnUse">
                        <stop stopColor="#10B981" />
                        <stop offset="1" stopColor="#059669" />
                      </linearGradient>
                    </defs>
                  </svg>
                </div>

                <div className="space-y-1 min-w-0 flex-1">
                  <div className="flex items-center gap-2">
                    <h2 className="text-lg font-black tracking-tight text-slate-900 dark:text-white group-hover:text-purple-600 dark:group-hover:text-purple-400 transition-colors">
                      Exam &amp; Test Papers
                    </h2>
                    {pendingTestsCount !== null && pendingTestsCount > 0 ? (
                      <span className="px-2 py-0.5 rounded-full bg-amber-500 text-white text-[10px] font-black tracking-wide flex items-center gap-1 shadow-2xs animate-pulse">
                        <span className="w-1.5 h-1.5 rounded-full bg-white" />
                        {pendingTestsCount} Pending
                      </span>
                    ) : (
                      <span className="px-2 py-0.5 rounded-full bg-emerald-50 dark:bg-emerald-950/60 text-emerald-700 dark:text-emerald-300 text-[10px] font-extrabold tracking-wide uppercase">
                        Submissions
                      </span>
                    )}
                  </div>

                  <p className="text-xs text-slate-500 dark:text-slate-400 font-medium truncate">
                    Download papers, upload answer sheets &amp; check grades
                  </p>

                  {/* Micro Chips */}
                  <div className="flex flex-wrap items-center gap-1.5 pt-1">
                    <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-lg bg-slate-100 dark:bg-slate-800/80 text-slate-600 dark:text-slate-300 text-[10px] font-bold">
                      <Download className="w-3 h-3 text-purple-500" />
                      Question Papers
                    </span>
                    <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-lg bg-slate-100 dark:bg-slate-800/80 text-slate-600 dark:text-slate-300 text-[10px] font-bold">
                      <Upload className="w-3 h-3 text-emerald-500" />
                      Answer Sheets
                    </span>
                  </div>
                </div>
              </div>

              {/* Right Action Arrow Button */}
              <div className="w-10 h-10 rounded-2xl bg-purple-50 dark:bg-purple-950/50 text-purple-600 dark:text-purple-400 group-hover:bg-purple-600 group-hover:text-white flex items-center justify-center shrink-0 shadow-2xs transition-all duration-300 group-hover:translate-x-1">
                <ArrowRight className="w-5 h-5" />
              </div>
            </div>
          </Link>
        </m.div>
      </div>
    </div>
  )
}
