import { Suspense } from 'react'
import PageClient from '@/app/tutor/chat/PageClient'
export default function Page() { return <Suspense fallback={<p>Loading…</p>}><PageClient /></Suspense> }
