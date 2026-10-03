import { Suspense } from 'react'
import PageClient from './PageClient'

export default function TutorMaterialsPage() {
  return (
    <Suspense fallback={null}>
      <PageClient />
    </Suspense>
  )
}
