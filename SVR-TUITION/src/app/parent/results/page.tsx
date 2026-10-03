'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { Marks } from '@/types/database'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { Button } from '@/components/ui/button'
import { cn } from '@/lib/utils'
import { useLinkedStudents } from '@/components/parent/useLinkedStudents'
import { NoStudentsLinked, ParentErrorState, ReadOnlyNotice, StudentSelector } from '@/components/parent/ParentShared'
import { BookOpen, Trophy, TrendingUp, TrendingDown, ChevronDown, RefreshCw } from 'lucide-react'

interface MarksWithExam extends Marks {
  exam?: {
    name: string
    description: string | null
    total_marks: number
    exam_date: string
    batch?: { name: string }
  }
}

/** Long lists page inside the scroll column ("Show more") rather than mounting every row at once. */
const PAGE_SIZE = 20

function gradeColor(p: number) {
  if (p >= 90) return 'text-emerald-500'
  if (p >= 80) return 'text-green-500'
  if (p >= 70) return 'text-blue-500'
  if (p >= 60) return 'text-amber-500'
  if (p >= 40) return 'text-orange-500'
  return 'text-red-500'
}

function gradeBg(p: number) {
  if (p >= 90) return 'bg-emerald-500/10 border-emerald-500/30'
  if (p >= 80) return 'bg-green-500/10 border-green-500/30'
  if (p >= 70) return 'bg-blue-500/10 border-blue-500/30'
  if (p >= 60) return 'bg-amber-500/10 border-amber-500/30'
  if (p >= 40) return 'bg-orange-500/10 border-orange-500/30'
  return 'bg-red-500/10 border-red-500/30'
}

function barColor(p: number) {
  return p >= 80 ? 'bg-green-500' : p >= 60 ? 'bg-blue-500' : p >= 40 ? 'bg-amber-500' : 'bg-red-500'
}

function letterGrade(p: number) {
  if (p >= 90) return 'A+'
  if (p >= 80) return 'A'
  if (p >= 70) return 'B+'
  if (p >= 60) return 'B'
  if (p >= 50) return 'C'
  if (p >= 40) return 'D'
  return 'F'
}

function totalMarksOf(m: MarksWithExam): number {
  const t = m.exam?.total_marks
  return typeof t === 'number' && t !== 0 ? t : 100
}

