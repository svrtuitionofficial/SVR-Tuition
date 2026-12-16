'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { Users } from 'lucide-react'
import { toast } from 'sonner'
import { AttendanceFilters } from '@/components/tutor/attendance/AttendanceFilters'
import { AttendanceSummaryCards } from '@/components/tutor/attendance/AttendanceSummaryCards'
import { AttendanceSaveBar } from '@/components/tutor/attendance/AttendanceSaveBar'
import { AbsentAlertDialog } from '@/components/tutor/attendance/AbsentAlertDialog'
import { StudentAttendanceList } from '@/components/tutor/attendance/StudentAttendanceList'
import { useOfflineAttendance, type StudentAttendance } from '@/hooks/use-offline-attendance'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { absentAlertKey, pushAbsenceAlert, readAlerted, readAutoNotify, rememberAlerted, writeAutoNotify } from '@/lib/attendance-alerts'
import { createClient } from '@/lib/supabase/client'
import { getTodayIST } from '@/lib/date-utils'
import { MultiDayAttendance } from '@/components/tutor/attendance/MultiDayAttendance'

type AlertPrompt = { absentees: StudentAttendance[]; alertKey: string; date: string; batchName: string }

export default function TutorAttendancePage() {
  const searchParams = useSearchParams()
  const initialBatchId = searchParams.get('batch')
  const preset = searchParams.get('preset')
  const supabase = useMemo(() => createClient(), [])

  const [userId, setUserId] = useState<string | null>(null)
  const [autoNotify, setAutoNotify] = useState(false)
  const [alertPrompt, setAlertPrompt] = useState<AlertPrompt | null>(null)
  // Absentee ids whose auto alert is in flight: a quick re-save must not alert the same family twice.
  const alertsInFlight = useRef(new Set<string>()).current

  useEffect(() => {
    supabase.auth.getUser().then(({ data }: { data: { user: { id: string } | null } }) => {
      if (!data.user) return
      setUserId(data.user.id)
      setAutoNotify(readAutoNotify(data.user.id))
    })
  }, [supabase])

  const autoNotifyRef = useRef(autoNotify)
  useEffect(() => {
    autoNotifyRef.current = autoNotify
  }, [autoNotify])
  const batchesRef = useRef<{ id: string; name: string }[]>([])

  // Absentee alert: after saving today's sheet, offer 1-tap WhatsApp / push to each absent student's family (once per student per day).
  const onSaved = useCallback(
    async (list: StudentAttendance[], batchId: string, date: string) => {
      if (date !== getTodayIST()) return
      const alertKey = absentAlertKey(batchId, date)
      const done = readAlerted(alertKey)
      const absentees = list.filter((s) => s.status === 'absent' && !done.has(s.id) && !alertsInFlight.has(s.id))
      if (!absentees.length) return
      const batchName = batchesRef.current.find((b) => b.id === batchId)?.name || 'class'
      if (autoNotifyRef.current) {
        for (const s of absentees) alertsInFlight.add(s.id)
        const sent: string[] = []
        let lastError = ''
        await Promise.all(
          absentees.map(async (s) => {
            try {
              await pushAbsenceAlert(s, date, batchName)
              sent.push(s.id)
            } catch (e) {
              lastError = e instanceof Error && e.message ? e.message : 'Request failed'
            }
          })
        )
        if (sent.length) rememberAlerted(alertKey, sent)
        for (const s of absentees) alertsInFlight.delete(s.id)
        if (sent.length) toast.success(`Absence alert sent to ${sent.length} famil${sent.length === 1 ? 'y' : 'ies'}`)
        const failed = absentees.length - sent.length
        if (failed > 0) toast.error(`Could not alert ${failed} famil${failed === 1 ? 'y' : 'ies'}`, { description: lastError })
        return
      }
      setAlertPrompt({ absentees, alertKey, date, batchName })
    },
    [alertsInFlight]
  )

  const {
    today,
    batches,
    selectedBatch,
    setSelectedBatch,
    selectedDate,
    setSelectedDate,
    students,
    filteredStudents,
    filteredStudentIds,
    selectedStudentIds,
    selectedStudentSet,
    unsavedStudentIds,
    unsavedStudentSet,
    searchQuery,
    setSearchQuery,
    statusFilter,
    setStatusFilter,
    lastSavedAt,
    pendingSync,
    syncFailure,
    loading,
    saving,
    presentCount,
    absentCount,
    lateCount,
    allVisibleStudentsSelected,
    selectedVisibleCount,
    hasUnsavedChanges,
    canSave,
    updateAttendance,
    toggleStudentSelection,
    toggleSelectAllVisibleStudents,
    clearSelection,
    applyBulkStatus,
    discardChanges,
    saveAttendance,
    refresh,
  } = useOfflineAttendance({ initialBatchId, preset, onSaved })

  useEffect(() => {
    batchesRef.current = batches
  }, [batches])
  useOnlineSync(refresh)

  function setAutoNotifyPref(on: boolean) {
    setAutoNotify(on)
    if (userId) writeAutoNotify(userId, on)
  }

  return (
    <div className="space-y-4 pb-24 lg:space-y-6 lg:pb-8">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-emerald-50 via-white to-slate-100 p-5 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950 lg:p-6">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-emerald-500/10 blur-3xl" />
        <div className="absolute -left-8 -bottom-8 h-32 w-32 rounded-full bg-sky-500/10 blur-3xl" />
        <div className="relative">
          <div className="mb-2 inline-flex items-center gap-2 rounded-full border border-emerald-200 bg-white/80 px-3 py-1 text-xs font-semibold tracking-wide text-emerald-700 dark:border-emerald-900/50 dark:bg-slate-900/70 dark:text-emerald-300">
            <Users className="h-3.5 w-3.5" />
            Attendance Workspace V2
          </div>
          <h1 className="text-2xl font-semibold tracking-tight text-slate-900 dark:text-slate-100 lg:text-3xl">Mark Attendance</h1>
          <p className="mt-2 text-sm text-slate-600 dark:text-slate-300 lg:text-base">
            Update full class rosters quickly with row-level controls, selected bulk actions, and a sticky save state.
          </p>
        </div>
      </section>

      {batches.length === 0 && !loading ? (
        <div className="flex flex-col items-center rounded-2xl border border-dashed border-border py-12 text-center">
          <Users className="mb-3 h-7 w-7 text-muted-foreground" />
          <p className="font-semibold">No batches assigned yet</p>
          <p className="mt-1 text-sm text-muted-foreground">Ask an admin to link you to a batch first.</p>
        </div>
      ) : (
        <>
          <AttendanceFilters
            batches={batches}
            selectedBatch={selectedBatch}
            onSelectBatch={setSelectedBatch}
            selectedDate={selectedDate}
            onSelectDate={setSelectedDate}
            maxDate={today}
            searchQuery={searchQuery}
            onSearchQueryChange={setSearchQuery}
            statusFilter={statusFilter}
            onStatusFilterChange={setStatusFilter}
            filteredCount={filteredStudents.length}
            totalCount={students.length}
            selectedCount={selectedStudentIds.length}
            onClearSelection={clearSelection}
          />

          {selectedBatch && students.length > 0 && (
            <MultiDayAttendance key={selectedBatch} batchId={selectedBatch} students={selectedStudentIds.length ? students.filter(s => selectedStudentSet.has(s.id)) : students} today={today} onSaved={refresh} />
          )}

          {selectedBatch && students.length > 0 && (
            <AttendanceSummaryCards
              presentCount={presentCount}
              lateCount={lateCount}
              absentCount={absentCount}
              unsavedCount={unsavedStudentIds.length}
            />
          )}

          {selectedBatch && (
            <StudentAttendanceList
              autoNotify={autoNotify}
              onAutoNotifyChange={setAutoNotifyPref}
              loading={loading}
              students={students}
              filteredStudents={filteredStudents}
              filteredStudentIds={filteredStudentIds}
              selectedStudentIds={selectedStudentIds}
              selectedStudentSet={selectedStudentSet}
              unsavedStudentSet={unsavedStudentSet}
              selectedVisibleCount={selectedVisibleCount}
              allVisibleStudentsSelected={allVisibleStudentsSelected}
              onToggleSelectAllVisible={toggleSelectAllVisibleStudents}
              onApplyBulkStatus={applyBulkStatus}
              onToggleStudentSelection={toggleStudentSelection}
              onUpdateAttendance={updateAttendance}
            />
          )}

          {selectedBatch && students.length > 0 && (
            <AttendanceSaveBar
              presentCount={presentCount}
              lateCount={lateCount}
              absentCount={absentCount}
              hasUnsavedChanges={hasUnsavedChanges}
              unsavedCount={unsavedStudentIds.length}
              saving={saving}
              pendingSync={pendingSync}
              syncFailure={syncFailure}
              lastSavedAt={lastSavedAt}
              onDiscard={discardChanges}
              onSave={saveAttendance}
              canSave={canSave}
            />
          )}

          {selectedBatch && students.length > 0 && (
            <div className="h-48 lg:hidden" />
          )}
        </>
      )}

      <AbsentAlertDialog
        open={!!alertPrompt}
        absentees={alertPrompt?.absentees ?? []}
        alertKey={alertPrompt?.alertKey ?? ''}
        date={alertPrompt?.date ?? ''}
        batchName={alertPrompt?.batchName ?? 'class'}
        onClose={() => setAlertPrompt(null)}
      />
    </div>
  )
}
