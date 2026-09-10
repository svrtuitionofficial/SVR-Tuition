'use client'

import { useState, useEffect, useCallback } from 'react'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { FormFieldWrapper, FormSummaryErrors } from '@/components/ui/FormFieldWrapper'
import { TableCardResponsive, StatusBadge } from '@/components/ui/TableCardResponsive'
import { PageState } from '@/components/ui/PageState'
import { Profile } from '@/types/database'
import { Plus, Search, Edit, UserX, UserCheck, Key, X } from 'lucide-react'
import { toast } from 'sonner'
import { useDataCache } from '@/hooks/use-data-cache'

export default function TutorsPage() {
  const [searchTerm, setSearchTerm] = useState('')
  const [showModal, setShowModal] = useState(false)
  const [editingTutor, setEditingTutor] = useState<Profile | null>(null)
  const [formData, setFormData] = useState({
    email: '',
    password: '',
    full_name: '',
    phone: '',
  })
  const [submitting, setSubmitting] = useState(false)
  const [showResetModal, setShowResetModal] = useState(false)
  const [resetUser, setResetUser] = useState<Profile | null>(null)
  const [newPassword, setNewPassword] = useState('')
  const [resetting, setResetting] = useState(false)
  const [formErrors, setFormErrors] = useState<Record<string, string>>({})
  const [summaryErrors, setSummaryErrors] = useState<string[]>([])

  const fetchTutors = useCallback(async (): Promise<Profile[]> => {
    const response = await fetch('/api/admin/users?role=tutor')
    const result = await response.json().catch(() => ({}))

    if (!response.ok) {
      throw new Error(result.error || 'Failed to fetch tutors')
    }

    return (result.data || []) as Profile[]
  }, [])

  const {
    data: tutorsData,
    error: tutorsError,
    isLoading: loading,
    mutate: refreshTutors,
  } = useDataCache(fetchTutors, {
    ttl: 60000,
    cacheKey: 'admin-tutors',
  })

  const tutors = tutorsData || []

  useEffect(() => {
    if (tutorsError) {
      console.error(tutorsError)
      toast.error(tutorsError.message || 'Failed to fetch tutors')
    }
  }, [tutorsError])

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault()
    
    // Validate form
    const errors: Record<string, string> = {}
    const summary: string[] = []
    
    if (!formData.full_name.trim()) {
      errors.full_name = 'Full name is required'
      summary.push('Full name is required')
    }
    if (!editingTutor && !formData.email.trim()) {
      errors.email = 'Email is required'
      summary.push('Email is required')
    }
    if (!editingTutor && !formData.password) {
      errors.password = 'Password is required'
      summary.push('Password is required')
    } else if (!editingTutor && formData.password.length < 6) {
      errors.password = 'Password must be at least 6 characters'
      summary.push('Password must be at least 6 characters')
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
      if (editingTutor) {
        // Update existing tutor
        const response = await fetch('/api/admin/users', {
          method: 'PATCH',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            id: editingTutor.id,
            full_name: formData.full_name,
            phone: formData.phone,
          }),
        })

        const result = await response.json()
        if (!response.ok) throw new Error(result.error)
        toast.success('Tutor updated successfully')
      } else {
        // Create new tutor via API
        const response = await fetch('/api/admin/users', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            ...formData,
            role: 'tutor',
          }),
        })

        const result = await response.json()
        if (!response.ok) throw new Error(result.error)
        toast.success('Tutor created successfully')
      }

      setShowModal(false)
      setEditingTutor(null)
      setFormData({ email: '', password: '', full_name: '', phone: '' })
      await refreshTutors()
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

  async function toggleTutorStatus(tutor: Profile) {
    const newStatus = !tutor.is_active
    try {
      const response = await fetch('/api/admin/users', {
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          id: tutor.id,
          is_active: newStatus,
        }),
      })

      const result = await response.json()
      if (!response.ok) throw new Error(result.error)

      toast.success(`Tutor ${newStatus ? 'activated' : 'deactivated'}`)
      await refreshTutors()
    } catch (error: unknown) {
      const errorMessage = error instanceof Error ? error.message : 'Failed to update status'
      toast.error(errorMessage)
    }
  }

  function openEditModal(tutor: Profile) {
    setEditingTutor(tutor)
    setFormData({
      email: tutor.email,
      password: '',
      full_name: tutor.full_name || '',
      phone: tutor.phone || '',
    })
    setShowModal(true)
  }

  function openCreateModal() {
    setEditingTutor(null)
    setFormData({ email: '', password: '', full_name: '', phone: '' })
    setFormErrors({})
    setSummaryErrors([])
    setShowModal(true)
  }

  function openResetModal(tutor: Profile) {
    setResetUser(tutor)
    setNewPassword('')
    setShowResetModal(true)
  }

  const filteredTutors = tutors.filter(
    (t) =>
      t.full_name?.toLowerCase().includes(searchTerm.toLowerCase()) ||
      t.email.toLowerCase().includes(searchTerm.toLowerCase())
  )

  // Define columns for TableCardResponsive
  const tutorColumns = [
    {
      key: 'name' as const,
      header: 'Name',
      render: (tutor: Profile) => (
        <div>
          <p className="font-medium">{tutor.full_name || '-'}</p>
          <p className="text-sm text-muted-foreground md:hidden">{tutor.email}</p>
        </div>
      ),
    },
    {
      key: 'email' as const,
      header: 'Email',
      render: (tutor: Profile) => tutor.email,
      hideOnMobile: true,
    },
    {
      key: 'phone' as const,
      header: 'Phone',
      render: (tutor: Profile) => tutor.phone || '-',
    },
    {
      key: 'status' as const,
      header: 'Status',
      render: (tutor: Profile) => (
        <StatusBadge
          status={tutor.is_active ? 'Active' : 'Inactive'}
          variant={tutor.is_active ? 'success' : 'error'}
        />
      ),
    },
  ]

  // Use PageState for loading
  if (loading) {
    return <PageState isLoading loadingMessage="Loading tutors..." />
  }

  return (
    <div className="space-y-6">
      <div className="flex justify-between items-center">
        <div>
          <h1 className="text-3xl font-bold text-gray-900 dark:text-white">Tutors</h1>
          <p className="text-gray-500 dark:text-gray-400 mt-1">
            Manage tutor accounts and assignments
          </p>
        </div>
        <Button onClick={openCreateModal}>
          <Plus className="h-4 w-4 mr-2" />
          Add Tutor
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

      {/* Tutors Table */}
      <Card>
        <CardHeader>
          <CardTitle>All Tutors ({filteredTutors.length})</CardTitle>
        </CardHeader>
        <CardContent>
          {loading ? (
            <div className="text-center py-8">Loading...</div>
          ) : filteredTutors.length === 0 ? (
            <div className="text-center py-8 text-gray-500">No tutors found</div>
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full">
                <thead>
                  <tr className="border-b">
                    <th className="text-left py-3 px-4 font-medium">Name</th>
                    <th className="text-left py-3 px-4 font-medium">Email</th>
                    <th className="text-left py-3 px-4 font-medium">Phone</th>
                    <th className="text-left py-3 px-4 font-medium">Status</th>
                    <th className="text-left py-3 px-4 font-medium">Actions</th>
                  </tr>
                </thead>
                <tbody>
                  {filteredTutors.map((tutor) => (
                    <tr key={tutor.id} className="border-b hover:bg-gray-50 dark:hover:bg-gray-800">
                      <td className="py-3 px-4">{tutor.full_name || '-'}</td>
                      <td className="py-3 px-4">{tutor.email}</td>
                      <td className="py-3 px-4">{tutor.phone || '-'}</td>
                      <td className="py-3 px-4">
                        <span
                          className={`px-2 py-1 rounded-full text-xs font-medium ${
                            tutor.is_active
                              ? 'bg-green-100 text-green-700 dark:bg-green-900/30 dark:text-green-400'
                              : 'bg-red-100 text-red-700 dark:bg-red-900/30 dark:text-red-400'
                          }`}
                        >
                          {tutor.is_active ? 'Active' : 'Inactive'}
                        </span>
                      </td>
                      <td className="py-3 px-4">
                        <div className="flex gap-2">
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => openEditModal(tutor)}
                          >
                            <Edit className="h-4 w-4" />
                          </Button>
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => openResetModal(tutor)}
                            title="Reset Password"
                          >
                            <Key className="h-4 w-4 text-amber-500" />
                          </Button>
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => toggleTutorStatus(tutor)}
                          >
                            {tutor.is_active ? (
                              <UserX className="h-4 w-4 text-red-500" />
                            ) : (
                              <UserCheck className="h-4 w-4 text-green-500" />
                            )}
                          </Button>
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </CardContent>
      </Card>

      {/* Modal */}
      {showModal && (
        <div className="fixed inset-0 bg-black/50 flex items-center justify-center z-50">
          <div className="bg-white dark:bg-gray-800 rounded-lg p-6 w-full max-w-md mx-4">
            <div className="flex justify-between items-center mb-4">
              <h2 className="text-xl font-bold">
                {editingTutor ? 'Edit Tutor' : 'Add New Tutor'}
              </h2>
              <Button variant="ghost" size="sm" onClick={() => setShowModal(false)}>
                <X className="h-4 w-4" />
              </Button>
            </div>
            <form onSubmit={handleSubmit} className="space-y-4">
              <div>
                <Label htmlFor="full_name">Full Name</Label>
                <Input
                  id="full_name"
                  value={formData.full_name}
                  onChange={(e) => setFormData({ ...formData, full_name: e.target.value })}
                  required
                />
              </div>
              <div>
                <Label htmlFor="email">Email</Label>
                <Input
                  id="email"
                  type="email"
                  value={formData.email}
                  onChange={(e) => setFormData({ ...formData, email: e.target.value })}
                  required
                  disabled={!!editingTutor}
                />
              </div>
              {!editingTutor && (
                <div>
                  <Label htmlFor="password">Password</Label>
                  <Input
                    id="password"
                    type="password"
                    value={formData.password}
                    onChange={(e) => setFormData({ ...formData, password: e.target.value })}
                    required
                    minLength={6}
                  />
                </div>
              )}
              <div>
                <Label htmlFor="phone">Phone</Label>
                <Input
                  id="phone"
                  value={formData.phone}
                  onChange={(e) => setFormData({ ...formData, phone: e.target.value })}
                />
              </div>
              <div className="flex gap-2 justify-end">
                <Button type="button" variant="outline" onClick={() => setShowModal(false)}>
                  Cancel
                </Button>
                <Button type="submit" disabled={submitting}>
                  {submitting ? 'Saving...' : editingTutor ? 'Update' : 'Create'}
                </Button>
              </div>
            </form>
          </div>
        </div>
      )}
      {/* Reset Password Modal */}
      {showResetModal && resetUser && (
        <div className="fixed inset-0 bg-black/50 flex items-center justify-center z-50">
          <div className="bg-white dark:bg-gray-800 rounded-lg p-6 w-full max-w-md mx-4">
            <div className="flex justify-between items-center mb-4">
              <h2 className="text-xl font-bold text-amber-600">Reset Password</h2>
              <Button variant="ghost" size="sm" onClick={() => setShowResetModal(false)}>
                <X className="h-4 w-4" />
              </Button>
            </div>
            <p className="text-sm text-gray-500 dark:text-gray-400 mb-4">
              Set a new password for <strong>{resetUser.full_name || resetUser.email}</strong>
            </p>
            <form onSubmit={handleResetPassword} className="space-y-4">
              <div>
                <Label htmlFor="new_password">New Password</Label>
                <Input
                  id="new_password"
                  type="password"
                  value={newPassword}
                  onChange={(e) => setNewPassword(e.target.value)}
                  placeholder="Min. 6 characters"
                  required
                  minLength={6}
                  autoFocus
                />
              </div>
              <div className="flex gap-2 justify-end">
                <Button type="button" variant="outline" onClick={() => setShowResetModal(false)}>
                  Cancel
                </Button>
                <Button type="submit" className="bg-amber-600 hover:bg-amber-700" disabled={resetting}>
                  {resetting ? 'Resetting...' : 'Update Password'}
                </Button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  )
}
