import { Suspense } from 'react'
import PageClient from '@/app/tutor/chat/PageClient'

export default async function AdminChatThreadPage({ params }: { params: Promise<{ studentId: string }> }) {
  const { studentId } = await params
  return (
    <Suspense fallback={null}>
      <PageClient initialPeerId={studentId} />
    </Suspense>
  )
}
