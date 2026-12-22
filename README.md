# SVR Tuition

Unified monorepo for **SVR Tuition** — housing the Next.js 16 web app/PWA & serverless API and the Flutter mobile application.

---

## Architecture Overview

```
SVR-Tuition/
├── SVR-TUITION/               # Web App (PWA) & Backend API — Next.js 16, React 19, Vercel
│   ├── src/
│   │   ├── app/               # App Router pages & 75 /api route handlers
│   │   ├── components/        # UI components (Tailwind CSS, Radix, Lucide)
│   │   ├── hooks/             # Client hooks (offline sync, state)
│   │   ├── lib/               # Business logic, Supabase, Drive/Sheets, AI, PDF, ZIP
│   │   └── types/             # TypeScript & database types
│   ├── public/                # PWA manifest, service worker (sw.js), icons
│   ├── supabase/
│   │   ├── migrations/        # Ordered PostgreSQL migrations & RLS policies
│   │   └── legacy/            # Historical one-off SQL scripts
│   ├── scripts/
│   │   ├── diagnostics/       # Ad-hoc smoke/DB check scripts
│   │   └── *.mjs              # CI, staging isolation, promotion & benchmark scripts
│   ├── tests/                 # Playwright E2E specs
│   └── package.json
│
├── SVR Flutter/               # Mobile App (Android / iOS / macOS) — Flutter & Dart
│   ├── lib/
│   │   ├── core/              # Env, API client, Storage, Supabase bootstrap
│   │   ├── lib/               # Pure domain logic (fees, bank statement, quiz, churn, isolates)
│   │   ├── screens/           # Role & feature screens (admin, tutor, student, parent, ai, ops, learning)
│   │   ├── components/        # Shared reusable widgets
│   │   ├── hooks/             # Riverpod/hooks utilities (useAsyncData, SWR caching)
│   │   ├── navigation/        # go_router configuration
│   │   ├── theme/             # Design tokens & theming
│   │   └── ui/                # Base design-system primitives
│   ├── database/              # Consolidated SQL bootstrap scripts
│   ├── docs/
│   │   ├── audits/            # Production readiness & Supabase audit reports
│   │   └── releases/          # Release & deployment checklists
│   ├── test/                  # Unit, widget & layout tests
│   └── pubspec.yaml
│
├── docs/                      # Monorepo-wide engineering docs & rollback SQL
│   ├── README.md              # Full documentation index
│   ├── ENGINEERING_AUDIT.md
│   ├── STAGING_RUNBOOK.md
│   ├── STARTUP_AND_MOTION.md
│   └── rollback/              # Production rollback SQL scripts
│
├── .github/workflows/         # CI, keep-alive, scheduled jobs & guarded prod promotion
├── AGENTS.md                  # Instructions for AI coding agents
├── CONTRIBUTING.md            # Branching, testing, commit & release standards
└── README.md
```

> **Note:** `SVR-TUITION/` and `SVR Flutter/` keep their canonical names to stay aligned with Vercel's Root Directory setting, GitHub Actions workflows, and native build caches.

---

## Quick Start

### Web App / PWA & API (`SVR-TUITION`)

```bash
cd SVR-TUITION
npm install
npm run dev
```

Open `http://localhost:3000`.

Useful checks:
```bash
npm test              # Vitest unit tests
npx tsc --noEmit      # TypeScript type-check
npm run lint          # ESLint
npm run build         # Production Next.js build
```

### Flutter Mobile App (`SVR Flutter`)

```bash
cd "SVR Flutter"
flutter pub get
flutter run
```

Useful checks:
```bash
flutter analyze       # Static analysis
flutter test          # Unit & widget tests
```

---

## CI/CD & Environments

- **Staging CI:** `.github/workflows/staging-ci.yml` — checks both `SVR-TUITION` and `SVR Flutter`
- **Production Promotion:** `.github/workflows/promote-to-production.yml` — guarded promotion for Vercel + signed Android AAB
- **Scheduled Jobs:** `.github/workflows/scheduled-messages.yml` and `.github/workflows/keep-alive.yml`
- **Runbooks & Architecture:** See [docs/README.md](./docs/README.md)

---

## Security & Hygiene

- Never commit secrets (`.env*`, `env.json`, `*.jks`, `*.keystore`, Firebase keys) or release binaries (`*.aab`, `*.apk`).
- Read [AGENTS.md](./AGENTS.md) if working with an AI coding agent and [CONTRIBUTING.md](./CONTRIBUTING.md) before opening a pull request.
