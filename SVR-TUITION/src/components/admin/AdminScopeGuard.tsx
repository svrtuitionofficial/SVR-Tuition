'use client'

import React, { useEffect } from 'react'
import { usePathname, useRouter } from 'next/navigation'
import { useAdminScope } from '@/hooks/use-admin-scope'
import { adminCanOpen } from '@/lib/admin-scope'

/**
 * Sub-admin workspace scope (port of the Flutter router redirect): areas outside the
 * signed-in admin's `admin_scopes` land on the admin home. Full admins (null scope) pass through.
 */
export function AdminScopeGuard({ children }: { children: React.ReactNode }) {
  const scope = useAdminScope()
  const pathname = usePathname()
  const router = useRouter()
  const blocked = !!pathname && !adminCanOpen(scope, pathname)

  useEffect(() => {
    if (blocked) router.replace('/admin')
  }, [blocked, router])

  if (blocked) return null
  return <>{children}</>
}
