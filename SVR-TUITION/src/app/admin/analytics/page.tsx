'use client'

import { useCallback, useEffect, useState } from 'react'
import Link from 'next/link'
import { createClient } from '@/lib/supabase/client'
import { exportData, ExportType } from '@/lib/csv-export'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { PageState } from '@/components/ui/PageState'
import { Skeleton } from '@/components/ui/skeleton'
import { ConfirmHost, useConfirm } from '@/components/admin/ConfirmDialog'
import { useOnlineSync } from '@/hooks/useOnlineSync'
import { type AdminOverview, adminRiskCacheKey, attendanceRate, overviewToJson, parseAdminOverview } from '@/lib/admin-overview'
import { type AdminRisk, analyticsOverviewFallback, fetchAdminOverview, loadAdminRisk } from '@/lib/admin-overview-data'
import { formatRupees } from '@/lib/finance-math'
import { readOfflineCache, writeOfflineCache } from '@/lib/offline-store'
import { toast } from 'sonner'
import {
  Activity,
  ArrowDownRight,
  ArrowUpRight,
  BarChart3,
  BookOpen,
  Calendar,
  CreditCard,
  Download,
  FileSpreadsheet,
  FileText,
  GraduationCap,
  MessageCircleQuestionMark,
  RefreshCw,
  Send,
  ShieldAlert,
  TrendingDown,
  TrendingUp,
  Users,
  Wallet,
} from 'lucide-react'

interface DashboardStats {
  totalStudents: number
  activeStudents: number
  totalTutors: number
  activeTutors: number
  totalBatches: number
  activeBatches: number
  pendingPayments: number
  totalPendingAmount: number
  todayAttendanceRate: number
  recentEnrollments: number
  recentHomework: number
  recentMessages: number
}

interface AnalyticsRecord {
  date: string
  active_students: number
  attendance_rate: number | null
  payments_collected: number
  new_enrollments: number
  messages_sent?: number | null
}

interface AnalyticsData {
  stats: DashboardStats
  analytics: AnalyticsRecord[]
}

interface CachedAnalytics {
  overview: Record<string, unknown>
  analytics: AnalyticsRecord[]
  recentMessages: number
}

const ANALYTICS_CACHE_KEY = 'admin-analytics'

const exports: { type: ExportType; label: string; icon: typeof Users; tone: string }[] = [
  { type: 'students', label: 'Students', icon: Users, tone: 'text-sky-600 dark:text-sky-400' },
  { type: 'tutors', label: 'Tutors', icon: GraduationCap, tone: 'text-emerald-600 dark:text-emerald-400' },
  { type: 'attendance', label: 'Attendance', icon: Calendar, tone: 'text-green-600 dark:text-green-400' },
  { type: 'payments', label: 'Payments', icon: CreditCard, tone: 'text-amber-600 dark:text-amber-400' },
  { type: 'marks', label: 'Results', icon: FileText, tone: 'text-indigo-600 dark:text-indigo-400' },
  { type: 'analytics', label: 'Analytics', icon: BarChart3, tone: 'text-blue-600 dark:text-blue-400' },
]

function statsFrom(o: AdminOverview, recentMessages: number): DashboardStats {
  return {
    totalStudents: o.studentsTotal,
    activeStudents: o.studentsActive,
    totalTutors: o.tutorsTotal,
    activeTutors: o.tutorsActive,
    totalBatches: o.batchesTotal,
    activeBatches: o.batchesActive,
    pendingPayments: o.pendingCount ?? 0,
    totalPendingAmount: o.pendingAmount ?? 0,
    todayAttendanceRate: attendanceRate(o),
    recentEnrollments: o.enrollments7d,
    recentHomework: o.homework7d,
    recentMessages,
  }
}

const pct = (a: number, b: number) => (b > 0 ? Math.round((a / b) * 100) : 0)
const rateClass = (r: number) => (r >= 80 ? 'text-green-600 dark:text-green-400' : r >= 60 ? 'text-amber-600 dark:text-amber-400' : 'text-red-600 dark:text-red-400')
const rateBar = (r: number) => (r >= 80 ? 'bg-green-500' : r >= 60 ? 'bg-amber-500' : 'bg-red-500')

