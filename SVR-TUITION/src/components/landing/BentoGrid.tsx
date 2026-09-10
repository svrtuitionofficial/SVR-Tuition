'use client';

import { 
  LineChart, 
  Calendar, 
  CheckCircle2, 
  GraduationCap 
} from 'lucide-react';

export function BentoGrid() {
  return (
    <section className="py-32 md:py-48 px-4 relative">
      <div className="container mx-auto max-w-6xl">
        <div className="text-center mb-16 px-4">
          <h2 className="text-4xl md:text-6xl font-black tracking-tight mb-4 text-foreground">
            Everything you need.
          </h2>
          <p className="text-xl text-muted-foreground font-medium">Flawlessly executed without compromise.</p>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-4 md:grid-rows-2 gap-4 md:gap-6 auto-rows-[300px] md:auto-rows-[350px] grid-flow-dense">
          {/* Box 1 (Large 2x2 span) */}
          <div className="bento-item md:col-span-2 md:row-span-2 group relative overflow-hidden rounded-3xl bg-gradient-to-br from-card to-blue-50/30 dark:to-blue-900/10 border border-border/50 p-8 flex flex-col justify-between shadow-lg">
            <div className="z-10 max-w-md relative">
              <div className="w-14 h-14 rounded-2xl bg-blue-100 dark:bg-blue-900/50 flex items-center justify-center mb-8 text-blue-600 dark:text-blue-400 group-hover:scale-110 transition-transform duration-500">
                <LineChart className="w-7 h-7" />
              </div>
              <h3 className="text-3xl font-black mb-4 tracking-tight">Performance Analytics</h3>
              <p className="text-lg text-muted-foreground leading-relaxed">
                Visualize student progress with deep analytics, performance scoring, and actionable insights to focus on areas of improvement.
              </p>
            </div>
            <div className="absolute right-[-5%] bottom-[-5%] w-[80%] md:w-[80%] h-[50%] md:h-[60%] opacity-40 md:opacity-80 pt-4 flex items-end gap-2 md:gap-3 transition-transform duration-700 group-hover:scale-105">
              {[40, 70, 55, 90, 65, 100].map((h, i) => (
                <div
                  key={i}
                  className="w-full bg-gradient-to-t from-blue-600/90 to-cyan-400/90 rounded-t-lg shadow-xl"
                  style={{ height: `${h}%` }}
                />
              ))}
            </div>
          </div>

          {/* Box 2 (Wide 2x1 span) */}
          <div className="bento-item md:col-span-2 md:row-span-1 group relative overflow-hidden rounded-3xl bg-gradient-to-br from-card to-indigo-50/30 dark:to-indigo-900/10 border border-border/50 p-8 flex flex-col justify-between shadow-lg">
            <div className="z-10 flex flex-col md:flex-row justify-between items-start md:items-center gap-6 h-full relative">
              <div className="flex-1">
                <div className="w-12 h-12 rounded-2xl bg-indigo-100 dark:bg-indigo-900/50 flex items-center justify-center mb-4 text-indigo-600 dark:text-indigo-400 group-hover:scale-110 transition-transform duration-500">
                  <Calendar className="w-6 h-6" />
                </div>
                <h3 className="text-2xl font-bold mb-2 tracking-tight">Smart Scheduling</h3>
                <p className="text-muted-foreground">
                  Automate your entire class schedule effortlessly.
                </p>
              </div>
              <div className="float-anim w-32 h-32 bg-indigo-500/10 rounded-full blur-2xl absolute right-0 bottom-0 pointer-events-none"></div>
            </div>
          </div>

          {/* Box 3 (Small 1x1 span) */}
          <div className="bento-item md:col-span-1 md:row-span-1 group relative overflow-hidden rounded-3xl bg-gradient-to-br from-card to-emerald-50/30 dark:to-emerald-900/10 border border-border/50 p-6 flex flex-col shadow-lg">
            <div className="w-12 h-12 rounded-2xl bg-emerald-100 dark:bg-emerald-900/50 flex items-center justify-center mb-6 text-emerald-600 dark:text-emerald-400 group-hover:scale-110 transition-transform duration-500">
              <CheckCircle2 className="w-6 h-6" />
            </div>
            <h3 className="text-xl font-bold mb-2 tracking-tight mt-auto">Attendance</h3>
            <p className="text-sm text-muted-foreground">Digital roll calls & push notifications.</p>
          </div>

          {/* Box 4 (Small 1x1 span) */}
          <div className="bento-item md:col-span-1 md:row-span-1 group relative overflow-hidden rounded-3xl bg-gradient-to-br from-card to-amber-50/30 dark:to-amber-900/10 border border-border/50 p-6 flex flex-col shadow-lg">
            <div className="w-12 h-12 rounded-2xl bg-amber-100 dark:bg-amber-900/50 flex items-center justify-center mb-6 text-amber-600 dark:text-amber-400 group-hover:scale-110 transition-transform duration-500">
              <GraduationCap className="w-6 h-6" />
            </div>
            <h3 className="text-xl font-bold mb-2 tracking-tight mt-auto">Workspaces</h3>
            <p className="text-sm text-muted-foreground">Online tests and assignments.</p>
          </div>
        </div>
      </div>
    </section>
  );
}
