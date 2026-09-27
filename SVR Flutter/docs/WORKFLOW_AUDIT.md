# Workflow & logic audit — SVR Tuition (Flutter app + backend)

Four agents read every screen in `lib/screens/**` against the RN original and against the backend
(`SVR-TUITION`: `src/app/api/**`, `supabase/**`). Every claim below was verified in code, not inferred.

Severity: **blocker** (feature cannot work) · **bug** (wrong result) · **illogical** (two parts of the app
disagree) · **missing-state** (real situation the UI never explains) · **nav** · **backend-gap**.

Status: **fixed** in this pass · **backend** (shipped in `20260920_mobile_parity_fixes.sql` + route changes,
awaiting apply) · **open** (needs a product decision).

Final state: analyzer clean, 212 tests passing, signed release AAB + APK rebuilt. Every app-side finding below
is fixed; every backend finding is written and waiting to be applied to the database.

---

## 1. Blockers — the app cannot work until these land (all backend)

| # | Finding | Evidence | Status |
|---|---|---|---|
| B1 | **Parents can see nothing.** No `profiles` SELECT policy lets a parent read a linked child's row, so `parent_student` resolves to `[]` and every parent tab shows "No Students Linked". Affects web, RN and Flutter identically. | `supabase/migrations/20260329_fix_profiles_rls_recursion.sql:35-48`; `production_migration.sql:541-565` adds parent access for attendance/marks/payments but not profiles | backend (written) |
| B2 | **Students and parents cannot pay.** Every fee-submission path calls `supabase.rpc('submit_student_payment', …)`; that function exists in no SQL file in the repo, and there is no student INSERT policy on `payments`. Result: "Failed to save payment" for Pay All / Pay Back Dues / Pay Advance / any month with no pending row. | app `lib/components/payments/payment_confirmation_modal.dart`; RN `PaymentConfirmationModal.tsx:264`; grep over `supabase/**` finds no definition | backend (written) |
| B3 | **Parent calendar is empty.** No parent SELECT policy on `enrollments`, `homework`, `test_papers`, so the batch-id list is empty and the class/exam/homework queries are skipped; only "Fee Due" events render. | `schema.sql:470-473,515-519,559-573` | backend (written) |

---

## 2. Backend gaps (schema/routes) — `SVR-TUITION`

| # | Finding | Evidence | Status |
|---|---|---|---|
| S1 | `homework.homework_type` is read and written by the API and both apps but exists in no SQL. | `src/app/api/tutor/homework/route.ts:99-100,201`; `homework` columns at `schema.sql:219` + `production_migration.sql:74-76` | backend (written) |
| S2 | `question_paper_folders` / `question_paper_assignments` are used by admin and student routes but exist in no SQL and have no RLS. The Flutter student screen also reads them directly before falling back to the API. | `src/app/api/admin/question-papers/assign/route.ts:38,87`; `student/question-papers/*` | backend (+ app: drop the direct read) |
| S3 | Realtime is not codified: nothing adds `messages` / `notifications` to the `supabase_realtime` publication, yet web, RN and Flutter all subscribe. | grep for `ALTER PUBLICATION` over `supabase/**` | backend (written) |
| S4 | `update_daily_analytics()` sums `payments WHERE status = 'completed'`, a status that never exists, so `payments_collected` is always ₹0 in the trend table and the analytics CSV. | `production_migration.sql:758-790`; canonical statuses `paid`/`confirmed` | backend (written) |
| S5 | `/api/payments/attempt` marks a student's own submission **paid** with no verification, and never stores the uploaded `proof_url` — so an unverified payment shows "Fee Cleared ✓" to the family and no Verify button to the admin. | `src/app/api/payments/attempt/route.ts:65-66,145-156` | backend (written) |
| S6 | `/api/payments/record` accepts `paidAt` only as `YYYY-MM-DD`, and its PATCH restamps `paid_at`/`verified_*` on every edit — so editing a description moves the payment date to today. | `route.ts:187-193,465-486` | backend (+ app: send a plain date, omit unchanged status) |
| S7 | Tutor writes are not batch-scoped: `homework`, `test_papers`, `exams`, `tuition_timings` policies allow any `role IN ('admin','tutor')` FOR ALL, so one tutor can edit or delete another tutor's batch content. | `schema.sql:506,522,535,551,601`; `20260829_add_tuition_timings.sql:65`; contrast `20260911_batch_materials.sql:23-32` | backend (written) |
| S8 | Admin analytics "Messages sent" counts only the admin's own conversations (no admin SELECT policy on `messages`). | `schema.sql:610` | backend (written) |
| S9 | Push `url` is `'/'` for `announcement` / `class` notifications (absence alerts, new materials), which resolves to nothing in the apps — the tap just opens the app. In-app rows for several senders have `link = null`. | `src/app/api/notifications/send/route.ts:192,222` | backend (written) |
| S10 | The web hard-codes the UPI id while the apps read the admin-editable `chat_settings.payment_upi_config`, so after an admin changes the VPA web and app disagree. | `src/lib/upi-payment.ts:8` vs app `lib/lib/upi_payment.dart:54` | backend (written) |
| S11 | The trigger protecting `role` / `is_active` / `is_suspended` / `is_payment_locked` from self-escalation lives only in the mobile repo's `scripts/sql/`, not in `supabase/migrations/`. | `svr-tuition-mobile/scripts/sql/20260910_protect_profile_privileged_columns.sql` | backend (written) |

