import { confirm } from '../../../lib/confirm'
import React, { useMemo, useState } from 'react'
import { StyleSheet, View } from 'react-native'
import { Key, Pencil, Plus, Search, Trash2, UserCheck, UserX } from 'lucide-react-native'
import { Badge, Button, Card, ConfirmDialog, EmptyState, ErrorState, IconButton, Input, LoadingState, Screen, Sheet, Text, useToast, DateField } from '../../../components/ui'
import { useAsyncData } from '../../../hooks/useAsyncData'
import { useWindowed } from '../../../hooks/useWindowed'
import { api } from '../../../lib/api'
import { getTodayIST } from '../../../lib/date-utils'
import { palette, spacing, useTheme } from '../../../theme'
import type { Profile } from '../../../types/database'

type Role = 'student' | 'tutor'
const PHONE_RE = /^\+?[0-9]{10,15}$/
const DOB_RE = /^\d{4}-\d{2}-\d{2}$/

type Form = { full_name: string; email: string; password: string; phone: string; father_name: string; father_phone: string; mother_name: string; mother_phone: string; address: string; date_of_birth: string }
const EMPTY: Form = { full_name: '', email: '', password: '', phone: '', father_name: '', father_phone: '', mother_name: '', mother_phone: '', address: '', date_of_birth: '' }
type Errors = Partial<Record<keyof Form, string>>

const COPY = {
  student: { title: 'Students', subtitle: 'Manage student accounts and enrollments', add: 'Add Student', loading: 'Loading students...', all: 'All Students', empty: 'No students found', addTitle: 'Add New Student', editTitle: 'Edit Student', addDesc: 'Create a new student account', editDesc: 'Update student information', noun: 'Student', fetchFail: 'Failed to fetch students' },
  tutor: { title: 'Tutors', subtitle: 'Manage tutor accounts and assignments', add: 'Add Tutor', loading: 'Loading tutors...', all: 'All Tutors', empty: 'No tutors found', addTitle: 'Add New Tutor', editTitle: 'Edit Tutor', addDesc: 'Create a new tutor account', editDesc: 'Update tutor information', noun: 'Tutor', fetchFail: 'Failed to fetch tutors' },
} as const

const errMsg = (e: unknown, fallback: string) => (e instanceof Error && e.message ? e.message : fallback)

function validate(form: Form, editing: boolean, role: Role): { errors: Errors; summary: string[] } {
  const errors: Errors = {}
  const summary: string[] = []
  if (!form.full_name.trim()) { errors.full_name = 'Full name is required'; summary.push('Full name is required') }
  if (!editing) {
    if (!form.email.trim()) { errors.email = 'Email is required'; summary.push('Email is required') }
    if (!form.password) { errors.password = 'Password is required'; summary.push('Password is required') }
    else if (form.password.length < 6) { errors.password = 'Password must be at least 6 characters'; summary.push('Password must be at least 6 characters') }
  }
  if (form.phone.trim() && !PHONE_RE.test(form.phone.trim())) { errors.phone = `Enter a valid ${role} mobile number (10-15 digits)`; summary.push(`${role === 'student' ? 'Student' : 'Tutor'} mobile number is invalid`) }
  if (role === 'student') {
    if (form.father_phone.trim() && !PHONE_RE.test(form.father_phone.trim())) { errors.father_phone = "Enter a valid father's mobile number (10-15 digits)"; summary.push("Father's mobile number is invalid") }
    if (form.mother_phone.trim() && !PHONE_RE.test(form.mother_phone.trim())) { errors.mother_phone = "Enter a valid mother's mobile number (10-15 digits)"; summary.push("Mother's mobile number is invalid") }
    if (form.date_of_birth.trim()) {
      if (!DOB_RE.test(form.date_of_birth.trim())) { errors.date_of_birth = 'Enter a valid date of birth'; summary.push('Date of birth is invalid') }
      else if (form.date_of_birth.trim() > getTodayIST()) { errors.date_of_birth = 'Date of birth cannot be in the future'; summary.push('Date of birth is invalid') }
    }
    if (form.address.trim() && form.address.trim().length < 10) { errors.address = 'Address must be at least 10 characters'; summary.push('Address must be at least 10 characters') }
  }
  return { errors, summary }
}

