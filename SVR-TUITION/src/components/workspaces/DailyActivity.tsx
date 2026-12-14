'use client'

import { useEffect } from 'react'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'

export function DailyActivity({ studentId }: { studentId: string }) {
  useEffect(() => {
    let pending = false
    async function record() {
      if (pending || !navigator.onLine || document.visibilityState === 'hidden') return
      const day = getTodayIST()
      const key = `svr:engagement:day:${studentId}`
      try { if (localStorage.getItem(key) === day) return } catch { /* storage unavailable */ }
      pending = true
      try {
        const { error } = await createClient().rpc('record_daily_activity')
        if (!error) localStorage.setItem(key, day)
      } catch {
        // An offline or storage failure should leave the dashboard usable.
      } finally {
        pending = false
      }
    }
    void record()
    document.addEventListener('visibilitychange', record)
    window.addEventListener('online', record)
    return () => {
      document.removeEventListener('visibilitychange', record)
      window.removeEventListener('online', record)
    }
  }, [studentId])
  return null
}
