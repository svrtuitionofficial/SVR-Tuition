import { Suspense } from 'react'
import PageClient from './PageClient'

export default function StudentPaymentsPage() {
  // `?pay=<id>` is read with useSearchParams, which needs a Suspense boundary.
  return (
    <Suspense fallback={null}>
      <PageClient />
    </Suspense>
  )
}
