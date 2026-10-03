import { Suspense } from 'react'
import PageClient from '../PageClient'

/** Deep link from a push / the Flutter app: `/tutor/chat/<studentId>?name=&email=` opens that thread. */
export default async function TutorChatThreadPage({ params }: { params: Promise<{ studentId: string }> }) {
  const { studentId } = await params
  return (
    <Suspense fallback={null}>
      <PageClient initialPeerId={studentId} />
    </Suspense>
  )
}
