# Production Deployment, Crons & Disaster Recovery

[![Deploy](https://img.shields.io/badge/Deploy-Vercel_Production-black?style=flat-square&logo=vercel)](https://vercel.com)
[![Database](https://img.shields.io/badge/Database-Supabase_Managed-3ECF8E?style=flat-square&logo=supabase)](https://supabase.com)
[![Cron](https://img.shields.io/badge/Cron-Vercel_Scheduled_Tasks-blue?style=flat-square)](https://vercel.com/docs/cron-jobs)

## 1. Production Architecture Overview

The **SVR Tuition** production topology leverages serverless infrastructure on **Vercel** combined with managed cloud databases and storage on **Supabase** and **Google Cloud Platform**:

```mermaid
graph TD
    subgraph Edge["Global Edge (Vercel)"]
        DNS[DNS & SSL Termination] --> VercelEdge[Next.js 16 Edge Runtime]
        VercelEdge --> ServerlessAPI[Serverless Route Handlers]
        VercelCron[Vercel Cron Scheduler] --> ServerlessAPI
    end

    subgraph Data["Persistence (Supabase AWS)"]
        ServerlessAPI --> SupaPG[(PostgreSQL 15+ DB)]
        ServerlessAPI --> SupaAuth[Supabase Auth Service]
        SupaPG --> WAL[WAL Archives / S3 Backups]
    end

    subgraph External["External Cloud"]
        ServerlessAPI --> GDrive[Google Drive v3 API]
        ServerlessAPI --> GSheets[Google Sheets v4 API]
        ServerlessAPI --> Gmail[Gmail SMTP Server]
    end
```

---

## 2. Vercel Deployment Workflow

### 2.1 Git Integration
1. Connect the repository branch `main` to the Vercel project.
2. Ensure framework preset is detected as **Next.js**.
3. Set the Root Directory to `SVR-TUITION`.

### 2.2 Build Settings
- **Build Command**: `next build`
- **Output Directory**: `.next`
- **Install Command**: `npm install`
- **Node.js Version**: `20.x` or `22.x`

---

## 3. Production Environment Variables Reference

Configure these in **Vercel Dashboard $\rightarrow$ Settings $\rightarrow$ Environment Variables**:

| Variable Name | Required | Target Environments | Description |
| :--- | :---: | :--- | :--- |
| `NEXT_PUBLIC_SUPABASE_URL` | Yes | Production, Preview | Supabase project URL (`https://xyz.supabase.co`). |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | Yes | Production, Preview | Public client anon key for frontend queries. |
| `SUPABASE_SERVICE_ROLE_KEY` | Yes | Production, Preview | Elevated service key for backend admin operations. |
| `NEXT_PUBLIC_APP_URL` | Yes | Production | Canonical public URL (`https://svr-tuition.vercel.app`). |
| `CRON_SECRET` | Yes | Production | Bearer token used to authenticate Vercel Cron triggers. |
| `FILE_ACCESS_SECRET` | Yes | Production | Cryptographic HMAC secret for secure file streaming. |
| `NEXT_PUBLIC_VAPID_PUBLIC_KEY` | Yes | Production | Public VAPID key for browser push registrations. |
| `VAPID_PRIVATE_KEY` | Yes | Production | Server-side private key for signing Web Push packets. |
| `GMAIL_USER` | Yes | Production | Institutional Gmail address (`svr.tuition.official@gmail.com`). |
| `GMAIL_APP_PASSWORD` | Yes | Production | 16-character Google App Password. |
| `GOOGLE_SERVICE_ACCOUNT_EMAIL` | Yes | Production | GCP Service Account email address. |
| `GOOGLE_SERVICE_ACCOUNT_PRIVATE_KEY` | Yes | Production | Full PEM private key (including newlines). |
| `GOOGLE_SHEETS_SPREADSHEET_ID`| Yes | Production | Target Google Sheet workbook identifier. |
| `GOOGLE_DRIVE_ROOT_FOLDER_ID` | Yes | Production | Root folder ID for question papers and files. |

---

## 4. Automated Vercel Cron Jobs (`vercel.json`)

Declared in [`vercel.json`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/vercel.json):

```json
{
  "crons": [
    {
      "path": "/api/cron/payment-reminders",
      "schedule": "0 3 10 * *"
    },
    {
      "path": "/api/cron/daily-reminders",
      "schedule": "30 13 * * *"
    }
  ]
}
```

### 4.1 Payment Reminders Cron
- **Schedule**: `0 3 10 * *` (Runs at 03:00 UTC on the 10th of every month)
- **Operation**:
  1. Queries all students with `pending` tuition fees for the current month.
  2. Compiles personalized fee notices containing the child's name, monthly amount, and dynamic UPI payment deep links.
  3. Dispatches multi-device Web Push notifications and Gmail reminders.

### 4.2 Daily Reminders Cron
- **Schedule**: `30 13 * * *` (Runs at 13:30 UTC / 19:00 IST daily)
- **Operation**:
  1. Scans batches scheduled for the following morning.
  2. Alerts students with unfinished homework due the next day.
  3. Notifies parents of scheduled parent-teacher meetings or upcoming exams.

### 4.3 Cron Security Enforcement
Every cron endpoint verifies the authorization header:
```typescript
const authHeader = request.headers.get('authorization')
if (authHeader !== `Bearer ${process.env.CRON_SECRET}`) {
  return NextResponse.json({ error: 'Unauthorized' }, { status: 401 })
}
```

---

## 5. Database Disaster Recovery & PITR Playbook

As detailed in [`supabase/BACKUP_RECOVERY.md`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/supabase/BACKUP_RECOVERY.md):

### 5.1 Backup Policies
- **Point-in-Time Recovery (PITR)**: Continuous Write-Ahead Logging (WAL) archived to Amazon S3 with a **30-day retention window**.
- **Manual Snapshots**: Pre-migration dumps stored securely offsite before running schema changes.

### 5.2 Restoration Procedures

#### Scenario 1: Accidental Institute-Wide Data Deletion
1. Open **Supabase Dashboard $\rightarrow$ Project $\rightarrow$ Database $\rightarrow$ Backups**.
2. Select **Restore to a point in time**.
3. Choose the exact timestamp 5 minutes prior to the accidental incident.
4. Supabase provisions a restored database instance with zero data loss.
5. Update `NEXT_PUBLIC_SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` in Vercel to switch traffic.

#### Scenario 2: Restoring a Single Table (e.g., `attendance`)
```bash
# 1. Export attendance table from restored temporary database
pg_dump -h backup-db.supabase.co -U postgres -d postgres -t attendance > attendance_backup.sql

# 2. Import into production database
psql -h prod-db.supabase.co -U postgres -d postgres < attendance_backup.sql
```

---

## 6. Production Health Checks & Benchmarking

Execute automated audit commands against the production environment:

```bash
# Verify cloud connectivity (Supabase, Drive, Sheets, Gmail)
node scripts/check-connectivity.mjs

# Run production scoring audit (PWA, Service Worker, Security headers)
node scripts/score-production-audit.mjs

# Run client performance audit
node scripts/performance-audit.mjs
```
Expected output:
```
✓ Supabase Database: OK (34ms)
✓ Google Sheets Master Ledger: OK (128ms)
✓ Google Drive Question Papers Folder: OK (195ms)
✓ Web Push VAPID Configuration: OK
✓ Overall Production Health Score: 100/100
```
