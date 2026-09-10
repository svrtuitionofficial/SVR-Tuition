'use client'

import { useState } from 'react'
import type { ComponentProps } from 'react'
import { useRouter } from 'next/navigation'
import { LogOut, Loader2 } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { createClient } from '@/lib/supabase/client'
import { cn } from '@/lib/utils'

type SignOutButtonProps = {
  className?: string
  iconClassName?: string
  label?: string
  collapsed?: boolean
  variant?: ComponentProps<typeof Button>['variant']
  size?: ComponentProps<typeof Button>['size']
  onBeforeSignOut?: () => void
}

const SIGN_OUT_NETWORK_GRACE_MS = 700

function clearSupabaseBrowserState() {
  if (typeof window === 'undefined') return

  try {
    for (const key of Object.keys(localStorage)) {
      if (key.startsWith('sb-') || key.includes('supabase.auth')) {
        localStorage.removeItem(key)
      }
    }
  } catch {
    // Storage can be unavailable in strict/private modes.
  }

  document.cookie.split(';').forEach((cookie) => {
    const name = cookie.split('=')[0]?.trim()
    if (name?.startsWith('sb-')) {
      document.cookie = `${name}=; Max-Age=0; path=/; SameSite=Lax`
    }
  })
}

export function SignOutButton({
  className,
  iconClassName,
  label = 'Sign Out',
  collapsed = false,
  variant = 'outline',
  size = 'sm',
  onBeforeSignOut,
}: SignOutButtonProps) {
  const router = useRouter()
  const [signingOut, setSigningOut] = useState(false)

  async function handleSignOut() {
    if (signingOut) return

    setSigningOut(true)
    onBeforeSignOut?.()

    try {
      const signOutRequest = createClient().auth.signOut({ scope: 'local' }).catch(() => null)
      await Promise.race([
        signOutRequest,
        new Promise((resolve) => setTimeout(resolve, SIGN_OUT_NETWORK_GRACE_MS)),
      ])
    } catch {
      // Local cookie cleanup below is the important part for quick UI exit.
    } finally {
      clearSupabaseBrowserState()
      router.replace('/login')
      router.refresh()
    }
  }

  return (
    <Button
      type="button"
      variant={variant}
      size={size}
      onClick={handleSignOut}
      disabled={signingOut}
      className={className}
      aria-label={label}
    >
      <span className={cn('inline-flex items-center justify-center', iconClassName)}>
        {signingOut ? <Loader2 size={16} className="animate-spin" /> : <LogOut size={16} />}
      </span>
      {!collapsed && <span>{signingOut ? 'Signing out...' : label}</span>}
    </Button>
  )
}
