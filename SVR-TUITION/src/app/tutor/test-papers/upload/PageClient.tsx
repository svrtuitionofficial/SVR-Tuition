'use client'

import { useState, useEffect } from 'react'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { createClient } from '@/lib/supabase/client'
import { toast } from 'sonner'
import { Upload, FileText, Send, UserPlus, FileUp, CheckCircle2 } from 'lucide-react'
import { Profile } from '@/types/database'
import { uploadFile } from '@/lib/upload-file'
import { getTodayIST } from '@/lib/date-utils'
import { useRouter } from 'next/navigation'

export default function TutorUploadTestPage() {
  const supabase = createClient()
  const router = useRouter()
  const [students, setStudents] = useState<Profile[]>([])
  const [loading, setLoading] = useState(true)
  const [uploading, setUploading] = useState(false)
  const [selectedStudent, setSelectedStudent] = useState<string>('')
  const [title, setTitle] = useState('')
  const [description, setDescription] = useState('')
  const [testDate, setTestDate] = useState(getTodayIST())
  const [testType, setTestType] = useState<'hometest' | 'tuition'>('hometest')
  const [file, setFile] = useState<File | null>(null)
  const [step, setStep] = useState(1)
  const [searchQuery, setSearchQuery] = useState('')

  useEffect(() => {
    fetchStudents()
  }, [])

  async function fetchStudents() {
    const { data: studentList, error } = await supabase
      .from('profiles')
      .select('*')
      .eq('role', 'student')
      .order('full_name')

    if (error) {
      console.error('Error fetching students:', error)
      toast.error('Failed to load students')
    } else {
      setStudents(studentList as Profile[] || [])
    }
    setLoading(false)
  }

  async function handleSend() {
    if (!selectedStudent || !title) {
      toast.error('Please complete all steps')
      return
    }

    setUploading(true)
    try {
      const { data: { user } } = await supabase.auth.getUser()
      if (!user) throw new Error('Not authenticated')

      // 1. Upload file if present
      let fileUrl = null
      if (file) {
        const { url } = await uploadFile(file, 'test_paper', 'individual')
        fileUrl = url
      }

      // 2. Create test paper record
      const { data: paper, error: paperError } = await supabase
        .from('test_papers')
        .insert({
          student_id: selectedStudent,
          title,
          description: description || null,
          file_url: fileUrl,
          test_type: testType,
          test_date: testDate,
          uploaded_by: user.id,
        })
        .select()
        .single()

      if (paperError) throw paperError

      // 3. Create notification for student
      const { error: notifError } = await supabase
        .from('notifications')
        .insert({
          user_id: selectedStudent,
          title: 'New Test Assigned',
          message: `Tutor has assigned a new test: ${title}`,
          type: 'test_paper',
          link: `/student/test-papers`
        })

      if (notifError) {
        console.error('Notification error detail:', JSON.stringify(notifError, null, 2))
        // We don't throw here to avoid failing the whole upload
      }

      toast.success('Test assigned and notification sent!')
      router.push('/tutor/test-papers')
    } catch (error) {
      const message = error instanceof Error ? error.message : 'Failed to send test paper'
      if (process.env.NODE_ENV === 'development') {
        console.warn('Send test paper failed:', message)
      }
      toast.error(message)
    } finally {
      setUploading(false)
    }
  }

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-[400px]">
        <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-cyan-600"></div>
      </div>
    )
  }

  return (
    <div className="max-w-4xl mx-auto space-y-8 py-6 px-4">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-cyan-50 via-white to-sky-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-cyan-500/10 blur-3xl" />
        <div className="absolute -left-8 -bottom-8 h-32 w-32 rounded-full bg-sky-500/10 blur-3xl" />
        <div className="relative text-center space-y-2">
          <h1 className="text-3xl lg:text-4xl font-semibold tracking-tight text-slate-900 dark:text-slate-100">Assign New Test</h1>
          <p className="text-slate-600 dark:text-slate-300">Follow the guided steps to send a question paper to a student.</p>
        </div>
      </section>

      {/* Progress Steps */}
      <div className="flex items-center justify-center gap-4 text-sm font-medium">
        <div className={`flex items-center gap-2 ${step >= 1 ? 'text-cyan-700 dark:text-cyan-300' : 'text-gray-400'}`}>
          <span className={`w-8 h-8 rounded-full flex items-center justify-center border-2 ${step >= 1 ? 'border-cyan-600 bg-cyan-50 dark:border-cyan-400 dark:bg-cyan-950/30' : 'border-gray-300'}`}>1</span>
          Select Student
        </div>
        <div className="w-12 h-px bg-gray-300" />
        <div className={`flex items-center gap-2 ${step >= 2 ? 'text-cyan-700 dark:text-cyan-300' : 'text-gray-400'}`}>
          <span className={`w-8 h-8 rounded-full flex items-center justify-center border-2 ${step >= 2 ? 'border-cyan-600 bg-cyan-50 dark:border-cyan-400 dark:bg-cyan-950/30' : 'border-gray-300'}`}>2</span>
          Upload File
        </div>
        <div className="w-12 h-px bg-gray-300" />
        <div className={`flex items-center gap-2 ${step >= 3 ? 'text-cyan-700 dark:text-cyan-300' : 'text-gray-400'}`}>
          <span className={`w-8 h-8 rounded-full flex items-center justify-center border-2 ${step >= 3 ? 'border-cyan-600 bg-cyan-50 dark:border-cyan-400 dark:bg-cyan-950/30' : 'border-gray-300'}`}>3</span>
          Review & Send
        </div>
      </div>

      <div className="grid grid-cols-1 gap-8 max-w-2xl mx-auto">
        {/* Step 1: Select Student */}
        {step === 1 && (
          <Card className="border-2 border-dashed border-gray-200 dark:border-gray-800">
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <UserPlus className="h-5 w-5 text-cyan-600" />
                Step 1: Choose Your Student
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-6">
              <div className="space-y-4">
                <div className="relative">
                  <Input 
                    placeholder="Search by name or email..." 
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                    className="pl-10"
                  />
                  <div className="absolute left-3 top-1/2 -translate-y-1/2">
                    <UserPlus className="h-4 w-4 text-gray-400" />
                  </div>
                </div>

                <div className="grid grid-cols-1 gap-2 max-h-[400px] overflow-y-auto pr-1">
                  {students
                    .filter(s => 
                      s.full_name?.toLowerCase().includes(searchQuery.toLowerCase()) || 
                      s.email?.toLowerCase().includes(searchQuery.toLowerCase())
                    )
                    .map(student => (
                      <button
                        key={student.id}
                        onClick={() => {
                          setSelectedStudent(student.id)
                          setStep(2)
                        }}
                        className={`flex items-center justify-between p-4 rounded-xl border-2 transition-all ${
                          selectedStudent === student.id 
                            ? 'border-cyan-600 bg-cyan-50 dark:bg-cyan-900/20' 
                            : 'border-transparent bg-gray-50 dark:bg-gray-800 hover:border-gray-200'
                        }`}
                      >
                        <div className="flex items-center gap-3 text-left">
                          <div className="p-2 bg-white dark:bg-gray-700 rounded-lg">
                            <UserPlus className="h-5 w-5 text-cyan-600" />
                          </div>
                          <div>
                            <p className="font-semibold text-gray-900 dark:text-white">{student.full_name}</p>
                            <p className="text-sm text-gray-500">{student.email}</p>
                          </div>
                        </div>
                        {selectedStudent === student.id && <CheckCircle2 className="h-6 w-6 text-cyan-600" />}
                      </button>
                    ))}
                  {students.filter(s => 
                    s.full_name?.toLowerCase().includes(searchQuery.toLowerCase()) || 
                    s.email?.toLowerCase().includes(searchQuery.toLowerCase())
                  ).length === 0 && (
                    <div className="text-center py-8 text-gray-500">
                      No students found matching &quot;{searchQuery}&quot;
                    </div>
                  )}
                </div>
              </div>
            </CardContent>
          </Card>
        )}

        {/* Step 2: Upload File */}
        {step === 2 && (
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <FileUp className="h-5 w-5 text-cyan-600" />
                Step 2: Upload Question Paper
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-6">
              <div className="space-y-4">
                <div className="space-y-2">
                  <Label>Select File (PDF, Word, or Image) - Optional</Label>
                  <label className="flex flex-col items-center justify-center w-full h-48 border-2 border-dashed border-gray-300 rounded-2xl cursor-pointer hover:bg-gray-50 dark:hover:bg-gray-800 transition-colors">
                    <div className="flex flex-col items-center justify-center pt-5 pb-6">
                      <Upload className="w-10 h-10 mb-4 text-gray-400" />
                      <p className="mb-2 text-sm text-gray-500">
                        <span className="font-semibold">Click to upload</span> or drag and drop
                      </p>
                      <p className="text-xs text-gray-400">PDF, DOC, DOCX, PNG, JPG (Max 5MB)</p>
                    </div>
                    <input 
                      type="file" 
                      className="hidden" 
                      accept=".pdf,.doc,.docx,image/*"
                      onChange={(e) => {
                        const files = e.target.files
                        if (files && files[0]) {
                          setFile(files[0])
                          if (!title) setTitle(files[0].name.split('.')[0])
                        }
                      }}
                    />
                  </label>
                  {file && (
                    <div className="flex items-center gap-2 p-3 bg-emerald-50 text-emerald-700 rounded-lg">
                      <FileText className="h-5 w-5" />
                      <span className="text-sm font-medium">{file.name}</span>
                    </div>
                  )}
                </div>

                <div className="space-y-2">
                  <Label htmlFor="title">Test Title *</Label>
                  <Input 
                    id="title"
                    placeholder="e.g. Mathematics Chapter 1 Test"
                    value={title}
                    onChange={(e) => setTitle(e.target.value)}
                  />
                </div>

                <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
                  <div className="space-y-2">
                    <Label htmlFor="date">Test Date</Label>
                    <Input 
                      id="date"
                      type="date"
                      value={testDate}
                      onChange={(e) => setTestDate(e.target.value)}
                    />
                  </div>
                  <div className="space-y-2">
                    <Label htmlFor="testType">Test Type</Label>
                    <select
                      id="testType"
                      title="Select test type"
                      value={testType}
                      onChange={(e) => setTestType(e.target.value as 'hometest' | 'tuition')}
                      className="w-full rounded-md border border-input bg-background px-3 py-2 text-sm"
                    >
                      <option value="hometest">Home Test (student submits answer)</option>
                      <option value="tuition">Tuition Test (in-class, no submit)</option>
                    </select>
                  </div>
                  <div className="flex items-end">
                    <Button 
                      className="w-full h-10" 
                      onClick={() => setStep(3)}
                      disabled={!title}
                    >
                      Next Step
                    </Button>
                  </div>
                </div>
                <Button variant="ghost" className="w-full" onClick={() => setStep(1)}>Back to Student Selection</Button>
              </div>
            </CardContent>
          </Card>
        )}

        {/* Step 3: Review & Send */}
        {step === 3 && (
          <Card className="overflow-hidden">
            <div className="h-2 bg-cyan-600" />
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <Send className="h-5 w-5 text-cyan-600" />
                Step 3: Review & Send
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-6">
              <div className="p-6 bg-gray-50 dark:bg-gray-800 rounded-2xl space-y-4">
                <div className="grid grid-cols-2 gap-4 text-sm">
                  <div>
                    <p className="text-gray-500 uppercase tracking-wider text-xs font-bold">Student</p>
                    <p className="font-semibold text-gray-900 dark:text-white">
                      {students.find(s => s.id === selectedStudent)?.full_name}
                    </p>
                  </div>
                  <div>
                    <p className="text-gray-500 uppercase tracking-wider text-xs font-bold">Test Title</p>
                    <p className="font-semibold text-gray-900 dark:text-white">{title}</p>
                  </div>
                  <div>
                    <p className="text-gray-500 uppercase tracking-wider text-xs font-bold">File</p>
                    <p className="font-semibold text-gray-900 dark:text-white flex items-center gap-1">
                      {file ? (
                        <>
                          <FileText className="h-4 w-4" />
                          {file.name}
                        </>
                      ) : (
                        <span className="text-gray-400 font-normal">No file attached</span>
                      )}
                    </p>
                  </div>
                  <div>
                    <p className="text-gray-500 uppercase tracking-wider text-xs font-bold">Date</p>
                    <p className="font-semibold text-gray-900 dark:text-white">{testDate}</p>
                  </div>
                  <div>
                    <p className="text-gray-500 uppercase tracking-wider text-xs font-bold">Type</p>
                    <p className="font-semibold text-gray-900 dark:text-white">
                      {testType === 'tuition' ? 'Tuition Test' : 'Home Test'}
                    </p>
                  </div>
                </div>
              </div>

              <div className="flex gap-4">
                <Button variant="outline" className="flex-1" onClick={() => setStep(2)}>Back</Button>
                <Button className="flex-[2]" onClick={handleSend} disabled={uploading}>
                  {uploading ? (
                    'Sending...'
                  ) : (
                    <>
                      <Send className="h-4 w-4 mr-2" />
                      Send Now
                    </>
                  )}
                </Button>
              </div>
              <p className="text-center text-xs text-gray-400">
                The student will receive an immediate notification about this test.
              </p>
            </CardContent>
          </Card>
        )}
      </div>
    </div>
  )
}
