'use client'

import { useEffect, useState } from 'react'
import { Award, BookOpen, ClipboardCheck, IndianRupee, Loader2, MessageSquare, Phone } from 'lucide-react'
import { DialogBase, DialogFooter } from '@/components/ui/DialogBase'
import { Button } from '@/components/ui/button'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { createClient } from '@/lib/supabase/client'
import { getDaysAgoIST, getISTDateParts } from '@/lib/date-utils'
import { isPaidLikePaymentStatus } from '@/lib/payment-status'
import { MONTH_NAMES } from '@/lib/fee-format'
import { openWhatsApp } from '@/lib/whatsapp'
import { cn } from '@/lib/utils'

export interface QuickStudent {
  id: string
  fullName: string | null
  email: string
  avatarUrl?: string | null
}

interface Mark {
  name: string
  score: number
  total: number
}

interface Summary {
  present: number
  total: number
  ungraded: number
  marks: Mark[]
  lastPaid: string | null
  paidThisMonth: boolean
  phone: string | null
}

interface StudentQuickSheetProps {
  student: QuickStudent | null
  open: boolean
  onOpenChange: (open: boolean) => void
  onChat?: (s: QuickStudent) => void
  onRecordFee?: (s: QuickStudent) => void
}

/** JS number → string: 46 not 46.0. */
const num = (v: number) => (Number.isInteger(v) ? String(v) : String(v))

const str = (v: unknown) => (typeof v === 'string' && v.length > 0 ? v : null)

/**
 * One-tap student overview for tutors: attendance %, last marks, fee status, contact.
 * Port of the Flutter app's components/students/student_quick_sheet.dart.
 */
