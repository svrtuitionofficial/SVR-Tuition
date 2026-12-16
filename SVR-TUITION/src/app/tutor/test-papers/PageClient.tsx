'use client'

import { useEffect, useMemo, useRef, useState, useCallback } from 'react'
import { usePathname } from 'next/navigation'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogTrigger } from '@/components/ui/dialog'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'
import { toast } from 'sonner'
import {
  ArrowUpRight,
  Calendar,
  CheckCircle,
  CheckCircle2,
  Clock,
  Edit3,
  FileText,
  FileUp,
  Filter,
  Loader2,
  Search,
  Sparkles,
  Target,
  Trash2,
  Upload,
  UserPlus,
  Users,
  Users2,
  Bell,
  ClipboardCheck,
  X
} from 'lucide-react'
import { Batch, TestPaper, Profile, TestSubmission } from '@/types/database'
import Link from 'next/link'
import { uploadFile } from '@/lib/upload-file'
import { CardSkeleton } from '@/components/ui/skeleton'
import { cn } from '@/lib/utils'
import { formatFileSize } from '@/lib/file-validation'

interface TestPaperWithSubmissions extends TestPaper {
  profiles?: Profile | null
  submissionCount?: number
  gradedCount?: number
  pendingCount?: number
}

export default function TutorTestPapersPage() {
  const supabase = createClient()
  const pathname = usePathname()
  const basePath = pathname?.startsWith('/admin') ? '/admin' : '/tutor'
  const [batches, setBatches] = useState<Batch[]>([])
  const [testPapers, setTestPapers] = useState<TestPaperWithSubmissions[]>([])
  const [students, setStudents] = useState<Profile[]>([])
  const [loading, setLoading] = useState(true)
  const [uploading, setUploading] = useState(false)
  const [selectedBatch, setSelectedBatch] = useState<string>('')
  const [assignmentMode, setAssignmentMode] = useState<'batch' | 'individual'>('batch')
  const [selectedStudent, setSelectedStudent] = useState<string>('')
  const [viewMode, setViewMode] = useState<'all' | 'filtered'>('all')
  const [searchQuery, setSearchQuery] = useState('')
  const [isUploadOpen, setIsUploadOpen] = useState(false)
  
  // Quick grading state
  const [gradingPaperId, setGradingPaperId] = useState<string | null>(null)
  const [quickGradeStudentId, setQuickGradeStudentId] = useState<string>('')
  const [quickGradeValue, setQuickGradeValue] = useState('')
  const [quickGradeFeedback, setQuickGradeFeedback] = useState('')
  const [savingGrade, setSavingGrade] = useState(false)
  
  // Edit state
  const [editingPaper, setEditingPaper] = useState<TestPaperWithSubmissions | null>(null)
  const [isEditOpen, setIsEditOpen] = useState(false)
  
  // Form state
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const [testDate, setTestDate] = useState(getTodayIST())
  const [testType, setTestType] = useState<'hometest' | 'tuition'>('hometest')
  const [file, setFile] = useState<File | null>(null)
  const fileInputRef = useRef<HTMLInputElement>(null)

  useEffect(() => {
    fetchData()
  }, [])

  useEffect(() => {
    fetchTestPapers()
  }, [selectedBatch, selectedStudent, viewMode, assignmentMode])

  async function fetchData() {
    const { data: { user } } = await supabase.auth.getUser()
    if (!user) return

    // Fetch all students for individual assignment mode
    const { data: studentList } = await supabase
      .from('profiles')
      .select('*')
      .eq('role', 'student')
      .order('full_name')

    if (studentList) {
      setStudents(studentList as Profile[])
      if (studentList.length > 0 && !selectedStudent) {
        setSelectedStudent(studentList[0].id)
      }
    }

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single()

    if (profile?.role === 'admin') {
      const { data: batchesData } = await supabase
        .from('batches')
        .select('*')
        .eq('is_active', true)
        .order('name')
      setBatches(batchesData || [])
      if (batchesData && batchesData.length > 0 && !selectedBatch) {
        setSelectedBatch(batchesData[0].id)
      }
    } else {
      // Fetch tutor's assigned batch IDs for batch selection
      const { data: batchTutors } = await supabase
        .from('batch_tutors')
        .select('batch_id')
        .eq('tutor_id', user.id)

      if (batchTutors && batchTutors.length > 0) {
        const batchIds = batchTutors.map((bt: { batch_id: string }) => bt.batch_id)
        
        // Fetch batch details
        const { data: batchesData } = await supabase
          .from('batches')
          .select('*')
          .in('id', batchIds)
          .eq('is_active', true)

        setBatches(batchesData || [])
        
        if (batchesData && batchesData.length > 0) {
          if (!selectedBatch) setSelectedBatch(batchesData[0].id)
        }
      }
    }
    
    setLoading(false)
  }

  async function fetchTestPapers() {
    const { data: { user } } = await supabase.auth.getUser()
    if (!user) return

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single()

    let query = supabase
      .from('test_papers')
      .select('*, profiles:student_id(full_name, email)')
      .order('created_at', { ascending: false })

    if (profile?.role !== 'admin') {
      query = query.eq('uploaded_by', user.id)
    }

    if (viewMode === 'filtered') {
      if (assignmentMode === 'batch' && selectedBatch) {
        query = query.eq('batch_id', selectedBatch)
      } else if (assignmentMode === 'individual' && selectedStudent) {
        query = query.eq('student_id', selectedStudent)
      }
    }

    const { data } = await query
    
    if (data && data.length > 0) {
      const papers = data as TestPaperWithSubmissions[]

      // Fetch submission counts for all test papers
      const paperIds = papers.map((paper) => paper.id)
      const { data: submissions } = await supabase
        .from('test_submissions')
        .select('test_paper_id, grade')
        .in('test_paper_id', paperIds)
      
      // Count submissions and graded for each paper
      const submissionStats = new Map<string, { total: number; graded: number }>()
      for (const sub of (submissions || [])) {
        const paperId = sub.test_paper_id
        if (!submissionStats.has(paperId)) {
          submissionStats.set(paperId, { total: 0, graded: 0 })
        }
        const stats = submissionStats.get(paperId)!
        stats.total++
        if (sub.grade) stats.graded++
      }
      
      // Merge stats into papers
      const papersWithStats: TestPaperWithSubmissions[] = papers.map((paper) => ({
        ...paper,
        submissionCount: submissionStats.get(paper.id)?.total || 0,
        gradedCount: submissionStats.get(paper.id)?.graded || 0,
        pendingCount: (submissionStats.get(paper.id)?.total || 0) - (submissionStats.get(paper.id)?.graded || 0),
      }))
      
      setTestPapers(papersWithStats)
    } else {
      setTestPapers([])
    }
  }

  async function handleUpload(e: React.FormEvent) {
    e.preventDefault()
    
    const targetId = assignmentMode === 'batch' ? selectedBatch : selectedStudent
    if (!targetId || !title) {
      toast.error('Please fill all required fields')
      return
    }

    if (file) {
      const isPdf = file.name.toLowerCase().endsWith('.pdf')
      if (!isPdf) {
        toast.error('Only PDF files are allowed for test papers')
        return
      }

      const maxFileBytes = 20 * 1024 * 1024
      if (file.size > maxFileBytes) {
        toast.error('File size must be 20MB or smaller')
        return
      }
    }

    setUploading(true)

    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) throw new Error('Not authenticated')

      let fileUrl = null
      if (file) {
        // Upload file to Google Drive (if provided)
        const targetFolder = assignmentMode === 'batch'
          ? (batches.find((batch) => batch.id === selectedBatch)?.name ?? 'batch-tests')
          : 'individual-tests'
        const safeTargetFolder = targetFolder.replace(/[^a-zA-Z0-9 _-]/g, '')
        const { url } = await uploadFile(file, 'test_paper', safeTargetFolder)
        fileUrl = url
      }

      // Save record to database
      const { error: dbError } = await supabase
        .from('test_papers')
        .insert({
          batch_id: assignmentMode === 'batch' ? selectedBatch : null,
          student_id: assignmentMode === 'individual' ? selectedStudent : null,
          title,
          description: description || null,
          file_url: fileUrl,
          test_type: testType,
          test_date: testDate,
          uploaded_by: user.id,
        })

      if (dbError) throw dbError

      toast.success('Test paper uploaded successfully')
      
      // Reset form
      setTitle('')
      setDescription('')
      setFile(null)
      setTestDate(getTodayIST())
      setTestType('hometest')
      if (fileInputRef.current) {
        fileInputRef.current.value = ''
      }
      
      // Refresh list
      fetchTestPapers()
      setIsUploadOpen(false)
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Failed to upload test paper'
      if (process.env.NODE_ENV === 'development') {
        console.warn('Test paper upload failed:', message)
      }
      toast.error(message)
    }

    setUploading(false)
  }

  async function handleUpdate(e: React.FormEvent) {
    e.preventDefault()
    if (!editingPaper || !title) return

    setUploading(true)
    try {
      const { error: dbError } = await supabase
        .from('test_papers')
        .update({
          title,
          description: description || null,
          test_type: testType,
          test_date: testDate,
          batch_id: assignmentMode === 'batch' ? selectedBatch : null,
          student_id: assignmentMode === 'individual' ? selectedStudent : null,
        })
        .eq('id', editingPaper.id)

      if (dbError) throw dbError

      toast.success('Test paper updated successfully')
      setIsEditOpen(false)
      fetchTestPapers()
    } catch (error) {
      toast.error(error instanceof Error ? error.message : 'Failed to update test paper')
    } finally {
      setUploading(false)
    }
  }

  function openEditModal(paper: TestPaperWithSubmissions) {
    setEditingPaper(paper)
    setTitle(paper.title)
    setDescription(paper.description || '')
    setTestDate(paper.test_date)
    setTestType(paper.test_type as 'hometest' | 'tuition')
    setAssignmentMode(paper.student_id ? 'individual' : 'batch')
    setSelectedBatch(paper.batch_id || '')
    setSelectedStudent(paper.student_id || '')
    setIsEditOpen(true)
  }

  async function handleDelete(paper: TestPaper) {
    if (!confirm('Are you sure you want to delete this test paper? This will also remove any associated results entries.')) return

    try {
      // 1. Check for and clean up any linked exam results
      const { data: linkedExams } = await supabase
        .from('exams')
        .select('id')
        .or(`name.ilike.%[TP:${paper.id}]%,description.ilike.%[TP:${paper.id}]%`)
      
      if (linkedExams && linkedExams.length > 0) {
        for (const exam of linkedExams) {
          // Use the marks API to ensure full cleanup of marks and history
          await fetch(`/api/tutor/marks?examId=${exam.id}&deleteTestPaper=false`, {
            method: 'DELETE'
          }).catch(err => console.error('Failed to clean up exam result:', err))
        }
      }

      // 2. Try to remove from Supabase Storage only if it's not a Drive file
      const fileUrl = paper.file_url
      if (fileUrl && !fileUrl.includes('drive.google.com')) {
        try {
          const url = new URL(fileUrl)
          const pathParts = url.pathname.split('/test-papers/')
          if (pathParts[1]) {
            await supabase.storage.from('test-papers').remove([pathParts[1]])
          }
        } catch { /* ignore storage delete errors */ }
      }

      // 3. Delete from database
      const { error } = await supabase
        .from('test_papers')
        .delete()
        .eq('id', paper.id)

      if (error) throw error

      toast.success('Test paper deleted')
      fetchTestPapers()
    } catch (error) {
      console.error('Delete error:', error)
      toast.error('Failed to delete test paper')
    }
  }

  const today = useMemo(() => getTodayIST(), [])

  const batchNameById = useMemo(
    () => new Map(batches.map((batch) => [batch.id, batch.name])),
    [batches]
  )

  const selectedBatchName = useMemo(
    () => batchNameById.get(selectedBatch) || 'No batch selected',
    [batchNameById, selectedBatch]
  )

  const selectedStudentLabel = useMemo(() => {
    const student = students.find((item) => item.id === selectedStudent)
    return student?.full_name || student?.email || 'No student selected'
  }, [students, selectedStudent])

  const filteredBySearch = useMemo(() => {
    const q = searchQuery.trim().toLowerCase()

    return testPapers.filter((paper) => {
      const batchName = batchNameById.get(paper.batch_id || '') || ''
      const studentLabel = paper.profiles?.full_name || paper.profiles?.email || ''

      if (!q) return true

      return (
        paper.title.toLowerCase().includes(q) ||
        (paper.description || '').toLowerCase().includes(q) ||
        batchName.toLowerCase().includes(q) ||
        studentLabel.toLowerCase().includes(q)
      )
    })
  }, [testPapers, searchQuery, batchNameById])

  const stats = useMemo(
    () => ({
      total: testPapers.length,
      batchAssigned: testPapers.filter((paper) => !paper.student_id).length,
      individualAssigned: testPapers.filter((paper) => Boolean(paper.student_id)).length,
      upcoming: testPapers.filter((paper) => paper.test_date >= today).length,
      totalSubmissions: testPapers.reduce((acc, p) => acc + (p.submissionCount || 0), 0),
      pendingGrading: testPapers.reduce((acc, p) => acc + (p.pendingCount || 0), 0),
    }),
    [testPapers, today]
  )

  const activeFilterLabel =
    viewMode === 'all'
      ? 'Showing all uploaded papers'
      : assignmentMode === 'batch'
        ? `Filtered by batch: ${selectedBatchName}`
        : `Filtered by student: ${selectedStudentLabel}`

  const uploadDisabled =
    uploading ||
    !title.trim() ||
    (assignmentMode === 'batch' ? !selectedBatch : !selectedStudent)

  const statCards = [
    {
      title: 'Total Papers',
      value: stats.total,
      note: 'Uploaded by you',
      icon: FileText,
      gradient: 'from-slate-600 to-slate-800',
    },
    {
      title: 'Submissions',
      value: stats.totalSubmissions,
      note: `${stats.pendingGrading} pending review`,
      icon: ClipboardCheck,
      gradient: 'from-blue-500 to-indigo-600',
      highlight: stats.pendingGrading > 0,
    },
    {
      title: 'Batch Assigned',
      value: stats.batchAssigned,
      note: 'Class-wide tests',
      icon: Users2,
      gradient: 'from-emerald-500 to-teal-600',
    },
    {
      title: 'Upcoming',
      value: stats.upcoming,
      note: 'Future test dates',
      icon: Clock,
      gradient: 'from-amber-500 to-orange-600',
    },
  ]

  if (loading) {
    return (
      <div className="space-y-5 lg:space-y-6">
        <div className="rounded-3xl border border-slate-200/70 bg-white/70 p-6 shadow-sm dark:border-slate-800 dark:bg-slate-900/60">
          <div className="h-8 w-64 animate-pulse rounded-xl bg-slate-200/70 dark:bg-slate-700/60" />
          <div className="mt-3 h-4 w-80 animate-pulse rounded bg-slate-200/70 dark:bg-slate-700/60" />
        </div>
        <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
          {Array.from({ length: 4 }).map((_, index) => (
            <CardSkeleton key={index} />
          ))}
        </div>
        <CardSkeleton />
      </div>
    )
  }

  return (
    <div className="space-y-6">
      {/* Header & Actions */}
      <div className="flex flex-col sm:flex-row sm:items-center justify-between gap-6 pb-2">
        <div className="space-y-1">
          <h1 className="text-3xl font-extrabold tracking-tight bg-gradient-to-br from-slate-900 to-slate-600 bg-clip-text text-transparent dark:from-white dark:to-slate-400">
            Test Papers
          </h1>
          <p className="text-sm text-muted-foreground font-medium">Manage and monitor your student assessments</p>
        </div>
        <Dialog open={isUploadOpen} onOpenChange={setIsUploadOpen}>
          <DialogTrigger asChild>
            <Button className="w-full sm:w-auto">
              <Upload className="mr-2 h-4 w-4" />
              Upload New
            </Button>
          </DialogTrigger>
          <DialogContent className="sm:max-w-[500px]">
            <DialogHeader>
              <DialogTitle>Upload Test Paper</DialogTitle>
            </DialogHeader>
            <form onSubmit={handleUpload} className="space-y-4 pt-4">
              <div className="grid grid-cols-2 gap-2 mb-4">
                <Button
                  type="button"
                  variant={assignmentMode === 'batch' ? 'default' : 'outline'}
                  onClick={() => setAssignmentMode('batch')}
                >
                  <Users2 className="mr-2 h-4 w-4" /> Batch
                </Button>
                <Button
                  type="button"
                  variant={assignmentMode === 'individual' ? 'default' : 'outline'}
                  onClick={() => setAssignmentMode('individual')}
                >
                  <UserPlus className="mr-2 h-4 w-4" /> Student
                </Button>
              </div>

              {assignmentMode === 'batch' ? (
                <div className="space-y-1.5">
                  <Label htmlFor="batch">Target Batch</Label>
                  <select
                    id="batch"
                    value={selectedBatch}
                    onChange={(e) => setSelectedBatch(e.target.value)}
                    className="flex h-10 w-full rounded-md border border-input bg-background px-3 py-2 text-sm ring-offset-background"
                  >
                    {batches.length === 0 ? (
                      <option value="">No batches found</option>
                    ) : (
                      batches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)
                    )}
                  </select>
                </div>
              ) : (
                <div className="space-y-1.5">
                  <Label htmlFor="student">Target Student</Label>
                  <select
                    id="student"
                    value={selectedStudent}
                    onChange={(e) => setSelectedStudent(e.target.value)}
                    className="flex h-10 w-full rounded-md border border-input bg-background px-3 py-2 text-sm ring-offset-background"
                  >
                    {students.length === 0 ? (
                      <option value="">No students found</option>
                    ) : (
                      students.map((s) => <option key={s.id} value={s.id}>{s.full_name || s.email}</option>)
                    )}
                  </select>
                </div>
              )}

              <div className="space-y-1.5">
                <Label htmlFor="title">Title</Label>
                <Input
                  id="title"
                  value={title}
                  onChange={(e) => setTitle(e.target.value)}
                  required
                />
              </div>

              <div className="space-y-1.5">
                <Label htmlFor="description">Description</Label>
                <textarea
                  id="description"
                  value={description}
                  onChange={(e) => setDescription(e.target.value)}
                  className="flex w-full rounded-md border border-input bg-background px-3 py-2 text-sm min-h-[80px]"
                />
              </div>

              <div className="grid grid-cols-2 gap-4">
                <div className="space-y-1.5">
                  <Label htmlFor="testDate">Date</Label>
                  <Input
                    id="testDate"
                    type="date"
                    value={testDate}
                    onChange={(e) => setTestDate(e.target.value)}
                    required
                  />
                </div>
                <div className="space-y-1.5">
                  <Label htmlFor="testType">Type</Label>
                  <select
                    id="testType"
                    value={testType}
                    onChange={(e) => setTestType(e.target.value as 'hometest' | 'tuition')}
                    className="flex h-10 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                  >
                    <option value="hometest">Home Test</option>
                    <option value="tuition">Tuition Test</option>
                  </select>
                </div>
              </div>

              <div className="space-y-1.5 pt-2">
                <Label>PDF File</Label>
                <input
                  ref={fileInputRef}
                  type="file"
                  accept=".pdf"
                  onChange={(e) => {
                    const selected = e.target.files?.[0] || null
                    setFile(selected)
                    if (selected && !title.trim()) {
                      setTitle(selected.name.replace(/\.pdf$/i, ''))
                    }
                  }}
                  className="hidden"
                />
                <div className="flex items-center gap-3">
                  <Button type="button" variant="outline" onClick={() => fileInputRef.current?.click()}>
                    <FileUp className="mr-2 h-4 w-4" /> Choose File
                  </Button>
                  {file && (
                    <span className="text-sm text-muted-foreground truncate flex-1">
                      {file.name}
                    </span>
                  )}
                  {file && (
                    <Button type="button" variant="ghost" size="icon" onClick={() => { setFile(null); if(fileInputRef.current) fileInputRef.current.value = ''; }}>
                      <X className="h-4 w-4 text-red-500" />
                    </Button>
                  )}
                </div>
              </div>

              <div className="pt-4">
                <Button type="submit" className="w-full" disabled={uploadDisabled}>
                  {uploading ? (
                    <><Loader2 className="mr-2 h-4 w-4 animate-spin" /> Uploading</>
                  ) : 'Upload'}
                </Button>
              </div>
            </form>
          </DialogContent>
        </Dialog>
      </div>

      {/* Stats Bar */}
      <Card className="overflow-hidden border-none bg-gradient-to-r from-slate-900 via-slate-800 to-slate-900 shadow-xl shadow-slate-200/50 dark:shadow-none">
        <CardContent className="p-0">
          <div className="flex flex-col sm:flex-row divide-y sm:divide-y-0 sm:divide-x divide-slate-700/50">
            {/* Total Papers */}
            <div className="flex-1 p-6 transition-colors hover:bg-slate-800/50 group">
              <div className="flex items-center justify-between mb-2">
                <p className="text-sm font-medium text-slate-400 group-hover:text-slate-300 transition-colors uppercase tracking-wider">Total Papers</p>
                <div className="p-2 rounded-lg bg-slate-800 border border-slate-700 group-hover:border-slate-600 transition-all">
                  <FileText className="h-4 w-4 text-blue-400" />
                </div>
              </div>
              <div className="flex items-baseline gap-2">
                <span className="text-3xl font-bold text-white tracking-tight">{stats.total}</span>
                <span className="text-xs text-slate-500 font-medium">Files</span>
              </div>
            </div>

            {/* Pending Grading */}
            <div className="flex-1 p-6 transition-colors hover:bg-slate-800/50 group">
              <div className="flex items-center justify-between mb-2">
                <p className="text-sm font-medium text-slate-400 group-hover:text-slate-300 transition-colors uppercase tracking-wider">Pending Grading</p>
                <div className={cn(
                  "p-2 rounded-lg bg-slate-800 border transition-all",
                  stats.pendingGrading > 0 ? "border-amber-500/50 bg-amber-500/10" : "border-slate-700 group-hover:border-slate-600"
                )}>
                  <ClipboardCheck className={cn("h-4 w-4", stats.pendingGrading > 0 ? "text-amber-400" : "text-emerald-400")} />
                </div>
              </div>
              <div className="flex items-baseline gap-2">
                <span className={cn(
                  "text-3xl font-bold tracking-tight",
                  stats.pendingGrading > 0 ? "text-amber-400" : "text-white"
                )}>
                  {stats.pendingGrading}
                </span>
                <span className="text-xs text-slate-500 font-medium">To Review</span>
              </div>
            </div>

            {/* Upcoming */}
            <div className="flex-1 p-6 transition-colors hover:bg-slate-800/50 group">
              <div className="flex items-center justify-between mb-2">
                <p className="text-sm font-medium text-slate-400 group-hover:text-slate-300 transition-colors uppercase tracking-wider">Upcoming Tests</p>
                <div className="p-2 rounded-lg bg-slate-800 border border-slate-700 group-hover:border-slate-600 transition-all">
                  <Clock className="h-4 w-4 text-purple-400" />
                </div>
              </div>
              <div className="flex items-baseline gap-2">
                <span className="text-3xl font-bold text-white tracking-tight">{stats.upcoming}</span>
                <span className="text-xs text-slate-500 font-medium">Scheduled</span>
              </div>
            </div>
          </div>
        </CardContent>
      </Card>

      {/* History */}
      <Card>
        <CardHeader className="pb-3 border-b flex flex-col sm:flex-row sm:items-center justify-between gap-4">
          <div className="flex items-center gap-2">
            <Button 
              variant={viewMode === 'all' ? 'default' : 'outline'} 
              size="sm" 
              onClick={() => setViewMode('all')}
            >
              All
            </Button>
            <Button 
              variant={viewMode === 'filtered' ? 'default' : 'outline'} 
              size="sm" 
              onClick={() => setViewMode('filtered')}
            >
              Filtered
            </Button>
          </div>
          <div className="relative w-full sm:w-64">
            <Search className="absolute left-2.5 top-2.5 h-4 w-4 text-muted-foreground" />
            <Input
              value={searchQuery}
              onChange={(e) => setSearchQuery(e.target.value)}
              className="pl-9"
              placeholder="Search..."
            />
          </div>
        </CardHeader>
        <CardContent className="p-0">
          {filteredBySearch.length === 0 ? (
            <div className="p-8 text-center text-muted-foreground">
              No test papers found.
            </div>
          ) : (
            <div className="divide-y">
              {filteredBySearch.map((paper) => {
                const isUpcoming = paper.test_date >= today
                const targetLabel = paper.student_id
                  ? `Student: ${paper.profiles?.full_name || paper.profiles?.email || 'Unknown'}`
                  : `Batch: ${batchNameById.get(paper.batch_id || '') || 'Unknown'}`
                const hasPending = (paper.pendingCount || 0) > 0

                return (
                  <div key={paper.id} className="p-4 sm:p-6 flex flex-col lg:flex-row lg:items-center justify-between gap-4 hover:bg-muted/50 transition-colors">
                    <div className="min-w-0 flex-1">
                      <div className="flex items-center gap-2 mb-1">
                        <h3 className="font-semibold truncate">{paper.title}</h3>
                        {hasPending && (
                          <span className="bg-blue-100 text-blue-700 dark:bg-blue-900/50 dark:text-blue-300 text-xs px-2 py-0.5 rounded-full font-medium">
                            {paper.pendingCount} pending
                          </span>
                        )}
                        {isUpcoming && (
                          <span className="bg-amber-100 text-amber-700 dark:bg-amber-900/50 dark:text-amber-300 text-xs px-2 py-0.5 rounded-full font-medium">
                            Upcoming
                          </span>
                        )}
                      </div>
                      
                      {paper.description && (
                        <p className="text-sm text-muted-foreground line-clamp-1 mb-2">
                          {paper.description}
                        </p>
                      )}
                      
                      <div className="flex flex-wrap items-center gap-x-4 gap-y-2 text-sm text-muted-foreground">
                        <span className="flex items-center gap-1.5">
                          <Calendar className="h-3.5 w-3.5" />
                          {new Date(paper.test_date).toLocaleDateString()}
                        </span>
                        <span className="flex items-center gap-1.5">
                          <Target className="h-3.5 w-3.5" />
                          {targetLabel}
                        </span>
                        <span className="flex items-center gap-1.5">
                          <FileText className="h-3.5 w-3.5" />
                          {paper.test_type === 'tuition' ? 'Tuition Test' : 'Home Test'}
                        </span>
                      </div>
                    </div>
                    
                    <div className="flex items-center gap-2">
                      <Button asChild variant={hasPending ? 'default' : 'outline'} size="sm">
                        <Link href={`${basePath}/test-papers/${paper.id}/submissions`}>
                          <Users className="mr-2 h-4 w-4" />
                          {hasPending ? `Grade (${paper.pendingCount})` : 'Submissions'}
                        </Link>
                      </Button>
                      <Button asChild variant="outline" size="sm">
                        <a href={`/api/test-papers/${paper.id}/view`} target="_blank" rel="noopener noreferrer">
                          View
                        </a>
                      </Button>
                      <Button variant="ghost" size="icon" className="text-slate-500 hover:bg-slate-100" onClick={() => openEditModal(paper)}>
                        <Edit3 className="h-4 w-4" />
                      </Button>
                      <Button variant="ghost" size="icon" className="text-destructive hover:bg-destructive/10" onClick={() => handleDelete(paper)}>
                        <Trash2 className="h-4 w-4" />
                      </Button>
                    </div>
                  </div>
                )
              })}
            </div>
          )}
        </CardContent>
      </Card>

      {/* Edit Dialog */}
      <Dialog open={isEditOpen} onOpenChange={setIsEditOpen}>
        <DialogContent className="sm:max-w-[500px]">
          <DialogHeader>
            <DialogTitle>Edit Test Paper</DialogTitle>
          </DialogHeader>
          <form onSubmit={handleUpdate} className="space-y-4 pt-4">
            <div className="grid grid-cols-2 gap-2 mb-4">
              <Button
                type="button"
                variant={assignmentMode === 'batch' ? 'default' : 'outline'}
                onClick={() => setAssignmentMode('batch')}
              >
                <Users2 className="mr-2 h-4 w-4" /> Batch
              </Button>
              <Button
                type="button"
                variant={assignmentMode === 'individual' ? 'default' : 'outline'}
                onClick={() => setAssignmentMode('individual')}
              >
                <UserPlus className="mr-2 h-4 w-4" /> Student
              </Button>
            </div>

            {assignmentMode === 'batch' ? (
              <div className="space-y-1.5">
                <Label htmlFor="edit-batch">Target Batch</Label>
                <select
                  id="edit-batch"
                  value={selectedBatch}
                  onChange={(e) => setSelectedBatch(e.target.value)}
                  className="flex h-10 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                >
                  {batches.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
                </select>
              </div>
            ) : (
              <div className="space-y-1.5">
                <Label htmlFor="edit-student">Target Student</Label>
                <select
                  id="edit-student"
                  value={selectedStudent}
                  onChange={(e) => setSelectedStudent(e.target.value)}
                  className="flex h-10 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                >
                  {students.map((s) => <option key={s.id} value={s.id}>{s.full_name || s.email}</option>)}
                </select>
              </div>
            )}

            <div className="space-y-1.5">
              <Label htmlFor="edit-title">Title</Label>
              <Input
                id="edit-title"
                value={title}
                onChange={(e) => setTitle(e.target.value)}
                required
              />
            </div>

            <div className="space-y-1.5">
              <Label htmlFor="edit-description">Description</Label>
              <textarea
                id="edit-description"
                value={description}
                onChange={(e) => setDescription(e.target.value)}
                className="flex w-full rounded-md border border-input bg-background px-3 py-2 text-sm min-h-[80px]"
              />
            </div>

            <div className="grid grid-cols-2 gap-4">
              <div className="space-y-1.5">
                <Label htmlFor="edit-testDate">Date</Label>
                <Input
                  id="edit-testDate"
                  type="date"
                  value={testDate}
                  onChange={(e) => setTestDate(e.target.value)}
                  required
                />
              </div>
              <div className="space-y-1.5">
                <Label htmlFor="edit-testType">Type</Label>
                <select
                  id="edit-testType"
                  value={testType}
                  onChange={(e) => setTestType(e.target.value as 'hometest' | 'tuition')}
                  className="flex h-10 w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                >
                  <option value="hometest">Home Test</option>
                  <option value="tuition">Tuition Test</option>
                </select>
              </div>
            </div>

            <div className="pt-4">
              <Button type="submit" className="w-full" disabled={uploading || !title.trim()}>
                {uploading ? (
                  <><Loader2 className="mr-2 h-4 w-4 animate-spin" /> Saving</>
                ) : 'Save Changes'}
              </Button>
            </div>
          </form>
        </DialogContent>
      </Dialog>
    </div>
  )
}
