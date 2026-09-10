'use client'

import { useEffect } from 'react'
import { RouteError } from '@/components/ui/route-error'

export default function GlobalError({
  error,
  reset,
}: {
  error: Error & { digest?: string }
  reset: () => void
}) {
  useEffect(() => {
    console.error('Global application error:', error)
  }, [error])

  return (
    <html lang="en">
      <body>
        <RouteError
          title="Critical application error"
          description="A critical error occurred. Please try reloading the app."
          reset={reset}
          homeHref="/login"
          homeLabel="Back to Login"
        />
      </body>
    </html>
  )
}
