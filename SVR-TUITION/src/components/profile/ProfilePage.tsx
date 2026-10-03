'use client'

/**
 * Profile page — port of `lib/screens/shared/profile_screen.dart` (Flutter): photo upload, default avatar gender,
 * name, phone, theme, tutor chat privacy, sign out and delete account. The biometric-unlock card is native-only
 * and has no web equivalent. Field/avatar logic mirrors `UserProfileDialog` (opened from the sidebar).
 */

import React, { useEffect, useRef, useState } from 'react'
import { useRouter } from 'next/navigation'
import { useTheme } from 'next-themes'
import { Camera, CheckCheck, Loader2, Trash2, TriangleAlert, User, Wifi } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Switch } from '@/components/ui/switch'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { SignOutButton } from '@/components/ui/SignOutButton'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { PageState } from '@/components/ui/PageState'
import { createClient } from '@/lib/supabase/client'
import { uploadFile } from '@/lib/upload-file'
import { getFileExtension } from '@/lib/file-validation'
import { detectGenderFromName, type CharacterGender } from '@/lib/avatar-gender'
import { cn } from '@/lib/utils'
import { errorMessage } from '@/lib/doubts'

type Role = 'student' | 'tutor' | 'admin' | 'parent'

interface ProfileRow {
  id: string
  email: string
  role: string
  full_name: string | null
  phone: string | null
  avatar_url: string | null
  show_read_receipts?: boolean | null
  show_online_status?: boolean | null
}

const userGenderKey = (userId: string) => `user_gender_${userId}`

function readStoredGender(userId: string): CharacterGender | null {
  try {
    const v = localStorage.getItem(userGenderKey(userId))
    return v === 'male' || v === 'female' ? v : null
  } catch {
    return null
  }
}

