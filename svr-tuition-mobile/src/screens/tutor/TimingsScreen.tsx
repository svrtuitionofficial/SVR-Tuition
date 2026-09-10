import React from 'react'
import { ErrorState, Screen, SkeletonList } from '../../components/ui'
import { DailyTimingsWorkspace } from '../../components/timings/DailyTimingsWorkspace'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import type { TutorScreenProps } from '../../navigation/types'
import type { BatchOption } from '../../types/timings'

type LinkRow = { batch_id: string; batches: { id: string; name: string; subject: string; is_active: boolean } | { id: string; name: string; subject: string; is_active: boolean }[] | null }

export default function TimingsScreen(_props: TutorScreenProps<'TutorTimings'>) {
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<BatchOption[]>(async () => {
    const { data, error } = await supabase.from('batch_tutors').select('batch_id, batches:batch_id(id, name, subject, is_active)').eq('tutor_id', uid)
    if (error) throw error
    return ((data || []) as unknown as LinkRow[])
      .map((l) => (Array.isArray(l.batches) ? l.batches[0] ?? null : l.batches))
      .filter((b): b is NonNullable<typeof b> => Boolean(b && b.is_active))
      .map((b) => ({ id: b.id, name: b.name, subject: b.subject }))
  }, { cacheKey: `tutor-timings-batches:${uid}`, deps: [uid] })

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      {loading && !data ? <SkeletonList count={3} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : (
        <DailyTimingsWorkspace role="tutor" batches={data || []} createdBy={uid} />
      )}
    </Screen>
  )
}
