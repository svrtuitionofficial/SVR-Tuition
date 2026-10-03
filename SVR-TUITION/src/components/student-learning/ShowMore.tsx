'use client'

import { Button } from '@/components/ui/button'

/** "Show N more (M left)" — Flutter `ShowMore` widget. Renders nothing when there is nothing left. */
export function ShowMore({ remaining, pageSize, onTap }: { remaining: number; pageSize: number; onTap: () => void }) {
  if (remaining <= 0) return null
  return (
    <div className="flex justify-center pt-2">
      <Button type="button" variant="outline" size="sm" onClick={onTap}>
        Show {Math.min(remaining, pageSize)} more ({remaining} left)
      </Button>
    </div>
  )
}
