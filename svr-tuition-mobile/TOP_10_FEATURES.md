# SVR Tuition — Audit & Top 10 Features Across Roles

Comprehensive system audit and strategic feature roadmap across **Student**, **Teacher (Tutor)**, and **Admin** roles for the **SVR Tuition** mobile app (React Native / Expo SDK 57 / Supabase).

---

## 1. System Audit: Current State vs. Critical Gaps

The codebase features a solid offline-first, single-center architecture:
- **Offline Writes**: [`src/lib/offline-queue.ts`](./src/lib/offline-queue.ts) handles attendance, marks, homework submissions, and chats with background retries.
- **Native UPI Deep-Linking**: [`src/lib/upi-payment.ts`](./src/lib/upi-payment.ts) provides direct app-switch payment links for GPay, PhonePe, Paytm, and generic `upi://`.
- **Indian WhatsApp Integration**: [`src/lib/whatsapp.ts`](./src/lib/whatsapp.ts) provides phone normalization (`+91` format) and prefilled message links.
- **Persistent Downloads**: [`src/lib/downloads.ts`](./src/lib/downloads.ts) supports tier-aware parallel document caching for offline viewing.
- **Push Pipeline**: Expo Notifications + EAS for broadcast announcements.

### Existing Functionality vs. Gaps Matrix

| Role | What Exists & Works Today | Critical Gaps & Half-Built Workflows |
| :--- | :--- | :--- |
| **Student** | • [Dashboard](./src/screens/student/DashboardScreen.tsx) with today's schedule & pending homework<br>• [Papers Hub](./src/screens/student/PapersHubScreen.tsx) with offline download & caching<br>• [Homework View & Submit](./src/screens/student/HomeworkScreen.tsx) with upload progress<br>• [Results & Breakdown](./src/screens/student/ResultsScreen.tsx)<br>• [Attendance Calendar](./src/screens/student/AttendanceScreen.tsx)<br>• [Fee Status & Direct UPI Pay](./src/screens/student/PaymentsScreen.tsx) | • **Half-built Quiz flow**: Tutor builds quizzes, but students have **no screen to attempt quizzes**.<br>• No chapter-level weakness analysis (only high-level exam marks).<br>• No exam countdown or structured revision sprint mode.<br>• No homework streak or T-24h/T-2h deadline push reminders. |
| **Teacher** | • [Attendance Marking](./src/screens/tutor/AttendanceScreen.tsx) with offline sync<br>• [Homework Assign & Review](./src/screens/tutor/HomeworkScreen.tsx)<br>• [Marks Entry & CSV Import](./src/screens/tutor/MarksScreen.tsx)<br>• [Cash/UPI Fee Collection Logging](./src/screens/tutor/FeesScreen.tsx)<br>• [Quiz Builder](./src/screens/tutor/QuizBuilderScreen.tsx)<br>• [Batch Broadcast](./src/screens/tutor/components/BatchMessageSheet.tsx) | • Marking a student absent requires manual parent follow-up instead of **instant automated WhatsApp/push notification**.<br>• No 1-click formatted Report Card PDF generator.<br>• No quick student observation/remarks timeline.<br>• No tutor leave/substitute rescheduling workflow. |
| **Admin** | • [User Management](./src/screens/admin/components/UserManager.tsx) (CRUD, suspend, reset)<br>• [Batches & Enrollments](./src/screens/admin/BatchesScreen.tsx)<br>• [Payments Overview & Dues Lock](./src/screens/admin/PaymentsScreen.tsx)<br>• [Analytics](./src/screens/admin/AnalyticsScreen.tsx)<br>• [Google Sheets Export](./src/screens/admin/SheetsScreen.tsx) | • **No automated fee dunning**: Reminders are manual rather than scheduled cron messages with UPI links.<br>• No lead/walk-in enquiry management.<br>• No weekly automated parent summary digest.<br>• No student dropout/churn risk early warning radar. |

---

## 2. Top 10 Features Across All 3 Roles

These top 10 features provide a **closed-loop synergy** connecting Student, Teacher, and Admin:

