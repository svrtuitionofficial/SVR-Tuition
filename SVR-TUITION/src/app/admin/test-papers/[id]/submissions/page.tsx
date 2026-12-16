import { Suspense } from 'react'
import PageClient from '@/app/tutor/test-papers/[id]/submissions/PageClient'

export default function AdminTestPaperSubmissionsPage() {
  return (
    <Suspense fallback={<p>Loading…</p>}>
      <PageClient />
    </Suspense>
  )
}
