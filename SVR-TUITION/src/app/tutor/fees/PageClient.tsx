'use client'

import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useRouter, useSearchParams } from 'next/navigation'
import { AlertTriangle, BadgeCheck, CheckCircle2, Eye, Image as ImageIcon, IndianRupee, MessageCircle, Pencil, Search, Users, X } from 'lucide-react'
import { toast } from 'sonner'
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { StatusBadge } from '@/components/ui/TableCardResponsive'
import { UserAvatar } from '@/components/ui/UserAvatar'
import { PageState } from '@/components/ui/PageState'
import { ListSkeleton } from '@/components/ui/skeleton'
import { StudentQuickSheet, type QuickStudent } from '@/components/students/StudentQuickSheet'
import { createClient } from '@/lib/supabase/client'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { getISTDateParts } from '@/lib/date-utils'
import { formatPaymentStatusLabel, isPaidLikePaymentStatus, isPendingPaymentStatus } from '@/lib/payment-status'
import { MONTH_NAMES, formatFeePeriod, formatRupees, paymentMethodLabel } from '@/lib/fee-format'
import { openWhatsApp, toWhatsAppNumber } from '@/lib/whatsapp'
import { cn } from '@/lib/utils'
import { RecordFeeDialog } from './RecordFeeDialog'
import { ProofPreviewDialog } from './ProofPreviewDialog'
import { contactPhone, studentDisplayName, type FeePayment, type StudentLite } from './types'

interface FeesData {
  students: StudentLite[]
  payments: FeePayment[]
  /** false when the payments query failed (RLS policy missing / offline): every student would otherwise
   *  read as "Due" and the tutor would chase families who have already paid. */
  paymentsOk: boolean
}

const LEDGER_PAGE = 20

/** A student's UPI/GPay submission with a UTR or screenshot, waiting for a tutor or admin to approve it. */
const awaitingApproval = (p: FeePayment) => isPendingPaymentStatus(p.status) && (!!p.proof_url || !!p.transaction_id)