```mermaid
flowchart TD
    subgraph Admin ["Admin Control"]
        A1[Auto Fee Engine & Overdue Dunning]
        A2[Tuition Walk-in Enquiry CRM]
        A3[Dropout Risk & Churn Radar]
        A4[Weekly Parent Digest]
    end

    subgraph Teacher ["Teacher Operations"]
        T1[Quiz Creator & Auto-Grader]
        T2[Instant Absentee WhatsApp Alert]
        T3[1-Click WhatsApp Report Card PDF]
        T4[Doubt Resolution Queue]
    end

    subgraph Student ["Student Experience"]
        S1[Timed In-App Quiz Attempt]
        S2[1-Tap Instant UPI Payment]
        S3[Weak-Topic Chapter Heatmap]
        S4[Exam Countdown & Sprint Mode]
    end

    T1 -->|Assigns to Batch| S1
    S1 -->|Auto-Scores Marks| A3
    T2 -->|1-Tap Absent Alert| S2
    A1 -->|Push & WhatsApp Notice| S2
    S3 -->|Study Focus| T4
    T3 -->|Performance PDF| A4
```

---

### 1. In-App Interactive Quiz Engine with Instant Auto-Scoring
*Closes the biggest half-feature gap in the app.*
- **Student**: Receives a notification when a quiz is published. Takes a timed objective MCQ test with a countdown timer, flags questions for review, and gets an instant score breakdown with answer explanations.
- **Teacher**: Existing [`QuizBuilderScreen.tsx`](./src/screens/tutor/QuizBuilderScreen.tsx) gains a "Publish to Batch" action. Submissions auto-grade instantly without requiring manual evaluation.
- **Admin**: Auto-graded scores feed straight into `marks` and batch analytics without manual entry or CSV uploads.
- **Tech Feasibility**: High. Reuses existing `QuizQuestion` types; requires adding `quizzes` and `quiz_submissions` tables in Supabase.

---

### 2. 1-Tap Absentee Instant WhatsApp & Push Alert
*Immediate peace of mind for parents; zero friction for tutors.*
- **Teacher**: When marking attendance in [`AttendanceScreen.tsx`](./src/screens/tutor/AttendanceScreen.tsx), marking a student `Absent` triggers an instant background prompt: "Notify Parent via WhatsApp / Push".
- **Student / Parent**: The parent immediately receives an official push notification and WhatsApp message: *"Dear Parent, [Student Name] was marked absent today ({Date}) for {Batch Name}. Please reach out if this is unexpected."*
- **Admin**: Reduces attendance disputes and unexcused leaves, building parent trust.
- **Tech Feasibility**: Very High. Uses existing [`whatsapp.ts`](./src/lib/whatsapp.ts) (`openWhatsApp`) and server push endpoint (`/api/notifications/send`).

---

### 3. Automated Multi-Tier Fee Dunning Engine with Direct UPI Pay Links
*Solves tuition cash flow delays without manual chasing.*
- **Admin**: In [`PaymentsScreen.tsx`](./src/screens/admin/PaymentsScreen.tsx), configure a 3-stage automated reminder schedule: T-3 days (Upcoming), Day 0 (Due Today), and Weekly (Overdue).
- **Student / Parent**: Receives a notification containing a pre-filled UPI payment deep link via [`upi-payment.ts`](./src/lib/upi-payment.ts) (`GPay`, `PhonePe`, `Paytm`). A single tap opens their payment app with exact amount and transaction reference pre-populated.
- **Teacher**: Can verify payment status or accept cash on the spot via [`FeesScreen.tsx`](./src/screens/tutor/FeesScreen.tsx).
- **Tech Feasibility**: High. Reuses existing `student_payment_summary` and `overdue_payments` database views.

---

