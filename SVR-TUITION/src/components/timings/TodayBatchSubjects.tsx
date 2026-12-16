'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'
import type { TuitionTiming } from '@/types/database'

type Plan = TuitionTiming & { batches: { name: string } | null }

export function TodayBatchSubjects({ studentId }: { studentId?: string }) {
  const supabase = useMemo(() => createClient(), [])
  const [plans, setPlans] = useState<Plan[]>([])
  const [error, setError] = useState('')

  const load = useCallback(async () => {
    if (typeof document !== 'undefined' && document.visibilityState !== 'visible') return
    let targetId = studentId
    if (!targetId) {
      const { data: authData } = await supabase.auth.getUser()
      targetId = authData.user?.id
    }
    if (!targetId) {
      setPlans([])
      return
    }
    const { data: enrollments, error: enrollError } = await supabase
      .from('enrollments')
      .select('batch_id')
      .eq('student_id', targetId)
      .eq('is_active', true)

    if (enrollError) {
      setError('Could not refresh today’s subjects.')
      return
    }

    const batchIds = [...new Set((enrollments || []).map((e: { batch_id: string }) => e.batch_id).filter(Boolean))]
    if (batchIds.length === 0) {
      setPlans([])
      setError('')
      return
    }

    const { data, error: timingError } = await supabase
      .from('tuition_timings')
      .select('*, batches(name)')
      .eq('date', getTodayIST())
      .in('batch_id', batchIds)

    if (timingError) {
      setError('Could not refresh today’s subjects.')
      return
    }
    setError('')
    setPlans((data || []) as Plan[])
  }, [supabase, studentId])

  useEffect(() => {
    void load()
    const onVis = () => {
      if (document.visibilityState === 'visible') void load()
    }
    document.addEventListener('visibilitychange', onVis)
    const channel = supabase
      .channel(`today-batch-subjects:${studentId || 'self'}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'tuition_timings' }, () => {
        void load()
      })
      .subscribe()

    return () => {
      document.removeEventListener('visibilitychange', onVis)
      void supabase.removeChannel(channel)
    }
  }, [supabase, studentId, load])

  if (!error && plans.length === 0) return null

  return (
    <div className="mb-3 space-y-2">
      {error && (
        <p role="status" className="text-xs text-amber-700 dark:text-amber-300">
          {error}
        </p>
      )}
      {plans.map((p) => (
        <div key={p.id} className="rounded-xl border border-emerald-200/70 bg-white/80 p-3 text-sm dark:border-emerald-800/40 dark:bg-slate-900/70">
          <p className="font-semibold text-slate-900 dark:text-slate-100">{p.batches?.name || 'Your batch'}</p>
          {p.is_holiday ? (
            <p className="text-xs text-rose-600 dark:text-rose-400">Holiday: {p.holiday_reason || 'No class'}</p>
          ) : (
            <div className="mt-1 space-y-0.5 text-xs text-slate-700 dark:text-slate-300">
              {p.morning_active && (
                <p>
                  <span className="font-semibold text-amber-700 dark:text-amber-400">Morning</span> · {p.morning_start_time}–{p.morning_end_time}:{' '}
                  <span className="font-semibold">{p.morning_subject || 'Subject not set'}</span>
                  {p.morning_notes && ` · ${p.morning_notes}`}
                </p>
              )}
              {p.evening_active && (
                <p>
                  <span className="font-semibold text-indigo-700 dark:text-indigo-400">Evening</span> · {p.evening_start_time}–{p.evening_end_time}:{' '}
                  <span className="font-semibold">{p.evening_subject || 'Subject not set'}</span>
                  {p.evening_notes && ` · ${p.evening_notes}`}
                </p>
              )}
            </div>
          )}
        </div>
      ))}
    </div>
  )
}
