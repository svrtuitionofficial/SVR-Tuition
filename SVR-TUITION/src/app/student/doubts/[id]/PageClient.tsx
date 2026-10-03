'use client'

import { useParams } from 'next/navigation'
import DoubtThread from '@/components/doubts/DoubtThread'

export default function DoubtThreadClient() {
  const params = useParams<{ id: string }>()
  const id = typeof params?.id === 'string' ? params.id : ''
  return <DoubtThread role="student" id={id} />
}
