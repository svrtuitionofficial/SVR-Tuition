'use client'

import { memo } from 'react'
import { CheckCircle2, Plus, Trash2, X } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Textarea } from '@/components/ui/textarea'
import { cn } from '@/lib/utils'
import { LETTERS, type Q } from './types'

interface Props {
  index: number
  q: Q
  onUpdate: (fn: (q: Q) => Q) => void
  onRemove: () => void
}

/** One question card (Flutter `_QuestionEditor`). Memoised so typing in one question leaves the others untouched. */
export const QuestionEditor = memo(function QuestionEditor({ index, q, onUpdate, onRemove }: Props) {
  return (
    <div className={cn('space-y-2 rounded-xl border bg-muted/20 p-3 sm:p-4', q.correctIndex < 0 ? 'border-amber-400' : 'border-border')}>
      <div className="flex items-center justify-between gap-2">
        <span className="text-sm font-semibold text-violet-600 dark:text-violet-400">Q{index + 1}</span>
        <div className="flex items-center gap-2">
          <div className="relative w-24">
            <Input
              type="number"
              inputMode="numeric"
              min={1}
              aria-label="Points"
              value={String(q.points)}
              onChange={(e) => onUpdate((x) => ({ ...x, points: Math.max(1, parseInt(e.target.value, 10) || 1) }))}
              className="pr-9"
            />
            <span className="pointer-events-none absolute right-3 top-1/2 -translate-y-1/2 text-xs text-muted-foreground">pts</span>
          </div>
          <Button type="button" variant="ghost" size="icon-sm" aria-label="Remove question" onClick={onRemove} className="text-destructive">
            <Trash2 className="h-4 w-4" />
          </Button>
        </div>
      </div>

      <Textarea placeholder="Question" value={q.prompt} onChange={(e) => onUpdate((x) => ({ ...x, prompt: e.target.value }))} className="min-h-[64px]" />

      {q.options.map((opt, oi) => {
        const correct = q.correctIndex === oi
        return (
          <div key={oi} className="flex items-center gap-2">
            <button
              type="button"
              role="radio"
              aria-checked={correct}
              aria-label={`Option ${LETTERS[oi]}`}
              onClick={() => onUpdate((x) => ({ ...x, correctIndex: oi }))}
              className={cn(
                'flex h-10 w-10 shrink-0 items-center justify-center rounded-full border-2 text-sm font-semibold transition-colors',
                correct ? 'border-emerald-600 bg-emerald-600 text-white' : 'border-border bg-card text-foreground hover:border-emerald-400'
              )}
            >
              {correct ? <CheckCircle2 className="h-4 w-4" /> : LETTERS[oi]}
            </button>
            <Input
              placeholder={`Option ${LETTERS[oi]}`}
              value={opt}
              onChange={(e) => onUpdate((x) => ({ ...x, options: x.options.map((o, k) => (k === oi ? e.target.value : o)) }))}
              className="flex-1"
            />
            {q.options.length > 2 ? (
              <Button
                type="button"
                variant="ghost"
                size="icon-sm"
                aria-label={`Remove option ${LETTERS[oi]}`}
                onClick={() =>
                  onUpdate((x) => ({
                    ...x,
                    options: x.options.filter((_, k) => k !== oi),
                    correctIndex: x.correctIndex === oi ? -1 : x.correctIndex > oi ? x.correctIndex - 1 : x.correctIndex,
                  }))
                }
              >
                <X className="h-4 w-4 text-muted-foreground" />
              </Button>
            ) : null}
          </div>
        )
      })}

      <div className="flex items-center justify-between gap-2">
        <span className="text-xs text-muted-foreground">{q.correctIndex >= 0 ? `Ans: ${LETTERS[q.correctIndex]}` : 'Select answer'}</span>
        {q.options.length < 6 ? (
          <Button type="button" variant="ghost" size="sm" onClick={() => onUpdate((x) => ({ ...x, options: [...x.options, ''] }))}>
            <Plus className="h-3.5 w-3.5" />
            Add option
          </Button>
        ) : null}
      </div>

      <Input placeholder="Explanation (optional)" value={q.explanation || ''} onChange={(e) => onUpdate((x) => ({ ...x, explanation: e.target.value }))} />
    </div>
  )
})
