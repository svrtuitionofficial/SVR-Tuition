'use client'

import { useEffect, useMemo, useState } from 'react'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { toast } from 'sonner'
import { Plus, Trash2, CheckCircle2, ClipboardCheck, Download, Copy } from 'lucide-react'

type QuizQuestion = {
  id: string
  prompt: string
  options: string[]
  correctIndex: number
  points: number
}

type BulkResult = {
  student: string
  score: number
  maxScore: number
  percentage: number
}

const DRAFT_KEY = 'svr-quiz-builder-draft-v1'
const LETTERS = ['A', 'B', 'C', 'D', 'E', 'F']

function createDefaultQuestion(index: number): QuizQuestion {
  return {
    id: `${Date.now()}-${index}`,
    prompt: '',
    options: ['', '', '', ''],
    correctIndex: 0,
    points: 1,
  }
}

function normalizeAnswer(value: string): string {
  return value.trim().toUpperCase()
}

export default function TutorQuizBuilderPage() {
  const [quizTitle, setQuizTitle] = useState('')
  const [quizDescription, setQuizDescription] = useState('')
  const [questions, setQuestions] = useState<QuizQuestion[]>([createDefaultQuestion(0)])

  const [singleAttempt, setSingleAttempt] = useState('')
  const [singleResult, setSingleResult] = useState<{ score: number; maxScore: number; percentage: number } | null>(null)

  const [bulkInput, setBulkInput] = useState('')
  const [bulkResults, setBulkResults] = useState<BulkResult[]>([])

  useEffect(() => {
    try {
      const raw = localStorage.getItem(DRAFT_KEY)
      if (!raw) return

      const parsed = JSON.parse(raw)
      if (!parsed || !Array.isArray(parsed.questions)) return

      setQuizTitle(parsed.quizTitle || '')
      setQuizDescription(parsed.quizDescription || '')
      setQuestions(parsed.questions.length > 0 ? parsed.questions : [createDefaultQuestion(0)])
    } catch {
      // Ignore malformed draft
    }
  }, [])

  useEffect(() => {
    const draft = {
      quizTitle,
      quizDescription,
      questions,
      updatedAt: new Date().toISOString(),
    }

    localStorage.setItem(DRAFT_KEY, JSON.stringify(draft))
  }, [quizTitle, quizDescription, questions])

  const maxScore = useMemo(
    () => questions.reduce((sum, question) => sum + (Number.isFinite(question.points) ? question.points : 0), 0),
    [questions]
  )

  function addQuestion() {
    setQuestions((prev) => [...prev, createDefaultQuestion(prev.length + 1)])
  }

  function removeQuestion(questionId: string) {
    setQuestions((prev) => {
      if (prev.length === 1) {
        toast.error('Quiz must contain at least one question')
        return prev
      }
      return prev.filter((q) => q.id !== questionId)
    })
  }

  function updateQuestion(questionId: string, updater: (q: QuizQuestion) => QuizQuestion) {
    setQuestions((prev) => prev.map((q) => (q.id === questionId ? updater(q) : q)))
  }

  function validateQuiz(): boolean {
    if (!quizTitle.trim()) {
      toast.error('Quiz title is required')
      return false
    }

    for (let i = 0; i < questions.length; i += 1) {
      const question = questions[i]
      if (!question.prompt.trim()) {
        toast.error(`Question ${i + 1} is missing prompt`)
        return false
      }

      const validOptions = question.options.filter((option) => option.trim().length > 0)
      if (validOptions.length < 2) {
        toast.error(`Question ${i + 1} must have at least 2 options`)
        return false
      }

      if (question.correctIndex >= question.options.length || !question.options[question.correctIndex].trim()) {
        toast.error(`Question ${i + 1} has an invalid correct option`)
        return false
      }
    }

    return true
  }

  function gradeAnswers(answers: string[]): { score: number; maxScore: number; percentage: number } {
    let score = 0

    questions.forEach((question, index) => {
      const expected = LETTERS[question.correctIndex]
      const actual = normalizeAnswer(answers[index] || '')

      if (expected === actual) {
        score += question.points
      }
    })

    const percentage = maxScore > 0 ? Math.round((score / maxScore) * 100) : 0

    return {
      score,
      maxScore,
      percentage,
    }
  }

  function handleGradeSingleAttempt() {
    if (!validateQuiz()) return

    const answers = singleAttempt
      .split(/[\s,;|]+/)
      .map((entry) => normalizeAnswer(entry))
      .filter(Boolean)

    const result = gradeAnswers(answers)
    setSingleResult(result)
  }

  function handleBulkGrade() {
    if (!validateQuiz()) return

    const lines = bulkInput
      .split('\n')
      .map((line) => line.trim())
      .filter(Boolean)

    if (lines.length === 0) {
      toast.error('Paste at least one student row')
      return
    }

    const results: BulkResult[] = []

    for (const line of lines) {
      const parts = line.split(',').map((entry) => entry.trim())
      if (parts.length < 2) continue

      const student = parts[0] || 'Unknown'
      const answers = parts.slice(1)
      const result = gradeAnswers(answers)
      results.push({ student, ...result })
    }

    setBulkResults(results)

    if (results.length === 0) {
      toast.error('No valid rows found. Use format: Name,A,B,C,D')
    }
  }

  async function handleCopyQuizJson() {
    if (!validateQuiz()) return

    const payload = {
      title: quizTitle,
      description: quizDescription,
      maxScore,
      questions: questions.map((question, index) => ({
        number: index + 1,
        prompt: question.prompt,
        options: question.options,
        correctAnswer: LETTERS[question.correctIndex],
        points: question.points,
      })),
      exportedAt: new Date().toISOString(),
    }

    await navigator.clipboard.writeText(JSON.stringify(payload, null, 2))
    toast.success('Quiz JSON copied to clipboard')
  }

  function handleDownloadBulkCsv() {
    if (bulkResults.length === 0) {
      toast.error('Grade bulk answers first')
      return
    }

    const header = 'Student,Score,Max Score,Percentage\n'
    const rows = bulkResults
      .map((row) => `${row.student},${row.score},${row.maxScore},${row.percentage}%`)
      .join('\n')

    const blob = new Blob([header + rows], { type: 'text/csv;charset=utf-8' })
    const url = URL.createObjectURL(blob)
    const anchor = document.createElement('a')
    anchor.href = url
    anchor.download = `${quizTitle || 'quiz'}-results.csv`
    document.body.appendChild(anchor)
    anchor.click()
    document.body.removeChild(anchor)
    URL.revokeObjectURL(url)
  }

  return (
    <div className="space-y-6">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-indigo-50 via-white to-cyan-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-indigo-500/10 blur-3xl" />
        <div className="absolute -left-8 -bottom-8 h-32 w-32 rounded-full bg-cyan-500/10 blur-3xl" />
        <div className="relative">
          <div className="mb-3 inline-flex items-center gap-2 rounded-full border border-slate-200 bg-white/80 px-3 py-1 text-xs font-semibold tracking-wide text-slate-600 dark:border-slate-700 dark:bg-slate-900/70 dark:text-slate-300">
            <ClipboardCheck className="h-3.5 w-3.5" />
            Quiz Studio
          </div>
          <h1 className="text-3xl font-semibold tracking-tight text-slate-900 dark:text-slate-100 lg:text-4xl">Quiz Builder</h1>
          <p className="mt-2 text-sm text-slate-600 dark:text-slate-300 lg:text-base">
            Create objective quizzes and auto-grade answer keys instantly.
          </p>
        </div>
      </section>

      <Card>
        <CardHeader>
          <CardTitle>Quiz Details</CardTitle>
        </CardHeader>
        <CardContent className="space-y-3">
          <Input
            placeholder="Quiz title (e.g., Algebra Weekly Test)"
            value={quizTitle}
            onChange={(e) => setQuizTitle(e.target.value)}
          />
          <Input
            placeholder="Short description (optional)"
            value={quizDescription}
            onChange={(e) => setQuizDescription(e.target.value)}
          />
          <p className="text-sm text-muted-foreground">
            Total marks: <span className="font-semibold">{maxScore}</span> | Questions: <span className="font-semibold">{questions.length}</span>
          </p>
        </CardContent>
      </Card>

      <Card>
        <CardHeader className="flex flex-row items-center justify-between">
          <CardTitle>Questions</CardTitle>
          <Button onClick={addQuestion} size="sm">
            <Plus className="w-4 h-4 mr-1" />
            Add Question
          </Button>
        </CardHeader>
        <CardContent className="space-y-5">
          {questions.map((question, index) => (
            <div key={question.id} className="p-4 border rounded-xl space-y-3">
              <div className="flex items-center justify-between gap-3">
                <h3 className="font-semibold">Question {index + 1}</h3>
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => removeQuestion(question.id)}
                  className="text-red-600 hover:text-red-700"
                >
                  <Trash2 className="w-4 h-4" />
                </Button>
              </div>

              <Input
                placeholder="Question text"
                value={question.prompt}
                onChange={(e) =>
                  updateQuestion(question.id, (prev) => ({
                    ...prev,
                    prompt: e.target.value,
                  }))
                }
              />

              <div className="grid grid-cols-1 md:grid-cols-2 gap-2">
                {question.options.map((option, optionIndex) => (
                  <div key={`${question.id}-${optionIndex}`} className="flex items-center gap-2">
                    <span className="text-sm font-medium w-6">{LETTERS[optionIndex]}.</span>
                    <Input
                      placeholder={`Option ${LETTERS[optionIndex]}`}
                      value={option}
                      onChange={(e) =>
                        updateQuestion(question.id, (prev) => {
                          const next = [...prev.options]
                          next[optionIndex] = e.target.value
                          return { ...prev, options: next }
                        })
                      }
                    />
                  </div>
                ))}
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label className="text-sm font-medium">Correct Option</label>
                  <select
                    title="Correct option"
                    value={question.correctIndex}
                    onChange={(e) =>
                      updateQuestion(question.id, (prev) => ({
                        ...prev,
                        correctIndex: Number(e.target.value),
                      }))
                    }
                    className="w-full mt-1 px-3 py-2 border rounded-lg bg-background"
                  >
                    {question.options.map((_, optionIndex) => (
                      <option key={optionIndex} value={optionIndex}>
                        {LETTERS[optionIndex]}
                      </option>
                    ))}
                  </select>
                </div>

                <div>
                  <label className="text-sm font-medium">Points</label>
                  <Input
                    type="number"
                    min={1}
                    value={question.points}
                    onChange={(e) =>
                      updateQuestion(question.id, (prev) => ({
                        ...prev,
                        points: Math.max(1, Number(e.target.value || 1)),
                      }))
                    }
                    className="mt-1"
                  />
                </div>
              </div>
            </div>
          ))}

          <div className="flex flex-wrap gap-2 pt-2">
            <Button variant="outline" onClick={handleCopyQuizJson}>
              <Copy className="w-4 h-4 mr-2" />
              Copy Quiz JSON
            </Button>
          </div>
        </CardContent>
      </Card>

      <div className="grid grid-cols-1 xl:grid-cols-2 gap-6">
        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <ClipboardCheck className="w-5 h-5" />
              Single Attempt Auto-Grader
            </CardTitle>
          </CardHeader>
          <CardContent className="space-y-3">
            <p className="text-sm text-muted-foreground">
              Enter answers in order, separated by comma or space. Example: A,C,B,D
            </p>
            <Input
              placeholder="A,C,B,D"
              value={singleAttempt}
              onChange={(e) => setSingleAttempt(e.target.value)}
            />
            <Button onClick={handleGradeSingleAttempt}>Grade Attempt</Button>

            {singleResult && (
              <div className="mt-3 p-3 border rounded-lg bg-emerald-50 dark:bg-emerald-950/30 border-emerald-200 dark:border-emerald-900/50">
                <p className="font-semibold text-emerald-700 dark:text-emerald-300 flex items-center gap-2">
                  <CheckCircle2 className="w-4 h-4" />
                  Score: {singleResult.score} / {singleResult.maxScore} ({singleResult.percentage}%)
                </p>
              </div>
            )}
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle className="flex items-center gap-2">
              <ClipboardCheck className="w-5 h-5" />
              Bulk Auto-Grader
            </CardTitle>
          </CardHeader>
          <CardContent className="space-y-3">
            <p className="text-sm text-muted-foreground">
              One row per student: Name,A,B,C,D
            </p>
            <textarea
              value={bulkInput}
              onChange={(e) => setBulkInput(e.target.value)}
              placeholder={'Aarav,A,C,B,D\nNila,A,B,B,D\nRavi,C,C,B,D'}
              className="w-full min-h-[140px] px-3 py-2 border rounded-lg bg-background"
            />

            <div className="flex flex-wrap gap-2">
              <Button onClick={handleBulkGrade}>Grade All</Button>
              <Button variant="outline" onClick={handleDownloadBulkCsv}>
                <Download className="w-4 h-4 mr-2" />
                Download CSV
              </Button>
            </div>

            {bulkResults.length > 0 && (
              <div className="max-h-[220px] overflow-y-auto border rounded-lg">
                <table className="w-full text-sm">
                  <thead>
                    <tr className="border-b bg-muted/50">
                      <th className="text-left p-2">Student</th>
                      <th className="text-left p-2">Score</th>
                      <th className="text-left p-2">%</th>
                    </tr>
                  </thead>
                  <tbody>
                    {bulkResults.map((row) => (
                      <tr key={`${row.student}-${row.score}`} className="border-b last:border-b-0">
                        <td className="p-2">{row.student}</td>
                        <td className="p-2">{row.score}/{row.maxScore}</td>
                        <td className="p-2">{row.percentage}%</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </CardContent>
        </Card>
      </div>
    </div>
  )
}
