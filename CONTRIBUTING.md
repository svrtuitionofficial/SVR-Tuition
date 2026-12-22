# Contributing to SVR Tuition

## Branching & Commits

- Keep `main` always deployable.
- Use short-lived feature/fix branches (`feat/...`, `fix/...`, `perf/...`, `chore/...`, `docs/...`).
- Write concise [Conventional Commit](https://www.conventionalcommits.org/) messages (e.g., `perf(backup): parallelize table exports`, `fix(flutter): cache reward thumbnails`).

## Local Verification Before PR / Merge

### Web / API (`SVR-TUITION/`)
- `npm test` (or targeted Vitest runs for isolated fixes)
- `npx tsc --noEmit`
- `npm run lint`
- `npm run build` for route, config, or dependency changes

### Mobile (`SVR Flutter/`)
- `flutter analyze`
- `flutter test`
- Follow [CONVENTIONS.md](./SVR%20Flutter/CONVENTIONS.md)

## Database Changes

- Add new migrations under `SVR-TUITION/supabase/migrations/` — never modify an already-applied migration.
- Confirm RLS policies and minimal grants match existing conventions.
- For production rollbacks or runbook steps, see [docs/STAGING_RUNBOOK.md](./docs/STAGING_RUNBOOK.md) and `docs/rollback/`.

## Release & Promotion

- Production promotion runs through `.github/workflows/promote-to-production.yml`.
- **Never commit** `.aab`, `.apk`, `.env*`, `env.json`, keystores, Playwright reports, or `test-results/`. Attach release binaries to GitHub Releases or upload directly to Google Play Console.
- Keep audit reports under `SVR Flutter/docs/audits/` and release checklists under `SVR Flutter/docs/releases/`.
