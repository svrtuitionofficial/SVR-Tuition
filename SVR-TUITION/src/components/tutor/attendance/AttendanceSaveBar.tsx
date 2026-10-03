import { AlertCircle, Save } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { formatSavedAt } from '@/hooks/use-offline-attendance'

interface AttendanceSaveBarProps {
  presentCount: number
  lateCount: number
  absentCount: number
  hasUnsavedChanges: boolean
  unsavedCount: number
  saving: boolean
  pendingSync: boolean
  syncFailure: boolean
  lastSavedAt: string | null
  onDiscard: () => void
  onSave: () => void
  canSave: boolean
}

export function AttendanceSaveBar({
  presentCount,
  lateCount,
  absentCount,
  hasUnsavedChanges,
  unsavedCount,
  saving,
  pendingSync,
  syncFailure,
  lastSavedAt,
  onDiscard,
  onSave,
  canSave,
}: AttendanceSaveBarProps) {
  return (
    <div className="fixed bottom-[calc(4rem+env(safe-area-inset-bottom))] left-0 right-0 z-40 border-t border-slate-200 bg-white/95 p-3 backdrop-blur dark:border-slate-800 dark:bg-slate-900/95 lg:static lg:border-0 lg:bg-transparent lg:p-0 md:bottom-0">
      <div className="mx-auto flex max-w-5xl flex-col gap-3 rounded-2xl border border-slate-200 bg-white p-3 shadow-sm dark:border-slate-700 dark:bg-slate-950/80 lg:flex-row lg:items-center lg:justify-between lg:p-4">
        {/* Live tally so the tutor sees the sheet's shape without scrolling back to the summary cards. */}
        <div className="flex flex-wrap gap-x-4 gap-y-0.5 text-xs" aria-label={`${presentCount} present, ${lateCount} late, ${absentCount} absent`}>
          {(
            [
              { n: presentCount, label: 'present', dot: 'bg-green-500' },
              { n: lateCount, label: 'late', dot: 'bg-amber-500' },
              { n: absentCount, label: 'absent', dot: 'bg-red-500' },
            ] as const
          ).map((t) => (
            <span key={t.label} className="inline-flex items-center gap-1">
              <span className={`h-2 w-2 rounded-full ${t.dot}`} />
              <span className="font-semibold tabular-nums">{t.n}</span>
              <span className="text-slate-500 dark:text-slate-400">{t.label}</span>
            </span>
          ))}
        </div>
        <div className="flex items-start gap-2">
          <AlertCircle className={`mt-0.5 h-4 w-4 ${hasUnsavedChanges ? 'text-amber-500' : 'text-emerald-500'}`} />
          <div className="text-xs text-slate-600 dark:text-slate-300 lg:text-sm">
            <p className="font-medium text-slate-900 dark:text-slate-100">
              {syncFailure
                ? 'Sync failed - please review and retry'
                : hasUnsavedChanges
                  ? `${unsavedCount} unsaved change${unsavedCount === 1 ? '' : 's'}`
                  : 'All changes are saved'}
            </p>
            <p>{formatSavedAt(lastSavedAt, pendingSync, syncFailure)}</p>
          </div>
        </div>
        <div className="flex gap-2">
          <Button
            variant="outline"
            size="sm"
            onClick={onDiscard}
            disabled={!hasUnsavedChanges || saving}
            className="flex-1 lg:flex-none"
          >
            Discard
          </Button>
          <Button
            size="sm"
            onClick={onSave}
            disabled={!canSave || saving}
            className="flex-1 lg:flex-none"
          >
            <Save className="h-4 w-4" />
            {saving
              ? 'Saving...'
              : hasUnsavedChanges
                ? `Save ${unsavedCount}`
                : syncFailure
                  ? 'Retry Save'
                  : pendingSync
                    ? 'Queued'
                    : 'Saved'}
          </Button>
        </div>
      </div>
    </div>
  )
}
