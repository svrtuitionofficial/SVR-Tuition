'use client'

import { useEffect } from 'react'
import { RouteError } from '@/components/ui/route-error'

export default function ParentError({
  error,
  reset,
}: {
  error: Error & { digest?: string }
  reset: () => void
}) {
  useEffect(() => {
    console.error('Parent route error:', error)
  }, [error])

  return (
    <RouteError
      title="Parent portal error"
      description="We could not load this parent page right now."
      reset={reset}
      homeHref="/parent"
      homeLabel="Back to Dashboard"
    />
  )
}
