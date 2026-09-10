'use client'

import { useEffect } from 'react'
import { RouteError } from '@/components/ui/route-error'

export default function AppError({
  error,
  reset,
}: {
  error: Error & { digest?: string }
  reset: () => void
}) {
  useEffect(() => {
    console.error('Application segment error:', error)
  }, [error])

  return (
    <RouteError
      title="Something went wrong"
      description="An unexpected issue occurred while loading this page."
      reset={reset}
      homeHref="/"
      homeLabel="Go to Home"
    />
  )
}
