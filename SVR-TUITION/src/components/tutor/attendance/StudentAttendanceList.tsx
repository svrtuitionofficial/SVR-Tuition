import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { BellRing, Calendar, Check, Clock, X } from 'lucide-react'
import { Switch } from '@/components/ui/switch'
import { AttendanceStatus } from '@/types/database'
import { StudentAttendance } from '@/hooks/use-offline-attendance'

interface StudentAttendanceListProps {
  /** Per-tutor "Auto-notify absentee families" toggle (undefined hides the row). */
  autoNotify?: boolean
  onAutoNotifyChange?: (on: boolean) => void
  loading: boolean
  students: StudentAttendance[]
  filteredStudents: StudentAttendance[]
  filteredStudentIds: string[]
  selectedStudentIds: string[]
  selectedStudentSet: ReadonlySet<string>
  unsavedStudentSet: ReadonlySet<string>
  selectedVisibleCount: number
  allVisibleStudentsSelected: boolean
  onToggleSelectAllVisible: () => void
  onApplyBulkStatus: (status: AttendanceStatus, target: 'selected' | 'visible' | 'all') => void
  onToggleStudentSelection: (studentId: string) => void
  onUpdateAttendance: (studentId: string, status: AttendanceStatus) => void
}

export function StudentAttendanceList({
  autoNotify,
  onAutoNotifyChange,
  loading,
  students,
  filteredStudents,
  filteredStudentIds,
  selectedStudentIds,
  selectedStudentSet,
  unsavedStudentSet,
  selectedVisibleCount,
  allVisibleStudentsSelected,
  onToggleSelectAllVisible,
  onApplyBulkStatus,
  onToggleStudentSelection,
  onUpdateAttendance,
}: StudentAttendanceListProps) {
  return (
    <Card>
      <CardHeader className="flex flex-col gap-3 p-4 lg:p-6">
        <CardTitle className="flex items-center gap-2 text-base lg:text-lg">
          <Calendar className="h-4 w-4 lg:h-5 lg:w-5" />
          Students ({filteredStudents.length})
        </CardTitle>

        {autoNotify !== undefined && onAutoNotifyChange ? (
          <label className="flex min-h-11 cursor-pointer items-center gap-3">
            <BellRing className="h-[18px] w-[18px] shrink-0 text-muted-foreground" />
            <span className="min-w-0 flex-1">
              <span className="block text-sm font-medium">Auto-notify absentee families</span>
              <span className="block text-xs text-muted-foreground">After saving today&apos;s sheet, absent students&apos; parents get a push alert automatically.</span>
            </span>
            <Switch checked={autoNotify} onCheckedChange={onAutoNotifyChange} aria-label="Auto-notify absentee families" />
          </label>
        ) : null}

        <div className="flex flex-wrap gap-2">
          <Button
            variant="outline"
            size="sm"
            onClick={onToggleSelectAllVisible}
            disabled={filteredStudentIds.length === 0}
            className="text-xs lg:text-sm"
          >
            {allVisibleStudentsSelected ? 'Unselect Visible' : 'Select Visible'}
          </Button>
          <Button
            variant="outline"
            size="sm"
            onClick={() => onApplyBulkStatus('present', 'all')}
            className="text-xs lg:text-sm"
          >
            All Present
          </Button>
          <Button
            variant="outline"
            size="sm"
            onClick={() => onApplyBulkStatus('absent', 'all')}
            className="text-xs lg:text-sm"
          >
            All Absent
          </Button>
          <Button
            variant="outline"
            size="sm"
            onClick={() => onApplyBulkStatus('present', 'selected')}
            className="text-xs lg:text-sm"
          >
            Selected Present
          </Button>
          <Button
            variant="outline"
            size="sm"
            onClick={() => onApplyBulkStatus('late', 'selected')}
            className="text-xs lg:text-sm"
          >
            Selected Late
          </Button>
          <Button
            variant="outline"
            size="sm"
            onClick={() => onApplyBulkStatus('absent', 'selected')}
            className="text-xs lg:text-sm"
          >
            Selected Absent
          </Button>
        </div>
      </CardHeader>

      <CardContent className="p-4 pt-0 lg:p-6 lg:pt-0">
        {selectedStudentIds.length > 0 || selectedVisibleCount > 0 ? (
          <div className="mb-3 rounded-xl border border-indigo-200/70 bg-indigo-50/70 px-3 py-2 text-xs text-indigo-700 dark:border-indigo-900/50 dark:bg-indigo-950/20 dark:text-indigo-300 lg:text-sm">
            {selectedStudentIds.length} selected overall, {selectedVisibleCount} in current view
          </div>
        ) : null}

        {loading ? (
          <div className="text-center py-6 lg:py-8">Loading...</div>
        ) : students.length === 0 ? (
          <div className="text-center py-6 lg:py-8 text-gray-500 text-sm lg:text-base">
            No students enrolled in this batch
          </div>
        ) : filteredStudents.length === 0 ? (
          <div className="rounded-xl border border-dashed border-slate-300 p-6 text-center text-sm text-slate-500 dark:border-slate-700 dark:text-slate-400">
            No students match the current search and status filters.
          </div>
        ) : (
          <div className="space-y-2">
            {filteredStudents.map((student) => {
              const isSelected = selectedStudentSet.has(student.id)
              const isUnsaved = unsavedStudentSet.has(student.id)

              return (
                <div
                  key={student.id}
                  className={`flex items-center justify-between gap-3 rounded-xl border p-2.5 transition-colors lg:p-3 ${
                    isSelected
                      ? 'border-indigo-300 bg-indigo-50/60 dark:border-indigo-900/50 dark:bg-indigo-950/20'
                      : 'border-slate-200 dark:border-slate-800'
                  }`}
                >
                  <div className="flex items-center gap-2 min-w-0 flex-1">
                    <input
                      type="checkbox"
                      checked={isSelected}
                      onChange={() => onToggleStudentSelection(student.id)}
                      className="h-4 w-4 rounded border-gray-300 text-indigo-600 focus:ring-indigo-500"
                      aria-label={`Select ${student.full_name || student.email}`}
                    />
                    <div className="min-w-0 flex-1">
                      <p className="truncate text-sm font-medium lg:text-base">{student.full_name || 'No name'}</p>
                      <p className="truncate text-xs text-gray-500 lg:text-sm">{student.email}</p>
                      <div className="mt-1 flex items-center gap-2">
                        <span
                          className={`rounded-full px-2 py-0.5 text-[11px] font-semibold uppercase tracking-wide ${
                            student.status === 'present'
                              ? 'bg-green-100 text-green-700 dark:bg-green-900/40 dark:text-green-300'
                              : student.status === 'late'
                                ? 'bg-amber-100 text-amber-700 dark:bg-amber-900/40 dark:text-amber-300'
                                : 'bg-red-100 text-red-700 dark:bg-red-900/40 dark:text-red-300'
                          }`}
                        >
                          {student.status}
                        </span>
                        {isUnsaved ? (
                          <span className="text-[11px] font-medium text-indigo-600 dark:text-indigo-300">Unsaved</span>
                        ) : null}
                      </div>
                    </div>
                  </div>
                  <div className="flex gap-1.5 lg:gap-2 shrink-0">
                    <button
                      onClick={() => onUpdateAttendance(student.id, 'present')}
                      className={`p-2 lg:p-2 rounded-lg transition-colors ${
                        student.status === 'present'
                          ? 'bg-green-500 text-white'
                          : 'bg-gray-100 dark:bg-gray-700 hover:bg-green-100'
                      }`}
                      aria-label={`Mark ${student.full_name || student.email} present`}
                    >
                      <Check className="h-4 w-4 lg:h-5 lg:w-5" />
                    </button>
                    <button
                      onClick={() => onUpdateAttendance(student.id, 'late')}
                      className={`p-2 lg:p-2 rounded-lg transition-colors ${
                        student.status === 'late'
                          ? 'bg-amber-500 text-white'
                          : 'bg-gray-100 dark:bg-gray-700 hover:bg-amber-100'
                      }`}
                      aria-label={`Mark ${student.full_name || student.email} late`}
                    >
                      <Clock className="h-4 w-4 lg:h-5 lg:w-5" />
                    </button>
                    <button
                      onClick={() => onUpdateAttendance(student.id, 'absent')}
                      className={`p-2 lg:p-2 rounded-lg transition-colors ${
                        student.status === 'absent'
                          ? 'bg-red-500 text-white'
                          : 'bg-gray-100 dark:bg-gray-700 hover:bg-red-100'
                      }`}
                      aria-label={`Mark ${student.full_name || student.email} absent`}
                    >
                      <X className="h-4 w-4 lg:h-5 lg:w-5" />
                    </button>
                  </div>
                </div>
              )
            })}
          </div>
        )}
      </CardContent>
    </Card>
  )
}
