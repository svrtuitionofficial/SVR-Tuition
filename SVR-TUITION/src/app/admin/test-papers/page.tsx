import { Suspense } from 'react'
import PageClient from '@/app/tutor/test-papers/PageClient'

export default function AdminTestPapersPage() {
  return (
    <Suspense fallback={<p>Loading…</p>}>
      <PageClient />
    </Suspense>
  )
}
