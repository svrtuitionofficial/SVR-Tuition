import { Suspense } from 'react'
import PageClient from './PageClient'

export default function TutorFeesPage() {
  return (
    <Suspense fallback={null}>
      <PageClient />
    </Suspense>
  )
}
