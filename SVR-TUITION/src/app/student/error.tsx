'use client'

import { useEffect } from 'react'
import { RouteError } from '@/components/ui/route-error'

export default function StudentError({
  error,
  reset,
}: {
  error: Error & { digest?: string }
  reset: () => void
}) {
  useEffect(() => {
    console.error('Student route error:', error)
  }, [error])

  return (
    <RouteError
      title="Student portal error"
      description="We could not load this student page right now."
      reset={reset}
      homeHref="/student"
      homeLabel="Back to Dashboard"
    />
  )
}