### 4. 1-Click WhatsApp Report Card PDF Generator
*Replaces tedious end-of-term manual report preparation.*
- **Teacher**: Selects an exam in [`MarksScreen.tsx`](./src/screens/tutor/MarksScreen.tsx), adds a 1-sentence remark per student (e.g., *"Strong in calculus, needs work on coordinate geometry"*), and taps "Generate Batch Report Cards".
- **Student / Parent**: Receives a branded SVR Tuition PDF in app or via WhatsApp with subject-wise score, class rank, attendance percentage, and teacher feedback.
- **Admin**: Can export or archive term reports to Google Sheets / Drive with a single tap.
- **Tech Feasibility**: Medium. Use `expo-print` + HTML template with existing SVR branding colors and [`share.ts`](./src/lib/share.ts).

---

### 5. Weak-Topic Heatmap & Chapter Mastery Tracker
*Transforms the app from a simple mark register into an academic diagnostic tool.*
- **Student**: Inside [`ResultsScreen.tsx`](./src/screens/student/ResultsScreen.tsx), views a color-coded syllabus mastery map (Green = Strong ≥75%, Amber = 50–74%, Red = Critical <50%) across chapters based on past homework, quizzes, and tests.
- **Teacher**: Views batch-level topic weaknesses before class to prioritize what to reteach (e.g., *"70% of Batch 10-A failed Quadratic Equations"*).
- **Admin**: Understands which subjects or batches need additional tutorial sessions or study materials.
- **Tech Feasibility**: Medium. Add an optional `chapter` or `topic` tag to homework, quiz, and test questions.

---

### 6. Dedicated Doubt Desk with Voice Notes & SLA Tracking
*Prevents academic questions from getting lost in general chat.*
- **Student**: Instead of sending doubts in casual chat, taps "Ask Doubt", selects subject/chapter, attaches a photo of the textbook problem, and records an optional voice explanation.
- **Teacher**: Sees a prioritized "Unresolved Doubts" queue on [`TutorDashboard`](./src/screens/tutor/DashboardScreen.tsx). Can reply with text, photo solution, or audio note. Marking it resolved archives the ticket.
- **Admin**: Monitors resolution rates and response times across tutors to ensure no student is left hanging.
- **Tech Feasibility**: High. Reuses `messages` audio/attachment infrastructure with a `is_doubt: true` flag and status (`open` / `resolved`).

---

### 7. Exam Countdown & Revision Sprint Mode
*Transforms the student dashboard into a high-focus exam command center.*
- **Admin / Teacher**: Enters board or school exam dates in [`ExamsScreen.tsx`](./src/screens/admin/ExamsScreen.tsx).
- **Student**: When an exam is ≤14 days away, [`DashboardScreen.tsx`](./src/screens/student/DashboardScreen.tsx) switches to "Sprint Mode":
  1. Live countdown widget (e.g., *"11 Days to Class 10 Board Maths"*).
  2. One-tap access to relevant past question papers from [`QuestionPapersScreen.tsx`](./src/screens/student/QuestionPapersScreen.tsx).
  3. Interactive revision checklist per chapter.
- **Teacher**: Tracks which students have downloaded the revision papers and completed sprint worksheets.
- **Tech Feasibility**: High. Pure frontend UI mode on the student dashboard querying existing `exams` and `test_papers` tables.

---

### 8. Automated Weekly Parent Progress Digest
*Builds immense parent loyalty and keeps parents informed without ad-hoc phone calls.*
- **Admin**: An automated Sunday cron generates a personalized recap for every linked parent in `parent_student`.
- **Parent / Student**: Receives a notification and WhatsApp summary:
  - *Attendance*: 5/5 classes attended (100%)
  - *Homework*: 2 submitted on time, 0 pending
  - *Tests*: Scored 23/25 in Science Weekly Test
  - *Fee Status*: Clear (No dues)
  - *Teacher Note*: "Active participation in class discussions this week."
- **Teacher**: Saves hours previously spent answering repetitive parent phone calls.
- **Tech Feasibility**: Medium. Next.js cron route querying existing `attendance`, `homework_submissions`, `marks`, and `payments` tables.

---

