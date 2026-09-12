# SVR Tuition — Top 10 Features per Role

Ranking = daily use + money + retention.
Tags: **[have]** exists in `src/screens`, **[gap]** missing, **[check]** exists but depth / other-side unverified.

## Teacher (tutor)

1. **Attendance marking** [have] — offline queue, biggest daily action.
2. **Homework assign + review submissions** [have]
3. **Marks entry + CSV import** [have]
4. **Test papers upload + grade submissions** [have]
5. **Chat with students** [have] — voice, disappearing messages.
6. **Fee collection** [have] — tutor logs cash/UPI.
7. **Class materials upload** [have]
8. **Batches, timings, calendar** [have]
9. **Quiz builder** [check] — builder exists; no student "take quiz" screen. Half feature.
10. **Batch announcement / broadcast push** [gap] — "no class tomorrow" to whole batch in one tap.

Honorable gaps: absent-student auto-notify parent, doubt queue, leave / substitute request.

## Student

1. **Dashboard: today's schedule + due homework** [have]
2. **Homework view + submit** [have]
3. **Results** [have]
4. **Papers hub** [have] — test + question papers, Download All, offline.
5. **Attendance view** [have]
6. **Fee status + UPI pay** [have]
7. **Chat with tutor** [have]
8. **Calendar + exam timetable** [have]
9. **Class materials** [have]
10. **Take quiz in-app** [gap] — pairs with tutor quiz builder, auto-score, feeds marks.

Honorable gaps: homework-due push reminder [check], performance trend / rank, doubt asking, study streak.

## Admin

1. **Students manage** [have]
2. **Tutors manage** [have]
3. **Batches + enrollments** [have]
4. **Payments overview + dues** [have]
5. **Analytics** [have]
6. **Exams** [have]
7. **Tuition timings** [have]
8. **Parent-student link audit** [have]
9. **Export to Sheets** [have]
10. **Broadcast announcement to all / role / batch** [gap] — same as tutor #10, admin-wide.

Honorable gaps: automated fee-due reminders, tutor attendance / payroll, audit log of admin actions.

## Summary

Core CRUD done. Gaps cluster into two:
- **Announcements / broadcast** (tutor + admin) — push infra already wired.
- **Quiz completion loop** — student attempt + auto-score.
