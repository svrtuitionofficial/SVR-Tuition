import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card'
import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import {
  Users,
  GraduationCap,
  Calendar,
  TrendingUp,
  ArrowRight,
  CreditCard,
  BarChart3,
  FileSpreadsheet,
  Link2,
  Activity,
  Clock,
} from 'lucide-react'
import { redirect } from 'next/navigation'
import Link from 'next/link'
import { TodayTuitionScheduleWidget } from '@/components/timings/TodayTuitionScheduleWidget'
import { getTodayIST, getStartOfMonthIST, getISTDateParts } from '@/lib/date-utils'

export default async function AdminDashboard() {
  const supabase = await createClient()
  
  if (!supabase) {
    redirect('/login')
  }

  const adminClient = createAdminClient()
  const countClient = adminClient ?? supabase

  const todayDateStr = getTodayIST()
  const { year, month } = getISTDateParts(new Date())
  const monthStart = `${getStartOfMonthIST()}T00:00:00+05:30`
  const nextMonthYear = month === 12 ? year + 1 : year
  const nextMonthNum = month === 12 ? 1 : month + 1
  const nextMonthStart = `${nextMonthYear}-${String(nextMonthNum).padStart(2, '0')}-01T00:00:00+05:30`

  // Fetch counts, payments, and today's tuition timing
  const [studentsResult, tutorsResult, batchesResult, paymentsResult, todayTimingResult] = await Promise.all([
    countClient.from('profiles').select('id', { count: 'exact' }).eq('role', 'student'),
    countClient.from('profiles').select('id', { count: 'exact' }).eq('role', 'tutor'),
    countClient.from('batches').select('id', { count: 'exact' }).eq('is_active', true),
    countClient
      .from('payments')
      .select('amount')
      .eq('status', 'paid')
      .gte('created_at', monthStart)
      .lt('created_at', nextMonthStart),
    countClient
      .from('tuition_timings')
      .select('*')
      .eq('date', todayDateStr)
      .is('batch_id', null)
      .maybeSingle(),
  ])

  const todayTiming = todayTimingResult.data || null

  const totalStudents = studentsResult.count || 0
  const totalTutors = tutorsResult.count || 0
  const totalActiveBatches = batchesResult.count || 0

  const monthRevenue = (paymentsResult.data || [])
    .reduce((sum: number, p: { amount: number }) => sum + (p.amount || 0), 0)
  const monthRevenueRupees = monthRevenue / 100
  const monthRevenueDisplay = `₹${monthRevenueRupees.toLocaleString('en-IN')}`

  const stats = [
    {
      title: 'Students',
      value: totalStudents.toLocaleString('en-IN'),
      hint: 'Active admissions',
      icon: Users,
      gradient: 'from-blue-500 to-cyan-500',
      shadowColor: 'shadow-blue-500/20',
    },
    {
      title: 'Tutors',
      value: totalTutors.toLocaleString('en-IN'),
      hint: 'Teaching workforce',
      icon: GraduationCap,
      gradient: 'from-emerald-500 to-teal-500',
      shadowColor: 'shadow-emerald-500/20',
    },
    {
      title: 'Batches',
      value: totalActiveBatches.toLocaleString('en-IN'),
      hint: 'Running currently',
      icon: Calendar,
      gradient: 'from-blue-500 to-indigo-500',
      shadowColor: 'shadow-blue-500/20',
    },
    {
      title: 'This Month',
      value: monthRevenueDisplay,
      hint: 'Collected revenue',
      icon: TrendingUp,
      gradient: 'from-amber-500 to-orange-500',
      shadowColor: 'shadow-amber-500/20',
    },
  ]

  const quickActions = [
    {
      href: '/admin/timings',
      icon: Clock,
      label: 'Tuition Timings',
      description: 'Morning & Evening schedule',
      gradient: 'from-emerald-500 to-teal-600'
    },
    {
      href: '/admin/students',
      icon: Users,
      label: 'Students',
      description: 'Admissions and profiles',
      gradient: 'from-blue-500 to-cyan-500'
    },
    {
      href: '/admin/tutors',
      icon: GraduationCap,
      label: 'Tutors',
      description: 'Availability and records',
      gradient: 'from-emerald-500 to-teal-500'
    },
    {
      href: '/admin/batches',
      icon: Calendar,
      label: 'Batches',
      description: 'Timetable and roster',
      gradient: 'from-blue-500 to-indigo-500'
    },
    {
      href: '/admin/payments',
      icon: CreditCard,
      label: 'Payments',
      description: 'Collections and dues',
      gradient: 'from-amber-500 to-orange-500'
    },
  ]

  const utilityLinks = [
    { href: '/admin/analytics', icon: BarChart3, label: 'Analytics' },
    { href: '/admin/sheets', icon: FileSpreadsheet, label: 'Exports' },
    { href: '/admin/linking', icon: Link2, label: 'Link Audit' },
  ]

  return (
    <div className="space-y-5 lg:space-y-8">
      <section className="relative overflow-hidden rounded-3xl border border-border/60 bg-gradient-to-br from-slate-950/[0.03] via-background to-blue-500/[0.08] p-4 sm:p-6 lg:p-8">
        <div className="pointer-events-none absolute inset-0 bg-[radial-gradient(circle_at_top_right,rgba(37,99,235,0.18),transparent_58%)]" />
        <div className="relative flex flex-col gap-5 sm:flex-row sm:items-start sm:justify-between">
          <div>
            <p className="inline-flex items-center rounded-full border border-blue-500/20 bg-blue-500/10 px-2.5 py-1 text-[10px] font-semibold tracking-wide text-blue-700 dark:text-blue-300 sm:px-3 sm:text-xs">
              ADMIN COMMAND CENTER
            </p>
            <h1 className="mt-3 text-2xl font-bold tracking-tight text-foreground sm:text-3xl lg:text-4xl">
              <span className="sm:hidden">SVR Tuition Admin</span>
              <span className="hidden sm:inline">SVR Tuition Operations Dashboard</span>
            </h1>
            <p className="mt-2 max-w-2xl text-sm text-muted-foreground sm:text-base">
              Monitor admissions, tutoring capacity, batch activity, and collections in one streamlined mobile view.
            </p>
          </div>

          <div className="grid grid-cols-3 gap-2.5 sm:w-auto">
            {utilityLinks.map((item) => (
              <Link
                key={item.href}
                href={item.href}
                className="group flex min-w-[4.5rem] flex-col items-center justify-center rounded-2xl border border-border/60 bg-background/70 px-2.5 py-2 text-center shadow-sm transition-all hover:-translate-y-0.5 hover:bg-background hover:shadow-md sm:min-w-[5rem] sm:px-3 sm:py-2.5"
              >
                <item.icon className="h-4 w-4 text-foreground/80 transition-colors group-hover:text-foreground" />
                <span className="mt-1 text-[10px] font-semibold text-muted-foreground group-hover:text-foreground/90 sm:text-[11px]">
                  {item.label}
                </span>
              </Link>
            ))}
          </div>
        </div>
      </section>

      <div className="grid grid-cols-2 gap-2.5 lg:grid-cols-4 lg:gap-5">
        {stats.map((stat) => (
          <Card key={stat.title} className="group relative overflow-hidden border border-border/60 bg-card/80 shadow-sm">
            <div className={`pointer-events-none absolute -right-8 -top-8 h-24 w-24 rounded-full bg-gradient-to-br ${stat.gradient} opacity-15 transition-opacity group-hover:opacity-25`} />
            <CardContent className="p-3.5 sm:p-5">
              <div className="flex items-start justify-between gap-2">
                <div>
                  <p className="text-[10px] font-semibold uppercase tracking-wide text-muted-foreground sm:text-[11px]">
                    {stat.title}
                  </p>
                  <p className="mt-1.5 text-lg font-bold tracking-tight text-foreground sm:mt-2 sm:text-2xl">
                    {stat.value}
                  </p>
                  <p className="mt-1 text-[11px] text-muted-foreground sm:text-xs">
                    {stat.hint}
                  </p>
                </div>
                <div className={`rounded-xl bg-gradient-to-br p-2.5 shadow-lg ${stat.gradient} ${stat.shadowColor}`}>
                  <stat.icon className="h-4 w-4 text-white sm:h-5 sm:w-5" />
                </div>
              </div>
            </CardContent>
          </Card>
        ))}
      </div>

      <TodayTuitionScheduleWidget
        timing={todayTiming}
        role="admin"
        manageHref="/admin/timings"
      />

      <Card className="overflow-hidden border border-border/60 bg-card/80 shadow-sm content-auto">
        <CardHeader className="border-b border-border/50 px-5 pb-4 pt-5 lg:px-6">
          <CardTitle className="flex items-center gap-2 text-lg lg:text-xl">
            <Activity className="h-5 w-5 text-blue-600 dark:text-blue-400" />
            Core Actions
          </CardTitle>
          <p className="text-xs text-muted-foreground sm:text-sm">
            High-frequency workflows optimized for mobile speed.
          </p>
        </CardHeader>
        <CardContent className="grid grid-cols-2 gap-3 p-5 lg:grid-cols-4 lg:gap-4 lg:p-6">
          {quickActions.map((action) => (
            <Link
              key={action.href}
              href={action.href}
              className="group rounded-2xl border border-border/60 bg-background/60 p-4 text-left transition-all duration-200 hover:-translate-y-0.5 hover:border-border hover:bg-background hover:shadow-md"
            >
              <div className={`inline-flex h-10 w-10 items-center justify-center rounded-xl bg-gradient-to-br ${action.gradient} shadow-lg transition-transform group-hover:scale-105`}>
                <action.icon className="h-5 w-5 text-white" />
              </div>
              <p className="mt-3 text-sm font-semibold text-foreground lg:text-base">{action.label}</p>
              <p className="mt-1 hidden text-xs text-muted-foreground sm:block">{action.description}</p>
              <ArrowRight className="mt-2 h-4 w-4 text-muted-foreground transition-transform group-hover:translate-x-1" />
            </Link>
          ))}
        </CardContent>
      </Card>

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2 lg:gap-6 content-auto">
        <Card className="overflow-hidden border border-border/60 bg-card/80 shadow-sm">
          <CardHeader className="border-b border-border/50 px-5 pb-4 pt-5 lg:px-6">
            <CardTitle className="text-lg lg:text-xl">Institution Snapshot</CardTitle>
          </CardHeader>
          <CardContent className="space-y-3 p-5 lg:p-6">
            <div className="flex items-center justify-between rounded-xl border border-border/50 bg-background/60 px-3 py-2.5">
              <span className="text-sm text-muted-foreground">Students managed</span>
              <span className="text-sm font-semibold text-foreground">{totalStudents.toLocaleString('en-IN')}</span>
            </div>
            <div className="flex items-center justify-between rounded-xl border border-border/50 bg-background/60 px-3 py-2.5">
              <span className="text-sm text-muted-foreground">Tutors available</span>
              <span className="text-sm font-semibold text-foreground">{totalTutors.toLocaleString('en-IN')}</span>
            </div>
            <div className="flex items-center justify-between rounded-xl border border-border/50 bg-background/60 px-3 py-2.5">
              <span className="text-sm text-muted-foreground">Active batches</span>
              <span className="text-sm font-semibold text-foreground">{totalActiveBatches.toLocaleString('en-IN')}</span>
            </div>
            <Link
              href="/admin/analytics"
              className="inline-flex items-center gap-2 text-sm font-medium text-blue-600 transition-colors hover:text-blue-700 dark:text-blue-400 dark:hover:text-blue-300"
            >
              Open detailed analytics
              <ArrowRight className="h-4 w-4" />
            </Link>
          </CardContent>
        </Card>

        <Card className="overflow-hidden border border-border/60 bg-card/80 shadow-sm">
          <CardHeader className="border-b border-border/50 px-5 pb-4 pt-5 lg:px-6">
            <CardTitle className="text-lg lg:text-xl">Collections Overview</CardTitle>
          </CardHeader>
          <CardContent className="space-y-4 p-5 lg:p-6">
            <div className="rounded-2xl border border-amber-500/25 bg-gradient-to-br from-amber-500/10 to-orange-500/10 p-4">
              <p className="text-xs font-semibold uppercase tracking-wide text-amber-700 dark:text-amber-300">
                Month to date
              </p>
              <p className="mt-2 text-2xl font-bold tracking-tight text-foreground sm:text-3xl">
                {monthRevenueDisplay}
              </p>
              <p className="mt-1 text-xs text-muted-foreground">
                Based on payments marked as paid in the current month.
              </p>
            </div>
            <Link
              href="/admin/payments"
              className="inline-flex items-center gap-2 rounded-xl border border-border/60 bg-background/70 px-3 py-2 text-sm font-medium text-foreground transition-colors hover:bg-background"
            >
              Review payment records
              <ArrowRight className="h-4 w-4" />
            </Link>
          </CardContent>
        </Card>
      </div>
    </div>
  )
}
