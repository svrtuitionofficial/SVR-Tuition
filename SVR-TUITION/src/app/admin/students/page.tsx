'use client'

import { useState, useEffect, useCallback } from 'react'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { FormFieldWrapper, FormSummaryErrors } from '@/components/ui/FormFieldWrapper'
import { TableCardResponsive, StatusBadge } from '@/components/ui/TableCardResponsive'
import { PageState } from '@/components/ui/PageState'
import { Profile } from '@/types/database'
import { Plus, Search, Edit, UserX, UserCheck, Key, Trash2 } from 'lucide-react'
import { toast } from 'sonner'
import { useDataCache } from '@/hooks/use-data-cache'

export default function StudentsPage() {
  const [searchTerm, setSearchTerm] = useState('')
  const [showModal, setShowModal] = useState(false)
  const [editingStudent, setEditingStudent] = useState<Profile | null>(null)
  const [formData, setFormData] = useState({
    email: '',
    password: '',
    full_name: '',
    phone: '',
    father_name: '',
    father_phone: '',
    mother_name: '',
    mother_phone: '',
    address: '',
    date_of_birth: '',
  })
  const [submitting, setSubmitting] = useState(false)
  const [showResetModal, setShowResetModal] = useState(false)
  const [resetUser, setResetUser] = useState<Profile | null>(null)
  const [newPassword, setNewPassword] = useState('')
  const [resetting, setResetting] = useState(false)
  const [formErrors, setFormErrors] = useState<Record<string, string>>({})
  const [summaryErrors, setSummaryErrors] = useState<string[]>([])
  const [showDeleteModal, setShowDeleteModal] = useState(false)
  const [studentToDelete, setStudentToDelete] = useState<Profile | null>(null)
  const [deleting, setDeleting] = useState(false)

  const fetchStudents = useCallback(async (): Promise<Profile[]> => {
    const response = await fetch('/api/admin/users?role=student')
    const result = await response.json().catch(() => ({}))

    if (!response.ok) {
      throw new Error(result.error || 'Failed to fetch students')
    }

    return (result.data || []) as Profile[]
  }, [])

  const {
    data: studentsData,
    error: studentsError,
    isLoading: loading,
    mutate: refreshStudents,
  } = useDataCache(fetchStudents, {
    ttl: 60000,
    cacheKey: 'admin-students',
  })

  const students = studentsData || []

  useEffect(() => {
    if (studentsError) {
      console.error(studentsError)
      toast.error(studentsError.message || 'Failed to fetch students')
    }
  }, [studentsError])

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault()
    
    // Validate form
    const errors: Record<string, string> = {}
    const summary: string[] = []
    
    if (!formData.full_name.trim()) {
      errors.full_name = 'Full name is required'
      summary.push('Full name is required')
    }
    if (!editingStudent && !formData.email.trim()) {
      errors.email = 'Email is required'
      summary.push('Email is required')
    }
    if (!editingStudent && !formData.password) {
      errors.password = 'Password is required'
      summary.push('Password is required')
    } else if (!editingStudent && formData.password.length < 6) {
      errors.password = 'Password must be at least 6 characters'
      summary.push('Password must be at least 6 characters')
    }

    const phonePattern = /^\+?[0-9]{10,15}$/
    const normalizedPhone = formData.phone.trim()
    const normalizedFatherPhone = formData.father_phone.trim()
    const normalizedMotherPhone = formData.mother_phone.trim()
    const normalizedAddress = formData.address.trim()
    const normalizedDob = formData.date_of_birth.trim()

    if (normalizedPhone && !phonePattern.test(normalizedPhone)) {
      errors.phone = 'Enter a valid student mobile number (10-15 digits)'
      summary.push('Student mobile number is invalid')
    }

    if (normalizedFatherPhone && !phonePattern.test(normalizedFatherPhone)) {
      errors.father_phone = "Enter a valid father's mobile number (10-15 digits)"
      summary.push("Father's mobile number is invalid")
    }

    if (normalizedMotherPhone && !phonePattern.test(normalizedMotherPhone)) {
      errors.mother_phone = "Enter a valid mother's mobile number (10-15 digits)"
      summary.push("Mother's mobile number is invalid")
    }

    if (normalizedAddress && normalizedAddress.length < 10) {
      errors.address = 'Address must be at least 10 characters'
      summary.push('Address must be at least 10 characters')
    }

    if (normalizedDob) {
      if (!/^\d{4}-\d{2}-\d{2}$/.test(normalizedDob)) {
        errors.date_of_birth = 'Enter a valid date of birth'
        summary.push('Date of birth is invalid')
      } else {
        const dobDate = new Date(`${normalizedDob}T00:00:00`)
        const today = new Date()
        today.setHours(0, 0, 0, 0)

        if (Number.isNaN(dobDate.getTime()) || dobDate > today) {
          errors.date_of_birth = 'Date of birth cannot be in the future'
          summary.push('Date of birth cannot be in the future')
        }
      }
    }
    
    if (summary.length > 0) {
      setFormErrors(errors)
      setSummaryErrors(summary)
      return
    }
    
    setFormErrors({})
    setSummaryErrors([])
    setSubmitting(true)

    try {
      if (editingStudent) {
        // Update existing student
        const response = await fetch('/api/admin/users', {
          method: 'PATCH',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            id: editingStudent.id,
            full_name: formData.full_name.trim(),
            phone: formData.phone.trim(),
            father_name: formData.father_name.trim(),
            father_phone: formData.father_phone.trim(),
            mother_name: formData.mother_name.trim(),
            mother_phone: formData.mother_phone.trim(),
            address: formData.address.trim(),
            date_of_birth: formData.date_of_birth.trim(),
          }),
        })

        const result = await response.json()
        if (!response.ok) throw new Error(result.error)
        toast.success('Student updated successfully')
      } else {
        // Create new student via API
        const response = await fetch('/api/admin/users', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            email: formData.email.trim(),
            password: formData.password,
            full_name: formData.full_name.trim(),
            phone: formData.phone.trim(),
            father_name: formData.father_name.trim(),
            father_phone: formData.father_phone.trim(),
            mother_name: formData.mother_name.trim(),
            mother_phone: formData.mother_phone.trim(),
            address: formData.address.trim(),
            date_of_birth: formData.date_of_birth.trim(),
            role: 'student',
          }),
        })

        const result = await response.json()
        if (!response.ok) throw new Error(result.error)
        toast.success('Student created successfully')
      }

      setShowModal(false)
      setEditingStudent(null)
      setFormData({
        email: '',
        password: '',
        full_name: '',
        phone: '',
        father_name: '',
        father_phone: '',
        mother_name: '',
        mother_phone: '',
        address: '',
        date_of_birth: '',
      })
      await refreshStudents()
    } catch (error: unknown) {
      const errorMessage = error instanceof Error ? error.message : 'Operation failed'
      toast.error(errorMessage)
    } finally {
      setSubmitting(false)
    }
  }

  async function handleResetPassword(e: React.FormEvent) {
    e.preventDefault()
    if (!resetUser || !newPassword) return
    setResetting(true)

    try {
      const response = await fetch('/api/admin/users/reset-password', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          userId: resetUser.id,
          newPassword: newPassword,
        }),
      })

      const result = await response.json()
      if (!response.ok) throw new Error(result.error)

      toast.success('Password reset successfully')
      setShowResetModal(false)
      setResetUser(null)
      setNewPassword('')
    } catch (error: unknown) {
      const errorMessage = error instanceof Error ? error.message : 'Reset failed'
      toast.error(errorMessage)
    } finally {
      setResetting(false)
    }
  }

  async function toggleStudentStatus(student: Profile) {
    const newStatus = !student.is_active
    try {
      const response = await fetch('/api/admin/users', {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          id: student.id,
          is_active: newStatus,
        }),
      })

      const result = await response.json()
      if (!response.ok) throw new Error(result.error)

      toast.success(`Student ${newStatus ? 'activated' : 'deactivated'}`)
      await refreshStudents()
    } catch (error: unknown) {
      const errorMessage = error instanceof Error ? error.message : 'Failed to update status'
      toast.error(errorMessage)
    }
  }
  
  async function handleDeleteStudent() {
    if (!studentToDelete) return
    setDeleting(true)
    
    try {
      const response = await fetch(`/api/admin/users?id=${studentToDelete.id}`, {
        method: 'DELETE',
      })
      
      const result = await response.json()
      if (!response.ok) throw new Error(result.error)
      
      toast.success('Student deleted successfully')
      setShowDeleteModal(false)
      setStudentToDelete(null)
      await refreshStudents()
    } catch (error: unknown) {
      const errorMessage = error instanceof Error ? error.message : 'Deletion failed'
      toast.error(errorMessage)
    } finally {
      setDeleting(false)
    }
  }

  function openDeleteModal(student: Profile) {
    setStudentToDelete(student)
    setShowDeleteModal(true)
  }

  function openResetModal(student: Profile) {
    setResetUser(student)
    setNewPassword('')
    setShowResetModal(true)
  }

  function openEditModal(student: Profile) {
    setEditingStudent(student)
    setFormData({
      email: student.email,
      password: '',
      full_name: student.full_name || '',
      phone: student.phone || '',
      father_name: student.father_name || '',
      father_phone: student.father_phone || '',
      mother_name: student.mother_name || '',
      mother_phone: student.mother_phone || '',
      address: student.address || '',
      date_of_birth: student.date_of_birth || '',
    })
    setShowModal(true)
  }

  function openCreateModal() {
    setEditingStudent(null)
    setFormData({
      email: '',
      password: '',
      full_name: '',
      phone: '',
      father_name: '',
      father_phone: '',
      mother_name: '',
      mother_phone: '',
      address: '',
      date_of_birth: '',
    })
    setFormErrors({})
    setSummaryErrors([])
    setShowModal(true)
  }

  const filteredStudents = students.filter(
    (s) =>
      s.full_name?.toLowerCase().includes(searchTerm.toLowerCase()) ||
      s.email.toLowerCase().includes(searchTerm.toLowerCase())
  )

  // Define columns for TableCardResponsive
  const studentColumns = [
    {
      key: 'name' as const,
      header: 'Name',
      render: (student: Profile) => (
        <div>
          <p className="font-medium">{student.full_name || '-'}</p>
          <p className="text-sm text-muted-foreground md:hidden">{student.email}</p>
        </div>
      ),
    },
    {
      key: 'email' as const,
      header: 'Email',
      render: (student: Profile) => student.email,
      hideOnMobile: true,
    },
    {
      key: 'phone' as const,
      header: 'Phone',
      render: (student: Profile) => student.phone || '-',
    },
    {
      key: 'status' as const,
      header: 'Status',
      render: (student: Profile) => (
        <StatusBadge
          status={student.is_active ? 'Active' : 'Inactive'}
          variant={student.is_active ? 'success' : 'error'}
        />
      ),
    },
  ]

  // Use PageState for loading
  if (loading) {
    return <PageState isLoading loadingMessage="Loading students..." />
  }

  return (
    <div className="space-y-6">
      <div className="flex justify-between items-center">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Students</h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1">
            Manage student accounts and enrollments
          </p>
        </div>
        <Button onClick={openCreateModal}>
          <Plus className="h-4 w-4 mr-2" />
          Add Student
        </Button>
      </div>

      {/* Search */}
      <div className="relative">
        <Search className="absolute left-3 top-1/2 transform -translate-y-1/2 h-4 w-4 text-gray-400" />
        <Input
          placeholder="Search by name or email..."
          value={searchTerm}
          onChange={(e) => setSearchTerm(e.target.value)}
          className="pl-10"
        />
      </div>

      {/* Students Table - Using TableCardResponsive */}
      <Card>
        <CardHeader>
          <CardTitle>All Students ({filteredStudents.length})</CardTitle>
        </CardHeader>
        <CardContent>
          <TableCardResponsive
            data={filteredStudents}
            columns={studentColumns}
            keyExtractor={(student) => student.id}
            emptyMessage="No students found"
            renderActions={(student) => (
              <div className="flex gap-1">
                <Button
                  variant="ghost"
                  size="sm"
                  onClick={() => openEditModal(student)}
                  aria-label="Edit student"
                >
                  <Edit className="h-4 w-4" />
                </Button>
                <Button
                  variant="ghost"
                  size="sm"
                  onClick={() => openResetModal(student)}
                  aria-label="Reset password"
                >
                  <Key className="h-4 w-4 text-amber-500" />
                </Button>
                <Button
                  variant="ghost"
                  size="sm"
                  onClick={() => toggleStudentStatus(student)}
                  aria-label={student.is_active ? 'Deactivate student' : 'Activate student'}
                >
                  {student.is_active ? (
                    <UserX className="h-4 w-4 text-red-500" />
                  ) : (
                    <UserCheck className="h-4 w-4 text-green-500" />
                  )}
                </Button>
                <Button
                  variant="ghost"
                  size="sm"
                  onClick={() => openDeleteModal(student)}
                  aria-label="Delete student"
                >
                  <Trash2 className="h-4 w-4 text-red-600" />
                </Button>
              </div>
            )}
          />
        </CardContent>
      </Card>

      {/* Create/Edit Modal - Using DialogBase */}
      <DialogBase
        open={showModal}
        onOpenChange={(open) => {
          setShowModal(open)
          if (!open) {
            setEditingStudent(null)
            setFormData({
              email: '',
              password: '',
              full_name: '',
              phone: '',
              father_name: '',
              father_phone: '',
              mother_name: '',
              mother_phone: '',
              address: '',
              date_of_birth: '',
            })
            setFormErrors({})
            setSummaryErrors([])
          }
        }}
        title={editingStudent ? 'Edit Student' : 'Add New Student'}
        description={editingStudent ? 'Update student information' : 'Create a new student account'}
        size="md"
      >
        <form onSubmit={handleSubmit} className="space-y-4">
          <FormSummaryErrors errors={summaryErrors} />
          
          <FormFieldWrapper
            label="Full Name"
            required
            error={formErrors.full_name}
          >
            <Input
              value={formData.full_name}
              onChange={(e) => {
                setFormData({ ...formData, full_name: e.target.value })
                setFormErrors((prev) => ({ ...prev, full_name: '' }))
              }}
              placeholder="Enter full name"
            />
          </FormFieldWrapper>
          
          <FormFieldWrapper
            label="Email"
            required={!editingStudent}
            error={formErrors.email}
          >
            <Input
              type="email"
              value={formData.email}
              onChange={(e) => {
                setFormData({ ...formData, email: e.target.value })
                setFormErrors((prev) => ({ ...prev, email: '' }))
              }}
              placeholder="Enter email address"
              disabled={!!editingStudent}
            />
          </FormFieldWrapper>
          
          {!editingStudent && (
            <FormFieldWrapper
              label="Password"
              required
              error={formErrors.password}
              helpText="Minimum 6 characters"
            >
              <Input
                type="password"
                value={formData.password}
                onChange={(e) => {
                  setFormData({ ...formData, password: e.target.value })
                  setFormErrors((prev) => ({ ...prev, password: '' }))
                }}
                placeholder="Enter password"
              />
            </FormFieldWrapper>
          )}
          
          <FormFieldWrapper label="Phone" helpText="Optional contact number" error={formErrors.phone}>
            <Input
              value={formData.phone}
              onChange={(e) => {
                setFormData({ ...formData, phone: e.target.value })
                setFormErrors((prev) => ({ ...prev, phone: '' }))
              }}
              placeholder="Enter phone number"
            />
          </FormFieldWrapper>

          <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
            <FormFieldWrapper label="Father Name" error={formErrors.father_name}>
              <Input
                value={formData.father_name}
                onChange={(e) => {
                  setFormData({ ...formData, father_name: e.target.value })
                  setFormErrors((prev) => ({ ...prev, father_name: '' }))
                }}
                placeholder="Enter father's name"
              />
            </FormFieldWrapper>

            <FormFieldWrapper label="Father Phone" error={formErrors.father_phone}>
              <Input
                value={formData.father_phone}
                onChange={(e) => {
                  setFormData({ ...formData, father_phone: e.target.value })
                  setFormErrors((prev) => ({ ...prev, father_phone: '' }))
                }}
                placeholder="Enter father's mobile number"
              />
            </FormFieldWrapper>
          </div>

          <div className="grid grid-cols-1 gap-4 md:grid-cols-2">
            <FormFieldWrapper label="Mother Name" error={formErrors.mother_name}>
              <Input
                value={formData.mother_name}
                onChange={(e) => {
                  setFormData({ ...formData, mother_name: e.target.value })
                  setFormErrors((prev) => ({ ...prev, mother_name: '' }))
                }}
                placeholder="Enter mother's name"
              />
            </FormFieldWrapper>

            <FormFieldWrapper label="Mother Phone" error={formErrors.mother_phone}>
              <Input
                value={formData.mother_phone}
                onChange={(e) => {
                  setFormData({ ...formData, mother_phone: e.target.value })
                  setFormErrors((prev) => ({ ...prev, mother_phone: '' }))
                }}
                placeholder="Enter mother's mobile number"
              />
            </FormFieldWrapper>
          </div>

          <FormFieldWrapper label="Date of Birth" error={formErrors.date_of_birth}>
            <Input
              type="date"
              value={formData.date_of_birth}
              onChange={(e) => {
                setFormData({ ...formData, date_of_birth: e.target.value })
                setFormErrors((prev) => ({ ...prev, date_of_birth: '' }))
              }}
            />
          </FormFieldWrapper>

          <FormFieldWrapper label="Address" error={formErrors.address}>
            <textarea
              value={formData.address}
              onChange={(e) => {
                setFormData({ ...formData, address: e.target.value })
                setFormErrors((prev) => ({ ...prev, address: '' }))
              }}
              rows={3}
              placeholder="Enter full address"
              className="w-full rounded-xl border-2 border-border/60 bg-background/80 px-4 py-3 text-sm placeholder:text-muted-foreground/80 outline-none transition-[border-color,background-color,box-shadow] duration-200 ease-out focus-visible:border-primary focus-visible:ring-2 focus-visible:ring-primary/30"
            />
          </FormFieldWrapper>
          
          <DialogFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => setShowModal(false)}
              disabled={submitting}
            >
              Cancel
            </Button>
            <Button type="submit" disabled={submitting}>
              {submitting ? 'Saving...' : editingStudent ? 'Update' : 'Create'}
            </Button>
          </DialogFooter>
        </form>
      </DialogBase>

      {/* Reset Password Modal - Using DialogBase */}
      <DialogBase
        open={showResetModal}
        onOpenChange={(open) => {
          setShowResetModal(open)
          if (!open) {
            setResetUser(null)
            setNewPassword('')
          }
        }}
        title="Reset Password"
        description={resetUser ? `Set a new password for ${resetUser.full_name || resetUser.email}` : ''}
        size="sm"
      >
        <form onSubmit={handleResetPassword} className="space-y-4">
          <FormFieldWrapper
            label="New Password"
            required
            helpText="Minimum 6 characters"
          >
            <Input
              type="password"
              value={newPassword}
              onChange={(e) => setNewPassword(e.target.value)}
              placeholder="Enter new password"
              minLength={6}
              autoFocus
            />
          </FormFieldWrapper>
          
          <DialogFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => setShowResetModal(false)}
              disabled={resetting}
            >
              Cancel
            </Button>
            <Button
              type="submit"
              disabled={resetting || !newPassword}
              className="bg-amber-600 hover:bg-amber-700"
            >
              {resetting ? 'Resetting...' : 'Update Password'}
            </Button>
          </DialogFooter>
        </form>
      </DialogBase>

      {/* Delete Confirmation Modal - Using DialogBase */}
      <DialogBase
        open={showDeleteModal}
        onOpenChange={(open) => {
          setShowDeleteModal(open)
          if (!open) setStudentToDelete(null)
        }}
        title="Confirm Deletion"
        description={studentToDelete ? `Are you sure you want to permanently delete ${studentToDelete.full_name || studentToDelete.email}? This action cannot be undone.` : ''}
        size="sm"
      >
        <div className="flex flex-col items-center justify-center py-4 space-y-4 text-center">
          <div className="p-4 bg-red-100 rounded-full dark:bg-red-900/30">
            <Trash2 className="h-10 w-10 text-red-600 dark:text-red-400" />
          </div>
          <p className="text-sm text-muted-foreground">
            All data associated with this student, including their authentication account, will be permanently removed.
          </p>
        </div>
        <DialogFooter>
          <Button
            type="button"
            variant="outline"
            onClick={() => setShowDeleteModal(false)}
            disabled={deleting}
          >
            Cancel
          </Button>
          <Button
            type="button"
            variant="destructive"
            onClick={handleDeleteStudent}
            disabled={deleting}
            className="bg-red-600 hover:bg-red-700"
          >
            {deleting ? 'Deleting...' : 'Delete Permanently'}
          </Button>
        </DialogFooter>
      </DialogBase>
    </div>
  )
}
