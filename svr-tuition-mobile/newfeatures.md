# SVR Tuition — New Feature Ideas

Only features **not** in the app today. See `ideas.md` for what exists.

Tags: **[parity]** competitors have it, **[innovate]** unique to our setup (single centre, Supabase, UPI, WhatsApp, offline-first, Sheets export). Effort: S = days, M = 1–2 weeks, L = 3+ weeks.

## Competitor snapshot

| Competitor | Strength we lack |
|---|---|
| Teachmint | Live classes, recorded lectures, auto-graded online tests, report cards, ID cards, admission CRM |
| Classplus / Winuall | White-label app, video courses, doubt chat, referral, lead management, fee EMI |
| Google Classroom | Rubrics, plagiarism check, drive-native grading, comment threads per submission |
| WhatsApp groups (real competitor) | Zero onboarding, voice notes, parents already there, broadcast lists |
| Proctur / Wise | Biometric/QR attendance, SMS to parents, inventory, expense tracking |

Our edge: offline-first, UPI-native, one centre (no multi-tenant bloat), Sheets export, parents linked to students already.

## Student — top 10 new

1. **In-app quiz attempt with auto-score** [parity] S — completes existing quiz builder; timer, instant result, feeds marks.
2. **Weak-topic heatmap** [innovate] M — tag marks by chapter; show red/amber/green per chapter across exams. Tells student what to revise, not just score.
3. **Exam countdown mode** [innovate] S — 7 days before exam, dashboard flips: syllabus checklist, past papers for that exam, daily revision target.
4. **Doubt box with voice note** [parity] S — reuse chat voice; doubt gets a tag, tutor sees queue, SLA badge (answered in X h).
5. **Recorded class clips** [parity] M — tutor uploads short clip per topic (YouTube unlisted or Supabase storage); playable offline via existing downloads lib.
6. **Homework due reminders + streak** [parity] S — push at T-24h, T-2h; streak counter for on-time submissions.
7. **Peer leaderboard per batch (opt-in)** [parity] S — rank on test + homework consistency; anonymised names option.
8. **Flashcards auto-built from materials** [innovate] M — tutor marks key Q/A in a material; student gets swipe flashcards, spaced repetition offline.
9. **Digital ID card + QR** [parity] S — screen with photo, batch, QR; scannable at gate for attendance (see tutor #2).
10. **Study planner synced with timetable** [innovate] M — free slots between tuition/school auto-filled with revision blocks from weak-topic map.

## Teacher — top 10 new

1. **Batch announcements / broadcast push** [parity] S — one tap to batch, all batches, or parents only; reuse notifications table + push.
2. **QR / self check-in attendance** [parity] S — tutor shows QR, students scan; or student QR scanned by tutor. Falls back to manual list.
3. **Absent → auto WhatsApp/push to parent** [innovate] S — on marking absent, parent gets message via existing `whatsapp.ts` deep link or push. Zero extra taps.
4. **Homework photo auto-check (AI)** [innovate] M — student uploads worked sheet; Claude vision flags unattempted questions + obvious errors, tutor reviews flags only.
5. **Question bank + auto paper generator** [parity] M — tag questions by chapter/difficulty; generate paper by blueprint (5×2m, 3×5m…). Export PDF.
6. **Report card PDF per exam** [parity] S — marks + attendance + remarks, share to parent via WhatsApp. One button.
7. **Class notes voice → text** [innovate] M — tutor records 2-min summary after class; transcribed and pushed to students as "today we covered".
8. **Substitute / leave request** [parity] S — tutor marks leave, admin assigns substitute, batch notified automatically.
9. **Per-student remarks timeline** [innovate] S — quick 1-line note after class ("weak in trig"); rolls up into report card and parent digest.
10. **Marks entry by photo of register** [innovate] M — snap handwritten marks sheet, OCR to CSV, existing CSV import handles rest.

## Admin — top 10 new

1. **Automated fee reminders** [parity] S — cron: due-3d, due day, overdue weekly; push + WhatsApp; UPI link inside.
2. **Admission enquiry CRM** [parity] M — lead form (name, class, source), follow-up status, convert to student. Track walk-in → join rate.
3. **Weekly parent digest** [innovate] S — Sunday auto-message: attendance %, tests, homework, fees due, tutor remark. Pulls from existing tables.
4. **Tutor attendance + payroll** [parity] M — tutor check-in, hours per batch, monthly salary sheet to Sheets export.
5. **Expense tracking + P&L** [parity] S — rent, salary, misc; monthly income (fees) vs expense chart in Analytics.
6. **Fee plans + installments** [parity] M — per-batch plan, EMI schedule, partial payment, discount/scholarship flag.
7. **Timetable clash detection** [innovate] S — warn when tutor or room double-booked while editing timings.
8. **Student churn risk flag** [innovate] M — score from attendance drop + missed homework + late fees; admin sees "at risk" list weekly.
9. **Audit log** [parity] S — who changed marks/fees/attendance and when; Supabase trigger table + screen.
10. **Role permissions editor** [parity] S — toggle which screens each tutor sees (e.g. hide fee collection for junior tutors); `role-permissions` already referenced in nav.

## If only 5 get built

1. Broadcast announcements (T1)
2. Automated fee reminders (A1)
3. Quiz attempt + auto-score (S1)
4. Absent → auto parent notify (T3)
5. Weekly parent digest (A3)

All five reuse push, WhatsApp, notifications, marks tables already in place. Combined effort ≈ 3 weeks.
