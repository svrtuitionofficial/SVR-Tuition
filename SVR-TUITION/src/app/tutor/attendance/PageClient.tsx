'use client'

import { useSearchParams } from 'next/navigation'
import { Users } from 'lucide-react'
import { AttendanceFilters } from '@/components/tutor/attendance/AttendanceFilters'
import { AttendanceSummaryCards } from '@/components/tutor/attendance/AttendanceSummaryCards'
import { AttendanceSaveBar } from '@/components/tutor/attendance/AttendanceSaveBar'
import { StudentAttendanceList } from '@/components/tutor/attendance/StudentAttendanceList'
import { useOfflineAttendance } from '@/hooks/use-offline-attendance'

export default function TutorAttendancePage() {
  const searchParams = useSearchParams()
  const initialBatchId = searchParams.get('batch')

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
  } = useOfflineAttendance({ initialBatchId })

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
        <AttendanceSummaryCards
          presentCount={presentCount}
          lateCount={lateCount}
          absentCount={absentCount}
          unsavedCount={unsavedStudentIds.length}
        />
      )}

      {selectedBatch && (
        <StudentAttendanceList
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
    </div>
  )
}
