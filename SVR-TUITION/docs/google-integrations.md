# Google Workspace & Cloud Integrations

[![Google Cloud](https://img.shields.io/badge/GCP-Service_Account_Auth-4285F4?style=flat-square&logo=google-cloud)](https://cloud.google.com)
[![Google Drive](https://img.shields.io/badge/Google_Drive-API_v3-34A853?style=flat-square&logo=google-drive)](https://developers.google.com/drive)
[![Google Sheets](https://img.shields.io/badge/Google_Sheets-2--Way_Sync-0F9D58?style=flat-square&logo=google-sheets)](https://developers.google.com/sheets)
[![Gmail](https://img.shields.io/badge/Gmail-SMTP_NodeMailer-EA4335?style=flat-square&logo=gmail)](https://nodemailer.com)

## 1. Overview & Service Account Architecture

**SVR Tuition** integrates with the Google Workspace ecosystem to provide scalable cloud document storage, spreadsheet synchronization, calendar coordination, and automated transactional emails without incurring additional SaaS subscription costs.

### Service Account Identity
- **Principal**: `svr-tuition-sa@svr-tuition-491619.iam.gserviceaccount.com`
- **Authorized Scopes**:
  - `https://www.googleapis.com/auth/drive`
  - `https://www.googleapis.com/auth/spreadsheets`
  - `https://www.googleapis.com/auth/calendar`

```mermaid
flowchart LR
    App[SVR Tuition Backend Engine] --> Auth[Dual-Mode Auth Resolver]
    Auth -->|Priority 1| OAuth[User OAuth2 Token]
    Auth -->|Fallback on Token Expiry| SA[Service Account JWT]

    SA --> Drive[Google Drive v3 API<br/>Question Papers & Materials]
    SA --> Sheets[Google Sheets v4 API<br/>Attendance & Fee Roster Sync]
    SA --> Calendar[Google Calendar API<br/>Tuition Class Schedules]
    App --> Gmail[Gmail SMTP / NodeMailer<br/>Fee Reminders & Overdue Alerts]
```

---

## 2. Dual-Mode Authentication (`src/lib/google-auth.ts`)

To accommodate both personal Google Drive accounts (which require OAuth refresh tokens) and enterprise Google Workspace domains, the authentication layer implements dual-mode resolution:

```typescript
// Automatic fallback ensures continuous uptime even if user OAuth refresh tokens expire
async function withDriveClient<T>(operation: (drive: drive_v3.Drive) => Promise<T>): Promise<T> {
  try {
    return await operation(getDriveClient()) // Attempts OAuth client
  } catch (error) {
    if (!isOAuthAuthError(error)) throw error
    console.warn('[Google Drive] OAuth credentials rejected. Falling back to service account.')
    return operation(getDriveClientWithServiceAccount())
  }
}
```

---

## 3. Google Drive Document Repository (`src/lib/google-drive.ts`)

Google Drive serves as an infinite storage repository for student study materials, past exam papers, and question banks.

### 3.1 Virtual Directory Tree
The repository maintains an organized folder structure configured via environment variables:
```
SVR Tuition Cloud Storage/ (GOOGLE_DRIVE_ROOT_FOLDER_ID)
├── Question Papers/       (GOOGLE_DRIVE_QUESTION_PAPERS_FOLDER_ID)
│   ├── Class 10/
│   │   ├── Mathematics/
│   │   └── Science/
│   └── Class 12/
├── Homework Materials/    (GOOGLE_DRIVE_HOMEWORK_FOLDER_ID)
├── Answer Submissions/    (GOOGLE_DRIVE_ANSWER_SUBMISSIONS_FOLDER_ID)
└── Chat Attachments/      (GOOGLE_DRIVE_CHAT_FOLDER_ID)
```

### 3.2 Secure Streaming & Proxying
Students never access private Google Drive folders directly. Instead, files are streamed securely through Next.js API route proxies:
- `GET /api/drive/view?fileId=...`: Streams PDF and image previews with `Content-Disposition: inline`.
- `GET /api/drive/download?fileId=...`: Proxies direct file downloads with original filenames.
- `GET /api/student/question-papers/[folderId]/download-all`: Uses `JSZip` to dynamically compress all documents in a folder into a single ZIP archive on the fly.

---

## 4. Bidirectional Google Sheets Synchronization

The platform provides two-way synchronization between Supabase and Google Sheets, allowing non-technical institute staff to view and modify student data via familiar spreadsheet interfaces.

```mermaid
sequenceDiagram
    autonumber
    participant Supa as Supabase Database
    participant API as Next.js Sync API (/api/sheets/sync)
    participant Sheets as Google Sheets Master Workbook
    participant GAS as Google Apps Script (google-sheets-sync.gs)

    rect rgb(240, 248, 255)
    Note over Supa, Sheets: Direction 1: App to Google Sheets (Automated / Triggered)
    API->>Supa: Fetch active students, batches, fees, attendance
    API->>Sheets: Format and overwrite tabs (Students, Fees, Attendance, Dashboard)
    Sheets-->>API: 200 OK (Sync Completed)
    end

    rect rgb(255, 248, 240)
    Note over Sheets, Supa: Direction 2: Google Sheets to App (Manual Staff Entry)
    actor Staff as Institute Staff
    Staff->>Sheets: Edits attendance or student contact details
    Staff->>GAS: Clicks "SVR Tuition -> Sync All from Supabase"
    GAS->>Supa: REST API PATCH / PUT to Supabase tables
    end
```

### 4.1 Master Workbook Tabs
- **Dashboard**: High-level KPIs (Total Students, Active Batches, 30-Day Attendance Rate, Collected vs. Pending Fees).
- **Students**: Complete student roster with contact details, parent names, and active status.
- **Tutors**: Faculty roster with assigned subjects and batch mappings.
- **Batches**: Cohort schedules, maximum capacity, and enrollment counts.
- **Attendance**: Daily historical attendance log.
- **Payments**: Fee ledger with student names, INR amounts, transaction IDs, and verification statuses.
- **Marks**: Standardized exam scores and percentage calculations.
- **Homework**: Active assignments, due dates, and completion statistics.

---

## 5. Google Calendar Scheduling (`src/lib/google-events.ts`)

- Automatically creates and updates recurring Google Calendar events for newly created batches.
- Synchronizes examination dates and homework submission deadlines directly into student and tutor calendars.
- Employs exponential backoff to handle Google Calendar API rate limits.

---

## 6. Transactional Gmail SMTP Reminders (`src/lib/gmail-reminders.ts`)

Automated notifications are dispatched using standard Gmail SMTP authenticated via a 16-character **Google App Password**:
- **Monthly Fee Reminders**: Triggered by Vercel Cron on the 10th of each month, sending itemized fee due notices with direct UPI payment links.
- **Class Reminders & Holiday Alerts**: Broadcasts schedule adjustments, morning timing changes, and sudden holiday closures.

---

## 7. Diagnostics & Connectivity Verification

Verify Google Workspace credentials before deploying using the automated pre-flight script:
```bash
node scripts/check-connectivity.mjs
```
This script tests:
1. Service account private key parsing.
2. Google Sheets spreadsheet read/write access.
3. Google Drive root and category folder accessibility.
4. Gmail SMTP handshake.
