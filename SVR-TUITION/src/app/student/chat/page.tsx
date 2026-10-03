import { Suspense } from 'react'
import PageClient from './PageClient'

export default function StudentChatPage() {
  return (
    <Suspense fallback={null}>
      <PageClient />
    </Suspense>
  )
}
