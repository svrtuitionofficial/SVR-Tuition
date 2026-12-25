# Database Schema & Data Modeling

[![PostgreSQL](https://img.shields.io/badge/Database-PostgreSQL_17-336791?style=flat-square&logo=postgresql)](https://www.postgresql.org)
[![Supabase](https://img.shields.io/badge/Host-Supabase_Managed-3ECF8E?style=flat-square&logo=supabase)](https://supabase.com)
[![RLS](https://img.shields.io/badge/Security-RLS_100%25_Coverage-green?style=flat-square)](https://supabase.com)

> **Canonical Schema Types:** Full generated types for the live `public` schema (`103+` tables) live in [`src/types/database.generated.ts`](../src/types/database.generated.ts) (re-exported as `GeneratedDatabase` from [`src/types/database.ts`](../src/types/database.ts)). Existing manual domain aliases and the `27` hand-maintained table interfaces in `src/types/database.ts` remain intact for backward compatibility.

## 1. Data Model Overview

The **SVR Tuition** data tier runs on **PostgreSQL 17** hosted on Supabase (`ap-south-1`, Mumbai): Production `SVR_Tution` (`vgdlqzytxbgphqfkqfyl`, PG `17.6`) and Staging `SVR-Staging` (`nenjrenrkssffvbxbjtt`, PG `17.12`). All public tables have Row Level Security (RLS) enabled.

```
profiles
   ├──< enrollments >─── batches
   │                       ├──< batch_tutors
   │                       ├──< attendance (audit -> attendance_history)
   │                       ├──< test_papers ──< test_submissions
   │                       ├──< exams ──< marks (audit -> marks_history)
   │                       ├──< homework ──< homework_submissions
   │                       └──< tuition_timings
   ├──< parent_student
   ├──< messages
   ├──< payments
   ├──< push_subscriptions
   ├──< notifications
   └──< offline_queue_sync_logs
```

---

## 2. PostgreSQL Enumerations

```sql
CREATE TYPE user_role AS ENUM ('admin', 'tutor', 'student', 'parent');
CREATE TYPE attendance_status AS ENUM ('present', 'absent', 'late');
CREATE TYPE exam_category AS ENUM ('tuition', 'school');
CREATE TYPE submission_status AS ENUM ('pending', 'submitted', 'reviewed', 'late');
CREATE TYPE payment_status AS ENUM ('pending', 'paid', 'failed', 'refunded');
```

---

## 3. Core Tables Specification

### 3.1 `profiles`
The central identity entity referencing `auth.users(id)`.
| Column | Type | Constraints | Description |
| :--- | :--- | :--- | :--- |
| `id` | `UUID` | `PRIMARY KEY, REFERENCES auth.users(id) ON DELETE CASCADE` | Matches Supabase Auth UID. |
| `email` | `TEXT` | `UNIQUE, NOT NULL` | Verified login email. |
| `full_name` | `TEXT` | — | User's full legal name. |
| `role` | `user_role` | `DEFAULT 'student', NOT NULL` | Access tier (`admin`, `tutor`, `student`, `parent`). |
| `is_active` | `BOOLEAN` | `DEFAULT true, NOT NULL` | Soft-disable switch; disabled users cannot log in. |
| `phone` | `TEXT` | — | Contact telephone number. |
| `father_name` | `TEXT` | — | Parent / Guardian detail. |
| `father_phone`| `TEXT` | — | Emergency / payment SMS contact. |
| `mother_name` | `TEXT` | — | Parent / Guardian detail. |
| `mother_phone`| `TEXT` | — | Emergency / payment SMS contact. |
| `address` | `TEXT` | — | Residential address. |
| `date_of_birth`| `DATE` | — | Student date of birth. |
| `avatar_url` | `TEXT` | — | Profile picture storage path. |
| `is_suspended`| `BOOLEAN` | `DEFAULT false` | Disciplinary suspension flag. |
| `created_at` | `TIMESTAMPTZ` | `DEFAULT NOW(), NOT NULL` | Creation timestamp. |
| `updated_at` | `TIMESTAMPTZ` | `DEFAULT NOW(), NOT NULL` | Auto-updated via trigger. |

### 3.2 `batches`
Represents an academic cohort or class group.
| Column | Type | Constraints | Description |
| :--- | :--- | :--- | :--- |
| `id` | `UUID` | `PRIMARY KEY DEFAULT uuid_generate_v4()` | Unique batch ID. |
| `name` | `TEXT` | `NOT NULL` | E.g., "Class 10 - Mathematics Batch A". |
| `subject` | `TEXT` | `NOT NULL` | Course subject (Maths, Physics, etc.). |
| `capacity` | `INTEGER` | `DEFAULT 30` | Maximum student enrollment. |
| `schedule` | `JSONB` | — | E.g. `{"days": ["mon", "wed"], "time": "17:00-18:30"}`. |
| `is_active` | `BOOLEAN` | `DEFAULT true, NOT NULL` | Active status switch. |

### 3.3 `enrollments` & `batch_tutors`
Many-to-many junction tables linking students and tutors to cohorts.
- `enrollments`: `student_id (UUID)`, `batch_id (UUID)`, `enrolled_at`, `is_active`, `UNIQUE(student_id, batch_id)`.
- `batch_tutors`: `batch_id (UUID)`, `tutor_id (UUID)`, `is_primary (BOOLEAN)`, `UNIQUE(batch_id, tutor_id)`.

### 3.4 `attendance` & `attendance_history`
Tracks daily presence and maintains a full audit log of status alterations.
```sql
CREATE TABLE attendance (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    batch_id UUID NOT NULL REFERENCES batches(id) ON DELETE CASCADE,
    date DATE NOT NULL,
    status attendance_status NOT NULL DEFAULT 'absent',
    marked_by UUID REFERENCES profiles(id),
    notes TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    UNIQUE(student_id, batch_id, date)
);
```

### 3.5 `test_papers` & `test_submissions`
Question papers uploaded by tutors and corresponding student answers.
- `test_papers`: `id`, `title`, `description`, `batch_id`, `file_url`, `test_type ('hometest'|'tuition')`, `test_date`, `uploaded_by`.
- `test_submissions`: `id`, `test_paper_id`, `student_id`, `file_url`, `submitted_at`, `grade`, `feedback`, `graded_by`, `graded_at`, `UNIQUE(test_paper_id, student_id)`.

### 3.6 `exams`, `marks` & `marks_history`
Formal examinations, student scorecards, and score edit audits.
- `exams`: `id`, `name`, `batch_id`, `category ('tuition'|'school')`, `exam_date`, `total_marks (INTEGER DEFAULT 100)`.
- `marks`: `id`, `exam_id`, `student_id`, `score (INTEGER)`, `remarks`, `marksheet_url`, `graded_by`, `UNIQUE(exam_id, student_id)`.
- `marks_history`: Automatically triggered on `INSERT` or `UPDATE` of `marks` to preserve `old_score`, `new_score`, `changed_by`, and `changed_at`.

### 3.7 `homework` & `homework_submissions`
Assignment distribution and multi-page student solution uploads.
- `homework`: `id`, `title`, `description`, `batch_id`, `due_date`, `file_url`, `created_by`.
- `homework_submissions`: `id`, `homework_id`, `student_id`, `file_url`, `submitted_at`, `grade`, `feedback`, `graded_by`.

### 3.8 `parent_student`
Bi-directional relationship mapping parents to children.
```sql
CREATE TABLE parent_student (
    id UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
    parent_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
    relationship TEXT DEFAULT 'parent',
    is_primary BOOLEAN DEFAULT false,
    can_receive_notifications BOOLEAN DEFAULT true,
    created_at TIMESTAMPTZ DEFAULT NOW() NOT NULL,
    UNIQUE(parent_id, student_id)
);
```

### 3.9 `payments`
Fee tracking, transaction records, and invoice metadata.
> **Monetary Unit Contract (Canonical):** `payments.amount` is stored in **paise** (integer minor units, e.g., `150000` = ₹1,500.00). Web (`src/lib/fee-format.ts`, `src/lib/finance-math.ts`, `src/lib/payment-activity.ts`, `src/lib/payroll-calculation.ts`) and Flutter (`lib/lib/date_utils.dart`) divide by `100` when displaying rupees.
| Column | Type | Constraints | Description |
| :--- | :--- | :--- | :--- |
| `id` | `UUID` | `PRIMARY KEY DEFAULT uuid_generate_v4()` | Unique payment ID. |
| `student_id` | `UUID` | `REFERENCES profiles(id) ON DELETE CASCADE` | Student debtor. |
| `amount` | `INTEGER` | `NOT NULL` | Amount in paise/cents (e.g. 150000 = ₹1,500.00). |
| `currency` | `TEXT` | `DEFAULT 'INR'` | Currency standard. |
| `payment_method`| `TEXT` | `DEFAULT 'cash'` | `upi`, `cash`, `bank_transfer`, `stripe`. |
| `transaction_id`| `TEXT` | — | UPI UTR or bank reference number. |
| `status` | `payment_status`| `DEFAULT 'pending'` | `pending`, `paid`, `failed`, `refunded`. |
| `month` / `year`| `INTEGER` | — | Billing period month (1–12) and year. |
| `verified_by` | `UUID` | `REFERENCES profiles(id)` | Admin who verified payment. |
| `paid_at` | `TIMESTAMPTZ` | — | Timestamp of payment completion. |

### 3.10 `tuition_timings`
Configures morning and evening batch timings and holiday schedules.
- `id`, `batch_id` (nullable for institute-wide schedules), `date`, `morning_start_time`, `morning_end_time`, `morning_active`, `evening_start_time`, `evening_end_time`, `evening_active`, `is_holiday`, `holiday_reason`.
- Validated with regex constraints: `CHECK (morning_start_time ~ '^[0-2][0-9]:[0-5][0-9]$')`.

### 3.11 `work_done_entries` & RPCs (Added 2026-12-25)
Dedicated monthly Schedule & Work Done log for batches and individual students:
* Columns include `scope_type` (`'batch' | 'student'`), `batch_id`, `student_id`, optional `chapter_id` (`REFERENCES public.syllabus_chapters(id) ON DELETE SET NULL`), `entry_date`, `start_time`, `end_time`, `subject`, `topic`, `portions_completed`, `pages_completed`, `notes`, `tutor_id`, `tutor_name_snapshot`, master toggle `show_to_student` (default `false`), and 7 per-field visibility flags (`show_notes` defaults `false`).
* **Staff-only RLS:** Students and parents have **zero** direct `SELECT` policy.
* **RPCs:** `public.get_shared_work_done(p_month_start, p_month_end, p_student_id)` (returns SQL `NULL` for unchecked fields), `public.copy_work_done_month(...)`, and `public.copy_work_done_week_to_month(...)` (copies entries as hidden drafts with portions & pages cleared).

### 3.12 `offline_queue_sync_logs` & `database_maintenance_log`
- `offline_queue_sync_logs`: Legacy table retained in schema; neither `src/lib/offline-queue.ts` nor `public/sw.js` writes to it (failed offline mutations remain local in IndexedDB `svr-offline`).
- `database_maintenance_log`: Audit trail of database pruning, VACUUM executions, and index maintenance jobs.

---

## 4. Indexing Strategy & Duplicate Index Cleanup

Migration `20261225150000_advisor_hardening_and_dedup_indexes.sql` dropped 16 redundant non-canonical indexes on Staging (preserving Production's canonical names), including `idx_attendance_batch_id` and `idx_enrollments_batch_id`. See the migration file for the exact list.

Partial covering indexes added for `work_done_entries` (`20261225150500_work_done_enhancements.sql`): `idx_work_done_chapter`, `idx_work_done_created_by`, and `idx_work_done_updated_by`.

---

## 5. Security Invoker Views

Views use `WITH (security_invoker = true)` so that Row Level Security rules apply based on the invoking user rather than the view creator:
- `active_students`: Lists non-disabled student profiles.
- `active_tutors`: Lists non-disabled tutor profiles.
- `batches_with_counts`: Dynamically aggregates `student_count` and `tutor_count` per batch.

---

## 6. Migration & Type Generation Rules

> **Warning — Do NOT run generic `npx supabase db push` or `supabase/seed.sql`:** Repository `migrations/` contains duplicate date-only prefixes and an unnumbered baseline `schema.sql` (see `docs/STAGING_RUNBOOK.md`). Apply individual reviewed migrations via Supabase MCP `apply_migration` or targeted SQL against Staging first, then Production.

To refresh generated TypeScript types without overwriting manual aliases:
* Use Supabase MCP `generate_typescript_types(project_id="vgdlqzytxbgphqfkqfyl", schemas=["public"])` or `npx supabase gen types typescript --project-id vgdlqzytxbgphqfkqfyl > src/types/database.generated.ts`.