export default function ProfilePage({ role }: { role: Role }) {
  const router = useRouter()
  const supabase = createClient()
  const { theme, setTheme } = useTheme()
  const [mounted, setMounted] = useState(false)
  const [profile, setProfile] = useState<ProfileRow | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [fullName, setFullName] = useState('')
  const [phone, setPhone] = useState('')
  const [avatarUrl, setAvatarUrl] = useState<string | null>(null)
  const [gender, setGender] = useState<CharacterGender>('male')
  const [uploading, setUploading] = useState(false)
  const [saving, setSaving] = useState(false)
  // Tutor chat privacy (WhatsApp-style): optimistic toggle, revert on failure.
  const [privacy, setPrivacy] = useState({ show_read_receipts: true, show_online_status: true })
  const [privacyBusy, setPrivacyBusy] = useState(false)
  const [showDelete, setShowDelete] = useState(false)
  const fileInputRef = useRef<HTMLInputElement>(null)

  useEffect(() => setMounted(true), [])

  useEffect(() => {
    let cancelled = false
    ;(async () => {
      try {
        const { data: { user } } = await supabase.auth.getUser()
        if (!user) throw new Error('Not signed in')
        const { data, error: e } = await supabase
          .from('profiles')
          .select('id, email, role, full_name, phone, avatar_url, show_read_receipts, show_online_status')
          .eq('id', user.id)
          .single()
        if (e) throw e
        if (cancelled) return
        const p = data as ProfileRow
        setProfile(p)
        setFullName(p.full_name ?? '')
        setPhone(p.phone ?? '')
        setAvatarUrl(p.avatar_url ?? null)
        setGender(readStoredGender(p.id) ?? detectGenderFromName(p.full_name || p.email))
        setPrivacy({ show_read_receipts: p.show_read_receipts ?? true, show_online_status: p.show_online_status ?? true })
      } catch (e) {
        if (!cancelled) setError(errorMessage(e, 'Could not load profile'))
      } finally {
        if (!cancelled) setLoading(false)
      }
    })()
    return () => {
      cancelled = true
    }
  }, [])

  /** Flutter `auth.refreshProfile()`: re-render the server-rendered shell (sidebar name/avatar). */
  const refreshProfile = () => {
    try {
      router.refresh()
    } catch { /* ignore */ }
  }

  const goBack = () => {
    if (typeof window !== 'undefined' && window.history.length > 1) router.back()
    else router.push(`/${role}`)
  }

  const touch = () => ({ updated_at: new Date().toISOString() })

  const savePrivacy = async (key: 'show_read_receipts' | 'show_online_status', value: boolean) => {
    if (!profile) return
    const prev = privacy
    setPrivacy({ ...prev, [key]: value })
    setPrivacyBusy(true)
    const { error: e } = await supabase.from('profiles').update({ [key]: value, ...touch() }).eq('id', profile.id)
    setPrivacyBusy(false)
    if (e) {
      setPrivacy(prev)
      toast.error('Could not save privacy setting', { description: errorMessage(e) })
      return
    }
    refreshProfile()
  }

  const upload = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0]
    e.target.value = ''
    if (!file) return
    const ext = getFileExtension(file.name)
    if (!file.type.startsWith('image/') || !['jpg', 'jpeg', 'png', 'webp'].includes(ext)) {
      toast.error('Please select an image file (JPG, PNG, or WebP)')
      return
    }
    if (file.size > 5 * 1024 * 1024) {
      toast.error('Image size must be less than 5MB')
      return
    }
    setUploading(true)
    try {
      const userFolder = profile?.id ? `user_${profile.id}` : 'avatar'
      const result = await uploadFile(file, 'avatar', userFolder)
      setAvatarUrl(result.url)
      // Auto-save the avatar URL to the profile immediately
      if (profile?.id) {
        const { error: ue } = await supabase.from('profiles').update({ avatar_url: result.url, ...touch() }).eq('id', profile.id)
        if (ue) throw ue
        refreshProfile()
        toast.success('Profile photo updated successfully!')
      } else {
        toast.success('Photo uploaded! Tap "Save Changes" to apply.')
      }
    } catch (err) {
      toast.error(errorMessage(err, 'Failed to upload photo'))
    } finally {
      setUploading(false)
    }
  }

  const removePhoto = async () => {
    setAvatarUrl(null)
    if (profile?.id) {
      const { error: e } = await supabase.from('profiles').update({ avatar_url: null, ...touch() }).eq('id', profile.id)
      if (!e) refreshProfile()
    }
    toast.info('Reverted to default profile avatar')
  }

  const chooseGender = async (next: CharacterGender) => {
    setGender(next)
    if (profile?.id) {
      try {
        localStorage.setItem(userGenderKey(profile.id), next)
      } catch { /* storage unavailable */ }
      supabase.auth.updateUser({ data: { gender: next } }).catch(() => {})
    }
    toast.info(`Default profile set to ${next === 'female' ? 'Girl' : 'Boy'}`)
  }

  const save = async () => {
    if (!profile) return
    if (fullName.trim().length === 0) {
      toast.error('Full name is required')
      return
    }
    setSaving(true)
    try {
      const { error: e } = await supabase
        .from('profiles')
        .update({ full_name: fullName.trim(), phone: phone.trim() || null, avatar_url: avatarUrl, ...touch() })
        .eq('id', profile.id)
      if (e) throw e
      refreshProfile()
      toast.success('Profile updated successfully!')
      goBack()
    } catch (e) {
      toast.error(errorMessage(e, 'Failed to update profile'))
    } finally {
      setSaving(false)
    }
  }

  if (loading) return <PageState isLoading loadingMessage="Loading profile..." />
  if (error || !profile) return <PageState isError error={error ?? 'Profile not found'} onRetry={() => window.location.reload()} />

  const themeValue = mounted ? theme ?? 'system' : 'system'

  return (
    <div className="mx-auto w-full max-w-2xl space-y-4">
      <h1 className="text-2xl font-bold tracking-tight text-foreground">Profile</h1>

      {/* Profile & Avatar */}
      <section className="rounded-2xl border border-border/50 bg-card p-5 shadow-sm">
        <div className="flex items-center gap-3">
          <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-indigo-600 text-white">
            <User className="h-5 w-5" />
          </div>
          <div className="min-w-0">
            <h2 className="text-lg font-bold text-foreground">Profile &amp; Avatar</h2>
            <p className="text-xs text-muted-foreground">Upload your photo or use your default profile avatar</p>
          </div>
        </div>

        <div className="mt-5 flex flex-col items-center">
          <div className="relative">
            <UserAvatar avatarUrl={avatarUrl} name={fullName || profile.email} gender={gender} size="2xl" animated />
            <button
              type="button"
              onClick={() => fileInputRef.current?.click()}
              disabled={uploading}
              aria-label="Change photo"
              className="absolute -bottom-1 -right-1 flex h-8 w-8 items-center justify-center rounded-full bg-primary text-primary-foreground ring-2 ring-card transition-transform hover:scale-105 active:scale-95 disabled:opacity-60"
            >
              {uploading ? <Loader2 className="h-4 w-4 animate-spin" /> : <Camera className="h-4 w-4" />}
            </button>
          </div>
          <input ref={fileInputRef} type="file" accept="image/jpeg,image/png,image/webp" className="hidden" onChange={upload} />

          <p className="mt-3 text-sm font-semibold text-foreground">{avatarUrl ? 'Custom Profile Photo Active' : `Default Photo Active (${gender === 'female' ? 'Girl' : 'Boy'})`}</p>
          <p className="mt-0.5 max-w-sm text-center text-xs text-muted-foreground">
            {avatarUrl ? 'Your uploaded photo is visible across your classes and chat' : 'Default profile image based on gender. Upload a photo to customize anytime.'}
          </p>

          <div className="mt-3 flex flex-wrap items-center justify-center gap-2">
            <Button type="button" size="sm" variant="outline" onClick={() => fileInputRef.current?.click()} disabled={uploading} className="rounded-xl">
              {uploading ? 'Uploading…' : avatarUrl ? 'Change Photo' : 'Upload Photo'}
            </Button>
            {avatarUrl && (
              <Button type="button" size="sm" variant="ghost" onClick={removePhoto} disabled={uploading} className="rounded-xl">
                Remove Photo (Use Default)
              </Button>
            )}
          </div>

          <div className="mt-5 w-full space-y-1.5">
            <p className="text-sm font-medium text-muted-foreground">Default Avatar Gender</p>
            <Segmented<CharacterGender>
              value={gender}
              onChange={chooseGender}
              options={[
                { value: 'male', label: 'Boy Avatar' },
                { value: 'female', label: 'Girl Avatar' },
              ]}
              ariaLabel="Default avatar gender"
            />
          </div>
        </div>
      </section>

      {/* Details */}
      <section className="space-y-4 rounded-2xl border border-border/50 bg-card p-5 shadow-sm">
        <div className="space-y-2">
          <Label htmlFor="profile-full-name">Full Name</Label>
          <Input id="profile-full-name" value={fullName} onChange={(e) => setFullName(e.target.value)} placeholder="Your full name" autoCapitalize="words" disabled={saving} />
        </div>
        <div className="space-y-2">
          <Label htmlFor="profile-phone">Phone Number (Optional)</Label>
          <Input id="profile-phone" type="tel" value={phone} onChange={(e) => setPhone(e.target.value)} placeholder="e.g. +91 9876543210" disabled={saving} />
        </div>
        <div className="space-y-1.5">
          <p className="text-sm font-medium text-foreground">Theme Appearance</p>
          <Segmented<string>
            value={themeValue}
            onChange={(v) => setTheme(v)}
            options={[
              { value: 'light', label: 'Light' },
              { value: 'dark', label: 'Dark' },
              { value: 'system', label: 'System' },
            ]}
            ariaLabel="Theme appearance"
          />
        </div>
        <div className="grid grid-cols-2 gap-2">
          <Button type="button" variant="outline" onClick={goBack} className="rounded-xl" disabled={saving}>
            Cancel
          </Button>
          <Button type="button" onClick={save} disabled={saving || uploading} className="rounded-xl">
            {saving ? 'Saving...' : 'Save Changes'}
          </Button>
        </div>
      </section>

      {/* Privacy (tutor only) */}
      {role === 'tutor' && (
        <section className="space-y-3 rounded-2xl border border-border/50 bg-card p-5 shadow-sm">
          <h2 className="text-base font-bold text-foreground">Privacy</h2>
          <SwitchRow
            icon={<CheckCheck className="h-5 w-5 text-primary" />}
            title="Read receipts"
            subtitle="Students see blue ticks when you read their messages. If you turn this off, you won't see theirs either."
            checked={privacy.show_read_receipts}
            disabled={privacyBusy}
            onChange={(v) => savePrivacy('show_read_receipts', v)}
          />
          <SwitchRow
            icon={<Wifi className="h-5 w-5 text-primary" />}
            title="Online status"
            subtitle="Show students when you are online. If you turn this off, you won't see who is online either."
            checked={privacy.show_online_status}
            disabled={privacyBusy}
            onChange={(v) => savePrivacy('show_online_status', v)}
          />
        </section>
      )}

      {/* Account */}
      <section className="space-y-3 rounded-2xl border border-border/50 bg-card p-5 shadow-sm">
        <h2 className="text-base font-bold text-foreground">Account</h2>
        <p className="text-xs text-muted-foreground">
          {profile.email} · {role}
        </p>
        <SignOutButton variant="secondary" size="default" className="w-full rounded-xl" />
        {role !== 'admin' && (
          <div>
            <Button type="button" variant="ghost" onClick={() => setShowDelete(true)} className="gap-1.5 rounded-xl">
              <Trash2 className="h-4 w-4 text-destructive" />
              Delete account
            </Button>
          </div>
        )}
      </section>

      {role !== 'admin' && <DeleteAccountDialog open={showDelete} onOpenChange={setShowDelete} userEmail={profile.email} userId={profile.id} />}
    </div>
  )
}

