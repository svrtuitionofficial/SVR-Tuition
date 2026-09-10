import React from 'react'
import { ErrorState, Screen, SkeletonList } from '../../components/ui'
import { DailyTimingsWorkspace } from '../../components/timings/DailyTimingsWorkspace'
import { useAuth } from '../../auth/AuthProvider'
import { useAsyncData } from '../../hooks/useAsyncData'
import { supabase } from '../../lib/supabase'
import type { AdminScreenProps } from '../../navigation/types'
import type { BatchOption } from '../../types/timings'

export default function TimingsScreen(_props: AdminScreenProps<'AdminTimings'>) {
  const { profile } = useAuth()
  const uid = profile!.id
  const { data, loading, refreshing, error, refresh, refetch } = useAsyncData<BatchOption[]>(async () => {
    const { data, error } = await supabase.from('batches').select('id, name, subject, capacity, is_active').eq('is_active', true).order('name', { ascending: true })
    if (error) throw error
    return (data || []).map((b) => ({ id: b.id, name: b.name, subject: b.subject }))
  }, { cacheKey: 'admin-timings-batches' })

  return (
    <Screen refreshing={refreshing} onRefresh={refresh}>
      {loading && !data ? <SkeletonList count={3} /> : error && !data ? <ErrorState error={error} onRetry={refetch} /> : (
        <DailyTimingsWorkspace role="admin" batches={data || []} createdBy={uid} />
      )}
    </Screen>
  )
}
