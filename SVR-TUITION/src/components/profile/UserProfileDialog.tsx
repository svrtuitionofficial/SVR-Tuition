'use client'

import React, { useState, useRef } from 'react'
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogDescription } from '@/components/ui/dialog'
import { Button } from '@/components/ui/button'
import { Label } from '@/components/ui/label'
import { Input } from '@/components/ui/input'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { Profile } from '@/types/database'
import { createClient } from '@/lib/supabase/client'
import { uploadFile } from '@/lib/upload-file'
import { toast } from 'sonner'
import { Camera, Trash2, Sparkles, UploadCloud, Loader2, User, Smile, Check, ShieldCheck } from 'lucide-react'
import { detectGenderFromName } from '@/lib/avatar-gender'
import { ThemeToggle } from '@/components/ui/ThemeToggle'

interface UserProfileDialogProps {
  user: Profile
  isOpen: boolean
  onClose: () => void
  onProfileUpdated?: (updatedProfile: Partial<Profile>) => void
}

export function UserProfileDialog({
  user,
  isOpen,
  onClose,
  onProfileUpdated,
}: UserProfileDialogProps) {
  const [fullName, setFullName] = useState(user.full_name || '')
  const [phone, setPhone] = useState(user.phone || '')
  const [avatarUrl, setAvatarUrl] = useState<string | null>(user.avatar_url || null)
  const [genderMode, setGenderMode] = useState<'auto' | 'male' | 'female'>('auto')
  const [uploading, setUploading] = useState(false)
  const [saving, setSaving] = useState(false)
  const fileInputRef = useRef<HTMLInputElement>(null)

  // Sync state with incoming user prop whenever dialog is opened
  React.useEffect(() => {
    if (isOpen) {
      setFullName(user.full_name || '')
      setPhone(user.phone || '')
      setAvatarUrl(user.avatar_url || null)
    }
  }, [isOpen, user])

  const detectedGender = detectGenderFromName(fullName || user.email)

  const handleFileChange = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0]
    if (!file) return

    if (!file.type.startsWith('image/')) {
      toast.error('Please select an image file (JPG, PNG, or WebP)')
      return
    }

    if (file.size > 5 * 1024 * 1024) {
      toast.error('Image size must be less than 5MB')
      return
    }

    // Instant local preview so user sees their photo right away
    const localPreview = URL.createObjectURL(file)
    setAvatarUrl(localPreview)
    setUploading(true)

    try {
      // Upload using existing drive/supabase upload route
      const result = await uploadFile(file, 'avatar', user.full_name || user.id)
      setAvatarUrl(result.url)
      toast.success('Photo uploaded! Click "Save Changes" to apply.')
    } catch (err: any) {
      toast.error(err?.message || 'Failed to upload photo')
    } finally {
      setUploading(false)
    }
  }

  const handleRemovePhoto = () => {
    setAvatarUrl(null)
    toast.info('Reverted to animated character avatar')
  }

  const handleSaveChanges = async () => {
    setSaving(true)
    try {
      const supabase = createClient()
      const updates: Partial<Profile> = {
        full_name: fullName.trim(),
        phone: phone.trim() || null,
        avatar_url: avatarUrl,
        updated_at: new Date().toISOString(),
      }

      const { error } = await supabase
        .from('profiles')
        .update(updates)
        .eq('id', user.id)

      if (error) throw error

      toast.success('Profile updated successfully!')
      onProfileUpdated?.(updates)
      onClose()
    } catch (err: any) {
      toast.error(err?.message || 'Failed to update profile')
    } finally {
      setSaving(false)
    }
  }

  return (
    <Dialog open={isOpen} onOpenChange={(open) => !open && onClose()}>
      <DialogContent className="sm:max-w-md rounded-3xl border-slate-200 bg-white dark:bg-slate-900 dark:border-slate-800 p-5 sm:p-6 shadow-2xl backdrop-blur-2xl">
        <DialogHeader className="pb-3 border-b border-slate-100 dark:border-slate-800/80">
          <div className="flex items-center gap-2.5">
            <div className="flex h-9 w-9 items-center justify-center rounded-xl bg-gradient-to-br from-indigo-500 to-purple-600 text-white shadow-sm shadow-indigo-500/20">
              <User className="h-5 w-5" />
            </div>
            <div>
              <DialogTitle className="text-lg font-black text-slate-900 dark:text-slate-100">
                Profile & Character Avatar
              </DialogTitle>
              <DialogDescription className="text-xs text-slate-500 dark:text-slate-400">
                Upload your photo or customize your animated character
              </DialogDescription>
            </div>
          </div>
        </DialogHeader>

        <div className="space-y-5 pt-2">
          {/* Avatar Showcase & Controls */}
          <div className="flex flex-col items-center justify-center p-4 rounded-2xl bg-gradient-to-br from-slate-50 via-indigo-50/20 to-purple-50/20 border border-slate-200/60 dark:border-slate-800/60 dark:from-slate-900/60 dark:via-slate-900/40 dark:to-indigo-950/20">
            <div className="relative mb-3">
              <UserAvatar
                avatarUrl={avatarUrl}
                name={fullName || user.email}
                gender={genderMode}
                size="2xl"
                animated={true}
                showStatus={true}
                isOnline={true}
              />

              {/* Quick camera trigger button */}
              <button
                type="button"
                onClick={() => fileInputRef.current?.click()}
                disabled={uploading}
                className="absolute -bottom-1 -right-1 flex h-8 w-8 items-center justify-center rounded-full bg-indigo-600 text-white shadow-md ring-2 ring-white hover:bg-indigo-700 hover:scale-110 active:scale-95 transition-all dark:ring-slate-900"
                title="Upload Photo"
              >
                {uploading ? <Loader2 className="h-4 w-4 animate-spin" /> : <Camera className="h-4 w-4" />}
              </button>
            </div>

            <input
              ref={fileInputRef}
              type="file"
              accept="image/jpeg,image/png,image/webp"
              className="hidden"
              onChange={handleFileChange}
            />

            {/* Avatar Status Text */}
            <div className="text-center">
              <p className="text-xs font-bold text-slate-800 dark:text-slate-200 flex items-center justify-center gap-1.5">
                {avatarUrl && !uploading ? (
                  <>
                    <ShieldCheck className="w-3.5 h-3.5 text-emerald-500" />
                    Custom Profile Photo Active
                  </>
                ) : (
                  <>
                    <Sparkles className="w-3.5 h-3.5 text-amber-500 animate-pulse" />
                    Animated {genderMode === 'auto' ? detectedGender : genderMode} Character Active
                  </>
                )}
              </p>
              <p className="text-[11px] text-slate-500 dark:text-slate-400 mt-0.5">
                {avatarUrl && !uploading
                  ? 'Your uploaded photo is visible across your classes and chat'
                  : 'Automatically animated with expressions based on your name'}
              </p>
            </div>

            {/* Action Buttons */}
            <div className="mt-3 flex items-center gap-2">
              <Button
                type="button"
                size="sm"
                variant="outline"
                onClick={() => fileInputRef.current?.click()}
                disabled={uploading}
                className="text-xs font-bold gap-1.5 rounded-xl border-indigo-200 dark:border-indigo-800 hover:bg-indigo-50 dark:hover:bg-indigo-950/60"
              >
                <UploadCloud className="h-3.5 w-3.5 text-indigo-600 dark:text-indigo-400" />
                <span>{avatarUrl ? 'Change Photo' : 'Upload Photo'}</span>
              </Button>

              {avatarUrl && (
                <Button
                  type="button"
                  size="sm"
                  variant="ghost"
                  onClick={handleRemovePhoto}
                  className="text-xs font-bold gap-1.5 text-rose-600 hover:text-rose-700 hover:bg-rose-50 dark:text-rose-400 dark:hover:bg-rose-950/50 rounded-xl"
                >
                  <Trash2 className="h-3.5 w-3.5" />
                  <span>Use Animated Character</span>
                </Button>
              )}
            </div>
          </div>

          {/* Gender / Character Selector (Always visible so users can customize persona anytime) */}
          <div className="space-y-1.5">
            <Label className="text-xs font-bold text-slate-700 dark:text-slate-300 flex items-center gap-1.5">
              <Smile className="w-3.5 h-3.5 text-indigo-500" />
              Character Persona Style
            </Label>
            <div className="grid grid-cols-3 gap-2">
              <button
                type="button"
                onClick={() => setGenderMode('auto')}
                className={`flex flex-col items-center justify-center p-2.5 rounded-xl border text-center transition-all ${
                  genderMode === 'auto'
                    ? 'border-indigo-500 bg-indigo-50/80 text-indigo-900 font-bold dark:border-indigo-600 dark:bg-indigo-950/60 dark:text-indigo-200 shadow-2xs'
                    : 'border-slate-200/80 bg-white/80 text-slate-600 hover:bg-slate-50 dark:border-slate-800 dark:bg-slate-900/60 dark:text-slate-400 text-xs'
                }`}
              >
                <span className="text-xs font-bold">Auto</span>
                <span className="text-[10px] opacity-70">From Name</span>
              </button>

              <button
                type="button"
                onClick={() => setGenderMode('male')}
                className={`flex flex-col items-center justify-center p-2.5 rounded-xl border text-center transition-all ${
                  genderMode === 'male'
                    ? 'border-blue-500 bg-blue-50/80 text-blue-900 font-bold dark:border-blue-600 dark:bg-blue-950/60 dark:text-blue-200 shadow-2xs'
                    : 'border-slate-200/80 bg-white/80 text-slate-600 hover:bg-slate-50 dark:border-slate-800 dark:bg-slate-900/60 dark:text-slate-400 text-xs'
                }`}
              >
                <span className="text-xs font-bold">Boy</span>
                <span className="text-[10px] opacity-70">Male Style</span>
              </button>

              <button
                type="button"
                onClick={() => setGenderMode('female')}
                className={`flex flex-col items-center justify-center p-2.5 rounded-xl border text-center transition-all ${
                  genderMode === 'female'
                    ? 'border-pink-500 bg-pink-50/80 text-pink-900 font-bold dark:border-pink-600 dark:bg-pink-950/60 dark:text-pink-200 shadow-2xs'
                    : 'border-slate-200/80 bg-white/80 text-slate-600 hover:bg-slate-50 dark:border-slate-800 dark:bg-slate-900/60 dark:text-slate-400 text-xs'
                }`}
              >
                <span className="text-xs font-bold">Girl</span>
                <span className="text-[10px] opacity-70">Female Style</span>
              </button>
            </div>
          </div>

          {/* Personal Info Form */}
          <div className="space-y-3">
            <div>
              <Label htmlFor="full_name" className="text-xs font-bold text-slate-700 dark:text-slate-300">
                Full Name
              </Label>
              <Input
                id="full_name"
                value={fullName}
                onChange={(e) => setFullName(e.target.value)}
                placeholder="Your full name"
                className="mt-1 rounded-xl"
              />
            </div>

            <div>
              <Label htmlFor="phone" className="text-xs font-bold text-slate-700 dark:text-slate-300">
                Phone Number (Optional)
              </Label>
              <Input
                id="phone"
                value={phone}
                onChange={(e) => setPhone(e.target.value)}
                placeholder="e.g. +91 9876543210"
                className="mt-1 rounded-xl"
              />
            </div>

            <div className="pt-1">
              <Label className="text-xs font-bold text-slate-700 dark:text-slate-300 block mb-1.5">
                Theme Appearance
              </Label>
              <ThemeToggle variant="segmented" className="w-full justify-between" />
            </div>
          </div>
        </div>

        {/* Footer */}
        <div className="flex items-center justify-end gap-2 pt-4 border-t border-slate-100 dark:border-slate-800/80 mt-2">
          <Button
            type="button"
            variant="ghost"
            onClick={onClose}
            disabled={saving}
            className="rounded-xl text-xs font-bold"
          >
            Cancel
          </Button>
          <Button
            type="button"
            onClick={handleSaveChanges}
            disabled={saving || uploading}
            className="rounded-xl text-xs font-bold gap-1.5 bg-gradient-to-r from-blue-600 to-indigo-600 text-white shadow-md shadow-indigo-500/25 hover:from-blue-700 hover:to-indigo-700"
          >
            {saving ? (
              <>
                <Loader2 className="h-3.5 w-3.5 animate-spin" />
                <span>Saving...</span>
              </>
            ) : (
              <>
                <Check className="h-3.5 w-3.5" />
                <span>Save Changes</span>
              </>
            )}
          </Button>
        </div>
      </DialogContent>
    </Dialog>
  )
}
