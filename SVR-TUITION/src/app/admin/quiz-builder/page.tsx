import { Suspense } from 'react'
import PageClient from '@/app/tutor/quiz-builder/PageClient'
export default function Page() { return <Suspense fallback={<p>Loading…</p>}><PageClient /></Suspense> }
