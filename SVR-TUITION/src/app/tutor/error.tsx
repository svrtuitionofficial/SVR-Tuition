'use client'

import { useEffect } from 'react'
import { RouteError } from '@/components/ui/route-error'

export default function TutorError({
  error,
  reset,
}: {
  error: Error & { digest?: string }
  reset: () => void
}) {
  useEffect(() => {
    console.error('Tutor route error:', error)
  }, [error])

  return (
    <RouteError
      title="Tutor portal error"
      description="We could not load this tutor page right now."
      reset={reset}
      homeHref="/tutor"
      homeLabel="Back to Dashboard"
    />
  )
}
