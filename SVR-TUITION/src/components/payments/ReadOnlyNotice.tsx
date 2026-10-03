import { Eye } from 'lucide-react'

/** Amber "read-only" strip used at the bottom of the parent attendance / results / payments pages. */
export function ReadOnlyNotice({ text }: { text: string }) {
  return (
    <div className="flex items-center gap-4 rounded-2xl border border-amber-200 bg-amber-50 p-5 dark:border-amber-500/30 dark:bg-amber-500/10">
      <Eye className="h-5 w-5 shrink-0 text-amber-600" aria-hidden="true" />
      <p className="text-sm text-muted-foreground">{text}</p>
    </div>
  )
}