// ---------------------------------------------------------------------------------------------------------
// Bits
// ---------------------------------------------------------------------------------------------------------

function Segmented<T extends string>({ value, onChange, options, ariaLabel }: { value: T; onChange: (v: T) => void; options: { value: T; label: string }[]; ariaLabel: string }) {
  return (
    <div role="radiogroup" aria-label={ariaLabel} className="grid gap-1 rounded-xl border border-border/60 bg-muted/60 p-1" style={{ gridTemplateColumns: `repeat(${options.length}, minmax(0, 1fr))` }}>
      {options.map((o) => (
        <button
          key={o.value}
          type="button"
          role="radio"
          aria-checked={value === o.value}
          onClick={() => onChange(o.value)}
          className={cn(
            'min-h-10 rounded-lg px-2 text-sm font-semibold transition-colors',
            value === o.value ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground',
          )}
        >
          {o.label}
        </button>
      ))}
    </div>
  )
}

function SwitchRow({ icon, title, subtitle, checked, disabled, onChange }: { icon: React.ReactNode; title: string; subtitle: string; checked: boolean; disabled?: boolean; onChange: (v: boolean) => void }) {
  return (
    <div className="flex items-center gap-4">
      <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-muted">{icon}</div>
      <div className="min-w-0 flex-1">
        <p className="text-sm font-medium text-foreground">{title}</p>
        <p className="text-xs text-muted-foreground">{subtitle}</p>
      </div>
      <Switch checked={checked} disabled={disabled} onCheckedChange={onChange} aria-label={title} />
    </div>
  )
}