/** Port of the Flutter app's screens/tutor/fees_screen.dart (tutor fee collection). */
export default function TutorFeesPageClient() {
  const supabase = createClient()
  const router = useRouter()
  const searchParams = useSearchParams()
  const deepLinkStudentId = searchParams.get('studentId')

  const [data, setData] = useState<FeesData | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [search, setSearch] = useState('')
  const [ledgerLimit, setLedgerLimit] = useState(LEDGER_PAGE)
  const [deciding, setDeciding] = useState<string | null>(null)

  const [sheetStudent, setSheetStudent] = useState<StudentLite | null>(null)
  const [sheetEditing, setSheetEditing] = useState<FeePayment | null>(null)
  const [sheetOpen, setSheetOpen] = useState(false)
  const [quick, setQuick] = useState<QuickStudent | null>(null)
  const [quickOpen, setQuickOpen] = useState(false)
  const [proofPayment, setProofPayment] = useState<FeePayment | null>(null)
  const [proofOpen, setProofOpen] = useState(false)
  const openedFor = useRef<string | null>(null)

  const fetchData = useCallback(async () => {
    const {
      data: { user },
    } = await supabase.auth.getUser()
    if (!user) {
      setLoading(false)
      return
    }
    const cacheKey = `offline:tutor-fees:${user.id}`
    const cached = await readOfflineCache<FeesData>(cacheKey)
    if (cached) {
      setData(cached)
      setLoading(false)
      if (typeof navigator !== 'undefined' && !navigator.onLine) return
    }
    try {
      const { data: links, error: linkErr } = await supabase.from('batch_tutors').select('batch_id').eq('tutor_id', user.id)
      if (linkErr) throw linkErr
      const batchIds = ((links ?? []) as Array<{ batch_id: string }>).map((l) => l.batch_id)
      let next: FeesData = { students: [], payments: [], paymentsOk: true }
      if (batchIds.length) {
        const { data: enrollments, error: enrErr } = await supabase.from('enrollments').select('student_id').in('batch_id', batchIds).eq('is_active', true)
        if (enrErr) throw enrErr
        const ids = [...new Set(((enrollments ?? []) as Array<{ student_id: string }>).map((e) => e.student_id))]
        if (ids.length) {
          const [profilesRes, paymentsRes] = await Promise.all([
            supabase.from('profiles').select('id, full_name, email, phone, father_phone, mother_phone').in('id', ids).eq('is_active', true).order('full_name'),
            // payments SELECT needs the tutor RLS policy; until applied, the list still works, but it must say
            // so rather than showing every student as unpaid. All years: tutors correct older entries too.
            supabase.from('payments').select('*').in('student_id', ids).order('created_at', { ascending: false }).limit(500),
          ])
          if (profilesRes.error) throw profilesRes.error
          next = {
            students: (profilesRes.data ?? []) as StudentLite[],
            payments: paymentsRes.error ? [] : ((paymentsRes.data ?? []) as FeePayment[]),
            paymentsOk: !paymentsRes.error,
          }
        }
      }
      setData(next)
      setError(null)
      await writeOfflineCache(cacheKey, next, 20 * 60 * 1000)
    } catch (err) {
      if (!cached) setError(err instanceof Error ? err.message : 'Could not load fee collection')
    } finally {
      setLoading(false)
    }
  }, [supabase])

  useEffect(() => {
    fetchData()
  }, [fetchData])
  useOnlineSync(fetchData)

  const now = getISTDateParts()
  const curMonth = now.month
  const curYear = now.year
  const paymentsOk = data?.paymentsOk ?? true
  const students = useMemo(() => data?.students ?? [], [data])
  const payments = useMemo(() => data?.payments ?? [], [data])

  const paidThisMonth = useMemo(
    () => new Set(payments.filter((p) => isPaidLikePaymentStatus(p.status) && p.month === curMonth && p.year === curYear).map((p) => p.student_id)),
    [payments, curMonth, curYear]
  )
  const studentMap = useMemo(() => new Map(students.map((s) => [s.id, s])), [students])
  const approvals = useMemo(() => payments.filter(awaitingApproval), [payments])
  const q = search.toLowerCase().trim()
  // Every entry of the tutor's students, any age, narrowed by the search box.
  const ledger = useMemo(
    () =>
      payments.filter((p) => {
        if (awaitingApproval(p)) return false
        if (!q) return true
        const st = studentMap.get(p.student_id)
        return !!st && ((st.full_name ?? '').toLowerCase().includes(q) || st.email.toLowerCase().includes(q))
      }),
    [payments, q, studentMap]
  )
  useEffect(() => setLedgerLimit(LEDGER_PAGE), [q, data])
  const ledgerRows = ledger.slice(0, ledgerLimit)
  const ledgerRemaining = Math.max(0, ledger.length - ledgerLimit)
  const filtered = useMemo(() => (q ? students.filter((s) => (s.full_name ?? '').toLowerCase().includes(q) || s.email.toLowerCase().includes(q)) : students), [students, q])

  // Tutors edit any paid/pending entry of their own batch students (the backend enforces the same scope).
  // Deleting, and marking settled entries failed/refunded, stay with admin.
  const canEdit = (p: FeePayment) => studentMap.has(p.student_id) && (isPaidLikePaymentStatus(p.status) || isPendingPaymentStatus(p.status))

  const decide = useCallback(
    async (p: FeePayment, status: 'paid' | 'failed'): Promise<boolean> => {
      setDeciding(p.id)
      try {
        const res = await fetch('/api/payments/record', {
          method: 'PATCH',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ paymentId: p.id, status }),
        })
        const body = await res.json().catch(() => ({}))
        if (!res.ok) throw new Error(typeof body?.error === 'string' && body.error ? body.error : 'Could not update the payment')
        toast.success(status === 'paid' ? 'Payment approved · marked paid' : 'Payment rejected')
        await fetchData()
        return true
      } catch (err) {
        toast.error(err instanceof Error && err.message ? err.message : 'Could not update the payment')
        return false
      } finally {
        setDeciding(null)
      }
    },
    [fetchData]
  )

  const review = async (p: FeePayment) => {
    const name = studentMap.get(p.student_id) ? studentDisplayName(studentMap.get(p.student_id)!) : 'Student'
    if (p.proof_url) {
      setProofPayment(p)
      setProofOpen(true)
      return
    }
    const utr = p.transaction_id ? ` (UTR ${p.transaction_id})` : ''
    if (window.confirm(`Approve payment?\n\n${name} paid ${formatRupees(p.amount)} by ${paymentMethodLabel(p.payment_method)}${utr}. Mark it as paid?`)) {
      await decide(p, 'paid')
    }
  }

  const openSheet = useCallback((s: StudentLite, editing: FeePayment | null) => {
    setSheetStudent(s)
    setSheetEditing(editing)
    setSheetOpen(true)
  }, [])
  const openFor = useCallback((s: StudentLite) => openSheet(s, null), [openSheet])
  const openEdit = (p: FeePayment) => {
    const s = studentMap.get(p.student_id)
    if (!s) {
      toast.error('This student is no longer in your batches', { description: 'Ask an admin to re-link them, or to edit the entry for you.' })
      return
    }
    openSheet(s, p)
  }

  // Deep link from chat/other screens: open the sheet for a given student once loaded.
  useEffect(() => {
    const target = deepLinkStudentId ? studentMap.get(deepLinkStudentId) : undefined
    if (target && openedFor.current !== deepLinkStudentId) {
      openedFor.current = deepLinkStudentId
      openFor(target)
    }
  }, [deepLinkStudentId, studentMap, openFor])

  const remind = (s: StudentLite) => {
    const ok = openWhatsApp(contactPhone(s), `Hi ${s.full_name ?? ''}, gentle reminder from SVR Tuition: the fee for ${MONTH_NAMES[curMonth - 1]} ${curYear} is pending. Please pay by cash or GPay at the next class. Thank you!`)
    if (!ok) toast.error('No phone number on this profile')
  }

  const openQuick = (s: StudentLite) => {
    setQuick({ id: s.id, fullName: s.full_name, email: s.email })
    setQuickOpen(true)
  }

  const total = students.length
  const monthShort = MONTH_NAMES[curMonth - 1].slice(0, 3)

  return (
    <div className="space-y-6">
      <section className="relative overflow-hidden rounded-3xl border border-slate-200/70 bg-gradient-to-br from-emerald-50 via-white to-green-50 p-6 shadow-sm dark:border-slate-800 dark:from-slate-950 dark:via-slate-900 dark:to-slate-950">
        <div className="absolute -right-10 -top-10 h-36 w-36 rounded-full bg-green-500/10 blur-3xl" />
        <div className="relative flex items-start gap-3">
          <div className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-green-600/10 dark:bg-green-500/20">
            <IndianRupee className="h-5 w-5 text-green-600 dark:text-green-400" />
          </div>
          <div className="min-w-0">
            <h1 className="text-2xl font-bold tracking-tight text-foreground sm:text-3xl">Fee Collection</h1>
            <p className="mt-1 text-sm text-muted-foreground">Tap a student to record fees. Tap the avatar for a quick overview.</p>
          </div>
        </div>
      </section>

      <div className="space-y-3">
        <div className="flex items-center justify-between gap-2">
          <span className="flex items-center gap-2 text-sm font-medium text-foreground">
            <Users className="h-4 w-4 text-green-600 dark:text-green-400" /> Students
          </span>
          {paymentsOk && data && (
            <StatusBadge status={`${paidThisMonth.size}/${total} paid ${monthShort}`} variant={paidThisMonth.size === total && paidThisMonth.size > 0 ? 'success' : 'neutral'} />
          )}
        </div>
        {!paymentsOk && (
          <div className="flex items-start gap-2 rounded-xl border border-amber-200 bg-amber-50 p-3 text-sm text-amber-700 dark:border-amber-500/35 dark:bg-amber-500/10 dark:text-amber-400">
            <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-600" />
            <span>Payment history could not be loaded, so paid/due status is hidden. Pull to refresh.</span>
          </div>
        )}
        <div className="relative">
          <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
          <Input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Search by name or email..." className="rounded-xl pl-9 pr-9" aria-label="Search students" />
          {search && (
            <button type="button" aria-label="Clear search" onClick={() => setSearch('')} className="absolute right-2 top-1/2 -translate-y-1/2 rounded-md p-1 text-muted-foreground hover:text-foreground">
              <X className="h-4 w-4" />
            </button>
          )}
        </div>
      </div>

      {approvals.length > 0 && (
        <Card>
          <CardHeader className="pb-2">
            <CardTitle className="text-base">Awaiting approval ({approvals.length})</CardTitle>
            <p className="text-sm text-muted-foreground">Online payments count as paid only after you or admin approve them</p>
          </CardHeader>
          <CardContent className="divide-y divide-border">
            {approvals.map((p) => {
              const st = studentMap.get(p.student_id)
              const busy = deciding === p.id
              const hasProof = !!p.proof_url
              return (
                <div key={p.id} className="space-y-2 py-3">
                  <div className="flex items-start justify-between gap-3">
                    <div className="min-w-0">
                      <p className="truncate text-sm font-medium text-foreground">{st ? studentDisplayName(st) : 'Student'}</p>
                      <p className="text-xs text-muted-foreground">
                        {formatFeePeriod(p.month, p.year)} · {paymentMethodLabel(p.payment_method)}
                        {p.transaction_id ? ` · UTR ${p.transaction_id}` : ''}
                      </p>
                    </div>
                    <p className="shrink-0 font-semibold text-foreground">{formatRupees(p.amount)}</p>
                  </div>
                  <div className="flex flex-wrap gap-2">
                    <Button size="sm" variant="outline" className="rounded-lg" disabled={busy} onClick={() => review(p)}>
                      {hasProof ? <ImageIcon className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
                      {hasProof ? 'View proof' : 'Review'}
                    </Button>
                    <Button
                      size="sm"
                      variant="ghost"
                      className="rounded-lg"
                      disabled={busy}
                      onClick={async () => {
                        if (window.confirm('Reject payment?\n\nThe family will see this payment as rejected and the month as due again.')) await decide(p, 'failed')
                      }}
                    >
                      Reject
                    </Button>
                    <Button size="sm" className="rounded-lg bg-green-600 text-white hover:bg-green-600/90" disabled={busy} onClick={() => decide(p, 'paid')}>
                      <BadgeCheck className="h-4 w-4" /> {busy ? 'Approving...' : 'Approve'}
                    </Button>
                  </div>
                </div>
              )
            })}
          </CardContent>
        </Card>
      )}

      {loading && !data ? (
        <ListSkeleton />
      ) : error && !data ? (
        <PageState isError error={error} onRetry={fetchData} />
      ) : filtered.length === 0 ? (
        <PageState isEmpty emptyTitle="No students found" emptyDescription={search ? 'Try a different search keyword' : 'No active students in your assigned batches.'} />
      ) : (
        <div className="space-y-2">
          {filtered.map((s) => {
            const paid = paidThisMonth.has(s.id)
            const name = s.full_name?.trim() ? s.full_name : 'Student'
            return (
              <div key={s.id} className="flex items-center gap-3 rounded-2xl border border-border/60 bg-card p-3 shadow-sm">
                <button type="button" aria-label={`Overview of ${name}`} onClick={() => openQuick(s)} className="shrink-0 rounded-xl focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
                  <UserAvatar name={name} size="md" />
                </button>
                <button type="button" onClick={() => openFor(s)} className="min-w-0 flex-1 text-left">
                  <p className="truncate text-sm font-semibold text-foreground">{name}</p>
                  <p className="truncate text-xs text-muted-foreground">{s.email}</p>
                  {/* Unknown is not "Due": with no payment history there is no badge and no reminder button. */}
                  {paymentsOk && (
                    <span className="mt-1 inline-flex">
                      {paid ? (
                        <span className="inline-flex items-center gap-1 rounded-full bg-green-100 px-2.5 py-0.5 text-xs font-medium text-green-700 dark:bg-green-900/30 dark:text-green-400">
                          <CheckCircle2 className="h-3 w-3" /> Paid
                        </span>
                      ) : (
                        <StatusBadge status="Due" variant="warning" />
                      )}
                    </span>
                  )}
                </button>
                {paymentsOk && !paid && toWhatsAppNumber(contactPhone(s)) && (
                  <Button type="button" variant="ghost" size="icon" aria-label="Send WhatsApp reminder" onClick={() => remind(s)}>
                    <MessageCircle className="h-5 w-5 text-green-600 dark:text-green-400" />
                  </Button>
                )}
              </div>
            )
          })}
        </div>
      )}

      {ledger.length > 0 && (
        <Card>
          <CardHeader className="pb-2">
            <CardTitle className="text-base">Fee entries</CardTitle>
            <p className="text-sm text-muted-foreground">{q ? `Matching "${search.trim()}"` : 'All years · tap edit to correct an entry'}</p>
          </CardHeader>
          <CardContent className="divide-y divide-border">
            {ledgerRows.map((p) => {
              const st = studentMap.get(p.student_id)
              const paidLike = isPaidLikePaymentStatus(p.status)
              return (
                <div key={p.id} className="flex items-center gap-2 py-3">
                  <div className="min-w-0 flex-1">
                    <p className="truncate text-sm font-medium text-foreground">{st?.full_name?.trim() ? st.full_name : 'Student'}</p>
                    <p className="text-xs text-muted-foreground">
                      {formatFeePeriod(p.month, p.year)} · {paymentMethodLabel(p.payment_method)}
                      {paidLike ? '' : ` · ${formatPaymentStatusLabel(p.status)}`}
                      {p.transaction_id ? ` · ${p.transaction_id}` : ''}
                      {p.verified_by ? ' · Verified' : ''}
                    </p>
                  </div>
                  <p className={cn('shrink-0 font-semibold', 'text-green-600 dark:text-green-400')}>{formatRupees(p.amount)}</p>
                  {canEdit(p) && (
                    <Button type="button" variant="ghost" size="icon-sm" aria-label="Edit entry" onClick={() => openEdit(p)}>
                      <Pencil className="h-4 w-4" />
                    </Button>
                  )}
                </div>
              )
            })}
            {ledgerRemaining > 0 && (
              <div className="pt-3">
                <Button type="button" variant="outline" size="sm" className="w-full rounded-xl" onClick={() => setLedgerLimit((n) => n + LEDGER_PAGE)}>
                  Show {Math.min(LEDGER_PAGE, ledgerRemaining)} more ({ledgerRemaining} remaining)
                </Button>
              </div>
            )}
          </CardContent>
        </Card>
      )}

      <RecordFeeDialog open={sheetOpen} onOpenChange={setSheetOpen} student={sheetStudent} editing={sheetEditing} onSaved={fetchData} />
      <StudentQuickSheet
        student={quick}
        open={quickOpen}
        onOpenChange={setQuickOpen}
        onRecordFee={(qs) => {
          const full = studentMap.get(qs.id)
          if (full) openFor(full)
        }}
        onChat={(qs) => router.push(`/tutor/chat?student=${encodeURIComponent(qs.id)}`)}
      />
      <ProofPreviewDialog
        open={proofOpen}
        onOpenChange={setProofOpen}
        payment={proofPayment}
        studentName={proofPayment && studentMap.get(proofPayment.student_id) ? studentDisplayName(studentMap.get(proofPayment.student_id)!) : 'Student'}
        verify={decide}
      />
    </div>
  )
}