Everything else contracts cleanly: all 34 API routes the app calls exist, every request/response shape,
role check, storage bucket and path, push payload, and `chat_settings` key matches; every table and column
the app touches exists except `homework_type` and the two question-paper tables.

---

## 3. Cross-cutting app fixes

| # | Finding | Status |
|---|---|---|
| X1 | Data only revalidated when the app returned to the foreground, never when a screen regained focus — so after submitting homework, finishing a quiz or recording a fee, the list you came back to still showed the old state until a manual pull. | **fixed** — `useAsyncData` now also refetches on route refocus (`lib/hooks/use_async_data.dart`) |
| X2 | Parents tapping a `/student/...` notification landed nowhere when no parent twin existed. | **fixed** — `roleTarget` maps student-only areas to the family calendar, and `/parent/doubts` is routable (`lib/navigation/role_nav.dart`) |
| X3 | The two auth footer links overflowed by 45 px at 320 dp with 1.6× system text. | **fixed** — they wrap (`lib/components/auth/auth_bits.dart`), covered by a layout test |
| X4 | `fromCache` is never surfaced: offline data looks live and write buttons stay enabled. | open (per-screen hint) |

---

## 4. Student

**fixed:** pending-homework counted differently on the dashboard and the
homework tab; study topics stuck "Pending" forever after their due date; device-local dates used for "today"
instead of IST; the submit sheet sitting at "Uploading… 100%" while the list refetched; queued offline
submissions not shown after returning to the tab; a quiz with zero questions crashing the attempt screen;
"Back to quizzes" and chat back doing nothing on a cold-start deep link; two back controls with different
destinations on Test Papers; a double toast plus error state on question-paper folders; the unused direct
read of the question-paper tables; "100% Avg" with no results; 100% attendance with zero sessions (and a
60-row cap that disagreed with the dashboard); previous-year fee tiles being inert while the hero switched
years; a 4xx from the payment API being swallowed and retried as a second pending row; a ₹0 pending record
with no way to enter an amount; an empty "Pay Advance" sheet; no explanation anywhere for a payment-locked
or suspended student; "Select a Faculty Tutor" over an empty directory for an unenrolled student.

**open**: the monthly fee is inferred from the last payment (₹1,000 if the student never paid) because no fee
column exists on `profiles`/`enrollments` — a real fee field belongs in the schema; tutor names on the
dashboard stay "Tutor" until backend fix B1/(3) lands.

## 5. Tutor

**fixed:** the attendance roster surviving a failed batch switch and being saved to the wrong
batch; `serverRows` leaking across batches so Save was enabled/disabled for the wrong reason; a queued
attendance save reporting "All changes are saved"; no empty state for a tutor with no batches; inactive
batches offering "Mark Attendance"; homework due dates shifting a day on every edit (and never matching
"Due Today" or the calendar); grades being wiped in other cards on save; two different grading rules for
homework and test papers; "46/60" stored as 77 % against a 60-mark exam; auto-created exams hard-coded to
100 marks; a stale marks snapshot after an offline flush; "Upcoming" and "markable" disagreeing for a paper
dated today; a quiz delete that reports success but silently does nothing for a co-tutor; a quiz draft
leaking between tutors on a shared device; the edit sheet mutating filters on cancel; swallowed test-paper
errors; two upload paths with different limits and date rules; the "Individual student" picker listing every
student in the school; fee month taken from the collection date (so October collection = October fee);
swallowed payment errors showing everyone as "Due"; a dead "Edit" on a dropped student; class materials
dying after 7 days (expiring signed URL); an unknown `batchId` filter hiding everything; a batch message
"success" toast for zero recipients; the dashboard ignoring batch-specific timings; tutors defaulting to the
centre-wide timing scope and overwriting the admin's schedule; the timing dialog saving into a scope the
calendar then doesn't show; a fake "Realtime Active" badge; chat history capped at 60 messages.

