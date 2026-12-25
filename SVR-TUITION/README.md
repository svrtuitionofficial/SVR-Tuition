# SVR Tuition — Enterprise Tuition Management Platform & Native Mobile App

[![Next.js](https://img.shields.io/badge/Next.js-16.2.1-black?style=flat-square&logo=next.js)](https://nextjs.org/)
[![React](https://img.shields.io/badge/React-19.2.3-61DAFB?style=flat-square&logo=react)](https://react.dev/)
[![TypeScript](https://img.shields.io/badge/TypeScript-5.x-3178C6?style=flat-square&logo=typescript)](https://www.typescriptlang.org/)
[![Tailwind CSS](https://img.shields.io/badge/Tailwind_CSS-4.x-38B2AC?style=flat-square&logo=tailwind-css)](https://tailwindcss.com/)
[![Supabase](https://img.shields.io/badge/Supabase-PostgreSQL_17-3ECF8E?style=flat-square&logo=supabase)](https://supabase.com/)
[![PWA / Flutter](https://img.shields.io/badge/Mobile-Flutter_%2B_Legacy_TWA-3DDC84?style=flat-square&logo=flutter)](https://flutter.dev/)
[![Vitest](https://img.shields.io/badge/Tests-Vitest_Unit_%2B_Playwright_E2E-729B1B?style=flat-square&logo=vitest)](https://vitest.dev/)
[![Vercel](https://img.shields.io/badge/Vercel-bom1_%2B_Analytics-000000?style=flat-square&logo=vercel)](https://svr-tuition.vercel.app)

> **Canonical Documentation:** Detailed up-to-date configuration lives in code and focused docs: [offline-architecture.md](docs/offline-architecture.md) (`SW v12`, single `svr-offline` queue), [security.md](docs/security.md) (owner-approved rate limits & `microphone=(self)`), [database.md](docs/database.md) (`103+` tables, `database.generated.ts`, `payments.amount` in paise), [deployment.md](docs/deployment.md) (`8` crons, `bom1`, Node `24.x`), [BACKUP_RECOVERY.md](supabase/BACKUP_RECOVERY.md) (free-plan Google Drive backup), [android.md](docs/android.md), and [STAGING_RUNBOOK.md](../docs/STAGING_RUNBOOK.md). Student and Parent now share the unified `/student/*` portal.

> **SVR Tuition** is a full-stack, enterprise-grade educational coaching management system, Progressive Web Application (PWA), and Google Play Store Trusted Web Activity (TWA) native Android app. Built for coaching institutes, tutors, students, and parents, it unifies attendance tracking, homework assignment and evaluation, examination marksheets, direct UPI payments, question bank distribution via Google Drive, bidirectional Google Sheets synchronization, Web Push notifications, and offline-first edge resilience.

---

## Table of Contents

1. [High-Level Architecture](#high-level-architecture)
2. [Tech Stack & Infrastructure](#tech-stack--infrastructure)
3. [Role-Based Access Control (RBAC) & Feature Matrix](#role-based-access-control-rbac--feature-matrix)
4. [Deep-Dive Subsystems](#deep-dive-subsystems)
   - [4.1 Offline-First Architecture & Custom Service Worker](#41-offline-first-architecture--custom-service-worker)
   - [4.2 Device Performance Profiling Engine](#42-device-performance-profiling-engine)
   - [4.3 Zero-Commission UPI Payment & Receipt Engine](#43-zero-commission-upi-payment--receipt-engine)
   - [4.4 Google Workspace Cloud Integration](#44-google-workspace-cloud-integration)
   - [4.5 Web Push Notifications & VAPID System](#45-web-push-notifications--vapid-system)
   - [4.6 Next.js 16 Edge Proxy & Token-Bucket Rate Limiter](#46-nextjs-16-edge-proxy--token-bucket-rate-limiter)
5. [Database Architecture & Data Model](#database-architecture--data-model)
6. [Android TWA & Google Play Store Pipeline](#android-twa--google-play-store-pipeline)
7. [Security, Governance & Compliance](#security-governance--compliance)
8. [API Route Catalog](#api-route-catalog)
9. [Project Directory Layout](#project-directory-layout)
10. [Environment Configuration Reference](#environment-configuration-reference)
11. [Local Development & Setup Guide](#local-development--setup-guide)
12. [Testing, Benchmarking & Quality Assurance](#testing-benchmarking--quality-assurance)
13. [Deployment, Cron Jobs & Disaster Recovery](#deployment-cron-jobs--disaster-recovery)

---

## 1. High-Level Architecture

The platform follows a modern decoupled architecture where the Next.js 16 App Router functions as both the interactive presentation layer and the authenticated API backend, with Supabase providing database persistence, row-level security (RLS), and real-time WebSockets, while Google Workspace services handle file assets, spreadsheets, and calendar scheduling.

```mermaid
graph TB
    subgraph Client_Layer["Client Layer (Cross-Platform)"]
        Browser["Desktop & Mobile Web<br/>(PWA Standalone)"]
        AndroidApp["Android Native App<br/>(TWA / SDK 36 Shell)"]
        SW["Custom Service Worker v5<br/>(Cache-First / Network-Fallback / SWR)"]
        IDB["IndexedDB Store<br/>(read-cache & write-queue)"]
    end

    subgraph Edge_Proxy["Edge Routing & Security Layer"]
        Proxy["Next.js 16 Edge Proxy (src/proxy.ts)"]
        RL["In-Memory Sliding Window Rate Limiter"]
        CSP["Strict CSP & HSTS Headers"]
        AuthMid["Supabase SSR Session Synchronizer"]
    end

    subgraph App_Server["Next.js 16 Application Server (Vercel)"]
        RSC["React 19 Server Components"]
        API["App Router API Handlers (/api/*)"]
        Cron["Vercel Cron Workers (Daily & Monthly)"]
        PerfEngine["Device Tier Adapter (Ultra/High/Balanced/Lite)"]
    end

    subgraph Database_Layer["Supabase PostgreSQL Cloud"]
        Postgres[(PostgreSQL 15+ Engine)]
        RLSPol["Row Level Security (RLS) Policies"]
        Realtime["Realtime WebSocket Engine"]
        Storage["Supabase Storage Buckets"]
        AuditLogs["Audit Tables (marks_history, attendance_history)"]
    end

    subgraph External_Integrations["External Services & APIs"]
        GDrive["Google Drive API v3<br/>(Question Bank & Study Materials)"]
        GSheets["Google Sheets API v4<br/>(2-Way Roster & Ledger Sync)"]
        Gmail["Gmail SMTP & NodeMailer<br/>(Automated Reminders)"]
        WebPush["Web Push Protocol / VAPID<br/>(Multi-Device Push)"]
        UPI["NPCI UPI Deep Linking<br/>(GPay / PhonePe / Paytm / BHIM)"]
    end

    Browser --> SW
    AndroidApp --> SW
    SW <--> IDB
    SW --> Proxy
    Browser --> Proxy

    Proxy --> RL
    Proxy --> CSP
    Proxy --> AuthMid
    Proxy --> RSC
    Proxy --> API

    API --> Postgres
    RSC --> Postgres
    Cron --> API
    Postgres --- RLSPol
    Postgres --- Realtime
    Postgres --- AuditLogs

    API --> GDrive
    API --> GSheets
    API --> Gmail
    API --> WebPush
    Client_Layer -.-> UPI
    Realtime -.-> Client_Layer
```

---

## 2. Tech Stack & Infrastructure

| Layer | Technology | Details / Rationale |
| :--- | :--- | :--- |
| **Framework** | **Next.js 16.2.1** | App Router, React 19 Server Components, Turbopack support, optimized `proxy.ts` middleware. |
| **UI Library** | **React 19.2.3** | Concurrent rendering, Server Actions, experimental CSS optimization via Critters. |
| **Language** | **TypeScript 5.x** | Strict mode, end-to-end typed Supabase schema (`database.ts`), zero runtime `any` in core domains. |
| **Styling** | **Tailwind CSS 4.x + PostCSS** | Modern `@theme` tokens, dynamic CSS hardware-tier selectors (`[data-perf-tier]`), tw-animate-css. |
| **UI Primitives** | **Radix UI** | Accessible primitives (`@radix-ui/react-dialog`, `tabs`, `dropdown-menu`, `switch`, `progress`, etc.). |
| **Icons & Media** | **Lucide React & Framer Motion** | Optimized tree-shaken imports (`optimizePackageImports`), smooth 60/120fps route transitions. |
| **Forms & Validation**| **React Hook Form + Zod 4** | Type-safe schema validation (`zod`), unified input sanitization (`sanitize.ts`). |
| **Database & Auth** | **Supabase (PostgreSQL 15+)** | SSR Auth (`@supabase/ssr`), Row Level Security (RLS), Realtime WebSockets, Audit Triggers. |
| **Mobile Runtime** | **Android TWA (SDK 36)** | Trusted Web Activity using `androidx.browser:browser:1.8.0`, Digital Asset Links, MinSdk 21. |
| **Offline Cache** | **IndexedDB + Service Worker v5** | Stale-While-Revalidate (`public-swr`), offline mutation queue with auto-retry and dead-letter log. |
| **Unit Testing** | **Vitest 3.2.4** | 14 test suites, 81 tests passing covering auth, payments, date logic, calendar, and security. |
| **E2E Testing** | **Playwright 1.58.2** | Multi-browser tests (Chromium, Firefox, Mobile Chrome) with visual regression snapshots. |
| **Cloud Hosting** | **Vercel** | Edge runtime distribution, automated Vercel Cron jobs, SSL termination, and security headers. |

---

## 3. Role-Based Access Control (RBAC) & Feature Matrix

SVR Tuition supports four dedicated user roles with strict server-side boundary enforcement managed via `src/lib/role-permissions.ts`, database RLS policies, and `src/proxy.ts`.

| Feature Area | Admin (`/admin`) | Tutor (`/tutor`) | Student (`/student`) | Parent (`/parent`) |
| :--- | :---: | :---: | :---: | :---: |
| **Batch Management** | Full Create/Edit/Archive | Assigned Batches Only | View Enrolled Batches | View Child's Batches |
| **Attendance Tracking**| Institute-wide Overview | 1-Tap Offline Mark & Sync | View Attendance % & Streak| Live Absence Alerts |
| **Homework Workflow** | View All Assignments | Assign, Set Due Date, Grade| Camera/PDF Submission | View Completion & Grades|
| **Exams & Marksheets** | Create Exams, View Results| Enter Scores, Attach Docs | View Scorecards & History| Download Official Results|
| **Study Materials** | Manage Drive Folders | View Batch Question Papers| Download Zip / PDF Stream| — |
| **Fees & Payments** | Fee Ledger, Manual Verify| — | UPI QR Pay, Receipts | Instant Pay, Tax Invoice|
| **Direct Messaging** | Broadcast Announcements | Batch & Student Chat | Tutor Doubt Clearing | Tutor Queries |
| **Tuition Timings** | Morning/Evening & Holidays| View/Update Timings | View Schedule Widget | View Today's Timings |
| **Google Sheets Sync**| 2-Way Live Sync Trigger | Read-only Batch Export | — | — |
| **System Maintenance**| Audit Logs & User Deletion| — | Self Account Deletion | Self Account Deletion |

---

## 4. Deep-Dive Subsystems

### 4.1 Offline-First Architecture & Custom Service Worker

The offline system (`public/sw.js`, `src/lib/offline-store.ts`, `src/lib/offline-queue.ts`, `src/lib/background-sync.ts`) allows tutors and students to operate seamlessly even in low-bandwidth or disconnected classroom environments.

1. **4-Tier Cache Strategy**:
   - `SHELL_CACHE`: Static app shell, fonts, icons, manifest, and fallback pages (`/offline`).
   - `RUNTIME_CACHE`: Optimized `_next/static` JavaScript, CSS chunks, and optimized images.
   - `NAVIGATION_CACHE`: Cached HTML responses for `/student`, `/tutor`, `/parent`, and `/admin`.
   - `API_CACHE`: Opt-in safe GET queries tagged with `x-sw-cache: public-swr` (e.g., unread notifications, question paper directories). Sensitive mutations and payment routes are strictly excluded.
2. **IndexedDB Offline Mutation Queue**:
   - Stores: `read-cache` (TTL-based persistent JSON store) and `write-queue` (mutations queued while disconnected).
   - When a tutor marks attendance or a student prepares a submission offline, requests are serialized with client UUIDs into `write-queue`.
   - On network restoration (`window.addEventListener('online')` or Background Sync API trigger `sync-offline-queue`), queued requests execute in sequential order.
   - Failures undergo exponential backoff (up to 5 retries); persistent failures move to `public.offline_queue_sync_logs` as dead-letter records for administrative audit.

### 4.2 Device Performance Profiling Engine

Located in `src/lib/device-performance.ts`, this engine inspects hardware concurrency, physical memory, battery status, network speed, and user accessibility settings to optimize client performance.

- **Hardware Concurrency & RAM**: Probes `navigator.hardwareConcurrency` and `navigator.deviceMemory`.
- **Battery & Network**: Interrogates the Battery Status API (`battery.charging`, `battery.level`) and Network Information API (`connection.saveData`, `effectiveType`).
- **4 Operational Tiers**:
  - `ultra`: $\ge 6$ CPU cores, $\ge 6\text{ GB}$ RAM, high-refresh display (120Hz/90Hz). Enables cinematic GSAP animations, 16px backdrop blurs, and physics springs.
  - `high`: Standard 4–6 GB modern mobile devices. Full Framer Motion transitions with standard blur filters.
  - `balanced`: Entry/mid-range devices (3–4 GB RAM, 4 cores). Reduced blur radii and optimized DOM paint passes.
  - `lite`: Low-power mode, battery $<20\%$, `saveData = true`, 2G connection, or `prefers-reduced-motion: reduce`. Disables heavy CSS filters, will-change hints, and complex route animations.
- **Zero-Overhead Enforcement**: The tier is stamped onto the document root (`<html data-perf-tier="ultra">`). Tailwind classes use CSS selectors rather than JavaScript listeners to throttle paint operations.

### 4.3 Zero-Commission UPI Payment & Receipt Engine

Designed for Indian educational institutions, `src/lib/upi-payment.ts` eliminates third-party gateway transaction fees (saving 2–3% on tuition collections) by generating native UPI deep links and compliant QR codes:

- **Supported Protocols**: Universal `upi://pay`, Google Pay (`gpay://upi/pay`), PhonePe (`phonepe://pay`), and Paytm.
- **Dynamic Payload Construction**: Builds compliant NPCI specification parameters:
  $$\text{upi://pay?pa}=\text{VPA}\&\text{pn}=\text{Name}\&\text{am}=\text{Amount}\&\text{cu}=\text{INR}\&\text{tn}=\text{Description}$$
- **Dynamic QR Code**: Real-time rendering via `qrcode.react` with center logo embedding for desktop scanning.
- **Self-Contained Electronic Receipts (`src/lib/receipt.ts`)**: Generates deterministic receipt numbers (`REC-YYYYMM-XXXXX`), formats INR currency with paise precision, and compiles self-contained, printable HTML/PDF vouchers complete with tuition details, payment reference IDs, and verification stamps.

### 4.4 Google Workspace Cloud Integration

Integrated through a unified Google Service Account (`src/lib/google-auth.ts`, `src/lib/google-config.ts`):

- **Google Drive Storage Layer (`google-drive.ts`)**:
  - Acts as an infinite, cost-effective document repository for question papers, past exams, and homework materials.
  - Features dual-mode authentication: OAuth2 with automatic fallback to Google Service Account credentials if refresh tokens expire.
  - Organizes virtual folders: Root $\rightarrow$ Question Papers, Homework, Submissions, Avatars, Chat Attachments.
  - Proxies streaming downloads through `/api/drive/download` and `/api/drive/view` without exposing private folder URLs to end users.
- **2-Way Google Sheets Synchronization (`sheets-sync.ts` & `google-sheets-sync.gs`)**:
  - Exports live Supabase tables (Students, Tutors, Batches, Attendance, Fees, Marks, Homework) directly into formatted Google Sheets tabs.
  - Includes a standalone Google Apps Script (`scripts/google-sheets-sync.gs`) for staff who prefer managing student attendance and fees via spreadsheet interfaces.
- **Automated Communication**:
  - Synchronizes tuition schedules into Google Calendar (`google-events.ts`).
  - Sends transactional payment reminder emails and overdue notifications using Gmail SMTP via NodeMailer (`gmail-reminders.ts`).

### 4.5 Web Push Notifications & VAPID System

Built on the W3C Web Push specification (`src/lib/push-notifications.ts`, `src/lib/send-push.ts`):

- **VAPID Handshake**: Browser clients register service worker push subscriptions using public VAPID keys.
- **Multi-Device Support**: Users can log in on multiple phones and laptops; subscriptions are indexed by `user_id` in `public.push_subscriptions`.
- **Delivery Engine**: Uses the `web-push` library server-side to deliver encrypted notification payloads directly to Android OS trays, Windows Action Centers, and macOS Notification Centers.
- **Cron Orchestration**:
  - Monthly fee reminder cron runs on the 10th of every month at 03:00 UTC (`0 3 10 * *`).
  - Daily tuition schedule reminder runs at 13:30 UTC (`30 13 * * *`).

### 4.6 Next.js 16 Edge Proxy & Token-Bucket Rate Limiter

In Next.js 16, edge middleware routing is implemented via `src/proxy.ts`:

- **Token-Bucket Rate Limiter (`src/lib/rate-limit.ts`)**:
  - In-memory sliding window algorithm without requiring external Redis instances.
  - Strict limits for sensitive auth routes (`/login`, `/signup`, `/forgot-password`, `/reset-password`): **5 requests/min**.
  - General API route limits: **60 requests/min** per client IP / User ID.
  - Responds with RFC-compliant `Retry-After`, `X-RateLimit-Limit`, and `X-RateLimit-Remaining` headers on HTTP 429.
- **Security Headers & Session Validation**:
  - Enforces Content Security Policy (CSP), HTTP Strict Transport Security (HSTS) with 2-year max-age and preload, X-Content-Type-Options: nosniff, X-Frame-Options: SAMEORIGIN.
  - Resolves Supabase JWT sessions on protected routes and transparently handles role-based rerouting without client-side flicker.

---

## 5. Database Architecture & Data Model

The database schema is defined across `supabase/schema.sql`, `supabase_performance.sql`, and `supabase/production_migration.sql`.

```
profiles (id, email, full_name, role, phone, father_name, mother_name, address, date_of_birth, is_active, is_suspended)
   │
   ├──< enrollments >─── batches (id, name, subject, capacity, schedule, is_active)
   │                       │
   │                       ├──< batch_tutors (batch_id, tutor_id, is_primary)
   │                       │
   │                       ├──< attendance (id, student_id, batch_id, date, status, marked_by)
   │                       │       └──> attendance_history (audit trail of status updates)
   │                       │
   │                       ├──< test_papers (id, title, batch_id, file_url, test_type, test_date)
   │                       │       │
   │                       │       └──< test_submissions (id, test_paper_id, student_id, file_url, grade)
   │                       │
   │                       ├──< exams (id, name, batch_id, category, exam_date, total_marks)
   │                       │       │
   │                       │       └──< marks (id, exam_id, student_id, score, marksheet_url)
   │                       │               └──> marks_history (audit trail of score modifications)
   │                       │
   │                       ├──< homework (id, title, batch_id, due_date, file_url)
   │                       │       │
   │                       │       └──< homework_submissions (id, homework_id, student_id, file_url, grade)
   │                       │
   │                       └──< tuition_timings (id, batch_id, date, morning_time, evening_time, is_holiday)
   │
   ├──< parent_student (parent_id, student_id, relationship, can_receive_notifications)
   │
   ├──< messages (id, sender_id, receiver_id, batch_id, text, attachment_url, is_read, is_flagged)
   │
   ├──< payments (id, student_id, amount, status, payment_method, transaction_id, month, year, paid_at)
   │
   ├──< push_subscriptions (id, user_id, endpoint, p256dh, auth)
   │
   └──< notifications (id, user_id, sender_id, title, message, type, priority, is_read)
```

### Key Schema Features
1. **Row Level Security (RLS)**: Every single table has RLS enabled. Helper functions (`get_auth_role()`) cache role lookups to eliminate recursive query evaluation.
2. **Audit Trails**: Triggers on `marks` and `attendance` automatically record any modification into `marks_history` and `attendance_history` with actor IDs and previous values.
3. **Database Maintenance & Queue Logs**:
   - `offline_queue_sync_logs`: Tracks all offline synchronization attempts, HTTP response codes, and dead-letter queue records.
   - `database_maintenance_log`: Records automated cleanup jobs, execution durations, and pruned record counts.

---

## 6. Android TWA & Google Play Store Pipeline

The repository contains a fully production-ready Android wrapper located in the `android/` directory.

### Build Specifications
- **Package Identifier**: `com.svrtuition.app`
- **Compile SDK**: `36` | **Target SDK**: `36` | **Min SDK**: `21` (Android 5.0+)
- **Version Code**: `7` | **Version Name**: `1.0.4`
- **Core Dependencies**:
  - `androidx.browser:browser:1.8.0` (Trusted Web Activity Chrome Custom Tabs)
  - `androidx.webkit:webkit:1.12.1` (Hardware-accelerated web view runtime)
  - `androidx.core:core-splashscreen:1.0.1` (Android 12+ splash screen standard)

### Digital Asset Links
Verification is handled via `public/.well-known/assetlinks.json`, establishing cryptographic two-way trust between `https://svr-tuition.vercel.app` and the release keystore SHA-256 fingerprint:
```json
[
  {
    "relation": ["delegate_permission/common.handle_all_urls"],
    "target": {
      "namespace": "android_app",
      "package_name": "com.svrtuition.app",
      "sha256_cert_fingerprints": [
        "4F:2E:AC:84:7B:6C:D3:2F:E9:10:87:C6:B2:7D:F4:A2:18:74:9C:E3:FA:31:8B:25:7C:19:64:90:3E:C5:7D:6F"
      ]
    }
  }
]
```
This guarantees that the app opens in full-screen standalone mode without any browser URL bar.

### Compiling Release Artifacts
```bash
# Navigate to Android wrapper
cd android

# Build production Android App Bundle (AAB for Play Store)
./gradlew bundleRelease

# Build standalone signed APK (for direct sideloading or internal testing)
./gradlew assembleRelease
```
*Output artifacts are located in `android/app/build/outputs/` and root `svr-tuition-v1.0.4-release.aab`.*

---

## 7. Security, Governance & Compliance

- **Google Play Store & GDPR Compliance**: Full compliance with account deletion requirements via public and authenticated routes:
  - Web UI: `/delete-account`
  - Secured API: `POST /api/account/delete`
  - Cleans up personal profile data, cascade-deletes or anonymizes submissions, and records an administrative audit log.
- **DPDPA 2023 Compliance**: Zero third-party ad networks, zero analytics trackers, explicit consent for parent and student record processing.
- **Input Sanitization (`src/lib/sanitize.ts`)**: Universal filter stripping `<script>`, `javascript:`, null bytes, and malicious HTML event attributes from all user inputs.
- **File Access Security (`src/lib/secure-file-access.ts`)**: Sensitive files (marksheet PDFs, homework answer sheets) are served via signed Supabase Storage URLs or cryptographic HMAC access tokens (`FILE_ACCESS_SECRET`).
- **File Validation (`src/lib/file-validation.ts`)**: Strict whitelisting of permitted MIME types (`image/jpeg`, `image/png`, `image/webp`, `application/pdf`) with a 25 MB payload limit.

---

## 8. API Route Catalog

| Endpoint | Methods | Auth / Role | Description |
| :--- | :---: | :---: | :--- |
| `/api/auth/*` | `POST` | Public | Supabase authentication callback and session sync handlers. |
| `/api/account/delete` | `POST` | Authenticated | Account deletion and data purge endpoint (Play Store compliant). |
| `/api/admin/users` | `GET, POST, PATCH, DELETE` | Admin | Comprehensive student, tutor, and parent profile administration. |
| `/api/admin/repair` | `POST` | Admin | Diagnoses and repairs orphaned records, missing profiles, and batch mismatches. |
| `/api/admin/drive/folders`| `GET` | Admin | Lists and validates Google Drive root and category folders. |
| `/api/admin/payments/reminders`| `POST` | Admin | Triggers targeted manual payment reminder notifications. |
| `/api/admin/question-papers/assign`| `POST` | Admin | Assigns Google Drive question paper folders to specific batches. |
| `/api/tutor/attendance/save-sheet` | `POST` | Tutor, Admin | Commits daily attendance records for a batch with conflict resolution. |
| `/api/tutor/homework` | `POST` | Tutor, Admin | Creates homework assignments and uploads reference materials. |
| `/api/tutor/homework/submissions/[id]/view`| `GET` | Tutor, Admin | Streams student homework submission files securely. |
| `/api/tutor/marks` | `GET, POST, DELETE` | Tutor, Admin | Manages exam marks, percentage calculations, and marksheet uploads. |
| `/api/student/homework/submit` | `POST` | Student | Submits homework solution images or PDFs. |
| `/api/student/question-papers` | `GET` | Student | Fetches assigned question paper folders from Google Drive. |
| `/api/student/question-papers/[folderId]/download-all`| `GET` | Student | Bundles and streams all folder documents as a single ZIP archive. |
| `/api/payments/attempt` | `POST` | Student, Parent | Logs a payment attempt prior to launching the UPI deep link. |
| `/api/payments/record` | `GET, POST, PATCH` | Admin, Student, Parent | Records manual payment proofs and updates transaction statuses. |
| `/api/payments/verify` | `GET, POST` | Admin | Admin verification workflow for submitted UPI transaction IDs. |
| `/api/push/subscribe` | `GET, POST` | Authenticated | Registers, refreshes, or removes Web Push VAPID subscriptions. |
| `/api/notifications/send` | `GET, POST, PATCH`| Tutor, Admin | Broadcasts notifications and marks in-app alerts as read. |
| `/api/notifications/unread`| `GET` | Authenticated | Lightweight polling endpoint for unread badge count indicators. |
| `/api/sheets/sync` | `POST` | Admin | Initiates bidirectional synchronization with Google Sheets. |
| `/api/sheets/status` | `GET` | Admin | Returns status and timestamps of previous Google Sheets sync runs. |
| `/api/cron/payment-reminders` | `GET` | Cron Secret | Automated background worker sending monthly fee reminders. |
| `/api/cron/daily-reminders` | `GET` | Cron Secret | Automated background worker sending daily class reminders. |
| `/api/metrics` | `POST` | Public / Web | Client-side Core Web Vitals and error metrics ingestion. |

---

## 9. Project Directory Layout

```
SVR TUITION/
├── android/                         # Android Studio native TWA shell (SDK 36)
│   ├── app/                         # Android app module (build.gradle, Manifest, Java/Kotlin)
│   │   └── src/main/
│   │       ├── AndroidManifest.xml  # TWA metadata, URL filters, splashscreen config
│   │       └── res/                 # App launcher icons, splash drawable, color tokens
│   ├── build.gradle                 # Project Gradle configuration
│   ├── keystore.properties          # Release keystore credentials (git-ignored)
│   └── svr-tuition-release.jks      # Cryptographic Android signing key
├── public/                          # Public static assets & PWA files
│   ├── .well-known/assetlinks.json  # Digital Asset Links for TWA app verification
│   ├── manifest.json                # Web App Manifest (standalone, theme colors, icons)
│   ├── sw.js                        # Custom Service Worker v5 (789 lines: caching, sync, push)
│   ├── icon-*.png                   # PWA icons (72x72 through 512x512 maskable/any)
│   ├── feature-graphic.png          # Play Store 1024x500 feature banner
│   └── store-assets/                # Play Store listing graphics and screenshots
├── scripts/                         # Operational CLI scripts & Apps Script
│   ├── check-connectivity.mjs       # Verifies Supabase, Google Drive & Sheets connections
│   ├── google-sheets-sync.gs        # Google Apps Script for live 2-way spreadsheet sync
│   ├── import-students.ts           # Bulk CSV import tool for new student enrollments
│   ├── add-user.mjs                 # Admin user provisioning utility
│   ├── reset-password.mjs           # Password reset CLI tool
│   ├── score-production-audit.mjs   # Production deployment performance auditor
│   └── performance-audit.mjs        # Client performance benchmarking script
├── src/
│   ├── app/                         # Next.js 16 App Router hierarchy
│   │   ├── admin/                   # Admin dashboard pages (batches, students, fees, etc.)
│   │   ├── tutor/                   # Tutor dashboard pages (attendance, marks, homework, chat)
│   │   ├── student/                 # Student portal (results, tests, homework, UPI pay)
│   │   ├── parent/                  # Parent portal (academic metrics, fee ledger, chat)
│   │   ├── api/                     # Serverless API routes (RBAC secured)
│   │   ├── auth/                    # OAuth & magic link callback routes
│   │   ├── login/ & signup/         # Role-aware authentication views
│   │   ├── delete-account/          # Google Play required account deletion interface
│   │   ├── globals.css              # Tailwind CSS 4 theme rules & animations
│   │   └── layout.tsx               # Root layout (ThemeProvider, Sonner, AppShell)
│   ├── components/
│   │   ├── ui/                      # 44 Radix UI primitives & custom components
│   │   │   ├── AppShell.tsx         # Unified desktop/mobile adaptive container
│   │   │   ├── BottomNav.tsx        # Mobile tab bar navigation with badge counters
│   │   │   ├── UPIPayment.tsx       # Interactive UPI modal with instant QR generation
│   │   │   ├── ReceiptModal.tsx     # Printable electronic tuition invoice viewer
│   │   │   └── TableCardResponsive.tsx # Converts wide desktop tables to mobile touch cards
│   │   ├── admin/, tutor/, student/, parent/ # Role-specific components & navigation sidebars
│   │   └── timings/                 # Tuition daily morning/evening timing widgets
│   ├── hooks/                       # Custom React hooks (offline attendance, cache, debounce)
│   ├── lib/                         # Core domain logic, utilities, and services
│   │   ├── supabase/                # SSR client, admin client, middleware helpers
│   │   ├── offline-store.ts         # IndexedDB read-cache & mutation write-queue
│   │   ├── device-performance.ts    # Ultra / High / Balanced / Lite hardware profiler
│   │   ├── upi-payment.ts           # NPCI UPI link generators (GPay, PhonePe, Paytm)
│   │   ├── receipt.ts               # HTML/PDF receipt generator & number hasher
│   │   ├── google-drive.ts          # Google Drive v3 client with OAuth & Service Account fallback
│   │   ├── sheets-sync.ts           # Google Sheets v4 bidirectional sync engine
│   │   ├── send-push.ts             # Web Push / VAPID multi-device delivery service
│   │   ├── rate-limit.ts            # Sliding-window in-memory rate limiter
│   │   └── sanitize.ts              # XSS & HTML entity input sanitizer
│   ├── proxy.ts                     # Next.js 16 Edge proxy, rate limiting, and RBAC router
│   └── types/                       # Full TypeScript database definitions (`database.ts`)
├── supabase/                        # Database migration scripts & recovery documentation
│   ├── schema.sql                   # Complete PostgreSQL schema, RLS, functions & triggers
│   ├── supabase_performance.sql     # Foreign key indexing & RLS subquery optimizations
│   ├── supabase_fixes.sql           # Security-invoker view updates & recursion prevention
│   └── BACKUP_RECOVERY.md           # Point-in-Time Recovery (PITR) & backup manual
├── tests/
│   └── e2e/                         # Playwright E2E suites (attendance, auth, offline mode)
├── next.config.ts                   # Turbopack, CSP security headers, image optimization
├── package.json                     # Dependencies, scripts, and version metadata (v1.0.4)
└── vercel.json                      # Vercel Cron schedule configuration
```

---

## 10. Environment Configuration Reference

Create a `.env.local` file in the root directory (or copy from your secrets vault):

```bash
# ==============================================================================
# SVR TUITION — ENVIRONMENT CONFIGURATION TEMPLATE
# ==============================================================================

# ── SUPABASE CREDENTIALS ──────────────────────────────────────────────────────
NEXT_PUBLIC_SUPABASE_URL=https://your-project-id.supabase.co
NEXT_PUBLIC_SUPABASE_ANON_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...
SUPABASE_SERVICE_ROLE_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9...

# ── APPLICATION & DEPLOYMENT ──────────────────────────────────────────────────
NEXT_PUBLIC_APP_URL=https://svr-tuition.vercel.app
NODE_ENV=production

# ── CRON & INTERNAL SECURITY SECRETS ──────────────────────────────────────────
# Used by Vercel Cron to authorize background tasks (Authorization: Bearer <SECRET>)
CRON_SECRET=your_super_secret_cron_token_min_32_chars
# Secret key used for signing sensitive file stream URLs
FILE_ACCESS_SECRET=your_super_secret_file_access_token_min_32_chars

# ── WEB PUSH NOTIFICATIONS (VAPID) ────────────────────────────────────────────
# Generate using: npx web-push generate-vapid-keys
NEXT_PUBLIC_VAPID_PUBLIC_KEY=BFx...
VAPID_PRIVATE_KEY=your_vapid_private_key

# ── GMAIL SMTP TRANSACTIONAL REMINDERS ────────────────────────────────────────
GMAIL_USER=svr.tuition.official@gmail.com
# 16-character Google App Password (not your personal Google account password)
GMAIL_APP_PASSWORD=abcd efgh ijkl mnop

# ── GOOGLE WORKSPACE SERVICE ACCOUNT ──────────────────────────────────────────
# Service account email created in Google Cloud Console with Drive & Sheets scopes
GOOGLE_SERVICE_ACCOUNT_EMAIL=svr-tuition-sa@your-gcp-project.iam.gserviceaccount.com
# Format: "-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----\n"
GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\nMIIEvgIBADANBgkqhkiG9w0BAQEFAASCBKgwggSkAgEAAoIBAQD...\n-----END PRIVATE KEY-----\n"

# ── GOOGLE SHEETS SYNCHRONIZATION ─────────────────────────────────────────────
# Spreadsheet ID extracted from the Google Sheet URL
GOOGLE_SHEETS_SPREADSHEET_ID=1nCW3lRIBF8XOEIdp-whjW-pnUS-zA5RuesLyGG5z5Ok

# ── GOOGLE DRIVE FOLDER IDS (Question Papers & Materials) ─────────────────────
GOOGLE_DRIVE_ROOT_FOLDER_ID=1_RootFolderIdFromDriveUrl
GOOGLE_DRIVE_QUESTION_PAPERS_FOLDER_ID=1_QuestionPapersFolderId
GOOGLE_DRIVE_TEST_PAPERS_FOLDER_ID=1_TestPapersFolderId
GOOGLE_DRIVE_HOMEWORK_FOLDER_ID=1_HomeworkFolderId
GOOGLE_DRIVE_HOMEWORK_SUBMISSIONS_FOLDER_ID=1_HomeworkSubmissionsFolderId
GOOGLE_DRIVE_ANSWER_SUBMISSIONS_FOLDER_ID=1_AnswerSubmissionsFolderId
GOOGLE_DRIVE_AVATARS_FOLDER_ID=1_AvatarsFolderId
GOOGLE_DRIVE_CHAT_FOLDER_ID=1_ChatAttachmentsFolderId

# ── GOOGLE DRIVE OAUTH (Optional Fallback for Personal Google Drive accounts) ─
GOOGLE_DRIVE_OAUTH_CLIENT_ID=
GOOGLE_DRIVE_OAUTH_CLIENT_SECRET=
GOOGLE_DRIVE_OAUTH_REFRESH_TOKEN=
GOOGLE_DRIVE_OAUTH_REDIRECT_URI=https://developers.google.com/oauthplayground
```

---

## 11. Local Development & Setup Guide

### Prerequisites
- **Node.js**: `v20.x` or `v22.x` (LTS recommended)
- **npm**: `v10+`
- **Java Development Kit (JDK)**: `JDK 17` (required for Android builds)
- **Android SDK**: Build tools 36.0.0 (for native Android builds)

### 1. Clone & Install Dependencies
```bash
git clone https://github.com/your-org/svr-tuition.git
cd svr-tuition/SVR-TUITION

# Install npm packages
npm install

# Initialize local directory structure
npm run setup:dirs
```

### 2. Configure Database & Migrations
1. Create a project at [supabase.com](https://supabase.com).
2. Open the **SQL Editor** in Supabase and execute the following in order:
   - `supabase/schema.sql` (Creates all tables, enums, triggers, and base RLS)
   - `supabase_fixes.sql` (Applies security-invoker views and removes recursive policies)
   - `supabase_performance.sql` (Creates foreign key indexes and optimized RLS subqueries)
3. Under **Storage**, ensure the following buckets are created:
   - `test-papers` (public or authenticated)
   - `test-submissions` (authenticated)
   - `homework` (authenticated)
   - `chat-attachments` (authenticated)
   - `avatars` (public)

### 3. Verify System Connectivity
Execute the pre-flight connectivity script to validate Supabase, Google Drive, Google Sheets, and Gmail credentials:
```bash
npm run check:connectivity
```
Expected output:
```
✓ Supabase connectivity OK (Project: vgdlqzytxbgphqfkqfyl)
✓ Google Sheets connectivity OK (Spreadsheet: SVR Tuition Master Database)
✓ Google Drive root folder reachable
```

### 4. Start Development Server
```bash
npm run dev
```
Open [http://localhost:3000](http://localhost:3000) in your browser.

---

## 12. Testing, Benchmarking & Quality Assurance

### Unit & Integration Testing (Vitest)
All business logic, role permissions, UPI link generators, receipt generation, and offline queues have unit tests:
```bash
# Run all unit tests once
npm run test

# Watch mode during development
npm run test:watch
```
*Current test suite: **14 test files, 81 tests passing (100% success rate)**.*

### End-to-End Testing (Playwright)
```bash
# Run all E2E suites across Chromium, Firefox, and Mobile Chrome
npx playwright test

# Run a specific user flow (e.g., attendance workflow)
npx playwright test tests/e2e/attendance.spec.ts

# Inspect detailed HTML test report
npx playwright show-report
```

### Production Audits & Performance Benchmarks
```bash
# Run connectivity diagnostic
node scripts/check-connectivity.mjs

# Run production scoring audit (PWA, caching, security headers)
node scripts/score-production-audit.mjs
```

---

## 13. Deployment, Cron Jobs & Disaster Recovery

### Vercel Deployment
1. Connect the GitHub repository to [Vercel](https://vercel.com).
2. Configure all environment variables in **Project Settings $\rightarrow$ Environment Variables**.
3. Deploy branch `main`.
4. Vercel automatically registers the cron jobs defined in `vercel.json`:
   - `/api/cron/payment-reminders` at `0 3 10 * *`
   - `/api/cron/daily-reminders` at `30 13 * * *`

### Database Backups & Point-in-Time Recovery (PITR)
- **Continuous WAL Archiving**: Managed by Supabase PostgreSQL in AWS S3 with a 30-day retention window.
- **Restoration**: In case of accidental data loss, use the Supabase Dashboard under **Database $\rightarrow$ Backups $\rightarrow$ Restore to a point in time**, or dump specific tables using `pg_dump`. Refer to `supabase/BACKUP_RECOVERY.md` for complete recovery playbooks.

---

## License & Support

- **Organization**: SVR Tuition Centre
- **Official Contact**: `svr.tuition.official@gmail.com`
- **Play Store Listing**: SVR Tuition (`com.svrtuition.app`)
- **Status**: Production Version 1.0.4 (Build 7)