### 9. Tuition Walk-In Enquiry & Admission CRM
*Stops student lead leaks and digitizes admissions.*
- **Admin**: New screen under `AdminTabs` for logging walk-ins, phone enquiries, and demo class requests (Name, Grade, School, Parent Phone, Target Exam, Status: `New` → `Demo Scheduled` → `Enrolled` → `Lost`).
- **Student / Parent**: With one tap ("Convert to Student"), the admin auto-creates their Supabase profile, assigns default batch enrollments, generates their fee invoice, and sends a welcome SMS/WhatsApp with app download links.
- **Teacher**: The new student appears automatically in the tutor's batch roster.
- **Tech Feasibility**: Medium. New `enquiries` table in Supabase with conversion action to `profiles` and `enrollments`.

---

### 10. Student Dropout / Churn Risk Radar
*Proactively identifies disengaged students before they quit the tuition.*
- **Admin**: A smart risk indicator inside [`AnalyticsScreen.tsx`](./src/screens/admin/AnalyticsScreen.tsx) flags "At-Risk" students based on a composite heuristic:
  - Attendance drops >20% over 3 weeks
  - Consecutive unsubmitted homework assignments
  - Test scores falling below 40%
  - Fee payment overdue by >15 days
- **Teacher**: The student's card shows an amber badge in [`BatchesScreen.tsx`](./src/screens/tutor/BatchesScreen.tsx), prompting the tutor to offer personal mentoring.
- **Student**: Gets saved from falling behind before it's too late.
- **Tech Feasibility**: High. Pure SQL/view query joining `attendance`, `homework_submissions`, and `overdue_payments`.

---

## 3. Summary Matrix: Top 10 Features Breakdown

| # | Feature Name | Primary Role Driver | Cross-Role Benefit | Implementation Effort | Expected Center ROI |
|---|---|---|---|---|---|
| **1** | **In-App Quizzes with Auto-Score** | Student / Teacher | Saves grading hours; feeds marks to Admin | **S (3–5 days)** | High Student Engagement |
| **2** | **Absentee 1-Tap WhatsApp Alert** | Teacher | Keeps parents informed; zero admin friction | **S (2 days)** | Parent Trust & Retention |
| **3** | **Automated Fee Dunning & UPI** | Admin | Fast collections; 1-tap payment for parents | **S (3–4 days)** | Direct Cash Flow Impact |
| **4** | **1-Click WhatsApp Report Card PDF** | Teacher | Professionalizes center image; excites parents | **S (3 days)** | Brand Value & Retention |
| **5** | **Weak-Topic Heatmap & Mastery** | Student | Pinpoints revision topics for teachers & kids | **M (1–2 weeks)** | Higher Board Exam Scores |
| **6** | **Dedicated Doubt Desk & Voice SLA**| Student / Teacher | Cleans up chat; ensures prompt answers | **S (4–5 days)** | Academic Help Quality |
| **7** | **Exam Countdown Sprint Mode** | Student | High motivation before board & school exams | **S (2–3 days)** | Daily Active App Usage |
| **8** | **Weekly Parent Progress Digest** | Admin / Parent | Eliminates repetitive parent inquiry calls | **M (1 week)** | Transparency & Referrals |
| **9** | **Walk-in Enquiry & Admission CRM**| Admin | Captures prospective students & auto-onboards | **M (1–2 weeks)** | Center Enrollment Growth |
| **10**| **Student Churn Risk Radar** | Admin / Teacher | Proactive intervention before students quit | **S (3 days)** | Prevents Student Dropouts |

---

## 4. Recommended First Sprint (Top 3 Quick Wins)

To achieve maximum operational and business impact immediately:
1. **In-App Quiz Attempt Screen**: Connects to the existing [`QuizBuilderScreen.tsx`](./src/screens/tutor/QuizBuilderScreen.tsx) to complete the missing student test loop.
2. **Absentee WhatsApp Auto-Notify**: Hooks directly into [`AttendanceScreen.tsx`](./src/screens/tutor/AttendanceScreen.tsx) and [`whatsapp.ts`](./src/lib/whatsapp.ts).
3. **Automated Fee Reminder & UPI Pay Sheet**: Enhances [`PaymentsScreen.tsx`](./src/screens/admin/PaymentsScreen.tsx) and [`upi-payment.ts`](./src/lib/upi-payment.ts) to automate fee collection.
