import { Suspense } from 'react'
import PageClient from '@/app/tutor/attendance/PageClient'
export default function Page() { return <Suspense fallback={<p>Loading…</p>}><PageClient /></Suspense> }
