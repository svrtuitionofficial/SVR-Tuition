'use client'

import { Button } from '@/components/ui/button'

/** "Show N more (M left)" below a paged list; renders nothing once everything is visible. */
export function ShowMoreButton({ remaining, pageSize, onClick }: { remaining: number; pageSize: number; onClick: () => void }) {
  if (remaining <= 0) return null
  return (
    <div className="pt-4">
      <Button type="button" variant="outline" size="sm" onClick={onClick}>
        Show {Math.min(remaining, pageSize)} more ({remaining} left)
      </Button>
    </div>
  )
}
