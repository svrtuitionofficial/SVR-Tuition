'use client'

import { Suspense, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { useSearchParams } from 'next/navigation'
import { Calendar, Clock, FileSpreadsheet, Hourglass, ImageUp, IndianRupee, Loader2, Plus, QrCode, Search, SendHorizontal, X } from 'lucide-react'
import { toast } from 'sonner'
import { createClient } from '@/lib/supabase/client'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { SelectField } from '@/components/ui/FormFieldWrapper'
import { PageState } from '@/components/ui/PageState'
import { ReceiptModal } from '@/components/ui/ReceiptModal'
import { useDataCache } from '@/hooks/use-data-cache'
import { downloadCSV } from '@/lib/csv-export'
import { getTodayIST } from '@/lib/date-utils'
import { formatRupees, MONTH_NAMES } from '@/lib/fee-format'
import { ageBucketOf, ageBuckets, ageOverdue, type AgeBucket } from '@/lib/finance-math'
import { isPaidLikePaymentStatus, isPendingPaymentStatus, normalizePaymentStatus } from '@/lib/payment-status'
import {
  ADMIN_PAYMENT_COLUMNS,
  DUNNING_KEY,
  collectedTotal,
  duesReminderText,
  dunningFromJson,
  familyPhone,
  fetchAllRows,
  filterForExport,
  nz,
  paymentReminderText,
  paymentsCsv,
  studentLabel,
  type AdminStudent,
  type Dunning,
  type StudentDuesItem,
} from '@/lib/payments-admin'
import { errorMessage, isNetworkError, receiptFor, type PaymentRow } from '@/lib/payments-common'
import { computeStudentDues } from '@/lib/tuition-dues'
import { DEFAULT_UPI_ACCOUNTS, defaultUpiAccount, loadUpiAccounts, type UpiAccount } from '@/lib/upi-accounts'
import { openWhatsApp } from '@/lib/whatsapp'
import { cn } from '@/lib/utils'
import type { ReceiptData } from '@/lib/receipt'
import { useConfirm } from '@/components/payments/ConfirmDialog'
import { ShowMoreButton } from '@/components/payments/ShowMoreButton'
import { useWindowed } from '@/components/payments/use-windowed'
import { DunningCard, sendReminderEmails } from '@/components/payments/admin/DunningCard'
import { FeeStartDialog } from '@/components/payments/admin/FeeStartDialog'
import { LedgerRow } from '@/components/payments/admin/LedgerRow'
import { ProofPreviewDialog, type ProofTarget } from '@/components/payments/admin/ProofPreviewDialog'
import { RecordPaymentDialog, type RecordTarget } from '@/components/payments/admin/RecordPaymentDialog'
import { RecordRow } from '@/components/payments/admin/RecordRow'
import { UpiConfigDialog } from '@/components/payments/admin/UpiConfigDialog'

interface PaymentPageData {
  payments: PaymentRow[]
  students: AdminStudent[]
}

type ViewMode = 'ledger' | 'records'

/** `?age=<bucket>` deep link from the Finance cockpit's overdue ageing needs a Suspense boundary around useSearchParams. */
export default function AdminPaymentsPage() {
  return (
    <Suspense fallback={<PageState isLoading loadingMessage="Loading payment records..." />}>
      <AdminPaymentsInner />
    </Suspense>
  )
}

function AdminPaymentsInner() {
  const supabase = useMemo(() => createClient(), [])
  const searchParams = useSearchParams()
  const { confirm, dialog: confirmDialog } = useConfirm()

  const fetchPaymentsData = useCallback(async (): Promise<PaymentPageData> => {
    // Every payment (paged 1000 at a time: PostgREST silently caps one response at 1000 rows), newest first.
    // The dues ledger needs each student's full history, so this stays a full read of the selected columns.
    const [paymentRows, studentsResponse] = await Promise.all([
      fetchAllRows<PaymentRow>((from, to) =>
        supabase.from('payments').select(ADMIN_PAYMENT_COLUMNS).order('created_at', { ascending: false }).order('id').range(from, to)
      ),
      fetch('/api/admin/users?role=student'),
    ])
    const studentsResult = await studentsResponse.json().catch(() => ({}))
    if (!studentsResponse.ok) throw new Error(studentsResult.error || 'Failed to load students')
    const activeStudents = ((studentsResult.data as AdminStudent[] | undefined) ?? []).filter((s) => s.is_active)
    return { payments: paymentRows, students: activeStudents }
  }, [supabase])

  const { data, error: pageError, isLoading: loading, mutate: refreshData } = useDataCache(fetchPaymentsData, { ttl: 60000, cacheKey: 'admin-payments-data' })

  useEffect(() => {
    if (pageError) {
      console.error(pageError)
      toast.error(pageError.message || 'Failed to load payment data')
    }
  }, [pageError])

  // Live copy of the cached rows: realtime patches land here without a full-ledger refetch.
  const [payments, setPayments] = useState<PaymentRow[]>([])
  useEffect(() => {
    if (data) setPayments(data.payments)
  }, [data])
  const students = useMemo(() => data?.students ?? [], [data])

  const [searchInput, setSearchInput] = useState('')
  const [search, setSearch] = useState('')
  useEffect(() => {
    // The field owns keystrokes; the ledger / records re-filter only after the typing pause.
    const t = setTimeout(() => setSearch(searchInput), 250)
    return () => clearTimeout(t)
  }, [searchInput])
  const [statusFilter, setStatusFilter] = useState('all')
  const [monthFilter, setMonthFilter] = useState('all')
  const [viewMode, setViewMode] = useState<ViewMode>('ledger')
  const [exporting, setExporting] = useState(false)
  const [sendingReminders, setSendingReminders] = useState(false)
  const [ageFilter, setAgeFilter] = useState<number | null>(null)
  const [newProofs, setNewProofs] = useState(0)
  const [verifying, setVerifying] = useState<string | null>(null)
  const [upiAccounts, setUpiAccounts] = useState<UpiAccount[]>(DEFAULT_UPI_ACCOUNTS)
  const [upiOpen, setUpiOpen] = useState(false)
  const [recordTarget, setRecordTarget] = useState<RecordTarget | null>(null)
  const [proofTarget, setProofTarget] = useState<ProofTarget | null>(null)
  const [feeStartStudent, setFeeStartStudent] = useState<AdminStudent | null>(null)
  const [receipt, setReceipt] = useState<ReceiptData | null>(null)
  const [dun, setDun] = useState<Dunning | null>(null)
  const [dunError, setDunError] = useState(false)
  const today = getTodayIST()

  useEffect(() => {
    let active = true
    loadUpiAccounts(supabase).then((list) => {
      if (active && list.length > 0) setUpiAccounts(list)
    })
    return () => {
      active = false
    }
  }, [supabase])

  useEffect(() => {
    let active = true
    supabase
      .from('chat_settings')
      .select('setting_value')
      .eq('setting_key', DUNNING_KEY)
      .maybeSingle()
      .then(({ data: row, error }: { data: { setting_value?: unknown } | null; error: unknown }) => {
        if (!active) return
        if (error) setDunError(true)
        else setDun(dunningFromJson(row?.setting_value))
      })
    return () => {
      active = false
    }
  }, [supabase])

  const saveDunning = useCallback(
    async (patch: Partial<Dunning>) => {
      const prev = dun
      const next: Dunning = { ...(dun ?? dunningFromJson(null)), ...patch }
      setDun(next)
      const { error } = await supabase
        .from('chat_settings')
        .upsert({ setting_key: DUNNING_KEY, setting_value: next, updated_at: new Date().toISOString() }, { onConflict: 'setting_key' })
      if (error) {
        setDun(prev)
        toast.error('Could not save reminder settings', { description: error.message })
      }
    },
    [dun, supabase]
  )

  // Finance -> "Overdue 31-60 days": open the transactions list on that ageing bucket.
  const ageParam = Number.parseInt(searchParams.get('age') ?? '', 10)
  useEffect(() => {
    if (Number.isFinite(ageParam) && ageParam >= 0 && ageParam < ageBuckets.length) {
      setViewMode('records')
      setStatusFilter('pending')
      setAgeFilter(ageParam)
    }
  }, [ageParam])

  // Live proof queue: while mounted, payment changes re-read only the rows that changed (debounced), and a newly
  // uploaded pending proof raises the banner. No full-ledger refetch.
  const paymentsRef = useRef(payments)
  paymentsRef.current = payments
  useEffect(() => {
    const changed = new Set<string>()
    const deleted = new Set<string>()
    let flush: ReturnType<typeof setTimeout> | null = null
    let alive = true

    async function apply() {
      const ids = [...changed]
      const gone = new Set(deleted)
      changed.clear()
      deleted.clear()
      try {
        const rows: PaymentRow[] = []
        for (let i = 0; i < ids.length; i += 200) {
          const { data: part, error } = await supabase.from('payments').select(ADMIN_PAYMENT_COLUMNS).in('id', ids.slice(i, i + 200))
          if (error) throw error
          rows.push(...((part as PaymentRow[]) ?? []))
        }
        if (!alive) return
        const fresh = new Map(rows.map((r) => [r.id, r]))
        setPayments((prev) => {
          const known = new Set(prev.map((p) => p.id))
          const added = [...fresh.values()].filter((p) => !known.has(p.id)).sort((a, b) => (b.created_at ?? '').localeCompare(a.created_at ?? ''))
          return [...added, ...prev.filter((p) => !gone.has(p.id)).map((p) => fresh.get(p.id) ?? p)]
        })
      } catch {
        // The next refresh catches up.
      }
    }

    const channel = supabase
      .channel('admin-payments-live')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'payments' }, (payload: { eventType: string; new: Record<string, unknown>; old: Record<string, unknown> }) => {
        if (payload.eventType === 'DELETE') {
          const id = payload.old?.id
          if (id != null) deleted.add(String(id))
        } else {
          const rec = payload.new ?? {}
          const id = rec.id
          if (id == null) return
          changed.add(String(id))
          // A pending row that now carries a proof the page has not seen yet = a new proof upload.
          const had = paymentsRef.current.find((x) => x.id === String(id))
          if (isPendingPaymentStatus(rec.status as string) && nz(rec.proof_url as string | null) && !nz(had?.proof_url)) setNewProofs((n) => n + 1)
        }
        if (flush) clearTimeout(flush)
        flush = setTimeout(apply, 600)
      })
      .subscribe()
    return () => {
      alive = false
      if (flush) clearTimeout(flush)
      supabase.removeChannel(channel)
    }
  }, [supabase])

  const studentMap = useMemo(() => new Map(students.map((s) => [s.id, s])), [students])
  const now = new Date()
  const currentMonthNum = now.getMonth() + 1

  const studentDuesList = useMemo<StudentDuesItem[]>(() => {
    // Bucket once (O(payments)) instead of scanning every payment per student (O(students × payments)).
    const byStudent = new Map<string, PaymentRow[]>()
    for (const p of payments) {
      const list = byStudent.get(p.student_id)
      if (list) list.push(p)
      else byStudent.set(p.student_id, [p])
    }
    const year = new Date().getFullYear()
    return students
      .map((s) => {
        const sPayments = byStudent.get(s.id) ?? []
        return { student: s, payments: sPayments, dues: computeStudentDues(s.created_at, sPayments, year) }
      })
      .sort((a, b) => b.dues.totalDuePaise - a.dues.totalDuePaise)
  }, [payments, students])

  const stats = useMemo(() => {
    const d = new Date()
    const thisMonthPaid = payments.filter((p) => isPaidLikePaymentStatus(p.status) && p.month === d.getMonth() + 1 && p.year === d.getFullYear()).reduce((s, p) => s + p.amount, 0)
    const totalCollected = payments.filter((p) => isPaidLikePaymentStatus(p.status)).reduce((s, p) => s + p.amount, 0)
    const totalPendingDues = studentDuesList.reduce((s, item) => s + item.dues.totalDuePaise, 0)
    const studentsWithDues = studentDuesList.filter((item) => item.dues.totalDuePaise > 0).length
    return { total: totalCollected, pending: totalPendingDues, month: thisMonthPaid, studentsWithDues }
  }, [payments, studentDuesList])

  const filtered = useMemo(() => {
    const q = search.toLowerCase()
    const y = new Date().getFullYear()
    return payments.filter((p) => {
      const s = studentMap.get(p.student_id)
      if (!s) return false
      const matchesSearch = !q || (s.full_name || '').toLowerCase().includes(q) || s.email.toLowerCase().includes(q)
      const matchesStatus = statusFilter === 'all' || normalizePaymentStatus(p.status) === statusFilter
      const matchesMonth = monthFilter === 'all' ? true : monthFilter === 'current' ? p.month === currentMonthNum && p.year === y : String(p.month) === monthFilter
      const matchesAge = ageFilter === null || ageBucketOf(p, today) === ageFilter
      return matchesSearch && matchesStatus && matchesMonth && matchesAge
    })
  }, [payments, studentMap, search, statusFilter, monthFilter, ageFilter, currentMonthNum, today])

  // Who is overdue, by ageing bucket, from the rows already in memory (no extra download).
  const ageing = useMemo<AgeBucket[]>(() => ageOverdue(payments.filter((p) => studentMap.has(p.student_id)), today), [payments, studentMap, today])

  const filteredLedger = useMemo(() => {
    const q = search.toLowerCase()
    return studentDuesList.filter((item) => {
      const name = (item.student.full_name || '').toLowerCase()
      const email = item.student.email.toLowerCase()
      const matchesSearch = !q || name.includes(q) || email.includes(q)
      if (statusFilter === 'all') return matchesSearch
      if (statusFilter === 'pending') return matchesSearch && item.dues.totalDuePaise > 0
      if (statusFilter === 'paid') return matchesSearch && item.dues.totalDuePaise === 0
      return matchesSearch
    })
  }, [studentDuesList, search, statusFilter])

  const filteredTotal = useMemo(() => collectedTotal(filtered), [filtered])

  // Every student / every payment ever recorded: page them so low-RAM phones don't mount thousands of rows.
  const ledger = useWindowed(filteredLedger)
  const records = useWindowed(filtered)

  // Infinite scroll: mount the next window of rows as the end of the list nears (ShowMore stays as a fallback).
  const sentinel = useRef<HTMLDivElement | null>(null)
  const activeWindow = viewMode === 'ledger' ? ledger : records
  const activeRef = useRef(activeWindow)
  activeRef.current = activeWindow
  useEffect(() => {
    const el = sentinel.current
    if (!el || typeof IntersectionObserver === 'undefined') return
    const io = new IntersectionObserver((entries) => {
      if (entries.some((e) => e.isIntersecting) && activeRef.current.remaining > 0) activeRef.current.showMore()
    }, { rootMargin: '800px 0px' })
    io.observe(el)
    return () => io.disconnect()
  }, [])

  const openRecord = (defaults?: RecordTarget['defaults']) => setRecordTarget({ defaults })
  const openEdit = (p: PaymentRow) => setRecordTarget({ editing: p })

  const verify = useCallback(
    async (p: PaymentRow, newStatus: 'paid' | 'failed' = 'paid'): Promise<boolean> => {
      setVerifying(p.id)
      try {
        try {
          const response = await fetch('/api/payments/record', {
            method: 'PATCH',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ paymentId: p.id, status: newStatus }),
          })
          if (!response.ok) {
            const result = await response.json().catch(() => ({}))
            throw new Error(result.error || 'Failed to update payment verification')
          }
        } catch (apiErr) {
          // Only an unreachable network justifies bypassing the API. A 400/403/429 means the write was
          // rejected; writing straight to Supabase would skip event logging and tell the admin nothing.
          if (!isNetworkError(apiErr)) throw apiErr
          const adminUid = (await supabase.auth.getUser()).data.user?.id ?? null
          const nowIso = new Date().toISOString()
          const update: Record<string, unknown> = { status: newStatus, updated_at: nowIso }
          if (newStatus === 'paid') {
            update.verified_by = adminUid
            update.verified_at = nowIso
            if (!nz(p.paid_at)) update.paid_at = nowIso
          }
          const { error } = await supabase.from('payments').update(update).eq('id', p.id)
          if (error) throw new Error(error.message)
        }
        toast.success(newStatus === 'paid' ? 'Payment verified & marked paid!' : 'Payment marked as failed/rejected')
        await refreshData()
        return true
      } catch (err) {
        toast.error(errorMessage(err, 'Failed to update payment verification'))
        return false
      } finally {
        setVerifying(null)
      }
    },
    [supabase, refreshData]
  )

  // The reminders quote a UPI id the parent must pay into: use the account the admin configured on this
  // very page, not the hard-coded fallback.
  const upiAccount = useMemo(() => defaultUpiAccount(upiAccounts), [upiAccounts])

  function remindOnWhatsApp(p: PaymentRow, s: AdminStudent) {
    if (!openWhatsApp(familyPhone(s), paymentReminderText(p, s, upiAccount))) toast.error('No phone number on this student profile')
  }

  function remindStudentDuesOnWhatsApp(item: StudentDuesItem) {
    const phone = familyPhone(item.student)
    if (!phone) {
      toast.error('No phone number found on this student profile')
      return
    }
    if (!openWhatsApp(phone, duesReminderText(item, upiAccount))) toast.error('Could not open WhatsApp on this device')
  }

  function handleExport() {
    setExporting(true)
    try {
      let month: number | null = null
      let year: number | null = null
      if (monthFilter === 'current') {
        month = currentMonthNum
        year = now.getFullYear()
      } else if (monthFilter !== 'all') {
        month = Number.parseInt(monthFilter, 10) || null
        year = now.getFullYear()
      }
      const rows = filterForExport(payments, statusFilter !== 'all' ? statusFilter : null, month, year)
      downloadCSV(paymentsCsv(rows, studentMap), 'payments_export')
      toast.success('Payment report ready for share / download')
    } catch (e) {
      toast.error(errorMessage(e, 'Failed to export payment report'))
    } finally {
      setExporting(false)
    }
  }

  async function sendReminders() {
    if (sendingReminders) return
    setSendingReminders(true)
    await sendReminderEmails(confirm)
    setSendingReminders(false)
  }

  const showReceipt = (p: PaymentRow, s: AdminStudent | undefined) =>
    setReceipt(
      receiptFor(p, {
        studentName: s && nz(s.full_name) ? s.full_name : s && s.email ? s.email : 'Student',
        studentEmail: s?.email,
        payerName: 'Parent / Student',
      })
    )

  const openProof = (url: string, studentName: string, amount: number, payment: PaymentRow) => setProofTarget({ url, studentName, amount, payment })

  function reviewNewProofs() {
    setNewProofs(0)
    setAgeFilter(null)
    setStatusFilter('pending')
    setViewMode('records')
  }

  const monthOpts = [
    { value: 'all', label: 'All Months' },
    { value: 'current', label: `Current Month (${MONTH_NAMES[now.getMonth()]})` },
    ...MONTH_NAMES.map((name, i) => ({ value: String(i + 1), label: name })),
  ]

  const tile = (icon: React.ReactNode, label: string, value: string, valueClass: string, borderClass?: string, caption?: string) => (
    <div className={cn('rounded-2xl border bg-card p-4 text-card-foreground', borderClass ?? 'border-border')}>
      {icon}
      <p className="mt-1 text-sm text-muted-foreground">{label}</p>
      <p className={cn('truncate text-2xl font-bold', valueClass)}>{value}</p>
      {caption && <p className="text-xs text-muted-foreground">{caption}</p>}
    </div>
  )

  const filterChip = (label: string, value: string, activeClass: string) => (
    <button
      type="button"
      onClick={() => setStatusFilter(value)}
      aria-pressed={statusFilter === value}
      className={cn('rounded-full px-3 py-1.5 text-sm font-bold transition', statusFilter === value ? cn(activeClass, 'text-white') : 'bg-muted text-foreground')}
    >
      {label}
    </button>
  )

  const searchField = (
    <div className="relative">
      <Search className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" aria-hidden="true" />
      <Input placeholder="Search student name or email..." value={searchInput} onChange={(e) => setSearchInput(e.target.value)} className="pl-10" aria-label="Search student name or email" />
    </div>
  )

  const hasData = !!data

  return (
    <div className="space-y-4">
      <div className="space-y-2">
        <div className="flex items-start justify-between gap-2">
          <div>
            <h1 className="text-2xl font-bold">Payment Management</h1>
            <p className="text-sm text-muted-foreground">Track collections, record cash/UPI, and audit receipts</p>
          </div>
          <Button type="button" variant="outline" size="icon" onClick={sendReminders} disabled={sendingReminders} title="Send reminder emails" aria-label="Send reminder emails">
            {sendingReminders ? <Loader2 className="h-4 w-4 animate-spin" /> : <SendHorizontal className="h-4 w-4" />}
          </Button>
        </div>
        <div className="flex flex-wrap gap-2">
          <Button type="button" size="sm" variant="outline" onClick={() => setUpiOpen(true)}>
            <QrCode className="h-[15px] w-[15px]" /> UPI & QR
          </Button>
          <Button type="button" size="sm" variant="outline" onClick={handleExport} disabled={exporting || !hasData}>
            <FileSpreadsheet className="h-[15px] w-[15px]" /> Export CSV
          </Button>
          <Button type="button" size="sm" onClick={() => openRecord()}>
            <Plus className="h-4 w-4" /> Record
          </Button>
        </div>
      </div>

      {newProofs > 0 && (
        <div className="flex items-center gap-2 rounded-2xl border border-blue-600/40 bg-blue-600/10 py-1 pl-4 pr-1" role="status" aria-live="polite">
          <ImageUp className="h-[18px] w-[18px] text-blue-600" aria-hidden="true" />
          <span className="flex-1 text-sm font-bold">{newProofs === 1 ? 'New payment proof' : `${newProofs} new payment proofs`}</span>
          <Button type="button" size="sm" onClick={reviewNewProofs}>
            Review
          </Button>
          <Button type="button" variant="ghost" size="icon-sm" onClick={() => setNewProofs(0)} aria-label="Dismiss">
            <X className="h-4 w-4 text-muted-foreground" />
          </Button>
        </div>
      )}

      {loading && !hasData ? (
        <PageState isLoading loadingMessage="Loading payment records..." />
      ) : pageError && !hasData ? (
        <PageState isError error={pageError} onRetry={() => refreshData()} />
      ) : (
        <>
          {/* Metrics tiles: three across, stacked on narrow phones. */}
          <div className="grid grid-cols-1 gap-2 sm:grid-cols-3">
            {tile(<IndianRupee className="h-[18px] w-[18px] text-green-600" aria-hidden="true" />, 'Total Collected', formatRupees(stats.total), 'text-green-600')}
            {tile(
              <Clock className={cn('h-[18px] w-[18px]', stats.pending > 0 ? 'text-red-500' : 'text-emerald-600')} aria-hidden="true" />,
              'Outstanding Dues',
              formatRupees(stats.pending),
              stats.pending > 0 ? 'text-red-600' : 'text-emerald-600',
              stats.pending > 0 ? 'border-red-500' : undefined,
              `${stats.studentsWithDues} student${stats.studentsWithDues === 1 ? '' : 's'} with back-dues`
            )}
            {tile(<Calendar className="h-[18px] w-[18px] text-blue-600" aria-hidden="true" />, 'This Month Paid', formatRupees(stats.month), 'text-blue-600')}
          </div>

          {/* View mode switcher */}
          <div className="flex gap-1 rounded-xl bg-muted p-1" role="tablist">
            {(
              [
                { value: 'ledger', label: 'Student Dues Ledger', count: stats.studentsWithDues },
                { value: 'records', label: 'All Transactions', count: filtered.length },
              ] as { value: ViewMode; label: string; count: number }[]
            ).map((o) => (
              <button
                key={o.value}
                type="button"
                role="tab"
                aria-selected={viewMode === o.value}
                onClick={() => setViewMode(o.value)}
                className={cn('flex-1 rounded-lg px-2 py-2 text-sm transition', viewMode === o.value ? 'bg-card font-bold shadow-sm' : 'font-medium text-muted-foreground')}
              >
                {o.label} <span className="tabular-nums">({o.count})</span>
              </button>
            ))}
          </div>

          {viewMode === 'ledger' ? (
            <div className="rounded-2xl border border-border bg-card p-4 text-card-foreground">
              <h2 className="font-bold">Student Dues Ledger ({filteredLedger.length})</h2>
              <p className="mb-3 text-xs text-muted-foreground">Total Outstanding Back-Dues: {formatRupees(stats.pending)} • Tap any unpaid month chip to record fee</p>
              {searchField}
              <div className="flex flex-wrap gap-2 py-2">
                {filterChip(`All Students (${studentDuesList.length})`, 'all', 'bg-blue-600')}
                {filterChip(`With Dues (${stats.studentsWithDues})`, 'pending', 'bg-red-600')}
                {filterChip(`Cleared (${studentDuesList.length - stats.studentsWithDues})`, 'paid', 'bg-green-600')}
              </div>
              {filteredLedger.length === 0 ? (
                <div className="py-10 text-center">
                  <p className="font-semibold">No students found</p>
                  <p className="text-sm text-muted-foreground">No students match the current search or status filter.</p>
                </div>
              ) : (
                ledger.visible.map((item, i) => (
                  <LedgerRow
                    key={item.student.id}
                    item={item}
                    isLast={i === ledger.visible.length - 1}
                    onRecord={(studentId, month, year, amountPaise) => openRecord({ studentId, month, year, amountPaise })}
                    onReviewProof={(p, studentName) => openProof(p.proof_url ?? '', studentName, p.amount, p)}
                    onSetStartMonth={() => setFeeStartStudent(item.student)}
                    onRemind={() => remindStudentDuesOnWhatsApp(item)}
                  />
                ))
              )}
              <ShowMoreButton remaining={ledger.remaining} pageSize={ledger.pageSize} onClick={ledger.showMore} />
            </div>
          ) : (
            <>
              <DunningCard
                dun={dun}
                dunError={dunError}
                onSave={saveDunning}
                ageing={ageing}
                nameOf={(id) => {
                  const s = studentMap.get(id)
                  return s ? studentLabel(s) : 'Student'
                }}
                onOpenBucket={(b) => {
                  setStatusFilter('pending')
                  setAgeFilter(b)
                }}
                confirm={confirm}
              />
              {searchField}
              <div className="grid grid-cols-2 gap-2">
                <SelectField
                  value={statusFilter}
                  onChange={(e) => setStatusFilter(e.target.value)}
                  aria-label="Status filter"
                  options={[
                    { value: 'all', label: 'All Status' },
                    { value: 'paid', label: 'Paid' },
                    { value: 'pending', label: 'Pending' },
                    { value: 'failed', label: 'Failed' },
                    { value: 'refunded', label: 'Refunded' },
                  ]}
                />
                <SelectField value={monthFilter} onChange={(e) => setMonthFilter(e.target.value)} aria-label="Month filter" options={monthOpts} />
              </div>
              {ageFilter !== null && (
                <div>
                  <button type="button" onClick={() => setAgeFilter(null)} className="inline-flex items-center gap-1 rounded-full bg-primary px-3 py-1 text-xs font-bold text-primary-foreground">
                    <Hourglass className="h-3 w-3" aria-hidden="true" /> Overdue {ageBuckets[ageFilter].label} ✕
                  </button>
                </div>
              )}
              <div className="rounded-2xl border border-border bg-card p-4 text-card-foreground">
                <h2 className="font-bold">Payment Records ({filtered.length})</h2>
                <p className="text-xs text-muted-foreground">Total Collected in View: {formatRupees(filteredTotal)} · Filter by month or status</p>
                {filtered.length === 0 ? (
                  <div className="py-10 text-center">
                    <p className="font-semibold">No payment records found</p>
                    <p className="text-sm text-muted-foreground">Try clearing filters or search to view records.</p>
                  </div>
                ) : (
                  records.visible.map((p, i) => {
                    const s = studentMap.get(p.student_id)
                    return (
                      <RecordRow
                        key={p.id}
                        payment={p}
                        student={s}
                        isLast={i === records.visible.length - 1}
                        verifyingId={verifying}
                        onEdit={() => openEdit(p)}
                        onPreview={() => openProof(p.proof_url ?? '', s && nz(s.full_name) ? s.full_name : 'Student', p.amount, p)}
                        onReceipt={() => showReceipt(p, s)}
                        onVerify={(status) => verify(p, status)}
                        onWhatsApp={() => {
                          if (s) remindOnWhatsApp(p, s)
                        }}
                      />
                    )
                  })
                )}
                <ShowMoreButton remaining={records.remaining} pageSize={records.pageSize} onClick={records.showMore} />
              </div>
            </>
          )}
          <div ref={sentinel} aria-hidden="true" />
        </>
      )}

      <RecordPaymentDialog target={recordTarget} onOpenChange={(o) => !o && setRecordTarget(null)} students={students} confirm={confirm} onChanged={() => void refreshData()} />
      <ProofPreviewDialog target={proofTarget} onOpenChange={(o) => !o && setProofTarget(null)} verify={verify} />
      <UpiConfigDialog open={upiOpen} onOpenChange={setUpiOpen} accounts={upiAccounts} onSaved={setUpiAccounts} />
      <FeeStartDialog student={feeStartStudent} onOpenChange={(o) => !o && setFeeStartStudent(null)} payments={payments} onApplied={() => void refreshData()} />
      <ReceiptModal receipt={receipt} open={receipt !== null} onOpenChange={(o) => !o && setReceipt(null)} />
      {confirmDialog}
    </div>
  )
}
