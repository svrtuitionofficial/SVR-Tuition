'use client'

import React, { useState, useEffect, useMemo } from 'react'
import { cn } from '@/lib/utils'
import { detectGenderFromName, getDiceBearAvatarUrl, getInlineAnimatedCharacterSvg, CharacterGender } from '@/lib/avatar-gender'
import { Sparkles, User } from 'lucide-react'

export interface UserAvatarProps {
  avatarUrl?: string | null
  name?: string | null
  gender?: 'male' | 'female' | 'auto'
  role?: 'admin' | 'tutor' | 'student' | 'parent'
  size?: 'xs' | 'sm' | 'md' | 'lg' | 'xl' | '2xl' | 'custom'
  className?: string
  animated?: boolean
  showStatus?: boolean
  isOnline?: boolean
  onClick?: () => void
  showBadge?: boolean
  badgeIcon?: React.ReactNode
}

const SIZE_MAP = {
  xs: 'h-6 w-6 text-[10px] rounded-lg',
  sm: 'h-8 w-8 text-xs rounded-xl',
  md: 'h-10 w-10 text-sm rounded-xl',
  lg: 'h-12 w-12 text-base rounded-2xl',
  xl: 'h-16 w-16 text-xl rounded-2xl',
  '2xl': 'h-24 w-24 text-3xl rounded-3xl',
  custom: '',
}

const STATUS_SIZE_MAP = {
  xs: 'h-1.5 w-1.5 ring-1 -bottom-0.5 -right-0.5',
  sm: 'h-2 w-2 ring-1.5 -bottom-0.5 -right-0.5',
  md: 'h-2.5 w-2.5 ring-2 -bottom-0.5 -right-0.5',
  lg: 'h-3 w-3 ring-2 -bottom-0.5 -right-0.5',
  xl: 'h-4 w-4 ring-2 -bottom-1 -right-1',
  '2xl': 'h-5 w-5 ring-3 -bottom-1.5 -right-1.5',
  custom: 'h-2.5 w-2.5 ring-2 -bottom-0.5 -right-0.5',
}

export function UserAvatar({
  avatarUrl,
  name = 'Student',
  gender = 'auto',
  role = 'student',
  size = 'md',
  className,
  animated = true,
  showStatus = false,
  isOnline = true,
  onClick,
  showBadge = false,
  badgeIcon,
}: UserAvatarProps) {
  const [imageError, setImageError] = useState(false)

  // Reset error state whenever avatarUrl changes (e.g. after uploading new image)
  useEffect(() => {
    setImageError(false)
  }, [avatarUrl])

  // Resolve character gender based on name or explicit override
  const resolvedGender: CharacterGender = useMemo(() => {
    if (gender === 'male' || gender === 'female') {
      return gender
    }
    return detectGenderFromName(name)
  }, [gender, name])

  // Normalize Drive URLs & Token URLs to direct thumbnail/image links for <img> rendering
  const normalizedImageUrl = useMemo(() => {
    if (!avatarUrl) return null
    if (avatarUrl.startsWith('blob:') || avatarUrl.startsWith('data:')) return avatarUrl

    // If it's a Google Drive preview/view URL, convert to direct thumbnail stream
    const driveMatch = avatarUrl.match(/drive\.google\.com\/file\/d\/([a-zA-Z0-9_-]+)/)
    if (driveMatch && driveMatch[1]) {
      return `https://drive.google.com/thumbnail?id=${driveMatch[1]}&sz=w800`
    }
    const driveIdParam = avatarUrl.match(/drive\.google\.com\/.*[?&]id=([a-zA-Z0-9_-]+)/)
    if (driveIdParam && driveIdParam[1]) {
      return `https://drive.google.com/thumbnail?id=${driveIdParam[1]}&sz=w800`
    }
    return avatarUrl
  }, [avatarUrl])

  // Generate inline animated SVG character markup
  const rawSvg = useMemo(() => {
    return getInlineAnimatedCharacterSvg(name || 'User', resolvedGender)
  }, [name, resolvedGender])

  const initial = useMemo(() => {
    return (name || 'U').trim().charAt(0).toUpperCase()
  }, [name])

  const sizeClass = SIZE_MAP[size] || SIZE_MAP.md
  const statusSizeClass = STATUS_SIZE_MAP[size] || STATUS_SIZE_MAP.md

  const isCustomImageActive = Boolean(normalizedImageUrl && !imageError)

  return (
    <div
      onClick={onClick}
      className={cn(
        'relative inline-flex shrink-0 items-center justify-center select-none overflow-visible',
        onClick ? 'cursor-pointer' : '',
        className
      )}
    >
      <div
        className={cn(
          'relative flex items-center justify-center overflow-hidden transition-transform duration-300',
          sizeClass,
          animated ? 'hover:scale-105 active:scale-95' : '',
          isCustomImageActive
            ? 'bg-slate-100 dark:bg-slate-800 ring-2 ring-indigo-200/60 dark:ring-indigo-800/50 shadow-sm'
            : 'shadow-md ring-2 ring-indigo-100/80 dark:ring-indigo-950/80'
        )}
      >
        {isCustomImageActive ? (
          // 1. User uploaded custom image
          // eslint-disable-next-line @next/next/no-img-element
          <img
            src={normalizedImageUrl!}
            alt={name || 'User Avatar'}
            className="h-full w-full object-cover"
            onError={() => setImageError(true)}
            loading="eager"
          />
        ) : (
          // 2. Gender-based Animated Character Avatar (Rendered directly inline for 100% reliability)
          <div
            className={cn(
              'h-full w-full flex items-center justify-center pointer-events-none transition-transform duration-300 [&>svg]:w-full [&>svg]:h-full [&>svg]:block',
              animated ? 'hover:rotate-1' : ''
            )}
            dangerouslySetInnerHTML={{ __html: rawSvg }}
          />
        )}
      </div>

      {/* Online / Active Status Dot */}
      {showStatus && (
        <span
          className={cn(
            'absolute rounded-full bg-white dark:bg-slate-950 ring-white dark:ring-slate-950 flex items-center justify-center z-10',
            statusSizeClass
          )}
          title={isOnline ? 'Online' : 'Offline'}
        >
          <span
            className={cn(
              'h-full w-full rounded-full',
              isOnline ? 'bg-emerald-500 animate-pulse' : 'bg-slate-400'
            )}
          />
        </span>
      )}

      {/* Optional Badge Overlay (e.g. edit pencil, role icon, sparkles) */}
      {showBadge && (
        <span className="absolute -bottom-1 -right-1 flex h-5 w-5 items-center justify-center rounded-full bg-indigo-600 text-white shadow-md ring-2 ring-white dark:ring-slate-950 text-[10px] z-10">
          {badgeIcon || <Sparkles className="h-3 w-3" />}
        </span>
      )}
    </div>
  )
}
