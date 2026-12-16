import { Suspense } from 'react'
import PageClient from '@/app/tutor/homework/PageClient'

export default function AdminHomeworkPage() {
  return (
    <Suspense fallback={<p>Loading…</p>}>
      <PageClient />
    </Suspense>
  )
}
