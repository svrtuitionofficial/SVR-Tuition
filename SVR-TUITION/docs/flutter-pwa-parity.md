# Flutter and PWA feature comparison

> **Updated Status (2026-12-25):**
> * **Student & Parent unified:** Separate `/parent/*` routes were removed in both apps (`next.config.ts` and `role_nav.dart` redirect legacy `/parent/*` links to `/student/*`).
> * **New shared feature — Schedule & Work Done:** Both PWA (`/admin/work-done`, `/tutor/work-done`, `/student/work-done`) and Flutter include monthly scheduling/work-done logging with `show_to_student` + field-level SQL redaction (`get_shared_work_done`), `syllabus_chapters` linking, `tuition_timings` auto-fill, Copy Yesterday / Copy Week → Month / Copy Prev. Month, daily & monthly student-safe WhatsApp copy, CSV export (PWA), absentee banner, and saved privacy presets.
> * Volatile baseline SHAs and test counts are tracked in `git log` and CI rather than pinned here.

| Role | Existing PWA workflows reviewed | New PWA workflows |
| --- | --- | --- |
| Student | Dashboard, attendance, homework, academic papers, materials, quizzes, results, exams, calendar, fees, chat, Doubt Desk, notifications, profile | Progress Insights, timed mock tests with answer autosave and review, AI Answer Check with history, streaks and rewards, live-class joining |
| Parent | Dashboard, linked students, attendance, results, payments, calendar, Doubt Desk, notifications, profile | Linked-child insights and rewards, points history, referral links, and encouragement |
| Tutor | Batches, students, attendance, fees, materials, test papers, marks, homework, report cards, broadcasts, chat | Live-class scheduling, join-based attendance review and class notes, mock-test authoring and results, AI paper generation and grading, syllabus and chapter tagging, Topic Mastery, Messaging Hub, payslips, AI report-card remarks |
| Admin | Student, parent and tutor management, batches, imports, exams, existing fee and finance tools, analytics, reports, access | Admissions and demo booking, fee plans and overrides, bank reconciliation, payroll, timetable and holidays, growth analysis, marketing and consent, ID cards and certificates, rewards administration, Messaging Hub, approvals, audit log, backups and authentication settings, System Health, syllabus, AI papers, AI data questions, AI report-card remarks |

The fee screens use the shared fee rules, batch plans and student overrides when available. UPI notes carry the same fee references as Flutter. The payment confirmation sheet submits a bundle through a single Supabase call when the shared function is installed.

## Local verification

- Next.js production build and TypeScript checks passed. The unit suite passed all 465 tests.
- iPhone 13 WebKit emulation with local Supabase fixtures exercised all 34 new pages, Safari install help, mock-test autosave and submission, linked-parent insights, and a wrong-role redirect.
- An isolated PostgreSQL fixture verified bank reconciliation role checks, duplicate allocation prevention, split payments, and final settlement.

## Deployment dependencies

- The new workspaces share the October 2026 Supabase migrations used by Flutter. Verify the deployed schema and keep the current RLS policies, especially the learning, fee automation, engagement, AI, ops, and admin-control migrations.
- Apply [the web reconciliation migration](../supabase/migrations/20261214_web_reconciliation.sql) before enabling bank reconciliation on the live PWA. It reserves a statement credit before verification and supports retries from the same allocation.
- AI, email, Web Push, Google Drive and scheduled jobs use the PWA's existing Vercel integrations. Verify those integrations with staging accounts before publishing.

## Browser differences and remaining checks

- The PWA uses Safari's Add to Home Screen flow. On compatible iOS and iPadOS devices, Web Push permission is requested from the installed app in response to a user action. [WebKit Web Push documentation](https://webkit.org/blog/13878/web-push-for-web-apps-on-ios-and-ipados/)
- Android's home-screen widget and device biometric app lock remain native. PDF and document actions use browser printing, downloads, and the iOS share sheet where available.
- The PWA includes the main routes above. Some Android subflows still differ, including the expanded System Health diagnostics and repair actions, more detailed growth forecasting, and the richer insights and mock-test interfaces.
- Validate installation, push delivery, UPI app handoff, file uploads, and third-party meeting links on a physical iPhone. A WebKit viewport can test the web interface but cannot verify operating-system handoffs.
