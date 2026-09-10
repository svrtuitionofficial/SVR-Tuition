import { Card, CardContent } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Filter, RefreshCcw, Search } from 'lucide-react'
import { Batch } from '@/types/database'
import { AttendanceFilter } from '@/hooks/use-offline-attendance'

interface AttendanceFiltersProps {
  batches: Batch[]
  selectedBatch: string
  onSelectBatch: (value: string) => void
  selectedDate: string
  onSelectDate: (value: string) => void
  maxDate: string
  searchQuery: string
  onSearchQueryChange: (value: string) => void
  statusFilter: AttendanceFilter
  onStatusFilterChange: (value: AttendanceFilter) => void
  filteredCount: number
  totalCount: number
  selectedCount: number
  onClearSelection: () => void
}

export function AttendanceFilters({
  batches,
  selectedBatch,
  onSelectBatch,
  selectedDate,
  onSelectDate,
  maxDate,
  searchQuery,
  onSearchQueryChange,
  statusFilter,
  onStatusFilterChange,
  filteredCount,
  totalCount,
  selectedCount,
  onClearSelection,
}: AttendanceFiltersProps) {
  return (
    <Card>
      <CardContent className="space-y-4 p-4 pt-4 lg:p-6 lg:pt-6">
        <div className="grid grid-cols-1 gap-3 lg:grid-cols-4 lg:gap-4">
          <div className="space-y-1.5 lg:col-span-2">
            <label className="block text-sm font-medium">Select Batch</label>
            <select
              value={selectedBatch}
              onChange={(e) => onSelectBatch(e.target.value)}
              className="h-11 w-full rounded-xl border-2 border-border/50 bg-background/50 px-4 text-sm shadow-sm outline-none transition-colors focus:border-primary/60 focus:ring-2 focus:ring-primary/20 dark:border-input dark:bg-input/20"
            >
              <option value="">Select a batch</option>
              {batches.map((batch) => (
                <option key={batch.id} value={batch.id}>
                  {batch.name} - {batch.subject}
                </option>
              ))}
            </select>
          </div>
          <div className="space-y-1.5">
            <label className="block text-sm font-medium">Select Date</label>
            <input
              type="date"
              value={selectedDate}
              onChange={(e) => onSelectDate(e.target.value)}
              max={maxDate}
              className="h-11 w-full rounded-xl border-2 border-border/50 bg-background/50 px-4 text-sm shadow-sm outline-none transition-colors focus:border-primary/60 focus:ring-2 focus:ring-primary/20 dark:border-input dark:bg-input/20"
            />
          </div>
          <div className="space-y-1.5">
            <label className="block text-sm font-medium">Find Student</label>
            <div className="relative">
              <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" />
              <Input
                value={searchQuery}
                onChange={(event) => onSearchQueryChange(event.target.value)}
                placeholder="Search by name or email"
                className="h-11 pl-9"
              />
            </div>
          </div>
        </div>

        <div className="flex flex-col gap-3 rounded-xl border border-slate-200/70 bg-slate-50/70 p-3 dark:border-slate-800 dark:bg-slate-900/40 lg:flex-row lg:items-center lg:justify-between">
          <div className="flex flex-wrap items-center gap-2 text-xs text-slate-600 dark:text-slate-300">
            <span className="inline-flex items-center gap-1.5 rounded-full border border-slate-200 bg-white px-2.5 py-1 font-medium dark:border-slate-700 dark:bg-slate-900/70">
              <Filter className="h-3.5 w-3.5" />
              Filter
            </span>
            <select
              value={statusFilter}
              onChange={(event) => onStatusFilterChange(event.target.value as AttendanceFilter)}
              className="h-9 rounded-lg border border-slate-300 bg-white px-3 text-xs font-medium outline-none transition-colors focus:border-primary dark:border-slate-700 dark:bg-slate-900"
            >
              <option value="all">All statuses</option>
              <option value="present">Present</option>
              <option value="late">Late</option>
              <option value="absent">Absent</option>
            </select>
            <span>
              Showing {filteredCount} of {totalCount}
            </span>
          </div>
          <Button
            variant="outline"
            size="sm"
            onClick={onClearSelection}
            disabled={selectedCount === 0}
            className="w-full lg:w-auto"
          >
            <RefreshCcw className="h-4 w-4" />
            Clear Selection
          </Button>
        </div>
      </CardContent>
    </Card>
  )
}
