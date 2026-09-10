# SVR Tuition — React Native app

Native Android/iOS client for SVR Tuition, migrated from the Next.js PWA in `../SVR-TUITION`.
It talks to the **same Supabase project** (Row Level Security applies) and reuses the **existing Next.js API routes** on `https://svr-tuition.vercel.app` for everything that needs server secrets (Google Drive, Sheets, admin actions, push, payments).

## Stack
Expo SDK 57 · React Native 0.86 · TypeScript · React Navigation 7 (native-stack + bottom-tabs) · @supabase/supabase-js · AsyncStorage · safe-area-context · expo-notifications · expo-document-picker / image-picker · expo-file-system + expo-sharing · react-native-webview · lucide-react-native.

## Configure
Copy `.env.example` to `.env` and fill in:

```
EXPO_PUBLIC_SUPABASE_URL=https://vgdlqzytxbgphqfkqfyl.supabase.co
EXPO_PUBLIC_SUPABASE_ANON_KEY=<anon key from Supabase dashboard → Project Settings → API>
EXPO_PUBLIC_API_URL=https://svr-tuition.vercel.app
```

Push notifications additionally need an EAS project id in `app.json` (`extra.eas.projectId`, created by `npx eas init`). Without it the app runs normally with push disabled.

The backend must be deployed with the three small changes made in `../SVR-TUITION` (Bearer-token auth in `src/lib/supabase/server.ts`, `/api/*` bypass in `src/proxy.ts`, new `/api/auth/signup` route, Expo push delivery in `src/lib/send-push.ts`).

Google sign-in: add `https://svr-tuition.vercel.app/auth/callback` to the Supabase Auth redirect allow-list (already used by the web app). The web callback hands the code back to the app through `svrtuition://auth/callback`.

## Run (Android)
```
npm install
npx expo run:android          # builds a dev client and launches it on the connected device/emulator
# or, for Expo Go (no native push):
npx expo start --android
```

Release APK/AAB:
```
npx expo prebuild --platform android --clean
cd android && gradlew.bat assembleRelease      # APK → android/app/build/outputs/apk/release/
cd android && gradlew.bat bundleRelease        # AAB → android/app/build/outputs/bundle/release/
```
**Windows note:** the native build hits the 260-character path limit under `OneDrive\Desktop\New folder (2)\...`. Create a short junction once and build from it (a `subst` drive root does not work — Expo autolinking cannot find `package.json` at a drive root):
```
mklink /J C:\svr-tuition "C:\Users\ajith\OneDrive\Desktop\New folder (2)\svr-tuition-mobile"
cd /d C:\svr-tuition && npx expo run:android
```

Package id is `com.svrtuition.app` (same as the Play Store TWA listing) so the native app can replace the TWA as an update; sign it with the existing release keystore.

## Biometric unlock
`expo-local-authentication` gates the signed-in UI (Face ID / fingerprint, device passcode fallback). Offered once after the first sign-in; toggle under Profile → Security. Locks on cold start and after 2 minutes in the background (`BIOMETRIC_RELOCK_MS` in `src/lib/biometrics.ts`). The Supabase session itself stays persisted; "Sign out and use password" is always available on the lock screen.

## Upload progress
`uploadFile()` (`src/lib/upload.ts`) uses expo-file-system's native upload task, so every multipart upload (homework, answer sheets, test papers, marksheet scans, chat attachments, avatars) reports byte progress. A global banner (`UploadProgressBanner`) shows "Uploading name.pdf… 65%" with a cancel button; call sites can also pass `{ onProgress }` for inline bars, or `{ silent: true }` to hide the banner.

## Offline queue sheet
Writes made offline (attendance, marks, chat, homework submissions) are queued in AsyncStorage with a human label. The offline/syncing banner is tappable and opens `OfflineQueueSheet`: each item shows what it is ("Attendance: Grade 10 · 18 students · 2026-09-09"), when it was queued, Pending / Retrying status with the last error, plus Retry now and per-item Discard.

## Downloads & offline files
`src/lib/downloads.ts` keeps every downloaded file under `Documents/downloads/<urlHash>/<name>` (persistent, cache-first). Re-opening a paper is instant, and `openFile()` falls back to the local copy when offline. "Download All" (question papers) runs in parallel — 2/4/6 files at once depending on device tier (`src/lib/device-tier.ts`) — with cancel via `AbortController`. Saving to the device: Android asks once for a folder through the native picker (`Directory.pickDirectoryAsync`, remembered in AsyncStorage); iOS exposes `Documents/downloads` in the Files app (`enableFileSharing` + `supportsOpeningDocumentsInPlace` in `app.json`).

## Permissions
`src/lib/permissions.ts` → `ensurePermission('camera' | 'photos' | 'notifications')`: granted → proceed; askable → native prompt; blocked ("Don't ask again") → alert with **Open Settings**. Used by the image picker and the push soft-ask. Android manifest is trimmed for Play review: no `RECORD_AUDIO` (`microphonePermission: false`), no `SYSTEM_ALERT_WINDOW` (`blockedPermissions`), `allowBackup: false` so the Supabase session never lands in Google backup.

## Performance
- `useAsyncData` has an in-memory layer over AsyncStorage: revisiting a screen paints synchronously with the last result, then revalidates.
- `enableFreeze(true)` (react-native-screens) stops inactive tab/stack screens from re-rendering.
- Animation durations/staggers scale with device tier (`motionScale`); skeletons are static on low-end phones and under Reduce Motion.
- iOS ProMotion (120 Hz) is unlocked with `CADisableMinimumFrameDurationOnPhone`. Android already renders at the panel's refresh rate.
- Release builds use R8 minify + resource shrinking (`expo-build-properties`). Smoke-test the release APK once after changing native deps.

## Checks
```
npm run typecheck     # tsc --noEmit
npm run check         # node scripts/check-pool.mts (download pool self-check)
npm run doctor        # expo-doctor
```

## Release checklist (Play Store)
1. Bump `android.versionCode` in `app.json`.
2. `npx eas init` once so `extra.eas.projectId` is set (push tokens need it), or keep push disabled.
3. `npx expo prebuild --platform android --clean` then `gradlew.bat bundleRelease` (see Windows note above).
4. Install the release build on a real device: sign in, open a paper, Download All, go offline and re-open it, deny then re-allow camera/notifications.

## Layout
```
src/auth          AuthProvider (session, profile, role gate, Google OAuth, signup via /api/auth/signup)
src/navigation    RootNavigator (auth gate) + per-role tab/stack navigators, web-path → screen map
src/screens       auth/, student/, tutor/, parent/, admin/, shared/ (Notifications, Profile, WebViewer)
src/components    ui/ (design system), shell/ (header, menu, offline banner, push prompt), timings/, chat/, payments/, calendar/
src/lib           supabase, api (Bearer fetch), upload, files, offline-queue, push, date-utils, upi-payment, share, …
src/types         database.ts (Supabase types, copied from the web app)
```
