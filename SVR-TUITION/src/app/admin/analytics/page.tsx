'use client'

import { useEffect, useState } from 'react'
import { createClient } from '@/lib/supabase/client'
import { exportData, ExportType } from '@/lib/csv-export'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'
import { Button } from '@/components/ui/button'
import { PageState } from '@/components/ui/PageState'
import { getTodayIST } from '@/lib/date-utils'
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
  RefreshCw,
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
}

export default function AdminAnalyticsPage() {
  const [stats, setStats] = useState<DashboardStats | null>(null)
  const [analytics, setAnalytics] = useState<AnalyticsRecord[]>([])
  const [loading, setLoading] = useState(true)
  const [exporting, setExporting] = useState<ExportType | null>(null)
  const [updatingAnalytics, setUpdatingAnalytics] = useState(false)
  const supabase = createClient()

  useEffect(() => {
    loadData()
  }, [])

  async function loadData() {
    setLoading(true)

    try {
      const [
        { count: totalStudents },
        { count: activeStudents },
        { count: totalTutors },
        { count: activeTutors },
        { count: totalBatches },
        { count: activeBatches },
        { data: pendingPayments },
      ] = await Promise.all([
        supabase.from('profiles').select('*', { count: 'exact', head: true }).eq('role', 'student'),
        supabase.from('profiles').select('*', { count: 'exact', head: true }).eq('role', 'student').eq('is_active', true),
        supabase.from('profiles').select('*', { count: 'exact', head: true }).eq('role', 'tutor'),
        supabase.from('profiles').select('*', { count: 'exact', head: true }).eq('role', 'tutor').eq('is_active', true),
        supabase.from('batches').select('*', { count: 'exact', head: true }),
        supabase.from('batches').select('*', { count: 'exact', head: true }).eq('is_active', true),
        supabase.from('payments').select('amount').eq('status', 'pending'),
      ]) as [
        { count: number | null },
        { count: number | null },
        { count: number | null },
        { count: number | null },
        { count: number | null },
        { count: number | null },
        { data: { amount: number }[] | null },
      ]

      const totalPendingAmount = pendingPayments?.reduce((acc, payment) => acc + payment.amount, 0) || 0

      const today = getTodayIST()
      const { data: todayAttendance } = (await supabase
        .from('attendance')
        .select('status')
        .eq('date', today)) as { data: { status: string }[] | null }

      const presentCount = todayAttendance?.filter((entry) => entry.status === 'present').length || 0
      const todayAttendanceRate = todayAttendance && todayAttendance.length > 0
        ? (presentCount / todayAttendance.length) * 100
        : 0

      const weekAgo = new Date()
      weekAgo.setDate(weekAgo.getDate() - 7)

      const [
        { count: recentEnrollments },
        { count: recentHomework },
        { count: recentMessages },
      ] = await Promise.all([
        supabase.from('enrollments').select('*', { count: 'exact', head: true }).gte('enrolled_at', weekAgo.toISOString()),
        supabase.from('homework_submissions').select('*', { count: 'exact', head: true }).gte('submitted_at', weekAgo.toISOString()),
        supabase.from('messages').select('*', { count: 'exact', head: true }).gte('created_at', weekAgo.toISOString()),
      ])

      setStats({
        totalStudents: totalStudents || 0,
        activeStudents: activeStudents || 0,
        totalTutors: totalTutors || 0,
        activeTutors: activeTutors || 0,
        totalBatches: totalBatches || 0,
        activeBatches: activeBatches || 0,
        pendingPayments: pendingPayments?.length || 0,
        totalPendingAmount,
        todayAttendanceRate,
        recentEnrollments: recentEnrollments || 0,
        recentHomework: recentHomework || 0,
        recentMessages: recentMessages || 0,
      })

      const { data: analyticsData } = await supabase
        .from('analytics_daily')
        .select('date, active_students, attendance_rate, payments_collected, new_enrollments')
        .order('date', { ascending: false })
        .limit(30)

      setAnalytics(analyticsData ? [...analyticsData].reverse() : [])
    } catch (error) {
      console.error('Error loading analytics:', error)
      toast.error('Unable to load analytics right now')
    } finally {
      setLoading(false)
    }
  }

  async function handleRefreshAnalytics() {
    setUpdatingAnalytics(true)

    try {
      const { error } = await supabase.rpc('update_daily_analytics')
      if (error) {
        throw error
      }

      await loadData()
      toast.success('Analytics refreshed successfully')
    } catch (error) {
      console.error('Error updating analytics:', error)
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
    } catch (error) {
      console.error('Export error:', error)
      toast.error('Failed to export data. Please try again.')
    } finally {
      setExporting(null)
    }
  }

  if (loading) {
    return <PageState isLoading loadingMessage="Loading analytics dashboard..." />
  }

  const attendanceRate = stats?.todayAttendanceRate || 0
  const attendanceIsGood = attendanceRate >= 80
  const attendanceIsAverage = attendanceRate >= 60 && attendanceRate < 80

  const metricCards = [
    {
      title: 'Students',
      value: String(stats?.activeStudents || 0),
      subtitle: `of ${stats?.totalStudents || 0} active`,
      icon: Users,
      tone: 'text-sky-600 dark:text-sky-400',
      badge: `${((stats?.activeStudents || 0) / Math.max(stats?.totalStudents || 1, 1) * 100).toFixed(0)}%`,
      trendUp: true,
    },
    {
      title: 'Tutors',
      value: String(stats?.activeTutors || 0),
      subtitle: `of ${stats?.totalTutors || 0} active`,
      icon: GraduationCap,
      tone: 'text-emerald-600 dark:text-emerald-400',
      badge: `${((stats?.activeTutors || 0) / Math.max(stats?.totalTutors || 1, 1) * 100).toFixed(0)}%`,
      trendUp: true,
    },
    {
      title: 'Batches',
      value: String(stats?.activeBatches || 0),
      subtitle: `of ${stats?.totalBatches || 0} active`,
      icon: BookOpen,
      tone: 'text-amber-600 dark:text-amber-400',
      badge: `${((stats?.activeBatches || 0) / Math.max(stats?.totalBatches || 1, 1) * 100).toFixed(0)}%`,
      trendUp: true,
    },
    {
      title: 'Pending Fees',
      value: `₹${((stats?.totalPendingAmount || 0) / 100).toLocaleString('en-IN')}`,
      subtitle: `${stats?.pendingPayments || 0} payment(s)`,
      icon: Wallet,
      tone: 'text-rose-600 dark:text-rose-400',
      badge: `${stats?.pendingPayments || 0}`,
      trendUp: false,
    },
  ]

  return (
    <div className="space-y-6">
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

          <Button
            variant="outline"
            onClick={handleRefreshAnalytics}
            disabled={updatingAnalytics}
            className="gap-2"
          >
            <RefreshCw className={`h-4 w-4 ${updatingAnalytics ? 'animate-spin' : ''}`} />
            {updatingAnalytics ? 'Refreshing...' : 'Refresh Analytics'}
          </Button>
        </div>
      </div>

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
                  <p className="text-3xl font-bold">{attendanceRate.toFixed(1)}%</p>
                </div>
                {attendanceIsGood ? (
                  <TrendingUp className="h-6 w-6 text-green-500" />
                ) : (
                  <TrendingDown className={`h-6 w-6 ${attendanceIsAverage ? 'text-amber-500' : 'text-red-500'}`} />
                )}
              </div>
              <div className="mt-4 h-2 overflow-hidden rounded-full bg-muted">
                <div
                  className={`h-full rounded-full ${attendanceIsGood ? 'bg-green-500' : attendanceIsAverage ? 'bg-amber-500' : 'bg-red-500'}`}
                  style={{ width: `${Math.max(0, Math.min(100, attendanceRate))}%` }}
                />
              </div>
            </div>

            <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
              <div className="rounded-xl border bg-card p-4">
                <p className="text-xs uppercase tracking-wide text-muted-foreground">New Enrollments</p>
                <p className="mt-1 text-2xl font-semibold">{stats?.recentEnrollments || 0}</p>
                <p className="mt-1 text-xs text-muted-foreground">Last 7 days</p>
              </div>
              <div className="rounded-xl border bg-card p-4">
                <p className="text-xs uppercase tracking-wide text-muted-foreground">Homework Submitted</p>
                <p className="mt-1 text-2xl font-semibold">{stats?.recentHomework || 0}</p>
                <p className="mt-1 text-xs text-muted-foreground">Last 7 days</p>
              </div>
              <div className="rounded-xl border bg-card p-4">
                <p className="text-xs uppercase tracking-wide text-muted-foreground">Messages Sent</p>
                <p className="mt-1 text-2xl font-semibold">{stats?.recentMessages || 0}</p>
                <p className="mt-1 text-xs text-muted-foreground">Last 7 days</p>
              </div>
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
              <p className="mt-1 text-2xl font-bold text-rose-600 dark:text-rose-400">
                ₹{((stats?.totalPendingAmount || 0) / 100).toLocaleString('en-IN')}
              </p>
            </div>

            <div className="rounded-xl border bg-muted/30 p-4">
              <p className="text-xs uppercase tracking-wide text-muted-foreground">Pending Payments</p>
              <p className="mt-1 text-2xl font-bold">{stats?.pendingPayments || 0}</p>
            </div>

            <div className="rounded-xl border border-dashed bg-card p-4">
              <p className="text-sm text-muted-foreground">
                Run reminders from the Payments page to follow up with students who still have unpaid fees.
              </p>
            </div>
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
            {[
              { type: 'students' as ExportType, label: 'Students', icon: Users, tone: 'text-sky-600 dark:text-sky-400' },
              { type: 'tutors' as ExportType, label: 'Tutors', icon: GraduationCap, tone: 'text-emerald-600 dark:text-emerald-400' },
              { type: 'attendance' as ExportType, label: 'Attendance', icon: Calendar, tone: 'text-green-600 dark:text-green-400' },
              { type: 'payments' as ExportType, label: 'Payments', icon: CreditCard, tone: 'text-amber-600 dark:text-amber-400' },
              { type: 'marks' as ExportType, label: 'Results', icon: FileText, tone: 'text-indigo-600 dark:text-indigo-400' },
              { type: 'analytics' as ExportType, label: 'Analytics', icon: BarChart3, tone: 'text-blue-600 dark:text-blue-400' },
            ].map(({ type, label, icon: Icon, tone }) => (
              <Button
                key={type}
                variant="outline"
                onClick={() => handleExport(type)}
                disabled={exporting !== null}
                className="h-auto flex-col items-start gap-2 rounded-xl p-4 text-left"
              >
                <div className={`rounded-md bg-muted p-2 ${tone}`}>
                  <Icon className="h-4 w-4" />
                </div>
                <div>
                  <p className="text-sm font-semibold">{label}</p>
                  <p className="text-xs text-muted-foreground">
                    {exporting === type ? 'Exporting...' : 'Download CSV'}
                  </p>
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
              <table className="w-full min-w-[680px]">
                <thead className="bg-muted/50">
                  <tr className="text-left text-xs uppercase tracking-wide text-muted-foreground">
                    <th className="px-4 py-3 font-semibold">Date</th>
                    <th className="px-4 py-3 font-semibold">Active Students</th>
                    <th className="px-4 py-3 font-semibold">Attendance</th>
                    <th className="px-4 py-3 font-semibold">Collections</th>
                    <th className="px-4 py-3 font-semibold">Enrollments</th>
                  </tr>
                </thead>
                <tbody>
                  {analytics.slice(-10).map((record) => {
                    const rowAttendance = record.attendance_rate || 0
                    const attendanceClass =
                      rowAttendance >= 80
                        ? 'text-green-600 dark:text-green-400'
                        : rowAttendance >= 60
                        ? 'text-amber-600 dark:text-amber-400'
                        : 'text-red-600 dark:text-red-400'

                    return (
                      <tr key={record.date} className="border-t text-sm">
                        <td className="px-4 py-3 text-muted-foreground">
                          {new Date(record.date).toLocaleDateString('en-IN', {
                            day: 'numeric',
                            month: 'short',
                            year: '2-digit',
                          })}
                        </td>
                        <td className="px-4 py-3 font-medium">{record.active_students}</td>
                        <td className={`px-4 py-3 font-semibold ${attendanceClass}`}>
                          {rowAttendance.toFixed(1)}%
                        </td>
                        <td className="px-4 py-3 font-semibold text-emerald-600 dark:text-emerald-400">
                          ₹{(record.payments_collected / 100).toLocaleString('en-IN')}
                        </td>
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
    </div>
  )
}