/** Port of the mobile DeleteAccountDialog: confirmation = the user types their own email. */
function DeleteAccountDialog({ open, onOpenChange, userEmail, userId }: { open: boolean; onOpenChange: (o: boolean) => void; userEmail: string; userId: string }) {
  const router = useRouter()
  const [confirmText, setConfirmText] = useState('')
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const isConfirmed = userEmail.length > 0 && confirmText.trim().toLowerCase() === userEmail.toLowerCase()

  useEffect(() => {
    if (open) {
      setConfirmText('')
      setError(null)
      setLoading(false)
    }
  }, [open])

  const handleDelete = async () => {
    if (!isConfirmed) return
    setLoading(true)
    setError(null)
    try {
      const res = await fetch('/api/account/delete', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email: userEmail, userId, reason: 'user_requested' }),
      })
      const data = await res.json().catch(() => ({}))
      if (!res.ok || data?.error) throw new Error(data?.error || 'Failed to delete account. Please try again.')
      toast.success('Account deleted', { description: data?.message || 'Your account and personal records have been permanently deleted.' })
      onOpenChange(false)
      await createClient().auth.signOut({ scope: 'local' }).catch(() => null)
      router.replace('/login?message=account_deleted')
      router.refresh()
    } catch (e) {
      setError(errorMessage(e, 'Failed to delete account. Please try again.'))
      setLoading(false)
    }
  }

  return (
    <DialogBase open={open} onOpenChange={(o) => !loading && onOpenChange(o)} title="Delete Account" size="md">
      <div className="space-y-4">
        <div className="space-y-1.5 rounded-xl border border-destructive/30 bg-destructive/10 p-4 text-xs text-destructive">
          <div className="flex items-center gap-1.5 text-sm font-semibold">
            <TriangleAlert className="h-4 w-4 shrink-0" />
            Warning: This action is permanent
          </div>
          <p className="leading-relaxed">
            All your academic progress, homework submissions, marks, attendance records, and personal data linked to <strong>{userEmail}</strong> will be permanently erased.
          </p>
        </div>
        {error && <p className="rounded-lg border border-destructive/20 bg-destructive/10 p-2.5 text-xs font-medium text-destructive">{error}</p>}
        <div className="space-y-2">
          <Label htmlFor="delete-confirm-email">Type your email ({userEmail}) to confirm:</Label>
          <Input id="delete-confirm-email" type="email" placeholder={userEmail} value={confirmText} onChange={(e) => setConfirmText(e.target.value)} disabled={loading} autoComplete="off" />
        </div>
      </div>
      <DialogFooter>
        <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={loading} className="rounded-xl sm:flex-1">
          Cancel
        </Button>
        <Button type="button" variant="destructive" onClick={handleDelete} disabled={!isConfirmed || loading} className="rounded-xl sm:flex-1">
          {loading ? 'Deleting...' : 'Delete Permanently'}
        </Button>
      </DialogFooter>
    </DialogBase>
  )
}
