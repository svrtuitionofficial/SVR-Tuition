import { Suspense } from 'react'
import PageClient from '@/app/tutor/homework/[id]/submissions/PageClient'

export default function AdminHomeworkSubmissionsPage() {
  return (
    <Suspense fallback={<p>Loading…</p>}>
      <PageClient />
    </Suspense>
  )
}
