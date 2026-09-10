import { Card, CardContent } from '@/components/ui/card'

interface AttendanceSummaryCardsProps {
  presentCount: number
  lateCount: number
  absentCount: number
  unsavedCount: number
}

export function AttendanceSummaryCards({
  presentCount,
  lateCount,
  absentCount,
  unsavedCount,
}: AttendanceSummaryCardsProps) {
  return (
    <div className="grid grid-cols-2 gap-2 lg:grid-cols-4 lg:gap-4">
      <Card>
        <CardContent className="pt-3 lg:pt-4 p-3 lg:p-4 text-center">
          <div className="text-xl lg:text-2xl font-bold text-green-600">{presentCount}</div>
          <div className="text-xs lg:text-sm text-gray-500 dark:text-gray-400">Present</div>
        </CardContent>
      </Card>
      <Card>
        <CardContent className="pt-3 lg:pt-4 p-3 lg:p-4 text-center">
          <div className="text-xl lg:text-2xl font-bold text-amber-600">{lateCount}</div>
          <div className="text-xs lg:text-sm text-gray-500 dark:text-gray-400">Late</div>
        </CardContent>
      </Card>
      <Card>
        <CardContent className="pt-3 lg:pt-4 p-3 lg:p-4 text-center">
          <div className="text-xl lg:text-2xl font-bold text-red-600">{absentCount}</div>
          <div className="text-xs lg:text-sm text-gray-500 dark:text-gray-400">Absent</div>
        </CardContent>
      </Card>
      <Card>
        <CardContent className="pt-3 lg:pt-4 p-3 lg:p-4 text-center">
          <div className="text-xl lg:text-2xl font-bold text-indigo-600">{unsavedCount}</div>
          <div className="text-xs lg:text-sm text-gray-500 dark:text-gray-400">Unsaved</div>
        </CardContent>
      </Card>
    </div>
  )
}
