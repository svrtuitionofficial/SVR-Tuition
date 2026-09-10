# Database Schema & Data Modeling

[![PostgreSQL](https://img.shields.io/badge/Database-PostgreSQL_15+-336791?style=flat-square&logo=postgresql)](https://www.postgresql.org)
[![Supabase](https://img.shields.io/badge/Host-Supabase_Managed-3ECF8E?style=flat-square&logo=supabase)](https://supabase.com)
[![RLS](https://img.shields.io/badge/Security-RLS_100%25_Coverage-green?style=flat-square)](https://supabase.com)

## 1. Data Model Overview

The **SVR Tuition** data tier is built on PostgreSQL 15+ hosted on Supabase. It implements strong typing, relational foreign key cascades, automated timestamps, cryptographic UUID identifiers, and complete Row Level Security (RLS).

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

### 3.11 `offline_queue_sync_logs` & `database_maintenance_log`
- `offline_queue_sync_logs`: Tracks all offline synchronization attempts, payloads, HTTP response statuses, and dead-letter records.
- `database_maintenance_log`: Audit trail of database pruning, VACUUM executions, and index maintenance jobs.

---

## 4. Indexing Strategy (`supabase_performance.sql`)

Foreign key and frequent query indexes maximize throughput:
```sql
-- Foreign Key Indexes to eliminate sequential scans during JOINs and CASCADE DELETEs
CREATE INDEX IF NOT EXISTS idx_attendance_student_id ON public.attendance(student_id);
CREATE INDEX IF NOT EXISTS idx_attendance_batch_id ON public.attendance(batch_id);
CREATE INDEX IF NOT EXISTS idx_marks_student_id ON public.marks(student_id);
CREATE INDEX IF NOT EXISTS idx_marks_exam_id ON public.marks(exam_id);
CREATE INDEX IF NOT EXISTS idx_messages_sender_id ON public.messages(sender_id);
CREATE INDEX IF NOT EXISTS idx_messages_receiver_id ON public.messages(receiver_id);
CREATE INDEX IF NOT EXISTS idx_payments_student_id ON public.payments(student_id);
CREATE INDEX IF NOT EXISTS idx_enrollments_student_id ON public.enrollments(student_id);
CREATE INDEX IF NOT EXISTS idx_enrollments_batch_id ON public.enrollments(batch_id);

-- Partial Indexes for Fast Unread Notification Counts
CREATE INDEX IF NOT EXISTS idx_notifications_unread_is_read 
    ON notifications(user_id, is_read) WHERE is_read = false;
```

---

## 5. Security Invoker Views

Views use `WITH (security_invoker = true)` so that Row Level Security rules apply based on the invoking user rather than the view creator:
- `active_students`: Lists non-disabled student profiles.
- `active_tutors`: Lists non-disabled tutor profiles.
- `batches_with_counts`: Dynamically aggregates `student_count` and `tutor_count` per batch.

---

## 6. Migration Commands

```bash
# Push migrations to Supabase cloud
npx supabase db push

# Generate fresh TypeScript definitions from active database
npx supabase gen types typescript --project-id vgdlqzytxbgphqfkqfyl > src/types/database.ts
```