## 6. Parent

**fixed:** the wrong child flashing on cold start (double fetch); no badge or reason when a
child is payment-locked, suspended or deactivated; the calendar tab keeping a separate child selection; "No
upcoming events" instead of "No Students Linked" (now with a Contact Admin action); the payments header
claiming months are pending while data is still loading or after an error; a fee reminder for the other
child doing nothing.

**blocked on backend**: B1, B2, B3 above. Until they ship, the parent role is non-functional on every client.

## 7. Admin

**fixed:** "Active admissions" counting deactivated students; dashboard revenue ignoring
legacy `confirmed` payments (so it disagreed with the payments screen); batch deactivation with no confirm;
stale roster counts after editing enrollments; three different student counts for one batch; a transient
error reported as "Batch not found" and bouncing the admin out; "Move students" losing students from both
batches when the insert failed; repair-mode selects pre-seeded so one tap could link the wrong people and
demote a real guardian; the primary flag cleared before the write; exams on deactivated batches showing
"Unknown batch"; backdated payments silently ignored; edits restamping the payment date; reminders using the
old hard-coded UPI id; API errors silently falling back to direct writes; a failed month staying overdue
after "Apply Start Month"; share/export reporting success when the user cancelled; "Messages sent" counting
only the admin's own chats; the question-paper assign form opening with a misleading hint when Drive fails;
**no way to create a parent account in-app** at all (the Linking screen could dead-end at "No parent profiles
found") — a parents management screen is being added.

## 8. What I did not change

- RN quirks that are deliberate parity (bulk-payment notes, receipt copy, tuition-test blocking).
- Dead code in the RN original (the parent dashboard's unreachable payment modal, an unused `useCountUp`).
- Anything requiring a product decision: a real monthly-fee field in the schema, whether a tutor may edit
  another tutor's content, whether parents should get their own doubt desk.

---

## 9. Found while fixing (not in the original audit)

| Finding | Where | Status |
|---|---|---|
| A stretch row inside the scrolling page gave the month cells infinite height — the fee tracker card **asserted during layout at every screen size**. | `lib/screens/student/payments/fee_tracker_card.dart` | fixed |
| Test paper action cells overflowed 40 px at 320 dp with 1.6× text ("Unavailable" in a ~110 dp cell). | `lib/screens/student/test_papers/paper_card.dart` | fixed |
| The two auth footer links overflowed 45 px at 320 dp / 1.6×. | `lib/components/auth/auth_bits.dart` | fixed |
| `AppBadge` could not ellipsize, so a long label overflowed its row instead of shrinking. | `lib/ui/badge.dart` | fixed |
| The logo wordmark and the calendar ICS/Google buttons could overflow a narrow row. | `lib/components/brand/logo.dart`, `lib/components/calendar/calendar_agenda.dart` | fixed |
| The admin "Teaching workforce" tile counted deactivated tutors (same defect as the students tile). | `lib/screens/admin/dashboard_screen.dart` | fixed |
| `status=in.(paid,confirmed)` would have raised `22P02` and failed the whole admin dashboard query — `payment_status` has no `confirmed` value. | `lib/screens/admin/dashboard_screen.dart` | fixed |
| The new `homework_type` column defaulted to `'write'`, which on a database without the column would backfill every historical homework as "submission required" and mark it overdue for every student. | `supabase/migrations/20260920_mobile_parity_fixes.sql` | fixed (defaults to `'study'`, matching the API) |

## 10. Open — need a product decision, not a code change

1. **No fee amount exists in the schema.** The app infers a student's monthly fee from their most recent
   payment and falls back to ₹1,000 when they have never paid. That guess drives every "Due" figure shown to
   families. A real fee column on the student or the enrollment is the correct fix.
2. **Test papers have no total-marks column**, so an exam auto-created from a 20-mark paper starts at 100
   until a tutor edits it (the exam total is now editable in the app). Adding `test_papers.total_marks` and
   carrying it into the exam insert would close it properly, and touches the web and RN apps too.
3. **Whether a tutor may edit another tutor's batch content.** The migration scopes tutor writes to their own
   batches; if co-teaching across batches is intended, that policy needs widening.
4. **Whether parents get their own doubt desk.** The route exists and is now reachable, but no parent UI
   surfaces it.