export function StudentQuickSheet({ student, open, onOpenChange, onChat, onRecordFee }: StudentQuickSheetProps) {
  const supabase = createClient()
  const [summary, setSummary] = useState<Summary | null>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState(false)

  const id = student?.id ?? null

  useEffect(() => {
    if (!open || !id) return
    let active = true
    setSummary(null)
    setError(false)
    setLoading(true)
    ;(async () => {
      try {
        const now = getISTDateParts()
        const [attRes, marksRes, paysRes, hwRes, profRes] = await Promise.all([
          supabase.from('attendance').select('status').eq('student_id', id).gte('date', getDaysAgoIST(60)),
          supabase.from('marks').select('score, created_at, exam:exam_id(name, total_marks)').eq('student_id', id).order('created_at', { ascending: false }).limit(3),
          supabase.from('payments').select('month, year, status').eq('student_id', id).order('created_at', { ascending: false }).limit(12),
          supabase.from('homework_submissions').select('id', { count: 'exact', head: true }).eq('student_id', id).is('grade', null),
          supabase.from('profiles').select('phone, father_phone, mother_phone').eq('id', id).maybeSingle(),
        ])
        if (attRes.error) throw attRes.error
        if (marksRes.error) throw marksRes.error
        if (paysRes.error) throw paysRes.error
        const rows = (attRes.data ?? []) as Array<{ status: string }>
        const marks = (marksRes.data ?? []) as Array<{ score: number | null; exam: any }>
        const pays = (paysRes.data ?? []) as Array<{ month: number | null; year: number | null; status: string }>
        const prof = (profRes.data ?? null) as { phone?: string | null; father_phone?: string | null; mother_phone?: string | null } | null

        const paid = pays
          .filter((p) => isPaidLikePaymentStatus(p.status) && p.month && p.year)
          .sort((a, b) => (b.year! - a.year!) || (b.month! - a.month!))
        const last = paid[0]
        if (!active) return
        setSummary({
          present: rows.filter((r) => r.status === 'present' || r.status === 'late').length,
          total: rows.length,
          marks: marks.map((m) => {
            const e = Array.isArray(m.exam) ? m.exam[0] : m.exam
            const total = Number(e?.total_marks ?? 0)
            return { name: str(e?.name) ?? 'Exam', score: Number(m.score ?? 0), total: total || 100 }
          }),
          lastPaid: last ? `${MONTH_NAMES[last.month! - 1]} ${last.year}` : null,
          paidThisMonth: paid.some((p) => p.month === now.month && p.year === now.year),
          ungraded: hwRes.count ?? 0,
          phone: str(prof?.phone) ?? str(prof?.father_phone) ?? str(prof?.mother_phone),
        })
      } catch {
        if (active) setError(true)
      } finally {
        if (active) setLoading(false)
      }
    })()
    return () => {
      active = false
    }
  }, [open, id, supabase])

  const name = student?.fullName?.trim() ? student.fullName : 'Student'
  const pct = summary && summary.total > 0 ? Math.round((summary.present / summary.total) * 100) : null
  const pctColor = pct == null ? 'text-muted-foreground' : pct >= 75 ? 'text-green-600 dark:text-green-400' : pct >= 50 ? 'text-amber-600 dark:text-amber-400' : 'text-red-600 dark:text-red-400'

  return (
    <DialogBase open={open} onOpenChange={onOpenChange} title={name} description={student?.email} size="md">
      {student && (
        <div className="-mt-2 mb-4 flex items-center gap-3">
          <UserAvatar name={name} avatarUrl={student.avatarUrl} size="lg" />
          <div className="min-w-0">
            <p className="truncate font-semibold text-foreground">{name}</p>
            <p className="truncate text-sm text-muted-foreground">{student.email}</p>
          </div>
        </div>
      )}

      {loading && !summary ? (
        <div className="flex items-center gap-2 py-6 text-sm text-muted-foreground">
          <Loader2 className="h-4 w-4 animate-spin" /> Loading student summary...
        </div>
      ) : error && !summary ? (
        <p className="py-4 text-sm text-destructive">Could not load summary.</p>
      ) : summary ? (
        <div className="space-y-4">
          <div className="grid grid-cols-3 gap-2">
            <div className="rounded-xl bg-muted/60 p-3">
              <ClipboardCheck className={cn('h-4 w-4', pctColor)} />
              <p className={cn('mt-1 text-lg font-bold', pctColor)}>{pct == null ? '—' : `${pct}%`}</p>
              <p className="text-xs text-muted-foreground">Attendance · 60d</p>
            </div>
            <div className="rounded-xl bg-muted/60 p-3">
              <IndianRupee className={cn('h-4 w-4', summary.paidThisMonth ? 'text-green-600' : 'text-amber-600')} />
              <p className={cn('mt-1 text-lg font-bold', summary.paidThisMonth ? 'text-green-600' : 'text-amber-600')}>{summary.paidThisMonth ? 'Paid' : 'Due'}</p>
              <p className="truncate text-xs text-muted-foreground">{summary.lastPaid ? `Last: ${summary.lastPaid}` : 'No fee record'}</p>
            </div>
            <div className="rounded-xl bg-muted/60 p-3">
              <BookOpen className={cn('h-4 w-4', summary.ungraded > 0 ? 'text-rose-600' : 'text-muted-foreground')} />
              <p className={cn('mt-1 text-lg font-bold', summary.ungraded > 0 ? 'text-rose-600' : 'text-foreground')}>{summary.ungraded}</p>
              <p className="text-xs text-muted-foreground">Ungraded HW</p>
            </div>
          </div>

          <div className="space-y-1.5">
            <p className="flex items-center gap-1.5 text-sm font-medium text-foreground">
              <Award className="h-4 w-4 text-muted-foreground" /> Recent marks
            </p>
            {summary.marks.length === 0 ? (
              <p className="text-sm text-muted-foreground">No marks entered yet.</p>
            ) : (
              summary.marks.map((m, i) => {
                const p = Math.round((m.score / (m.total || 100)) * 100)
                return (
                  <div key={i} className="flex items-center justify-between gap-2">
                    <span className="truncate text-sm text-foreground">{m.name}</span>
                    <StatusBadge status={`${num(m.score)}/${num(m.total)} · ${p}%`} variant={p >= 40 ? 'success' : 'error'} />
                  </div>
                )
              })
            )}
          </div>

          <DialogFooter className="flex-wrap gap-2 pt-2">
            {onChat && student && (
              <Button
                size="sm"
                className="flex-1 rounded-xl"
                onClick={() => {
                  onOpenChange(false)
                  onChat(student)
                }}
              >
                <MessageSquare className="h-4 w-4" /> Chat
              </Button>
            )}
            {onRecordFee && student && (
              <Button
                size="sm"
                variant="outline"
                className="flex-1 rounded-xl"
                onClick={() => {
                  onOpenChange(false)
                  onRecordFee(student)
                }}
              >
                <IndianRupee className="h-4 w-4" /> Record Fee
              </Button>
            )}
            {summary.phone && (
              <Button size="sm" variant="outline" className="flex-1 rounded-xl" onClick={() => openWhatsApp(summary.phone, `Hi, this is ${name}'s tutor from SVR Tuition.`)}>
                <Phone className="h-4 w-4 text-green-600 dark:text-green-400" /> WhatsApp
              </Button>
            )}
          </DialogFooter>
        </div>
      ) : null}
    </DialogBase>
  )
}
