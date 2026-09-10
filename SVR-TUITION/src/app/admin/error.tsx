'use client'

import { useEffect } from 'react'
import { RouteError } from '@/components/ui/route-error'

export default function AdminError({
  error,
  reset,
}: {
  error: Error & { digest?: string }
  reset: () => void
}) {
  useEffect(() => {
    console.error('Admin route error:', error)
  }, [error])

  return (
    <RouteError
      title="Admin portal error"
      description="We could not load this admin page right now."
      reset={reset}
      homeHref="/admin"
      homeLabel="Back to Dashboard"
    />
  )
}
