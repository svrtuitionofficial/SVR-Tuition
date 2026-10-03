import { Suspense } from 'react'
import PageClient from '../PageClient'

/** Deep link from a push / the Flutter app: `/student/chat/<tutorId>?name=&email=` opens that thread. */
export default async function StudentChatThreadPage({ params }: { params: Promise<{ tutorId: string }> }) {
  const { tutorId } = await params
  return (
    <Suspense fallback={null}>
      <PageClient initialPeerId={tutorId} />
    </Suspense>
  )
}
