# System Architecture & Technical Design

[![Architecture](https://img.shields.io/badge/Architecture-Next.js_16_App_Router-black?style=flat-square)](https://nextjs.org)
[![Runtime](https://img.shields.io/badge/Runtime-React_19_RSC-61DAFB?style=flat-square)](https://react.dev)
[![Database](https://img.shields.io/badge/Database-Supabase_PostgreSQL_17-3ECF8E?style=flat-square)](https://supabase.com)
[![Offline](https://img.shields.io/badge/Offline-PWA_Service_Worker_v12-orange?style=flat-square)](https://developer.mozilla.org)

> **Updated Architecture Summary (2026-12-25):**
> * **Clients:** Next.js 16 PWA, native `SVR Flutter/` app, and legacy Android TWA shell (`android/`).
> * **Unified Portal:** Student and Parent share one account and portal under `/student/*` (`next.config.ts` and `src/proxy.ts` redirect legacy `/parent/*`).
> * **Offline:** Single canonical IndexedDB (`svr-offline` / `svr-offline-staging`) via `src/lib/offline-store.ts` and `src/lib/offline-queue.ts`; `public/sw.js` (`v12`) uses network-first navigation and delegates `sync` events back to foreground `flushOfflineQueue()`. See [offline-architecture.md](offline-architecture.md).
> * **Security & Rate Limits:** Fixed-window per-instance limiter + `dbRateLimit()` (`src/lib/rate-limit.ts`), owner-approved limits & `microphone=(self)`, cookie-free Vercel Web Analytics + Speed Insights (`/_vercel/` bypassed in `proxy.ts` & `sw.js`). See [security.md](security.md).
> * **Compute:** Vercel `bom1` (Mumbai) co-located with Supabase `ap-south-1`, `8` production crons (`vercel.json`), zero staging crons (`vercel.staging.json`). See [deployment.md](deployment.md).

## 1. Architectural Overview

**SVR Tuition** is engineered as a hybrid cloud, progressive web, and native mobile application. The architecture satisfies three critical operational demands:
1. **Zero-Latency In-Class Operations**: Classroom actions such as taking attendance or viewing daily schedules must function flawlessly offline or under intermittent 2G/3G mobile connectivity.
2. **Strict Multi-Tenant Governance**: Four distinct stakeholder roles (Institute Administrators, Faculty Tutors, Students, and Parents) interact with shared academic data through strict, verifiable boundary isolation.
3. **Cost-Effective Scalability**: Heavy assets (question paper repositories, test answer sheets, and database backups) leverage Google Workspace cloud infrastructure without recurring third-party storage fees.

```mermaid
flowchart TB
    subgraph Clients["1. Client Layer"]
        PWA["Mobile & Desktop Web (PWA)"]
        TWA["Android Native Shell (TWA / SDK 36)"]
        SW["Service Worker v5 (public/sw.js)"]
        IDB[("IndexedDB: read-cache & write-queue")]
    end

    subgraph Edge["2. Edge Proxy & Security Layer"]
        Proxy["Next.js 16 Edge Proxy (src/proxy.ts)"]
        RL["In-Memory Token-Bucket Rate Limiter"]
        AuthMid["Supabase SSR Session Synchronizer"]
        CSP["Strict CSP & Security Headers"]
    end

    subgraph Server["3. Application Compute Layer (Next.js 16 App Router)"]
        RSC["React 19 Server Components"]
        API["Route Handlers (/api/*)"]
        CronWorkers["Vercel Cron Workers (Daily & Monthly)"]
        PerfEngine["Hardware Performance Profiler"]
    end

    subgraph Data["4. Persistence & Realtime Layer (Supabase)"]
        PG[("PostgreSQL 15+ Engine")]
        RLSPolicies["Row Level Security (RLS)"]
        AuditTriggers["Audit Triggers (marks/attendance history)"]
        RealtimeSockets["Supabase Realtime WebSockets"]
        SupaStorage["Supabase Storage Buckets"]
    end

    subgraph Cloud["5. Google Workspace Cloud Services"]
        GDrive["Google Drive API v3 (Question Paper Bank)"]
        GSheets["Google Sheets API v4 (2-Way Roster Sync)"]
        Gmail["Gmail SMTP & NodeMailer (Reminders)"]
        WebPushGateway["W3C Web Push Protocol (VAPID)"]
    end

    PWA --> SW
    TWA --> SW
    SW <--> IDB
    SW --> Proxy
    PWA --> Proxy

    Proxy --> RL
    Proxy --> AuthMid
    Proxy --> CSP
    Proxy --> RSC
    Proxy --> API

    RSC --> PG
    API --> PG
    CronWorkers --> API
    PG --- RLSPolicies
    PG --- AuditTriggers
    PG --- RealtimeSockets

    API --> GDrive
    API --> GSheets
    API --> Gmail
    API --> WebPushGateway
    RealtimeSockets -.-> Clients
```

---

## 2. Next.js 16 App Router & Server Component Paradigm

The application is structured around the Next.js 16 App Router using React 19 Server Components (RSC) to minimize client-side JavaScript execution:

### 2.1 Server Components vs. Client Components
- **Server Components (Default)**:
  - Dashboards, schedule viewports, read-only fee ledgers, and profile overviews execute directly on the server.
  - Queries execute with low latency adjacent to database pools.
  - Eliminates client hydration overhead for static UI layouts.
- **Client Components (`'use client'`)**:
  - Reserved strictly for interactive surfaces requiring DOM events, React hooks, or Web APIs:
    - Attendance marking grids (`src/components/tutor/attendance/`)
    - Direct UPI payment modal with QR generation (`src/components/ui/UPIPayment.tsx`)
    - Offline queue listeners (`src/hooks/use-offline-attendance.ts`)
    - Hardware profiling engine (`src/lib/device-performance.ts`)

---

## 3. Edge Proxy Architecture (`src/proxy.ts`)

In Next.js 16, edge middleware routing and request interception is declared in [`src/proxy.ts`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/src/proxy.ts). Every HTTP request passes through a sequence of protective gates before execution:

```mermaid
sequenceDiagram
    autonumber
    actor Client as Browser / Android App
    participant Proxy as Edge Proxy (src/proxy.ts)
    participant RateLimiter as Rate Limiter (Token Bucket)
    participant SupaAuth as Supabase Auth Middleware
    participant RouteHandler as App Router Handler / Page

    Client->>Proxy: HTTP GET/POST /path
    Proxy->>RateLimiter: Check clientId + route quota
    alt Rate Limit Exceeded
        RateLimiter-->>Client: 429 Too Many Requests (Retry-After header)
    else Quota Available
        RateLimiter-->>Proxy: Proceed
    end

    alt Public Route (e.g., /login, /privacy)
        Proxy->>RouteHandler: Bypass session check
    else Protected Route
        Proxy->>SupaAuth: updateSession(request)
        alt Invalid / Expired Token
            SupaAuth-->>Client: Redirect to /login?redirect=/path
        else Valid Session
            Proxy->>Proxy: canRoleAccessPath(user.role, /path)
            alt Role Unauthorized
                Proxy-->>Client: Redirect to role dashboard (/student, /tutor, etc.)
            else Role Authorized
                Proxy->>RouteHandler: Forward with security headers
            end
        end
    end
```

---

## 4. Role-Based Access Control (RBAC) System

User authorization is governed by the `user_role` enum (`admin`, `tutor`, `student`, `parent`). Enforcement occurs at two independent boundaries:

1. **Proxy Layer Guard (`src/lib/role-permissions.ts`)**:
   - `canRoleAccessPath(role, pathname)` maps permissible route prefixes.
   - Prevents students from reaching `/tutor/*` or `/admin/*` before server rendering occurs.
2. **Database Row Level Security (RLS)**:
   - PostgreSQL policies authenticate every SQL query using `(SELECT public.get_auth_role())`.
   - Even if an API endpoint were compromised, database queries will only return records permitted for that role.

### Role Responsibility Boundary
- **Admin (`/admin`)**:
  - Global institute administration, batch creation, tutor assignment, student enrollment, fee ledger reconciliations, Google Sheets two-way sync, Drive folder configurations, and system repairs.
- **Tutor (`/tutor`)**:
  - Assigned batch visibility, one-tap offline attendance, homework assignment creation, test paper creation, answer evaluation, exam score submissions, batch messaging, and schedule tracking.
- **Student (`/student`)**:
  - Enrolled batch timeline, attendance streak counter, homework submission uploads, Google Drive question paper downloads (individual or zipped), exam results with scorecards, UPI fee settlement, and tutor doubt clearance.
- **Parent (`/parent`)**:
  - Real-time child performance tracking, live attendance percentage with absence indicators, fee dues breakdown, direct UPI fee payment, electronic tax-invoice receipts, and institutional announcements.

---

## 5. Device Performance Profiling Engine

Located in [`src/lib/device-performance.ts`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/src/lib/device-performance.ts), this subsystem profiles the host device to balance visual aesthetics against hardware constraints:

```mermaid
graph TD
    Probe[Hardware Diagnostics] --> Cores[navigator.hardwareConcurrency]
    Probe --> RAM[navigator.deviceMemory]
    Probe --> Battery[Battery Status API]
    Probe --> Net[Connection effectiveType & saveData]
    Probe --> Motion[prefers-reduced-motion media query]

    Cores & RAM & Battery & Net & Motion --> Evaluator{Tier Evaluation}

    Evaluator -->|Cores >= 6, RAM >= 6GB, Battery Normal| Ultra[Ultra Tier]
    Evaluator -->|Cores >= 4, RAM >= 4GB| High[High Tier]
    Evaluator -->|Cores <= 4 or RAM <= 4GB| Balanced[Balanced Tier]
    Evaluator -->|saveData=true, 2G, Battery < 20%, or Reduced Motion| Lite[Lite Tier]

    Ultra --> DOM["document.documentElement.setAttribute('data-perf-tier', 'ultra')"]
    High --> DOM
    Balanced --> DOM
    Lite --> DOM
```

### Dynamic Styling Impact
- **Ultra Tier**: Full 60/120fps Framer Motion transitions, 16px backdrop-filter glassmorphism, dynamic SVG gradients.
- **High Tier**: Standard fluid transitions, standard backdrop blurs.
- **Balanced Tier**: Reduced blur radii, minimal shadow elevations to prevent frame drops on entry-level Android devices.
- **Lite Tier**: Complete elimination of blur filters, zero route animations, instant UI state switches, zero unnecessary GPU repaints.

---

## 6. Realtime Communication Architecture

Real-time capabilities operate over Supabase WebSockets (Postgres Replication Listeners):
- **Messaging (`messages` table)**:
  - Broadcasts direct chat messages between tutors, students, and parents.
  - Features moderation flags (`is_flagged`, `is_muted`).
- **Notification Drawer**:
  - Unread notification badges update instantaneously across active browser sessions without polling.
- **Tuition Timings Schedule Widget**:
  - Daily schedule modifications (e.g., unexpected holiday announcements or rescheduled morning sessions) publish to connected client widgets immediately.