export default function AdminAnalyticsPage() {
  const supabase = createClient()
  const { confirm, host } = useConfirm()
  const [data, setData] = useState<AnalyticsData | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [risk, setRisk] = useState<AdminRisk | null>(null)
  const [riskLoading, setRiskLoading] = useState(true)
  const [riskError, setRiskError] = useState(false)
  const [showAllRisk, setShowAllRisk] = useState(false)
  const [exporting, setExporting] = useState<ExportType | null>(null)
  const [updatingAnalytics, setUpdatingAnalytics] = useState(false)
  const [sendingDigest, setSendingDigest] = useState(false)

  const loadData = useCallback(async () => {
    try {
      const weekAgo = new Date(Date.now() - 7 * 86400000).toISOString()
      // admin_overview() and the trend snapshot in parallel: two requests instead of eleven.
      const [overviewRpc, trendRes] = await Promise.all([
        fetchAdminOverview(supabase),
        supabase
          .from('analytics_daily')
          .select('date, active_students, attendance_rate, payments_collected, new_enrollments, messages_sent')
          .order('date', { ascending: false })
          .limit(30),
      ])
      if (trendRes.error) throw trendRes.error
      const trend = (trendRes.data ?? []) as AnalyticsRecord[]
      const o = overviewRpc ?? (await analyticsOverviewFallback(supabase, weekAgo))
      // Counting `messages` directly runs under a policy that only exposes the admin's own messages, so the tile
      // always read near zero. analytics_daily is institution-wide and is already fetched here.
      const weekAgoDate = weekAgo.slice(0, 10)
      const recentMessages = trend.filter((r) => (r.date ?? '') >= weekAgoDate).reduce((s, r) => s + (r.messages_sent ?? 0), 0)
      const analytics = [...trend].reverse()
      setData({ stats: statsFrom(o, recentMessages), analytics })
      setError(null)
      void writeOfflineCache<CachedAnalytics>(ANALYTICS_CACHE_KEY, { overview: overviewToJson(o), analytics, recentMessages })
    } catch (e) {
      console.error('Error loading analytics:', e)
      setError(e instanceof Error ? e.message : 'Unable to load analytics right now')
    } finally {
      setLoading(false)
    }
  }, [supabase])

  const loadRisk = useCallback(async () => {
    setRiskLoading(true)
    try {
      const r = await loadAdminRisk(supabase)
      setRisk(r)
      setRiskError(false)
      void writeOfflineCache<AdminRisk>(adminRiskCacheKey, r)
    } catch (e) {
      console.error('Risk scan failed:', e)
      setRiskError(true)
    } finally {
      setRiskLoading(false)
    }
  }, [supabase])

  useEffect(() => {
    let cancelled = false
    void (async () => {
      const [cached, cachedRisk] = await Promise.all([readOfflineCache<CachedAnalytics>(ANALYTICS_CACHE_KEY), readOfflineCache<AdminRisk>(adminRiskCacheKey)])
      if (cancelled) return
      if (cached) {
        setData({ stats: statsFrom(parseAdminOverview(cached.overview), cached.recentMessages ?? 0), analytics: cached.analytics ?? [] })
        setLoading(false)
      }
      if (cachedRisk) setRisk(cachedRisk)
      await Promise.all([loadData(), loadRisk()])
    })()
    return () => {
      cancelled = true
    }
  }, [loadData, loadRisk])

  const refreshAll = useCallback(() => {
    void loadData()
    void loadRisk()
  }, [loadData, loadRisk])
  useOnlineSync(refreshAll)

  async function handleRefreshAnalytics() {
    setUpdatingAnalytics(true)
    try {
      const { error: rpcError } = await supabase.rpc('update_daily_analytics')
      if (rpcError) throw rpcError
      await loadData()
      toast.success('Analytics refreshed successfully')
    } catch (e) {
      console.error('Error updating analytics:', e)
      toast.error('Failed to refresh analytics')
    } finally {
      setUpdatingAnalytics(false)
    }
  }

  async function handleExport(type: ExportType) {
    setExporting(type)
    try {
      await exportData(type)
      toast.success(`${type.charAt(0).toUpperCase() + type.slice(1)} exported successfully`)
    } catch (e) {
      console.error('Export error:', e)
      toast.error('Failed to export data. Please try again.')
    } finally {
      setExporting(null)
    }
  }

  async function sendDigest() {
    const ok = await confirm({
      title: 'Send weekly digest',
      message: "Send this week's progress digest (attendance, homework, tests, fees) to every student and linked parent now? It also goes out automatically every Sunday.",
      confirmLabel: 'Send now',
    })
    if (!ok) return
    setSendingDigest(true)
    try {
      const res = await fetch('/api/admin/engagement', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ job: 'digest' }) })
      const r = (await res.json().catch(() => ({}))) as { students?: number; notifications?: number; pushSent?: number; error?: string }
      if (!res.ok) throw new Error(r.error || 'Failed to send weekly digest')
      toast.success(`Digest sent for ${r.students ?? 0} student(s): ${r.notifications ?? 0} alerts, ${r.pushSent ?? 0} push delivered`)
    } catch (e) {
      toast.error(e instanceof Error && e.message ? e.message : 'Failed to send weekly digest')
    } finally {
      setSendingDigest(false)
    }
  }

  if (loading && !data) {
    return <PageState isLoading loadingMessage="Loading analytics dashboard..." />
  }

  const stats = data?.stats
  const analytics = data?.analytics ?? []
  const rate = stats?.todayAttendanceRate || 0
  const attendanceIsGood = rate >= 80
  const attendanceIsAverage = rate >= 60 && rate < 80

  const metricCards = stats
    ? [
        { title: 'Students', value: String(stats.activeStudents), subtitle: `of ${stats.totalStudents} active`, icon: Users, tone: 'text-sky-600 dark:text-sky-400', badge: `${pct(stats.activeStudents, stats.totalStudents)}%`, trendUp: true },
        { title: 'Tutors', value: String(stats.activeTutors), subtitle: `of ${stats.totalTutors} active`, icon: GraduationCap, tone: 'text-emerald-600 dark:text-emerald-400', badge: `${pct(stats.activeTutors, stats.totalTutors)}%`, trendUp: true },
        { title: 'Batches', value: String(stats.activeBatches), subtitle: `of ${stats.totalBatches} active`, icon: BookOpen, tone: 'text-amber-600 dark:text-amber-400', badge: `${pct(stats.activeBatches, stats.totalBatches)}%`, trendUp: true },
        { title: 'Pending Fees', value: formatRupees(stats.totalPendingAmount), subtitle: `${stats.pendingPayments} payment(s)`, icon: Wallet, tone: 'text-rose-600 dark:text-rose-400', badge: `${stats.pendingPayments}`, trendUp: false },
      ]
    : []

  const risks = risk?.risks ?? []
  const shownRisks = showAllRisk ? risks : risks.slice(0, 8)

  return (
    <div className="space-y-6">
      <ConfirmHost {...host} />
      <div className="relative overflow-hidden rounded-2xl border bg-gradient-to-br from-sky-500/10 via-cyan-500/5 to-emerald-500/10 p-6">
        <div className="absolute -top-16 -right-16 h-44 w-44 rounded-full bg-sky-500/10 blur-3xl" />
        <div className="relative flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
          <div>
            <p className="text-xs font-semibold uppercase tracking-[0.16em] text-sky-600 dark:text-sky-400">Admin Insights</p>
            <h1 className="mt-1 flex items-center gap-3 text-2xl font-bold md:text-3xl">
              <span className="rounded-xl bg-sky-500/15 p-2 text-sky-600 dark:text-sky-400">
                <BarChart3 className="h-6 w-6" />
              </span>
              Analytics Dashboard
            </h1>
            <p className="mt-1 text-sm text-muted-foreground">Live academic and payment performance snapshot with export-ready reports.</p>
          </div>

          <div className="flex flex-col items-start gap-1 sm:items-end">
            <Button variant="outline" onClick={handleRefreshAnalytics} disabled={updatingAnalytics} className="gap-2">
              <RefreshCw className={`h-4 w-4 ${updatingAnalytics ? 'animate-spin' : ''}`} />
              {updatingAnalytics ? 'Refreshing...' : 'Refresh trend now (optional)'}
            </Button>
            <p className="text-xs text-muted-foreground">The daily trend snapshot updates automatically every night.</p>
          </div>
        </div>
      </div>

      {error && !stats ? (
        <PageState isError error={error} onRetry={refreshAll} />
      ) : stats ? (
        <>
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
            {metricCards.map((item) => {
              const Icon = item.icon
              const TrendIcon = item.trendUp ? ArrowUpRight : ArrowDownRight
              return (
                <Card key={item.title} className="overflow-hidden border-border/60">
                  <CardHeader className="pb-2">
                    <div className="flex items-center justify-between">
                      <CardDescription>{item.title}</CardDescription>
                      <span className={`rounded-lg bg-muted p-2 ${item.tone}`}>
                        <Icon className="h-4 w-4" />
                      </span>
                    </div>
                    <CardTitle className="text-2xl md:text-3xl">{item.value}</CardTitle>
                  </CardHeader>
                  <CardContent className="pt-0">
                    <div className="flex items-center justify-between">
                      <p className="text-sm text-muted-foreground">{item.subtitle}</p>
                      <span className={`inline-flex items-center gap-1 rounded-full px-2 py-1 text-xs font-semibold ${item.tone} bg-muted`}>
                        <TrendIcon className="h-3 w-3" />
                        {item.badge}
                      </span>
                    </div>
                  </CardContent>
                </Card>
              )
            })}
          </div>

          <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
            <Card className="lg:col-span-2">
              <CardHeader>
                <CardTitle className="flex items-center gap-2">
                  <Activity className="h-5 w-5 text-blue-500" />
                  Operations Pulse
                </CardTitle>
                <CardDescription>Attendance quality and weekly learning activity trend</CardDescription>
              </CardHeader>
              <CardContent className="space-y-6">
                <div className="rounded-xl border bg-muted/30 p-4">
                  <div className="flex items-center justify-between gap-3">
                    <div>
                      <p className="text-sm text-muted-foreground">Today&apos;s Attendance</p>
                      <p className={`text-3xl font-bold ${rateClass(rate)}`}>{rate.toFixed(1)}%</p>
                    </div>
                    {attendanceIsGood ? (
                      <TrendingUp className="h-6 w-6 text-green-500" />
                    ) : (
                      <TrendingDown className={`h-6 w-6 ${attendanceIsAverage ? 'text-amber-500' : 'text-red-500'}`} />
                    )}
                  </div>
                  <div className="mt-4 h-2 overflow-hidden rounded-full bg-muted">
                    <div className={`h-full rounded-full ${rateBar(rate)}`} style={{ width: `${Math.max(0, Math.min(100, rate))}%` }} />
                  </div>
                </div>

                <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
                  {[
                    ['New Enrollments', stats.recentEnrollments],
                    ['Homework Submitted', stats.recentHomework],
                    ['Messages Sent', stats.recentMessages],
                  ].map(([label, value]) => (
                    <div key={String(label)} className="rounded-xl border bg-card p-4">
                      <p className="text-xs uppercase tracking-wide text-muted-foreground">{label}</p>
                      <p className="mt-1 text-2xl font-semibold">{value}</p>
                      <p className="mt-1 text-xs text-muted-foreground">Last 7 days</p>
                    </div>
                  ))}
                </div>
              </CardContent>
            </Card>

            <Card>
              <CardHeader>
                <CardTitle className="flex items-center gap-2">
                  <CreditCard className="h-5 w-5 text-rose-500" />
                  Fee Risk Snapshot
                </CardTitle>
                <CardDescription>Track outstanding fee pressure</CardDescription>
              </CardHeader>
              <CardContent className="space-y-4">
                <div className="rounded-xl border bg-muted/30 p-4">
                  <p className="text-xs uppercase tracking-wide text-muted-foreground">Pending Amount</p>
                  <p className="mt-1 text-2xl font-bold text-rose-600 dark:text-rose-400">{formatRupees(stats.totalPendingAmount)}</p>
                </div>
                <div className="rounded-xl border bg-muted/30 p-4">
                  <p className="text-xs uppercase tracking-wide text-muted-foreground">Pending Payments</p>
                  <p className="mt-1 text-2xl font-bold">{stats.pendingPayments}</p>
                </div>
                <div className="rounded-xl border border-dashed bg-card p-4">
                  <p className="text-sm text-muted-foreground">Run reminders from the Payments page to follow up with students who still have unpaid fees.</p>
                </div>
              </CardContent>
            </Card>
          </div>

          <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
            <Card className="lg:col-span-2">
              <CardHeader>
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div>
                    <CardTitle className="flex items-center gap-2">
                      <ShieldAlert className="h-5 w-5 text-rose-500" />
                      Dropout Risk Radar
                    </CardTitle>
                    <CardDescription>Attendance drop, missed homework, low scores, overdue fees</CardDescription>
                  </div>
                  {risk && (
                    <span
                      className={`rounded-full px-2.5 py-1 text-xs font-semibold ${
                        risks.length > 0 ? 'bg-amber-100 text-amber-700 dark:bg-amber-900/40 dark:text-amber-300' : 'bg-emerald-100 text-emerald-700 dark:bg-emerald-900/40 dark:text-emerald-300'
                      }`}
                    >
                      {risks.length} flagged
                    </span>
                  )}
                </div>
              </CardHeader>
              <CardContent>
                {riskLoading && !risk ? (
                  <div className="space-y-2">
                    <Skeleton className="h-4 w-3/5" />
                    <Skeleton className="h-3 w-4/5" />
                    <Skeleton className="h-4 w-1/2" />
                    <Skeleton className="h-3 w-3/4" />
                  </div>
                ) : riskError && !risk ? (
                  <p className="text-sm text-muted-foreground">Could not compute risk right now. Pull to refresh.</p>
                ) : risks.length === 0 ? (
                  <p className="text-sm text-muted-foreground">No students show warning signs. 🎉</p>
                ) : (
                  <div className="space-y-1">
                    <ul className="divide-y divide-border">
                      {shownRisks.map((r) => {
                        const high = r.flags.length >= 2
                        return (
                          <li key={r.studentId} className="flex items-start gap-3 py-2.5">
                            <ShieldAlert className={`mt-0.5 h-[18px] w-[18px] shrink-0 ${high ? 'text-rose-500' : 'text-amber-500'}`} />
                            <div className="min-w-0 flex-1">
                              <p className="truncate text-sm font-medium">{risk?.names[r.studentId] ?? 'Student'}</p>
                              <p className="line-clamp-3 text-xs text-muted-foreground">{r.reasons.join(' · ')}</p>
                            </div>
                            <span
                              className={`shrink-0 rounded-full px-2 py-0.5 text-xs font-semibold ${
                                high ? 'bg-red-100 text-red-700 dark:bg-red-900/30 dark:text-red-400' : 'bg-amber-100 text-amber-700 dark:bg-amber-900/40 dark:text-amber-300'
                              }`}
                            >
                              {high ? 'High' : 'Watch'}
                            </span>
                          </li>
                        )
                      })}
                    </ul>
                    {risks.length > 8 && (
                      <Button variant="ghost" size="sm" onClick={() => setShowAllRisk((v) => !v)}>
                        {showAllRisk ? 'Show fewer' : `Show all ${risks.length}`}
                      </Button>
                    )}
                  </div>
                )}
              </CardContent>
            </Card>

            <Card>
              <CardHeader>
                <CardTitle className="flex items-center gap-2">
                  <Send className="h-5 w-5 text-emerald-500" />
                  Parent Engagement
                </CardTitle>
                <CardDescription>Weekly digest goes out automatically every Sunday 9 AM</CardDescription>
              </CardHeader>
              <CardContent className="space-y-2">
                <Button variant="outline" className="w-full justify-start gap-2" onClick={sendDigest} disabled={sendingDigest}>
                  <Send className="h-4 w-4" />
                  {sendingDigest ? 'Sending...' : 'Send weekly digest now'}
                </Button>
                <Button asChild variant="outline" className="w-full justify-start gap-2">
                  <Link href="/admin/doubts">
                    <MessageCircleQuestionMark className="h-4 w-4" />
                    Doubt Desk &amp; reply times
                  </Link>
                </Button>
              </CardContent>
            </Card>
          </div>

          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">
                <FileSpreadsheet className="h-5 w-5 text-emerald-500" />
                Export Reports
              </CardTitle>
              <CardDescription>Download CSV files for operations, finance, and academic reviews</CardDescription>
            </CardHeader>
            <CardContent>
              <div className="grid grid-cols-2 gap-3 md:grid-cols-3 xl:grid-cols-6">
                {exports.map(({ type, label, icon: Icon, tone }) => (
                  <Button key={type} variant="outline" onClick={() => handleExport(type)} disabled={exporting !== null} className="h-auto flex-col items-start gap-2 rounded-xl p-4 text-left">
                    <div className={`rounded-md bg-muted p-2 ${tone}`}>
                      <Icon className="h-4 w-4" />
                    </div>
                    <div>
                      <p className="text-sm font-semibold">{label}</p>
                      <p className="text-xs text-muted-foreground">{exporting === type ? 'Exporting...' : 'Download CSV'}</p>
                    </div>
                    <Download className="mt-1 h-4 w-4 text-muted-foreground" />
                  </Button>
                ))}
              </div>
            </CardContent>
          </Card>

          {analytics.length > 0 && (
            <Card>
              <CardHeader>
                <CardTitle className="flex items-center gap-2">
                  <TrendingUp className="h-5 w-5 text-green-500" />
                  30-Day Trend Snapshot
                </CardTitle>
                <CardDescription>Recent student activity, attendance, collections, and enrollments</CardDescription>
              </CardHeader>
              <CardContent>
                <div className="overflow-x-auto rounded-xl border">
                  <table className="w-full min-w-[520px]">
                    <thead className="bg-muted/50">
                      <tr className="text-left text-xs uppercase tracking-wide text-muted-foreground">
                        <th className="px-4 py-3 font-semibold">Date</th>
                        <th className="px-4 py-3 font-semibold">Students</th>
                        <th className="px-4 py-3 font-semibold">Attend.</th>
                        <th className="px-4 py-3 font-semibold">Collections</th>
                        <th className="px-4 py-3 font-semibold">Enroll.</th>
                      </tr>
                    </thead>
                    <tbody>
                      {analytics.slice(-10).map((record) => {
                        const rowAttendance = record.attendance_rate || 0
                        return (
                          <tr key={record.date} className="border-t text-sm">
                            <td className="px-4 py-3 text-muted-foreground">
                              {new Date(`${record.date}T12:00:00`).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: '2-digit' })}
                            </td>
                            <td className="px-4 py-3 font-medium">{record.active_students}</td>
                            <td className={`px-4 py-3 font-semibold ${rateClass(rowAttendance)}`}>{rowAttendance.toFixed(1)}%</td>
                            <td className="px-4 py-3 font-semibold text-emerald-600 dark:text-emerald-400">{formatRupees(record.payments_collected)}</td>
                            <td className="px-4 py-3 font-medium">{record.new_enrollments}</td>
                          </tr>
                        )
                      })}
                    </tbody>
                  </table>
                </div>
              </CardContent>
            </Card>
          )}
        </>
      ) : null}
    </div>
  )
}