export default function ParentResultsPage() {
  const supabase = useMemo(() => createClient(), [])
  const ls = useLinkedStudents()
  const sid = ls.selectedId
  const [marks, setMarks] = useState<{ key: string; rows: MarksWithExam[] } | null>(null)
  const [marksError, setMarksError] = useState<string | null>(null)
  const [expandedExam, setExpandedExam] = useState<string | null>(null)
  const [visible, setVisible] = useState(PAGE_SIZE)

  const loadMarks = useCallback(async () => {
    if (!sid || !ls.uid) return
    const cacheKey = `offline:parent-results:${ls.uid}:${sid}`
    try {
      const cached = await readOfflineCache<MarksWithExam[]>(cacheKey)
      if (cached && cached.length > 0) {
        setMarks({ key: sid, rows: cached })
        if (typeof navigator !== 'undefined' && !navigator.onLine) return
      }
      const { data, error } = await supabase
        .from('marks')
        .select('*, exam:exams(name, description, total_marks, exam_date, batch:batches(name))')
        .eq('student_id', sid)
        .order('created_at', { ascending: false })
      if (error) throw error
      const next = (data || []) as MarksWithExam[]
      setMarks({ key: sid, rows: next })
      setMarksError(null)
      await writeOfflineCache(cacheKey, next, 20 * 60 * 1000)
    } catch (e) {
      setMarksError(e instanceof Error ? e.message : 'Could not load results')
    }
  }, [supabase, sid, ls.uid])

  useEffect(() => {
    setVisible(PAGE_SIZE)
    setExpandedExam(null)
    void loadMarks()
  }, [loadMarks])

  const rows = marks?.key === sid ? marks.rows : null
  const pcts = (rows ?? []).map((m) => (m.score / totalMarksOf(m)) * 100)
  const averagePercentage = pcts.length > 0 ? pcts.reduce((a, b) => a + b, 0) / pcts.length : 0
  const highestScore = pcts.length > 0 ? Math.max(...pcts) : 0
  const lowestScore = pcts.length > 0 ? Math.min(...pcts) : 0
  const shown = rows ? rows.slice(0, visible) : []
  const remaining = rows ? Math.max(0, rows.length - visible) : 0

  if (ls.loading && ls.students.length === 0) {
    return (
      <div className="min-h-screen flex items-center justify-center">
        <div className="animate-spin rounded-full h-12 w-12 border-t-2 border-b-2 border-amber-500"></div>
      </div>
    )
  }

  if (ls.error && ls.students.length === 0) {
    return <ParentErrorState error={ls.error} onRetry={() => void ls.refresh()} />
  }

  if (ls.students.length === 0) {
    return <NoStudentsLinked />
  }

  return (
    <div className="space-y-8">
      {/* Header */}
      <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-4">
        <div>
          <h1 className="text-3xl font-bold text-foreground flex items-center gap-3">
            <div className="p-2 rounded-xl bg-gradient-to-br from-blue-400/20 to-cyan-500/20">
              <BookOpen className="w-8 h-8 text-blue-400" />
            </div>
            Exam Results
          </h1>
          <p className="text-muted-foreground mt-1">View your child&apos;s exam scores and progress</p>
        </div>

        <div className="flex items-center gap-2 flex-wrap">
          <StudentSelector students={ls.students} value={ls.selectedId} onChange={ls.select} />
          <Button
            variant="outline"
            size="icon-sm"
            className="rounded-xl"
            onClick={() => {
              void ls.refresh()
              void loadMarks()
            }}
            aria-label="Refresh results"
            title="Refresh"
          >
            <RefreshCw className={cn('w-4 h-4', ls.refreshing && 'animate-spin')} />
          </Button>
        </div>
      </div>

      {/* Stats */}
      <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
        <div className="p-4 rounded-xl bg-card border border-border">
          <div className="flex items-center gap-2 mb-2">
            <BookOpen className="w-5 h-5 text-blue-400" />
            <span className="text-sm text-muted-foreground">Total Exams</span>
          </div>
          <p className="text-2xl font-bold text-foreground">{rows?.length ?? 0}</p>
        </div>
        <div className="p-4 rounded-xl bg-card border border-border">
          <div className="flex items-center gap-2 mb-2">
            <Trophy className="w-5 h-5 text-amber-400" />
            <span className="text-sm text-muted-foreground">Average</span>
          </div>
          <p className={`text-2xl font-bold ${gradeColor(averagePercentage)}`}>{averagePercentage.toFixed(1)}%</p>
        </div>
        <div className="p-4 rounded-xl bg-card border border-border">
          <div className="flex items-center gap-2 mb-2">
            <TrendingUp className="w-5 h-5 text-green-400" />
            <span className="text-sm text-muted-foreground">Highest</span>
          </div>
          <p className="text-2xl font-bold text-green-500">{highestScore.toFixed(1)}%</p>
        </div>
        <div className="p-4 rounded-xl bg-card border border-border">
          <div className="flex items-center gap-2 mb-2">
            <TrendingDown className="w-5 h-5 text-red-400" />
            <span className="text-sm text-muted-foreground">Lowest</span>
          </div>
          <p className="text-2xl font-bold text-red-500">{lowestScore.toFixed(1)}%</p>
        </div>
      </div>

      {/* Results List */}
      <div className="space-y-4" style={{ contentVisibility: 'auto', containIntrinsicSize: '1px 600px' }}>
        {rows === null ? (
          marksError ? (
            <ParentErrorState error={marksError} onRetry={() => void loadMarks()} />
          ) : (
            <div className="space-y-3">
              {[0, 1, 2].map((i) => (
                <div key={i} className="h-20 rounded-2xl bg-muted animate-pulse" />
              ))}
            </div>
          )
        ) : rows.length > 0 ? (
          <>
            {shown.map((mark) => {
              const totalMarks = totalMarksOf(mark)
              const percentage = (mark.score / totalMarks) * 100
              const isExpanded = expandedExam === mark.id

              return (
                <div key={mark.id} className={`rounded-2xl border transition-all ${gradeBg(percentage)}`}>
                  <Button
                    type="button"
                    variant="ghost"
                    onClick={() => setExpandedExam(isExpanded ? null : mark.id)}
                    aria-expanded={isExpanded}
                    className="w-full h-auto rounded-2xl p-4 flex items-center justify-between text-left gap-4"
                  >
                    <div className="flex items-center gap-4 min-w-0">
                      <div className={`w-12 h-12 rounded-xl flex items-center justify-center font-bold text-lg shrink-0 ${gradeColor(percentage)} bg-card`}>{letterGrade(percentage)}</div>
                      <div className="min-w-0">
                        <h3 className="font-semibold text-foreground line-clamp-2 whitespace-normal">{mark.exam?.name || 'Exam'}</h3>
                        <div className="flex items-center gap-2 text-sm text-muted-foreground whitespace-normal">
                          <span>{mark.exam?.batch?.name || 'Batch'}</span>
                          <span>•</span>
                          <span>{mark.exam?.exam_date ? new Date(mark.exam.exam_date).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) : 'Date unknown'}</span>
                        </div>
                      </div>
                    </div>
                    <div className="flex items-center gap-4 shrink-0">
                      <div className="text-right">
                        <p className={`text-xl font-bold ${gradeColor(percentage)}`}>
                          {mark.score}/{totalMarks}
                        </p>
                        <p className="text-sm text-muted-foreground">{percentage.toFixed(1)}%</p>
                      </div>
                      <ChevronDown className={`w-5 h-5 text-muted-foreground transition-transform ${isExpanded ? 'rotate-180' : ''}`} />
                    </div>
                  </Button>

                  {isExpanded && (
                    <div className="px-4 pb-4 border-t border-border">
                      <div className="pt-4 space-y-3">
                        <div>
                          <div className="flex items-center justify-between text-sm mb-2">
                            <span className="text-muted-foreground">Score</span>
                            <span className={gradeColor(percentage)}>{percentage.toFixed(1)}%</span>
                          </div>
                          <div className="w-full h-3 bg-muted rounded-full overflow-hidden">
                            <div className={`h-full rounded-full transition-all ${barColor(percentage)}`} style={{ width: `${Math.min(percentage, 100)}%` }} />
                          </div>
                        </div>
                        {mark.exam?.description && (
                          <div>
                            <p className="text-sm text-muted-foreground">Description</p>
                            <p className="text-foreground">{mark.exam.description}</p>
                          </div>
                        )}
                        {mark.remarks && (
                          <div className="p-3 rounded-xl bg-card border border-border">
                            <p className="text-sm text-muted-foreground mb-1">Teacher&apos;s Remarks</p>
                            <p className="text-foreground">{mark.remarks}</p>
                          </div>
                        )}
                      </div>
                    </div>
                  )}
                </div>
              )
            })}
            {remaining > 0 && (
              <Button variant="outline" className="w-full rounded-2xl" onClick={() => setVisible((v) => v + PAGE_SIZE)}>
                Show more ({Math.min(remaining, PAGE_SIZE)} of {remaining} remaining)
              </Button>
            )}
          </>
        ) : (
          <div className="p-12 rounded-2xl bg-card border border-border text-center">
            <BookOpen className="w-12 h-12 text-muted-foreground/60 mx-auto mb-4" />
            <p className="text-muted-foreground">No exam results available yet</p>
          </div>
        )}
      </div>

      <ReadOnlyNotice text="This is a read-only view. Contact the tuition center for any result queries." />
    </div>
  )
}
