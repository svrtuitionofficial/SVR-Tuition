export default function TutorDashboardLoading() {
  return (
    <div className="space-y-6 lg:space-y-8 animate-pulse" aria-busy="true" aria-label="Loading dashboard">
      <div className="h-40 rounded-3xl border border-slate-200/70 bg-slate-100/80 dark:border-slate-800 dark:bg-slate-900/60" />
      <div className="h-52 rounded-3xl border border-slate-200/70 bg-slate-100/60 dark:border-slate-800 dark:bg-slate-900/50" />
      <div className="grid grid-cols-2 gap-4 lg:gap-6">
        <div className="h-[132px] rounded-2xl border border-slate-200/70 bg-slate-100/60 dark:border-slate-800 dark:bg-slate-900/50" />
        <div className="h-[132px] rounded-2xl border border-slate-200/70 bg-slate-100/60 dark:border-slate-800 dark:bg-slate-900/50" />
      </div>
      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4 lg:gap-6">
        {Array.from({ length: 4 }).map((_, i) => (
          <div key={i} className="h-32 rounded-2xl border border-slate-200/70 bg-slate-100/60 dark:border-slate-800 dark:bg-slate-900/50" />
        ))}
      </div>
    </div>
  )
}
