'use client'

import { useState, useEffect, useCallback, useMemo } from 'react'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { createClient } from '@/lib/supabase/client'
import { Folder, Search, Plus, Trash2, Users, User, ExternalLink, RefreshCw, X } from 'lucide-react'
import { toast } from 'sonner'
import { useDataCache } from '@/hooks/use-data-cache'

interface DriveFolder {
  id: string
  name: string
  description?: string
}

interface Assignment {
  id: string
  folder_id: string
  batch_id: string | null
  student_id: string | null
  assigned_at: string
  folder: {
    drive_folder_id: string
    name: string
  }
  batch?: {
    name: string
  }
  student?: {
    full_name: string
  }
}

export default function QuestionPapersAdminPage() {
  const [showModal, setShowModal] = useState(false)
  const [driveFolders, setDriveFolders] = useState<DriveFolder[]>([])
  const [assignments, setAssignments] = useState<Assignment[]>([])
  const [batches, setBatches] = useState<any[]>([])
  const [students, setStudents] = useState<any[]>([])
  
  const [loadingFolders, setLoadingFolders] = useState(false)
  const [loadingAssignments, setLoadingAssignments] = useState(false)
  const [submitting, setSubmitting] = useState(false)

  const [formData, setFormData] = useState({
    driveFolderId: '',
    folderName: '',
    targetType: 'batch' as 'batch' | 'student',
    targetId: '',
  })

  const supabase = useMemo(() => createClient(), [])

  const fetchData = useCallback(async () => {
    setLoadingAssignments(true)
    try {
      // 1. Fetch assignments
      const res = await fetch('/api/admin/question-papers/assignments')
      const data = await res.json()
      if (data.error) throw new Error(data.error)
      setAssignments(data.assignments || [])

      // 2. Fetch batches
      const { data: batchesData } = await supabase
        .from('batches')
        .select('id, name')
        .eq('is_active', true)
        .order('name')
      setBatches(batchesData || [])

      // 3. Fetch students
      const { data: studentsData } = await supabase
        .from('profiles')
        .select('id, full_name, email')
        .eq('role', 'student')
        .eq('is_active', true)
        .order('full_name')
      setStudents(studentsData || [])

    } catch (error: any) {
      toast.error(error.message || 'Failed to fetch data')
    } finally {
      setLoadingAssignments(false)
    }
  }, [supabase])

  const fetchDriveFolders = useCallback(async () => {
    setLoadingFolders(true)
    try {
      const res = await fetch('/api/admin/drive/folders')
      const data = await res.json()
      if (data.error) throw new Error(data.error)
      setDriveFolders(data.folders || [])
    } catch (error: any) {
      toast.error(error.message || 'Failed to fetch Drive folders')
    } finally {
      setLoadingFolders(false)
    }
  }, [])

  useEffect(() => {
    fetchData()
    fetchDriveFolders()
  }, [fetchData, fetchDriveFolders])

  const handleAssign = async (e: React.FormEvent) => {
    e.preventDefault()
    if (!formData.driveFolderId || !formData.targetId) {
      toast.error('Please select both folder and target')
      return
    }

    setSubmitting(true)
    try {
      const selectedFolder = driveFolders.find(f => f.id === formData.driveFolderId)
      
      const res = await fetch('/api/admin/question-papers/assign', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          driveFolderId: formData.driveFolderId,
          name: selectedFolder?.name || 'Untitled Folder',
          targetType: formData.targetType,
          targetId: formData.targetId,
        }),
      })

      const result = await res.json()
      if (result.error) throw new Error(result.error)

      toast.success('Assignment created successfully')
      setShowModal(false)
      fetchData()
    } catch (error: any) {
      toast.error(error.message || 'Failed to create assignment')
    } finally {
      setSubmitting(false)
    }
  }

  const handleDeleteAssignment = async (id: string) => {
    if (!confirm('Are you sure you want to remove this assignment?')) return

    try {
      const res = await fetch(`/api/admin/question-papers/assign?id=${id}`, {
        method: 'DELETE',
      })
      const result = await res.json()
      if (result.error) throw new Error(result.error)

      toast.success('Assignment removed')
      fetchData()
    } catch (error: any) {
      toast.error(error.message || 'Failed to remove assignment')
    }
  }

  return (
    <div className="space-y-6">
      <div className="flex justify-between items-center">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Question Papers</h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1">
            Assign Google Drive folders containing question papers to students or batches.
          </p>
        </div>
        <div className="flex gap-2">
          <Button variant="outline" onClick={fetchDriveFolders} disabled={loadingFolders}>
            <RefreshCw className={`h-4 w-4 mr-2 ${loadingFolders ? 'animate-spin' : ''}`} />
            Sync Drive
          </Button>
          <Button onClick={() => setShowModal(true)}>
            <Plus className="h-4 w-4 mr-2" />
            New Assignment
          </Button>
        </div>
      </div>

      <div className="grid grid-cols-1 md:grid-cols-3 gap-6">
        {/* Statistics or Quick Info */}
        <Card className="md:col-span-1">
          <CardHeader>
            <CardTitle className="text-lg">Drive Status</CardTitle>
          </CardHeader>
          <CardContent>
            <div className="space-y-4">
              <div className="flex justify-between items-center text-sm">
                <span className="text-muted-foreground">Available Folders:</span>
                <span className="font-bold">{driveFolders.length}</span>
              </div>
              <div className="flex justify-between items-center text-sm">
                <span className="text-muted-foreground">Active Assignments:</span>
                <span className="font-bold">{assignments.length}</span>
              </div>
              <p className="text-xs text-muted-foreground mt-4">
                Note: Only folders directly inside your &quot;SVR Tuition&quot; (or configured root) folder are shown here.
              </p>
            </div>
          </CardContent>
        </Card>

        {/* Current Assignments List */}
        <Card className="md:col-span-2">
          <CardHeader>
            <CardTitle className="text-lg">Current Assignments</CardTitle>
          </CardHeader>
          <CardContent>
            {loadingAssignments ? (
              <div className="text-center py-8">Loading assignments...</div>
            ) : assignments.length === 0 ? (
              <div className="text-center py-8 text-muted-foreground">No assignments yet.</div>
            ) : (
              <div className="overflow-x-auto">
                <table className="w-full text-sm">
                  <thead>
                    <tr className="border-b">
                      <th className="text-left py-3 font-medium">Folder</th>
                      <th className="text-left py-3 font-medium">Assigned To</th>
                      <th className="text-right py-3 font-medium">Actions</th>
                    </tr>
                  </thead>
                  <tbody>
                    {assignments.map((a) => (
                      <tr key={a.id} className="border-b hover:bg-gray-50 dark:hover:bg-gray-800/50">
                        <td className="py-3">
                          <div className="flex items-center gap-2">
                            <Folder className="h-4 w-4 text-indigo-500" />
                            <span>{a.folder.name}</span>
                          </div>
                        </td>
                        <td className="py-3">
                          <div className="flex items-center gap-2">
                            {a.batch ? (
                              <>
                                <Users className="h-4 w-4 text-amber-500" />
                                <span>Batch: {a.batch.name}</span>
                              </>
                            ) : (
                              <>
                                <User className="h-4 w-4 text-emerald-500" />
                                <span>{a.student?.full_name}</span>
                              </>
                            )}
                          </div>
                        </td>
                        <td className="py-3 text-right">
                          <Button 
                            variant="ghost" 
                            size="icon" 
                            onClick={() => handleDeleteAssignment(a.id)}
                            className="text-red-500 hover:text-red-700 hover:bg-red-50 dark:hover:bg-red-900/20"
                          >
                            <Trash2 className="h-4 w-4" />
                          </Button>
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </CardContent>
        </Card>
      </div>

      {/* Assignment Modal */}
      {showModal && (
        <div className="fixed inset-0 bg-black/50 flex items-center justify-center z-50">
          <div className="bg-white dark:bg-gray-800 rounded-lg p-6 w-full max-w-md mx-4">
            <div className="flex justify-between items-center mb-6">
              <h2 className="text-xl font-bold">New Folder Assignment</h2>
              <Button variant="ghost" size="sm" onClick={() => setShowModal(false)}>
                <X className="h-4 w-4" />
              </Button>
            </div>

            <form onSubmit={handleAssign} className="space-y-4">
              <div className="space-y-2">
                <Label htmlFor="folder">Select Drive Folder</Label>
                <select
                  id="folder"
                  className="w-full rounded-md border border-input bg-background px-3 py-2 text-sm ring-offset-background placeholder:text-muted-foreground focus:outline-none focus:ring-2 focus:ring-ring focus:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50"
                  value={formData.driveFolderId}
                  onChange={(e) => setFormData({ ...formData, driveFolderId: e.target.value })}
                  required
                >
                  <option value="">Select a folder...</option>
                  {driveFolders.map((f) => (
                    <option key={f.id} value={f.id}>{f.name}</option>
                  ))}
                </select>
                {driveFolders.length === 0 && !loadingFolders && (
                  <p className="text-xs text-amber-600">No folders found in root. Please create some in Google Drive.</p>
                )}
              </div>

              <div className="space-y-2">
                <Label>Assignment Target</Label>
                <div className="flex gap-4">
                  <label className="flex items-center gap-2 cursor-pointer">
                    <input
                      type="radio"
                      checked={formData.targetType === 'batch'}
                      onChange={() => setFormData({ ...formData, targetType: 'batch', targetId: '' })}
                    />
                    <span className="text-sm">Batch</span>
                  </label>
                  <label className="flex items-center gap-2 cursor-pointer">
                    <input
                      type="radio"
                      checked={formData.targetType === 'student'}
                      onChange={() => setFormData({ ...formData, targetType: 'student', targetId: '' })}
                    />
                    <span className="text-sm">Individual Student</span>
                  </label>
                </div>
              </div>

              <div className="space-y-2">
                <Label htmlFor="target">Select {formData.targetType === 'batch' ? 'Batch' : 'Student'}</Label>
                <select
                  id="target"
                  className="w-full rounded-md border border-input bg-background px-3 py-2 text-sm ring-offset-background placeholder:text-muted-foreground focus:outline-none focus:ring-2 focus:ring-ring focus:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50"
                  value={formData.targetId}
                  onChange={(e) => setFormData({ ...formData, targetId: e.target.value })}
                  required
                >
                  <option value="">Select target...</option>
                  {formData.targetType === 'batch' ? (
                    batches.map((b) => (
                      <option key={b.id} value={b.id}>{b.name}</option>
                    ))
                  ) : (
                    students.map((s) => (
                      <option key={s.id} value={s.id}>{s.full_name || s.email}</option>
                    ))
                  )}
                </select>
              </div>

              <div className="flex justify-end gap-2 pt-4">
                <Button type="button" variant="outline" onClick={() => setShowModal(false)}>
                  Cancel
                </Button>
                <Button type="submit" disabled={submitting}>
                  {submitting ? 'Assigning...' : 'Assign Folder'}
                </Button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  )
}