/** Shared implementation of /admin/students and /admin/tutors. */
export function UserManager({ role }: { role: Role }) {
  const { colors, isDark } = useTheme()
  const toast = useToast()
  const c = COPY[role]
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<Profile[]>(async () => {
    const res = await api<{ data?: Profile[]; error?: string }>(`/api/admin/users?role=${role}`)
    if (res.error) throw new Error(res.error || c.fetchFail)
    return res.data || []
  }, { cacheKey: `admin-${role}s` })

  const [search, setSearch] = useState('')
  const [formOpen, setFormOpen] = useState(false)
  const [editing, setEditing] = useState<Profile | null>(null)
  const [form, setForm] = useState<Form>(EMPTY)
  const [errors, setErrors] = useState<Errors>({})
  const [summary, setSummary] = useState<string[]>([])
  const [saving, setSaving] = useState(false)
  const [resetFor, setResetFor] = useState<Profile | null>(null)
  const [newPassword, setNewPassword] = useState('')
  const [resetting, setResetting] = useState(false)
  const [deleteFor, setDeleteFor] = useState<Profile | null>(null)
  const [deleting, setDeleting] = useState(false)
  const [togglingId, setTogglingId] = useState<string | null>(null)

  const filtered = useMemo(() => {
    const q = search.toLowerCase()
    return (data || []).filter((u) => !q || (u.full_name || '').toLowerCase().includes(q) || u.email.toLowerCase().includes(q))
  }, [data, search])

  const set = (k: keyof Form) => (v: string) => { setForm((f) => ({ ...f, [k]: v })); setErrors((e) => ({ ...e, [k]: undefined })) }

  const openAdd = () => { setEditing(null); setForm(EMPTY); setErrors({}); setSummary([]); setFormOpen(true) }
  const openEdit = (u: Profile) => {
    setEditing(u)
    setForm({ full_name: u.full_name || '', email: u.email, password: '', phone: u.phone || '', father_name: u.father_name || '', father_phone: u.father_phone || '', mother_name: u.mother_name || '', mother_phone: u.mother_phone || '', address: u.address || '', date_of_birth: u.date_of_birth || '' })
    setErrors({}); setSummary([]); setFormOpen(true)
  }
  const closeForm = () => { setFormOpen(false); setEditing(null); setForm(EMPTY); setErrors({}); setSummary([]) }

  const submit = async () => {
    const v = validate(form, !!editing, role)
    setErrors(v.errors); setSummary(v.summary)
    if (v.summary.length > 0) return
    setSaving(true)
    try {
      const t = (s: string) => s.trim()
      if (editing) {
        const body = role === 'student'
          ? { id: editing.id, full_name: t(form.full_name), phone: t(form.phone), father_name: t(form.father_name), father_phone: t(form.father_phone), mother_name: t(form.mother_name), mother_phone: t(form.mother_phone), address: t(form.address), date_of_birth: t(form.date_of_birth) }
          : { id: editing.id, full_name: t(form.full_name), phone: t(form.phone) }
        await api('/api/admin/users', { method: 'PATCH', body })
        toast.success(`${c.noun} updated successfully`)
      } else {
        const body = role === 'student'
          ? { email: t(form.email), password: form.password, full_name: t(form.full_name), phone: t(form.phone), father_name: t(form.father_name), father_phone: t(form.father_phone), mother_name: t(form.mother_name), mother_phone: t(form.mother_phone), address: t(form.address), date_of_birth: t(form.date_of_birth), role }
          : { email: t(form.email), password: form.password, full_name: t(form.full_name), phone: t(form.phone), role }
        await api('/api/admin/users', { method: 'POST', body })
        toast.success(`${c.noun} created successfully`)
      }
      closeForm()
      await refetch()
    } catch (e) {
      toast.error(errMsg(e, `Failed to save ${role}`))
    } finally {
      setSaving(false)
    }
  }

  const toggleActive = async (u: Profile) => {
    // Deactivating force-signs the user out on their next foreground; not a toggle to hit by accident next to Edit.
    if (u.is_active && !(await confirm(`Deactivate ${u.full_name || u.email}? They will be signed out and cannot log in until reactivated.`, { title: 'Deactivate account', confirmLabel: 'Deactivate', destructive: true }))) return
    setTogglingId(u.id)
    try {
      await api('/api/admin/users', { method: 'PATCH', body: { id: u.id, is_active: !u.is_active } })
      toast.success(`${c.noun} ${!u.is_active ? 'activated' : 'deactivated'}`)
      await refetch()
    } catch (e) {
      toast.error(errMsg(e, 'Failed to update status'))
    } finally {
      setTogglingId(null)
    }
  }

  const resetPassword = async () => {
    if (!resetFor) return
    if (newPassword.length < 6) { toast.error('Password must be at least 6 characters'); return }
    setResetting(true)
    try {
      await api('/api/admin/users/reset-password', { method: 'POST', body: { userId: resetFor.id, newPassword } })
      toast.success('Password reset successfully')
      setResetFor(null); setNewPassword('')
    } catch (e) {
      toast.error(errMsg(e, 'Failed to reset password'))
    } finally {
      setResetting(false)
    }
  }

  const remove = async () => {
    if (!deleteFor) return
    setDeleting(true)
    try {
      await api(`/api/admin/users?id=${encodeURIComponent(deleteFor.id)}`, { method: 'DELETE' })
      toast.success('Student deleted successfully')
      setDeleteFor(null)
      await refetch()
    } catch (e) {
      toast.error(errMsg(e, 'Failed to delete student'))
    } finally {
      setDeleting(false)
    }
  }

  const rows = useWindowed(filtered)

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      <View style={styles.headRow}>
        <View style={{ flex: 1 }}>
          <Text variant="title">{c.title}</Text>
          <Text variant="caption" tone="muted">{c.subtitle}</Text>
        </View>
        <Button title={c.add} size="sm" onPress={openAdd} icon={<Plus size={16} color={palette.white} />} />
      </View>
      <Input placeholder="Search by name or email..." value={search} onChangeText={setSearch} left={<Search size={18} color={colors.mutedForeground} />} autoCapitalize="none" />

      {loading && !data ? <LoadingState label={c.loading} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : (
        <Card>
          <Text variant="heading" style={{ marginBottom: spacing.md }}>{c.all} ({filtered.length})</Text>
          {filtered.length === 0 ? <EmptyState title={c.empty} /> : rows.visible.map((u, i) => (
            <View key={u.id} style={[styles.row, i < rows.visible.length - 1 && { borderBottomWidth: StyleSheet.hairlineWidth, borderColor: colors.border }]}>
              <View style={styles.rowTop}>
                <View style={{ flex: 1 }}>
                  <Text variant="subheading" numberOfLines={1}>{u.full_name || '-'}</Text>
                  <Text variant="caption" tone="muted">{u.email}</Text>
                  <Text variant="small" tone="muted">Phone: {u.phone || '-'}</Text>
                </View>
                <Badge label={u.is_active ? 'Active' : 'Inactive'} tone={u.is_active ? 'success' : 'destructive'} />
              </View>
              <View style={styles.actions}>
                <IconButton label={`Edit ${role}`} onPress={() => openEdit(u)} size={44}><Pencil size={18} color={colors.foreground} /></IconButton>
                <IconButton label="Reset password" onPress={() => { setResetFor(u); setNewPassword('') }} size={44}><Key size={18} color={palette.amber[500]} /></IconButton>
                <IconButton label={u.is_active ? `Deactivate ${role}` : `Activate ${role}`} onPress={() => toggleActive(u)} disabled={togglingId === u.id} size={44}>
                  {u.is_active ? <UserX size={18} color={palette.red[500]} /> : <UserCheck size={18} color={palette.green[500]} />}
                </IconButton>
                {role === 'student' ? <IconButton label="Delete student" onPress={() => setDeleteFor(u)} size={44}><Trash2 size={18} color={palette.red[600]} /></IconButton> : null}
              </View>
            </View>
          ))}
          {rows.remaining > 0 ? <Button title={`Show ${Math.min(rows.remaining, 40)} more (${rows.remaining} left)`} variant="outline" size="sm" onPress={rows.showMore} style={{ marginTop: spacing.md }} /> : null}
        </Card>
      )}

      {/* Dialog A: Add / Edit */}
      <Sheet visible={formOpen} onClose={closeForm} title={editing ? c.editTitle : c.addTitle} subtitle={editing ? c.editDesc : c.addDesc}
        footer={<><Button title="Cancel" variant="outline" onPress={closeForm} style={{ flex: 1 }} disabled={saving} /><Button title={saving ? 'Saving...' : editing ? 'Update' : 'Create'} onPress={submit} loading={saving} style={{ flex: 1 }} /></>}>
        {summary.length > 0 ? (
          <View style={[styles.summary, { backgroundColor: isDark ? 'rgba(244,63,94,0.12)' : palette.red[50], borderColor: isDark ? 'rgba(244,63,94,0.4)' : palette.red[100] }]}>
            <Text variant="label" tone="destructive">Please fix the following errors:</Text>
            {summary.map((s) => <Text key={s} variant="small" tone="destructive">• {s}</Text>)}
          </View>
        ) : null}
        <Input label="Full Name" required value={form.full_name} onChangeText={set('full_name')} error={errors.full_name} autoCapitalize="words" />
        <Input label="Email" required={!editing} value={form.email} onChangeText={set('email')} error={errors.email} editable={!editing} keyboardType="email-address" autoCapitalize="none" />
        {!editing ? <Input label="Password" required value={form.password} onChangeText={set('password')} error={errors.password} hint="Minimum 6 characters" secureTextEntry /> : null}
        <Input label="Phone" value={form.phone} onChangeText={set('phone')} error={errors.phone} hint="Optional contact number" keyboardType="phone-pad" />
        {role === 'student' ? (
          <>
            <Input label="Father's Name" value={form.father_name} onChangeText={set('father_name')} autoCapitalize="words" />
            <Input label="Father's Phone" value={form.father_phone} onChangeText={set('father_phone')} error={errors.father_phone} keyboardType="phone-pad" />
            <Input label="Mother's Name" value={form.mother_name} onChangeText={set('mother_name')} autoCapitalize="words" />
            <Input label="Mother's Phone" value={form.mother_phone} onChangeText={set('mother_phone')} error={errors.mother_phone} keyboardType="phone-pad" />
            <DateField label="Date of Birth" value={form.date_of_birth} onChange={set('date_of_birth')} error={errors.date_of_birth} maximumDate={new Date()} />
            <Input label="Address" value={form.address} onChangeText={set('address')} error={errors.address} multiline />
          </>
        ) : null}
      </Sheet>

      {/* Dialog B: Reset password */}
      <Sheet visible={!!resetFor} onClose={() => setResetFor(null)} title="Reset Password" subtitle={`Set a new password for ${resetFor?.full_name || resetFor?.email || ''}`}
        footer={<><Button title="Cancel" variant="outline" onPress={() => setResetFor(null)} style={{ flex: 1 }} disabled={resetting} /><Button title={resetting ? 'Resetting...' : 'Update Password'} onPress={resetPassword} loading={resetting} style={{ flex: 1, backgroundColor: palette.amber[600] }} /></>}>
        <Input label="New Password" required value={newPassword} onChangeText={setNewPassword} hint="Minimum 6 characters" placeholder="Min. 6 characters" secureTextEntry autoFocus />
      </Sheet>

      {/* Dialog C: Delete (students only) */}
      <ConfirmDialog
        visible={!!deleteFor}
        title="Confirm Deletion"
        message={`Are you sure you want to permanently delete ${deleteFor?.full_name || deleteFor?.email || ''}? This action cannot be undone.`}
        confirmLabel={deleting ? 'Deleting...' : 'Delete Permanently'}
        destructive
        loading={deleting}
        onConfirm={remove}
        onCancel={() => setDeleteFor(null)}
      >
        <Text variant="small" tone="muted" style={{ marginTop: spacing.md }}>All data associated with this student, including their authentication account, will be permanently removed.</Text>
      </ConfirmDialog>
    </Screen>
  )
}

const styles = StyleSheet.create({
  headRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.md },
  row: { paddingVertical: spacing.md, gap: spacing.sm },
  rowTop: { flexDirection: 'row', alignItems: 'flex-start', gap: spacing.md },
  actions: { flexDirection: 'row', justifyContent: 'flex-end', gap: spacing.xs },
  summary: { padding: spacing.md, borderRadius: 10, borderWidth: 1, gap: 2 },
})
