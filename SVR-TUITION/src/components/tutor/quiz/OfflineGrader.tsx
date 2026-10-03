'use client'

import { useState } from 'react'
import { CheckCircle2, ClipboardCheck, Copy, Download } from 'lucide-react'
import { toast } from 'sonner'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Input } from '@/components/ui/input'
import { Textarea } from '@/components/ui/textarea'
import { downloadTextFile } from '@/lib/quiz-overview'
import { LETTERS, type Q } from './types'

type Result = { score: number; maxScore: number; percentage: number }
type BulkResult = Result & { student: string }

const normalizeAnswer = (value: string) => value.trim().toUpperCase()

interface Props {
  title: string
  description: string
  questions: Q[]
  maxScore: number
  /** The page's validation (toasts the first problem); grading only runs when it passes. */
  validate: () => boolean
}

/** The original PWA offline tools: Copy Quiz JSON, single-attempt and bulk auto-graders with CSV download. */
export function OfflineGrader({ title, description, questions, maxScore, validate }: Props) {
  const [singleAttempt, setSingleAttempt] = useState('')
  const [singleResult, setSingleResult] = useState<Result | null>(null)
  const [bulkInput, setBulkInput] = useState('')
  const [bulkResults, setBulkResults] = useState<BulkResult[]>([])

  function gradeAnswers(answers: string[]): Result {
    let score = 0
    questions.forEach((question, index) => {
      const expected = question.correctIndex >= 0 ? LETTERS[question.correctIndex] : ''
      if (expected && expected === normalizeAnswer(answers[index] || '')) score += question.points || 1
    })
    return { score, maxScore, percentage: maxScore > 0 ? Math.round((score / maxScore) * 100) : 0 }
  }

  function handleGradeSingleAttempt() {
    if (!validate()) return
    setSingleResult(gradeAnswers(singleAttempt.split(/[\s,;|]+/).map(normalizeAnswer).filter(Boolean)))
  }

  function handleBulkGrade() {
    if (!validate()) return
    const lines = bulkInput.split('\n').map((l) => l.trim()).filter(Boolean)
    if (!lines.length) {
      toast.error('Paste at least one student row')
      return
    }
    const results: BulkResult[] = []
    for (const line of lines) {
      const parts = line.split(',').map((e) => e.trim())
      if (parts.length < 2) continue
      results.push({ student: parts[0] || 'Unknown', ...gradeAnswers(parts.slice(1)) })
    }
    setBulkResults(results)
    if (!results.length) toast.error('No valid rows found. Use format: Name,A,B,C,D')
  }

  async function handleCopyQuizJson() {
    if (!validate()) return
    const payload = {
      title,
      description,
      maxScore,
      questions: questions.map((q, i) => ({ number: i + 1, prompt: q.prompt, options: q.options, correctAnswer: LETTERS[q.correctIndex], points: q.points, ...(q.explanation ? { explanation: q.explanation } : {}) })),
      exportedAt: new Date().toISOString(),
    }
    try {
      await navigator.clipboard.writeText(JSON.stringify(payload, null, 2))
      toast.success('Quiz JSON copied to clipboard')
    } catch {
      toast.error('Could not copy to clipboard')
    }
  }

  function handleDownloadBulkCsv() {
    if (!bulkResults.length) {
      toast.error('Grade bulk answers first')
      return
    }
    const header = 'Student,Score,Max Score,Percentage\n'
    const rows = bulkResults.map((r) => `${r.student},${r.score},${r.maxScore},${r.percentage}%`).join('\n')
    downloadTextFile(header + rows, `${title || 'quiz'}-results.csv`, 'text/csv')
  }

  return (
    <details className="group rounded-2xl border border-border bg-card">
      <summary className="flex cursor-pointer list-none items-center justify-between gap-2 px-5 py-4 text-sm font-semibold">
        <span className="flex items-center gap-2">
          <ClipboardCheck className="h-4 w-4" />
          Offline auto-grader (paper answer keys)
        </span>
        <span className="text-xs font-normal text-muted-foreground group-open:hidden">Show</span>
        <span className="hidden text-xs font-normal text-muted-foreground group-open:inline">Hide</span>
      </summary>
      <div className="space-y-4 border-t border-border p-5">
        <Button type="button" variant="outline" onClick={handleCopyQuizJson}>
          <Copy className="h-4 w-4" />
          Copy Quiz JSON
        </Button>
        <div className="grid grid-cols-1 gap-4 xl:grid-cols-2">
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2 text-base">
                <ClipboardCheck className="h-4 w-4" />
                Single Attempt Auto-Grader
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-3">
              <p className="text-sm text-muted-foreground">Enter answers in order, separated by comma or space. Example: A,C,B,D</p>
              <Input placeholder="A,C,B,D" value={singleAttempt} onChange={(e) => setSingleAttempt(e.target.value)} />
              <Button type="button" onClick={handleGradeSingleAttempt}>Grade Attempt</Button>
              {singleResult ? (
                <div className="rounded-lg border border-emerald-200 bg-emerald-50 p-3 dark:border-emerald-900/50 dark:bg-emerald-950/30">
                  <p className="flex items-center gap-2 font-semibold text-emerald-700 dark:text-emerald-300">
                    <CheckCircle2 className="h-4 w-4" />
                    Score: {singleResult.score} / {singleResult.maxScore} ({singleResult.percentage}%)
                  </p>
                </div>
              ) : null}
            </CardContent>
          </Card>
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2 text-base">
                <ClipboardCheck className="h-4 w-4" />
                Bulk Auto-Grader
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-3">
              <p className="text-sm text-muted-foreground">One row per student: Name,A,B,C,D</p>
              <Textarea value={bulkInput} onChange={(e) => setBulkInput(e.target.value)} placeholder={'Aarav,A,C,B,D\nNila,A,B,B,D\nRavi,C,C,B,D'} className="min-h-[140px]" />
              <div className="flex flex-wrap gap-2">
                <Button type="button" onClick={handleBulkGrade}>Grade All</Button>
                <Button type="button" variant="outline" onClick={handleDownloadBulkCsv}>
                  <Download className="h-4 w-4" />
                  Download CSV
                </Button>
              </div>
              {bulkResults.length ? (
                <div className="max-h-[220px] overflow-y-auto rounded-lg border border-border">
                  <table className="w-full text-sm">
                    <thead>
                      <tr className="border-b border-border bg-muted/50">
                        <th className="p-2 text-left">Student</th>
                        <th className="p-2 text-left">Score</th>
                        <th className="p-2 text-left">%</th>
                      </tr>
                    </thead>
                    <tbody>
                      {bulkResults.map((row, i) => (
                        <tr key={`${row.student}-${i}`} className="border-b border-border last:border-b-0">
                          <td className="p-2">{row.student}</td>
                          <td className="p-2">{row.score}/{row.maxScore}</td>
                          <td className="p-2">{row.percentage}%</td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              ) : null}
            </CardContent>
          </Card>
        </div>
      </div>
    </details>
  )
}
