import { AdminDashboard } from '@/components/admin/AdminDashboard'

export const metadata = {
  title: 'Admin Dashboard | SVR Tuition',
  description: 'Admissions, tutoring capacity, batch activity, collections and risk signals in one view.',
}

/**
 * Admin dashboard (port of the Flutter `lib/screens/admin/dashboard_screen.dart`): headline tiles from
 * `admin_overview()` (with the per-table fallback while the RPC is not deployed), today's attendance, people
 * counts, the churn alert, scope-aware quick actions and today's tuition schedule. The role layout already
 * redirects non-admins.
 */
export default function AdminDashboardPage() {
  return (
    <div className="space-y-4 lg:space-y-6">
      <div>
        <p className="inline-flex items-center rounded-full border border-blue-500/20 bg-blue-500/10 px-2.5 py-1 text-[10px] font-semibold tracking-wide text-blue-700 dark:text-blue-300 sm:px-3 sm:text-xs">
          ADMIN COMMAND CENTER
        </p>
        <h1 className="mt-2 text-2xl font-bold tracking-tight text-foreground sm:text-3xl">SVR Tuition Admin</h1>
        <p className="mt-1 text-sm text-muted-foreground">Monitor admissions, tutoring capacity, batch activity, dues and collections in one view.</p>
      </div>
      <AdminDashboard />
    </div>
  )
}
