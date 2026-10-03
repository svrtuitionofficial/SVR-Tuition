'use client'

import { useState, useEffect, useCallback, useMemo } from 'react'
import Link from 'next/link'
import {
  Folder,
  FolderOpen,
  FileText,
  Download,
  ExternalLink,
  ChevronRight,
  ArrowLeft,
  Home,
  Layers,
  Sparkles,
  Search,
  X,
  Loader2,
  CornerLeftUp,
  Archive,
  AlertCircle,
} from 'lucide-react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { useDownloadManager } from '@/contexts/DownloadContext'
import { useVibration } from '@/hooks/use-vibration'
import type { User } from '@supabase/supabase-js'
import { m, AnimatePresence } from '@/lib/motion'

interface DriveFolder {
  drive_folder_id: string
  name: string
  description?: string
}

interface DriveSubfolder {
  id: string
  name: string
}

interface DriveFile {
  id: string
  name: string
  mimeType: string
  webViewLink: string
  webContentLink?: string
  thumbnailLink?: string
}

interface BreadcrumbItem {
  id: string
  name: string
}

export default function StudentQuestionPapersPage() {
  const supabase = useMemo(() => createClient(), [])
  const [userId, setUserId] = useState<string | null>(null)
  const [rootFolders, setRootFolders] = useState<DriveFolder[]>([])
  const [loading, setLoading] = useState(true)

  // Current browsing state
  const [breadcrumbs, setBreadcrumbs] = useState<BreadcrumbItem[]>([])
  const [subfolders, setSubfolders] = useState<DriveSubfolder[]>([])
  const [files, setFiles] = useState<DriveFile[]>([])
  const [loadingContents, setLoadingContents] = useState(false)
  const [contentsError, setContentsError] = useState<string | null>(null)
  const [rootError, setRootError] = useState<string | null>(null)
  const [searchQuery, setSearchQuery] = useState('')
  // Long Drive folders page with "Show more" rather than mounting every card at once.
  const FILE_PAGE = 20
  const [visibleFiles, setVisibleFiles] = useState(FILE_PAGE)
  const {
    isDownloading,
    activeFolderId,
    progress: downloadProgress,
    startDownload,
    startZipDownload,
    cancelDownload,
  } = useDownloadManager()

  const isInsideFolder = breadcrumbs.length > 0
  const currentFolderName = isInsideFolder
    ? breadcrumbs[breadcrumbs.length - 1].name
    : 'Question Papers'

  const cachePrefix = useMemo(
    () => `offline:question-papers:${userId ?? 'anon'}`,
    [userId]
  )

  useEffect(() => {
    let active = true

    supabase.auth
      .getUser()
      .then(({ data: { user } }: { data: { user: User | null } }) => {
        if (active) {
          const id = user?.id ?? null
          setUserId(id)
          if (id && typeof localStorage !== 'undefined') {
            localStorage.setItem('svr:last-user-id', id)
          }
        }
      })
      .catch(() => {
        if (active) {
          const cached = typeof localStorage !== 'undefined'
            ? localStorage.getItem('svr:last-user-id')
            : null
          setUserId(cached)
        }
      })

    return () => {
      active = false
    }
  }, [supabase])

  const fetchRootFolders = useCallback(async () => {
    setLoading(true)
    try {
      const cacheKey = `${cachePrefix}:root`
      const cached = await readOfflineCache<DriveFolder[]>(cacheKey)
      if (cached && cached.length > 0) {
        setRootFolders(cached)
        setLoading(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      const res = await fetch('/api/student/question-papers')
      const data = await res.json()
      if (data.error) throw new Error(data.error)
      setRootFolders(data.folders || [])
      setRootError(null)
      await writeOfflineCache(cacheKey, data.folders || [], 7 * 24 * 60 * 60 * 1000)
    } catch (error: any) {
      if (!rootFolders.length) {
        setRootError(error.message || 'Failed to fetch question papers')
        toast.error(error.message || 'Failed to fetch question papers')
      }
    } finally {
      setLoading(false)
    }
  }, [cachePrefix, rootFolders.length])

  const fetchContents = useCallback(async (folderId: string) => {
    setLoadingContents(true)
    try {
      const cacheKey = `${cachePrefix}:contents:${folderId}`
      const cached = await readOfflineCache<{ folders: DriveSubfolder[]; files: DriveFile[] }>(cacheKey)
      if (cached) {
        setSubfolders(cached.folders || [])
        setFiles(cached.files || [])
        setLoadingContents(false)
        if (typeof navigator !== 'undefined' && !navigator.onLine) {
          return
        }
      }

      const res = await fetch(`/api/student/question-papers/${folderId}/contents`)
      const data = await res.json()
      if (data.error) throw new Error(data.error)
      const nextSubfolders = (data.folders || []).map((folder: DriveSubfolder) => ({
        id: folder.id,
        name: folder.name,
      }))
      const nextFiles = data.files || []
      setSubfolders(nextSubfolders)
      setFiles(nextFiles)
      setContentsError(null)
      await writeOfflineCache(cacheKey, { folders: nextSubfolders, files: nextFiles }, 7 * 24 * 60 * 60 * 1000)
    } catch (error: any) {
      if (!subfolders.length && !files.length) {
        setContentsError(error.message || 'Failed to fetch folder contents')
      }
    } finally {
      setLoadingContents(false)
    }
  }, [cachePrefix, files.length, subfolders.length])

  useOnlineSync(fetchRootFolders)

  useEffect(() => {
    fetchRootFolders()
  }, [fetchRootFolders])

  const currentFolderId = breadcrumbs.length > 0 ? breadcrumbs[breadcrumbs.length - 1].id : null

  // Entering a folder clears the search and the file window (Flutter resets both per directory).
  useEffect(() => {
    setSearchQuery('')
    setVisibleFiles(FILE_PAGE)
    setContentsError(null)
  }, [currentFolderId])

  // Browser back navigates up one folder level before leaving the page (Flutter hardware back).
  useEffect(() => {
    const onPop = (e: PopStateEvent) => {
      const trail = (e.state && Array.isArray(e.state.svrQpTrail) ? e.state.svrQpTrail : []) as BreadcrumbItem[]
      setBreadcrumbs(trail)
      if (trail.length === 0) {
        setSubfolders([])
        setFiles([])
      } else {
        fetchContents(trail[trail.length - 1].id)
      }
    }
    window.addEventListener('popstate', onPop)
    return () => window.removeEventListener('popstate', onPop)
  }, [fetchContents])

  const pushTrail = (trail: BreadcrumbItem[]) => {
    if (typeof window === 'undefined') return
    window.history.pushState({ ...(window.history.state || {}), svrQpTrail: trail }, '')
  }

  const { lightClick, successPattern } = useVibration()

  const handleRootFolderClick = (folder: DriveFolder) => {
    lightClick()
    const trail = [{ id: folder.drive_folder_id, name: folder.name }]
    setBreadcrumbs(trail)
    pushTrail(trail)
    fetchContents(folder.drive_folder_id)
  }

  const handleSubfolderClick = (subfolder: DriveSubfolder) => {
    lightClick()
    const trail = [...breadcrumbs, { id: subfolder.id, name: subfolder.name }]
    setBreadcrumbs(trail)
    pushTrail(trail)
    fetchContents(subfolder.id)
  }

  const handleBackToRoot = () => {
    lightClick()
    setBreadcrumbs([])
    pushTrail([])
    setSubfolders([])
    setFiles([])
  }

  const handleBreadcrumbClick = (index: number) => {
    lightClick()
    if (index < 0) {
      handleBackToRoot()
      return
    }
    const target = breadcrumbs[index]
    const trail = breadcrumbs.slice(0, index + 1)
    setBreadcrumbs(trail)
    pushTrail(trail)
    fetchContents(target.id)
  }

  const handleBack = () => {
    lightClick()
    if (breadcrumbs.length <= 1) {
      handleBackToRoot()
    } else {
      const newBreadcrumbs = breadcrumbs.slice(0, -1)
      setBreadcrumbs(newBreadcrumbs)
      pushTrail(newBreadcrumbs)
      fetchContents(newBreadcrumbs[newBreadcrumbs.length - 1].id)
    }
  }

  const isSubfolder = breadcrumbs.length > 1
  const parentCrumb = isSubfolder ? breadcrumbs[breadcrumbs.length - 2] : null

  const handleDownloadAll = () => {
    if (!isInsideFolder || breadcrumbs.length === 0 || filteredFiles.length === 0) return
    lightClick()
    const currentFolder = breadcrumbs[breadcrumbs.length - 1]
    void startDownload(
      currentFolder.id,
      currentFolder.name,
      filteredFiles.map((f) => ({ id: f.id, name: f.name }))
    )
  }

  const handleDownloadZip = () => {
    if (!isInsideFolder || breadcrumbs.length === 0 || filteredFiles.length === 0) return
    lightClick()
    const currentFolder = breadcrumbs[breadcrumbs.length - 1]
    void startZipDownload(currentFolder.id, currentFolder.name)
  }

  const getFileInfo = (mimeType: string) => {
    if (mimeType?.includes('pdf')) return { label: 'PDF', color: 'text-rose-600 dark:text-rose-400', bg: 'bg-rose-50 dark:bg-rose-950/50', border: 'border-rose-100 dark:border-rose-900/40' }
    if (mimeType?.includes('image')) return { label: 'Image', color: 'text-emerald-600 dark:text-emerald-400', bg: 'bg-emerald-50 dark:bg-emerald-950/50', border: 'border-emerald-100 dark:border-emerald-900/40' }
    if (mimeType?.includes('word') || mimeType?.includes('document')) return { label: 'DOC', color: 'text-blue-600 dark:text-blue-400', bg: 'bg-blue-50 dark:bg-blue-950/50', border: 'border-blue-100 dark:border-blue-900/40' }
    if (mimeType?.includes('sheet') || mimeType?.includes('excel')) return { label: 'Sheet', color: 'text-green-600 dark:text-green-400', bg: 'bg-green-50 dark:bg-green-950/50', border: 'border-green-100 dark:border-green-900/40' }
    return { label: 'File', color: 'text-indigo-600 dark:text-indigo-400', bg: 'bg-indigo-50 dark:bg-indigo-950/50', border: 'border-indigo-100 dark:border-indigo-900/40' }
  }

  // Filter root folders or contents by search query
  const filteredRootFolders = useMemo(() => {
    if (!searchQuery.trim()) return rootFolders
    const q = searchQuery.toLowerCase()
    return rootFolders.filter(f => f.name.toLowerCase().includes(q) || f.description?.toLowerCase().includes(q))
  }, [rootFolders, searchQuery])

  const filteredSubfolders = useMemo(() => {
    if (!searchQuery.trim()) return subfolders
    const q = searchQuery.toLowerCase()
    return subfolders.filter(f => f.name.toLowerCase().includes(q))
  }, [subfolders, searchQuery])

  const filteredFiles = useMemo(() => {
    if (!searchQuery.trim()) return files
    const q = searchQuery.toLowerCase()
    return files.filter(f => f.name.toLowerCase().includes(q))
  }, [files, searchQuery])

  if (loading && rootFolders.length === 0) {
    return (
      <div className="flex flex-col items-center justify-center min-h-[50vh] space-y-3">
        <m.div
          animate={{ rotate: 360 }}
          transition={{ duration: 1, repeat: Infinity, ease: 'linear' }}
          className="w-10 h-10 border-2 border-blue-600/20 border-t-blue-600 rounded-full"
        />
        <p className="text-xs font-semibold text-slate-400 animate-pulse">Loading question folders...</p>
      </div>
    )
  }

  return (
    <div className="space-y-4 max-w-2xl mx-auto pb-20 px-2 sm:px-4">
      {/* Top Segmented Navigation Switcher with Back Button */}
      <div className="flex items-center justify-between gap-2 pt-1">
        {/* Back Button to Papers Hub or Parent Folder */}
        {isInsideFolder ? (
          <button
            type="button"
            onClick={handleBack}
            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-bold text-slate-700 dark:text-slate-200 bg-white dark:bg-slate-900 hover:bg-slate-100 dark:hover:bg-slate-800 border border-slate-200/80 dark:border-slate-800 transition-all shadow-2xs active:scale-95 shrink-0"
          >
            <ArrowLeft className="w-3.5 h-3.5" />
            <span>Back</span>
          </button>
        ) : (
          <Link
            href="/student/papers"
            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-bold text-slate-700 dark:text-slate-200 bg-white dark:bg-slate-900 hover:bg-slate-100 dark:hover:bg-slate-800 border border-slate-200/80 dark:border-slate-800 transition-all shadow-2xs active:scale-95 shrink-0"
          >
            <ArrowLeft className="w-3.5 h-3.5" />
            <span>Papers Hub</span>
          </Link>
        )}

        <div className="flex items-center gap-1 p-1 rounded-2xl bg-slate-100 dark:bg-slate-800/90 border border-slate-200/70 dark:border-slate-700/70 text-xs font-semibold">
          <Link
            href="/student/papers"
            className="flex items-center gap-1.5 px-2.5 py-1 rounded-xl text-slate-500 hover:text-slate-900 dark:hover:text-white transition-colors"
          >
            <Layers className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">Hub</span>
          </Link>

          <span className="flex items-center gap-1.5 px-3 py-1 rounded-xl bg-white dark:bg-slate-900 text-blue-600 dark:text-blue-400 shadow-xs border border-slate-200/60 dark:border-slate-800 font-bold">
            <FolderOpen className="w-3.5 h-3.5" />
            <span>Question Papers</span>
          </span>

          <Link
            href="/student/test-papers"
            className="flex items-center gap-1.5 px-2.5 py-1 rounded-xl text-slate-500 dark:text-slate-400 hover:text-indigo-600 transition-colors"
          >
            <FileText className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">Test Papers</span>
          </Link>
        </div>
      </div>

      {/* Header & Breadcrumb Trail */}
      <m.div
        initial={{ opacity: 0, y: 10 }}
        animate={{ opacity: 1, y: 0 }}
        transition={{ duration: 0.3 }}
        className="rounded-3xl border border-slate-200/80 dark:border-slate-800/80 bg-gradient-to-b from-white to-slate-50/50 dark:from-slate-900 dark:to-slate-900/60 p-4 sm:p-5 shadow-xs space-y-3"
      >
        <div className="flex items-center justify-between gap-3">
          <div className="flex items-center gap-3 min-w-0">
            {/* Realistic 3D Folder Mini Logo */}
            <div className="w-11 h-11 rounded-2xl bg-blue-50 dark:bg-blue-950/50 border border-blue-100 dark:border-blue-900/40 p-1.5 flex items-center justify-center shrink-0 shadow-2xs">
              <svg className="w-7 h-7" viewBox="0 0 64 64" fill="none" xmlns="http://www.w3.org/2000/svg">
                <path d="M10 18C10 14.6863 12.6863 12 16 12H26.5C28.2 12 29.8 12.7 30.9 13.9L34.1 17.5C35.2 18.7 36.8 19.4 38.5 19.4H48C51.3137 19.4 54 22.0863 54 25.4V46C54 49.3137 51.3137 52 48 52H16C12.6863 52 10 49.3137 10 46V18Z" fill="#1E40AF" />
                <rect x="16" y="18" width="32" height="22" rx="3" fill="#FFFFFF" fillOpacity="0.9" />
                <path d="M8 26C8 22.6863 10.6863 20 14 20H50C53.3137 20 56 22.6863 56 26V46C56 49.3137 53.3137 52 50 52H14C10.6863 52 8 49.3137 8 46V26Z" fill="#3B82F6" />
                <path d="M12 24H52" stroke="white" strokeOpacity="0.4" strokeWidth="1.5" strokeLinecap="round" />
              </svg>
            </div>

            <div className="min-w-0 flex-1">
              <div className="flex items-center justify-between gap-2">
                <h1 className="text-xl sm:text-2xl font-black tracking-tight text-slate-900 dark:text-white truncate">
                  {currentFolderName}
                </h1>
                <span
                  className={`shrink-0 rounded-full border px-2 py-0.5 text-[9px] font-extrabold tracking-[0.08em] ${
                    isSubfolder
                      ? 'bg-amber-50 border-amber-200 text-amber-700 dark:bg-amber-500/20 dark:border-amber-500/35 dark:text-amber-300'
                      : isInsideFolder
                        ? 'bg-blue-50 border-blue-200 text-blue-700 dark:bg-blue-500/20 dark:border-blue-500/35 dark:text-blue-300'
                        : 'bg-indigo-50 border-indigo-200 text-indigo-700 dark:bg-indigo-500/20 dark:border-indigo-500/35 dark:text-indigo-300'
                  }`}
                >
                  {isSubfolder ? `SUBFOLDER • LVL ${breadcrumbs.length}` : isInsideFolder ? 'COLLECTION' : 'QUESTION BANK'}
                </span>
              </div>
              {isSubfolder && parentCrumb ? (
                <button type="button" onClick={handleBack} className="inline-flex items-center gap-1 text-[11px] font-bold text-amber-700 dark:text-amber-400 cursor-pointer" aria-label={`Up to ${parentCrumb.name}`}>
                  <CornerLeftUp className="w-3 h-3" /> Inside: {parentCrumb.name}
                </button>
              ) : (
                <p className="text-xs text-slate-500 dark:text-slate-400">
                  {isInsideFolder ? 'Folder documents & academic sub-collections' : `${filteredRootFolders.length} assigned question paper collections`}
                </p>
              )}
              {isInsideFolder && (
                <div className="flex flex-wrap gap-1.5 pt-1.5">
                  <span className="inline-flex items-center gap-1 rounded-full border border-slate-200 bg-slate-100 px-2 py-0.5 text-[10px] font-bold text-slate-700 dark:border-white/10 dark:bg-white/[0.06] dark:text-slate-200">
                    <Folder className="w-3 h-3 text-amber-600" /> {filteredSubfolders.length} {filteredSubfolders.length === 1 ? 'Subfolder' : 'Subfolders'}
                  </span>
                  <span className="inline-flex items-center gap-1 rounded-full border border-slate-200 bg-slate-100 px-2 py-0.5 text-[10px] font-bold text-slate-700 dark:border-white/10 dark:bg-white/[0.06] dark:text-slate-200">
                    <FileText className="w-3 h-3 text-blue-600" /> {filteredFiles.length} {filteredFiles.length === 1 ? 'Document' : 'Documents'}
                  </span>
                </div>
              )}
            </div>
          </div>
        </div>

        {/* Breadcrumbs */}
        {isInsideFolder && (
          <nav className="flex items-center gap-1 text-xs pt-1 overflow-x-auto no-scrollbar font-bold" aria-label="Breadcrumb">
            <button
              onClick={() => handleBreadcrumbClick(-1)}
              className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg bg-blue-50 dark:bg-blue-950/60 text-blue-700 dark:text-blue-300 hover:bg-blue-100 transition-colors shrink-0"
            >
              <Home className="h-3 w-3" />
              <span>Root</span>
            </button>
            {breadcrumbs.map((crumb, index) => (
              <span key={crumb.id} className="flex items-center gap-1 shrink-0">
                <ChevronRight className="h-3 w-3 text-slate-400" />
                {index < breadcrumbs.length - 1 ? (
                  <button
                    onClick={() => handleBreadcrumbClick(index)}
                    className="px-2 py-1 rounded-lg text-slate-600 dark:text-slate-300 hover:bg-slate-100 dark:hover:bg-slate-800 transition-colors"
                  >
                    {crumb.name}
                  </button>
                ) : (
                  <span className="px-2 py-1 rounded-lg bg-slate-100 dark:bg-slate-800 text-slate-900 dark:text-white">
                    {crumb.name}
                  </span>
                )}
              </span>
            ))}
          </nav>
        )}
        {isSubfolder && parentCrumb && (
          <button
            type="button"
            onClick={handleBack}
            className="inline-flex items-center gap-1.5 rounded-full border border-amber-200 bg-amber-50 px-2.5 py-1 text-[11px] font-bold text-amber-800 dark:border-amber-500/30 dark:bg-amber-500/10 dark:text-amber-300 cursor-pointer"
            aria-label={`Up to ${parentCrumb.name}`}
          >
            <CornerLeftUp className="w-3 h-3" /> Up to &ldquo;{parentCrumb.name}&rdquo;
          </button>
        )}

        {/* Search inside folders */}
        <div className="relative flex items-center bg-white dark:bg-slate-950 rounded-2xl border border-slate-200/80 dark:border-slate-800 px-3 py-0.5 focus-within:border-blue-500 transition-all">
          <Search className="w-4 h-4 text-slate-400 shrink-0" />
          <input
            type="text"
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            placeholder={isInsideFolder ? 'Search files & subfolders in this directory...' : 'Search question paper folders...'}
            className="w-full bg-transparent px-2 py-2 text-xs text-slate-900 dark:text-white placeholder:text-slate-400 focus:outline-none"
          />
          {searchQuery && (
            <button
              type="button"
              onClick={() => setSearchQuery('')}
              className="p-1 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200"
            >
              <X className="w-3.5 h-3.5" />
            </button>
          )}
        </div>
      </m.div>

      {/* Main Content View with Framer Motion Animation */}
      <AnimatePresence mode="wait">
        {!isInsideFolder ? (
          /* ===== ROOT VIEW: Assigned Folders ===== */
          <m.div
            key="root-view"
            initial={{ opacity: 0, y: 12 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -12 }}
            transition={{ duration: 0.25 }}
            className="space-y-3"
          >
            {rootError && rootFolders.length === 0 ? (
              <div className="rounded-3xl border border-rose-200/70 dark:border-rose-900/50 p-8 text-center bg-white/60 dark:bg-slate-900/60 space-y-2">
                <AlertCircle className="w-6 h-6 text-rose-500 mx-auto" />
                <h3 className="text-sm font-bold text-slate-800 dark:text-white">Could not load question folders</h3>
                <p className="text-xs text-slate-400 max-w-xs mx-auto">{rootError}</p>
                <button type="button" onClick={() => void fetchRootFolders()} className="text-xs font-bold text-blue-600 underline cursor-pointer">
                  Try again
                </button>
              </div>
            ) : filteredRootFolders.length === 0 ? (
              <div className="rounded-3xl border border-dashed border-slate-200 dark:border-slate-800 p-8 text-center bg-white/60 dark:bg-slate-900/60 space-y-2">
                <div className="w-12 h-12 rounded-2xl bg-blue-50 dark:bg-blue-950/50 text-blue-600 dark:text-blue-400 flex items-center justify-center mx-auto">
                  <Folder className="w-6 h-6" />
                </div>
                <h3 className="text-sm font-bold text-slate-800 dark:text-white">No question folders found</h3>
                <p className="text-xs text-slate-400 max-w-xs mx-auto">
                  {searchQuery ? 'No folders match your search query.' : 'No question paper folders have been assigned to your batch yet.'}
                </p>
              </div>
            ) : (
              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                {filteredRootFolders.map((folder, idx) => (
                  <m.div
                    key={folder.drive_folder_id}
                    initial={{ opacity: 0, y: 10 }}
                    animate={{ opacity: 1, y: 0 }}
                    transition={{ duration: 0.2, delay: idx * 0.04 }}
                    whileHover={{ y: -3 }}
                    whileTap={{ scale: 0.985 }}
                    onClick={() => handleRootFolderClick(folder)}
                    className="group cursor-pointer rounded-3xl border border-slate-200/90 dark:border-slate-800/80 bg-white dark:bg-slate-900 p-4 shadow-xs hover:shadow-lg hover:border-blue-400/80 dark:hover:border-blue-600/80 transition-all space-y-2"
                  >
                    <div className="flex items-center justify-between gap-3">
                      {/* Realistic 3D Folder Icon */}
                      <div className="w-12 h-12 rounded-2xl bg-gradient-to-br from-blue-50 to-indigo-50 dark:from-slate-800 dark:to-slate-850 p-1.5 flex items-center justify-center shrink-0 border border-blue-100 dark:border-slate-700/60 shadow-2xs group-hover:scale-105 transition-transform">
                        <svg className="w-8 h-8" viewBox="0 0 64 64" fill="none" xmlns="http://www.w3.org/2000/svg">
                          <path d="M10 18C10 14.6863 12.6863 12 16 12H26.5C28.2 12 29.8 12.7 30.9 13.9L34.1 17.5C35.2 18.7 36.8 19.4 38.5 19.4H48C51.3137 19.4 54 22.0863 54 25.4V46C54 49.3137 51.3137 52 48 52H16C12.6863 52 10 49.3137 10 46V18Z" fill="#1E40AF" />
                          <rect x="16" y="18" width="32" height="22" rx="3" fill="#FFFFFF" fillOpacity="0.9" />
                          <path d="M8 26C8 22.6863 10.6863 20 14 20H50C53.3137 20 56 22.6863 56 26V46C56 49.3137 53.3137 52 50 52H14C10.6863 52 8 49.3137 8 46V26Z" fill="#3B82F6" />
                          <path d="M12 24H52" stroke="white" strokeOpacity="0.4" strokeWidth="1.5" strokeLinecap="round" />
                        </svg>
                      </div>

                      <div className="w-8 h-8 rounded-xl bg-blue-50 dark:bg-blue-950/50 text-blue-600 dark:text-blue-400 group-hover:bg-blue-600 group-hover:text-white flex items-center justify-center transition-all group-hover:translate-x-0.5">
                        <ChevronRight className="w-4 h-4" />
                      </div>
                    </div>

                    <div>
                      <h3 className="text-base font-black text-slate-900 dark:text-white group-hover:text-blue-600 dark:group-hover:text-blue-400 transition-colors truncate">
                        {folder.name}
                      </h3>
                      {folder.description && (
                        <p className="text-xs text-slate-400 line-clamp-1 mt-0.5">{folder.description}</p>
                      )}
                    </div>
                  </m.div>
                ))}
              </div>
            )}
          </m.div>
        ) : (
          /* ===== FOLDER CONTENTS VIEW: Subfolders + Files ===== */
          <m.div
            key="contents-view"
            initial={{ opacity: 0, y: 12 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0, y: -12 }}
            transition={{ duration: 0.25 }}
            className="space-y-4"
          >
            {loadingContents ? (
              <div className="flex flex-col items-center justify-center py-16 space-y-3">
                <m.div
                  animate={{ rotate: 360 }}
                  transition={{ duration: 1, repeat: Infinity, ease: 'linear' }}
                  className="w-8 h-8 border-2 border-blue-600/20 border-t-blue-600 rounded-full"
                />
                <p className="text-xs text-slate-400 font-semibold animate-pulse">Loading folder items...</p>
              </div>
            ) : contentsError && subfolders.length === 0 && files.length === 0 ? (
              <div className="rounded-3xl border border-rose-200/70 dark:border-rose-900/50 p-8 text-center bg-white/60 dark:bg-slate-900/60 space-y-2">
                <AlertCircle className="w-6 h-6 text-rose-500 mx-auto" />
                <h3 className="text-sm font-bold text-slate-800 dark:text-white">Could not load this folder</h3>
                <p className="text-xs text-slate-400 max-w-xs mx-auto">{contentsError}</p>
                <button type="button" onClick={() => currentFolderId && fetchContents(currentFolderId)} className="text-xs font-bold text-blue-600 underline cursor-pointer">
                  Try again
                </button>
              </div>
            ) : filteredSubfolders.length === 0 && filteredFiles.length === 0 ? (
              <div className="rounded-3xl border border-dashed border-slate-200 dark:border-slate-800 p-8 text-center bg-white/60 dark:bg-slate-900/60 space-y-2">
                <div className="w-14 h-14 rounded-2xl bg-amber-50 dark:bg-amber-500/15 border border-amber-200 dark:border-amber-500/30 text-amber-600 flex items-center justify-center mx-auto">
                  <Folder className="w-7 h-7" />
                </div>
                <h3 className="text-sm font-bold text-slate-800 dark:text-white">{isSubfolder ? 'Subfolder is Empty' : 'Folder is Empty'}</h3>
                <p className="text-xs text-slate-400 max-w-xs mx-auto">
                  {searchQuery ? `No documents or subfolders match "${searchQuery}".` : `No question papers or subfolders found inside "${currentFolderName}".`}
                </p>
                <button
                  type="button"
                  onClick={() => (isSubfolder ? handleBack() : handleBackToRoot())}
                  className="mt-1 inline-flex items-center gap-1.5 rounded-xl bg-blue-600 px-3.5 py-2 text-xs font-extrabold text-white hover:bg-blue-700 cursor-pointer"
                >
                  <CornerLeftUp className="w-3.5 h-3.5" /> {isSubfolder && parentCrumb ? `Up to "${parentCrumb.name}"` : 'Back to All Collections'}
                </button>
              </div>
            ) : (
              <>
                {/* Subfolders Grid */}
                {filteredSubfolders.length > 0 && (
                  <div className="space-y-2">
                    <p className="text-[11px] font-bold uppercase tracking-wider text-slate-400 px-1">
                      Subfolders ({filteredSubfolders.length})
                    </p>
                    <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
                      {filteredSubfolders.map((sf, idx) => (
                        <m.div
                          key={sf.id}
                          initial={{ opacity: 0, y: 8 }}
                          animate={{ opacity: 1, y: 0 }}
                          transition={{ duration: 0.2, delay: idx * 0.03 }}
                          whileHover={{ y: -2 }}
                          whileTap={{ scale: 0.985 }}
                          onClick={() => handleSubfolderClick(sf)}
                          className="group cursor-pointer rounded-2xl border border-slate-200/80 dark:border-slate-800/80 bg-white dark:bg-slate-900 p-3.5 shadow-xs hover:border-blue-400 dark:hover:border-blue-600 flex items-center justify-between gap-3 transition-all"
                        >
                          <div className="flex items-center gap-3 min-w-0">
                            <div className="w-9 h-9 rounded-xl bg-amber-50 dark:bg-amber-950/40 border border-amber-200/60 dark:border-amber-900/30 flex items-center justify-center text-amber-600 dark:text-amber-400 shrink-0">
                              <Folder className="w-4 h-4" />
                            </div>
                            <span className="font-bold text-xs sm:text-sm text-slate-800 dark:text-slate-200 group-hover:text-blue-600 dark:group-hover:text-blue-400 transition-colors truncate">
                              {sf.name}
                            </span>
                          </div>
                          <ChevronRight className="w-4 h-4 text-slate-300 group-hover:text-blue-600 transition-colors shrink-0" />
                        </m.div>
                      ))}
                    </div>
                  </div>
                )}

                {/* Files List */}
                {filteredFiles.length > 0 && (
                  <div className="space-y-2.5">
                    <div className="flex items-center justify-between gap-2 px-1">
                      <p className="text-[11px] font-bold uppercase tracking-wider text-slate-400">
                        Documents &amp; Papers ({filteredFiles.length})
                      </p>

                      <div className="flex items-center gap-1.5 flex-wrap justify-end">
                        {isDownloading && (
                          <button
                            type="button"
                            onClick={cancelDownload}
                            className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-xl bg-red-50 hover:bg-red-100 dark:bg-red-950/60 dark:hover:bg-red-900/60 text-red-600 dark:text-red-400 border border-red-200/80 dark:border-red-900/60 text-xs font-bold transition-all cursor-pointer shrink-0 active:scale-95"
                            title="Cancel active download"
                          >
                            <X className="w-3.5 h-3.5" />
                            <span>Cancel</span>
                          </button>
                        )}

                        <button
                          type="button"
                          onClick={handleDownloadZip}
                          disabled={isDownloading}
                          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl bg-indigo-50 hover:bg-indigo-100 dark:bg-indigo-950/60 dark:hover:bg-indigo-900/60 text-indigo-600 dark:text-indigo-400 border border-indigo-200/80 dark:border-indigo-800/80 active:scale-95 disabled:opacity-75 text-xs font-bold shadow-2xs transition-all cursor-pointer shrink-0"
                          title="Download all files bundled together as a single ZIP"
                        >
                          <Archive className="w-3.5 h-3.5" />
                          <span>ZIP</span>
                        </button>

                        <button
                          type="button"
                          onClick={handleDownloadAll}
                          disabled={isDownloading}
                          className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl bg-blue-600 hover:bg-blue-700 active:scale-95 disabled:opacity-75 text-white text-xs font-bold shadow-xs transition-all cursor-pointer shrink-0"
                          title="Download all files individually directly to device storage"
                        >
                          {isDownloading && downloadProgress ? (
                            <>
                              <Loader2 className="w-3.5 h-3.5 animate-spin" />
                              <span>Saving {downloadProgress.current}/{downloadProgress.total}...</span>
                            </>
                          ) : (
                            <>
                              <Download className="w-3.5 h-3.5" />
                              <span>Download All Files</span>
                            </>
                          )}
                        </button>
                      </div>
                    </div>

                    {isDownloading && downloadProgress && activeFolderId === currentFolderId && (
                      <div className="rounded-2xl border border-blue-400 dark:border-blue-500 bg-white dark:bg-slate-900 p-3.5 space-y-2 shadow-xs">
                        <div className="flex items-center gap-2 text-xs font-extrabold text-slate-900 dark:text-white">
                          <Download className="w-3.5 h-3.5 text-blue-600" />
                          <span className="flex-1">Saving {downloadProgress.current} of {downloadProgress.total} documents...</span>
                          <span className="text-blue-600 dark:text-blue-400">{Math.round((downloadProgress.current / Math.max(1, downloadProgress.total)) * 100)}%</span>
                        </div>
                        <div className="h-1.5 rounded-full bg-slate-200 dark:bg-white/10 overflow-hidden">
                          <div className="h-full rounded-full bg-blue-600 transition-all" style={{ width: `${Math.min(100, (downloadProgress.current / Math.max(1, downloadProgress.total)) * 100)}%` }} />
                        </div>
                      </div>
                    )}

                    <div className="space-y-2">
                      {filteredFiles.slice(0, visibleFiles).map((file, idx) => {
                        const info = getFileInfo(file.mimeType)
                        const cleanFileName = file.name?.trim() ? (
                          /\.[a-zA-Z0-9]+$/.test(file.name.trim()) ? file.name.trim() : `${file.name.trim()}.pdf`
                        ) : `document-${file.id}.pdf`
                        const directDownloadUrl = `/api/student/question-papers/download/${encodeURIComponent(cleanFileName)}?fileId=${file.id}`

                        return (
                          <m.div
                            key={file.id}
                            initial={{ opacity: 0, y: 8 }}
                            animate={{ opacity: 1, y: 0 }}
                            transition={{ duration: 0.2, delay: idx * 0.03 }}
                            className="rounded-2xl border border-slate-200/80 dark:border-slate-800/80 bg-white dark:bg-slate-900 p-3.5 shadow-xs hover:border-slate-300 dark:hover:border-slate-700 transition-all flex items-center justify-between gap-3"
                          >
                            <div className="flex items-center gap-3 min-w-0">
                              <div className={`w-9 h-9 rounded-xl ${info.bg} ${info.border} border flex items-center justify-center ${info.color} shrink-0`}>
                                <FileText className="w-4 h-4" />
                              </div>
                              <div className="min-w-0">
                                <p className="font-bold text-xs sm:text-sm text-slate-900 dark:text-white truncate">
                                  {file.name}
                                </p>
                                <p className="text-[10px] text-slate-400 font-semibold uppercase tracking-wider">
                                  {info.label}
                                </p>
                              </div>
                            </div>

                            <div className="flex items-center gap-1.5 shrink-0">
                              {file.webViewLink && (
                                <a
                                  href={file.webViewLink}
                                  target="_blank"
                                  rel="noopener noreferrer"
                                  className="px-2.5 py-1.5 rounded-xl bg-slate-100 dark:bg-slate-800 hover:bg-slate-200 dark:hover:bg-slate-700 text-slate-700 dark:text-slate-200 text-xs font-bold flex items-center gap-1 transition-colors"
                                >
                                  <ExternalLink className="w-3.5 h-3.5" />
                                  <span className="hidden sm:inline">View</span>
                                </a>
                              )}

                              <a
                                href={directDownloadUrl}
                                download={file.name || `document-${file.id}.pdf`}
                                className="px-3 py-1.5 rounded-xl bg-blue-600 hover:bg-blue-700 text-white text-xs font-bold flex items-center gap-1 shadow-xs transition-colors cursor-pointer"
                              >
                                <Download className="w-3.5 h-3.5" />
                                <span>Download</span>
                              </a>
                            </div>
                          </m.div>
                        )
                      })}
                      {filteredFiles.length > visibleFiles && (
                        <button
                          type="button"
                          onClick={() => setVisibleFiles((v) => v + FILE_PAGE)}
                          className="w-full rounded-2xl border border-slate-200/80 dark:border-slate-800 bg-white dark:bg-slate-900 py-2.5 text-xs font-bold text-slate-700 dark:text-slate-200 hover:border-blue-400 cursor-pointer"
                        >
                          Show more ({Math.min(FILE_PAGE, filteredFiles.length - visibleFiles)} of {filteredFiles.length - visibleFiles} remaining)
                        </button>
                      )}
                    </div>
                  </div>
                )}
              </>
            )}
          </m.div>
        )}
      </AnimatePresence>
    </div>
  )
}
