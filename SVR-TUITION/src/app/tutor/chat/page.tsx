import { Suspense } from 'react'
import PageClient from './PageClient'

export default function TutorChatPage() {
  return (
    <Suspense fallback={null}>
      <PageClient />
    </Suspense>
  )
}
